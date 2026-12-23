import XCTest
@testable import DcmSwift

/// The trace of a modification in the instance (PS3.3 C.12.1, C.12.1.1.9):
/// Original Attributes Sequence and Contributing Equipment Sequence.
final class DcmSwiftModificationTrailTests: XCTestCase {
    private func fixture() throws -> DataSet {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "grayscale-rescale-window", withExtension: "dcm"))
        return try XCTUnwrap(try DicomInputStream(url: url).readDataset())
    }

    /// Written in a syntax, read back.
    private func reread(_ dataSet: DataSet, _ syntax: String = TransferSyntax.explicitVRLittleEndian) throws -> DataSet {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("trail-\(UUID().uuidString).dcm")
        defer { try? FileManager.default.removeItem(at: url) }
        dataSet.transferSyntax = try XCTUnwrap(TransferSyntax(syntax))
        XCTAssertTrue(try DicomOutputStream(url: url).write(dataset: dataSet))
        return try XCTUnwrap(try DicomInputStream(url: url).readDataset())
    }

    private static func sequence(_ name: String, values: [[(String, String)]], in dataSet: DataSet) throws -> DataSequence {
        let tag = try XCTUnwrap(DicomSpec.shared.dataTag(forName: name))
        let sequence = DataSequence(withTag: tag)
        sequence.vr = .SQ
        sequence.length = -1
        for elements in values {
            let item = DataItem(withTag: DataTag(withGroup: "fffe", element: "e000"), parent: sequence)
            item.length = -1
            for (name, value) in elements {
                let element = try XCTUnwrap(DataElement(withTagName: name, dataset: dataSet, parent: item))
                XCTAssertTrue(element.setValue(value))
                item.elements.append(element)
            }
            sequence.items.append(item)
        }
        dataSet.add(element: sequence)
        dataSet.sortElements()
        return sequence
    }

    func testACopySharesNothingWithItsElement() throws {
        let dataSet = DataSet()
        let sequence = try Self.sequence("ReferencedImageSequence",
                                         values: [[("ReferencedSOPClassUID", "1.2.3"), ("ReferencedSOPInstanceUID", "1.2.3.4")]], in: dataSet)
        let copy = try XCTUnwrap(try DICOMModificationTrail.copy(sequence) as? DataSequence)
        XCTAssertNil(copy.dataset)
        XCTAssertNil(copy.parent)
        XCTAssertEqual(copy.items.count, 1)
        XCTAssertEqual(copy.items[0].element(withName: "ReferencedSOPInstanceUID")?.textValues, ["1.2.3.4"])
        // Changed in the copy, the element stays as it was.
        XCTAssertTrue(try XCTUnwrap(copy.items[0].element(withName: "ReferencedSOPInstanceUID")).setValue("9.9"))
        XCTAssertEqual(sequence.items[0].element(withName: "ReferencedSOPInstanceUID")?.textValues, ["1.2.3.4"])
        XCTAssertFalse(copy.items[0] === sequence.items[0])

        let name = try XCTUnwrap(try fixture().element(forTagName: "PatientName"))
        XCTAssertEqual(try DICOMModificationTrail.copy(name).textValues, name.textValues)
    }

    func testTheValuesReplacedRemovedAndAddedAreRecorded() throws {
        let original = try fixture()
        let modified = try fixture()
        XCTAssertNotNil(modified.set(value: "CORRECTED^NAME", forTagName: "PatientName"))
        _ = modified.remove(dataElement: try XCTUnwrap(modified.element(forTagName: "Modality")))
        XCTAssertNotNil(modified.set(value: "ADDED", forTagName: "PatientComments"))
        let date = Date(timeIntervalSince1970: 1_796_000_000)

        let recorded = try DICOMModificationTrail.recordOriginalAttributes(
            of: original, in: modified, reason: .correct, modifyingSystem: "DicomiX", dateTime: date)
        XCTAssertEqual(recorded.map { $0.tagCode().uppercased() }, ["00080060", "00100010", "00104000"])

        // Read back from a file, in both syntaxes of the data set.
        for syntax in [TransferSyntax.explicitVRLittleEndian, TransferSyntax.implicitVRLittleEndian] {
            let read = try reread(modified, syntax)
            let items = try XCTUnwrap(read.sequence(forTagName: "OriginalAttributesSequence")?.items)
            XCTAssertEqual(items.count, 1)
            let item = items[0]
            XCTAssertEqual(item.element(withName: "ReasonForTheAttributeModification")?.textValues, ["CORRECT"])
            XCTAssertEqual(item.element(withName: "ModifyingSystem")?.textValues, ["DicomiX"])
            XCTAssertEqual(item.element(withName: "SourceOfPreviousValues")?.length, 0, "Type 2: present, empty")
            let stamp = try XCTUnwrap(item.element(withName: "AttributeModificationDateTime")?.textValues?.first)
            XCTAssertEqual(stamp.count, 26, stamp)
            XCTAssertEqual(DICOMModificationTrail.dicomDateTime(date), stamp)
            let values = try XCTUnwrap((item.elements.first { $0.name == "ModifiedAttributesSequence" } as? DataSequence)?.items)
            XCTAssertEqual(values.count, 1, "a single Item (PS3.3 C.12.1.1.9.1)")
            XCTAssertEqual(values[0].element(withName: "PatientName")?.textValues, ["SYNTHETIC^GRAYSCALE"])
            XCTAssertEqual(values[0].element(withName: "Modality")?.textValues, ["OT"])
            XCTAssertEqual(values[0].element(withName: "PatientComments")?.length, 0, "added: recorded empty")
            XCTAssertEqual(read.string(forTag: "PatientName"), "CORRECTED^NAME")
        }

        // A second modification adds its Item; the first is kept.
        let second = try reread(modified)
        XCTAssertNotNil(second.set(value: "AGAIN", forTagName: "PatientID"))
        let previous = try reread(modified)
        XCTAssertEqual(try DICOMModificationTrail.recordOriginalAttributes(
            of: previous, in: second, reason: .coerce, modifyingSystem: "DicomiX").map(\.name), ["PatientID"])
        let items = try XCTUnwrap(second.sequence(forTagName: "OriginalAttributesSequence")?.items)
        XCTAssertEqual(items.map { $0.element(withName: "ReasonForTheAttributeModification")?.textValues ?? [] }, [["CORRECT"], ["COERCE"]])

        // The IOD validator finds nothing it did not find before.
        let before = Set(DICOMIODValidator().validate(original).findings.map(\.description))
        let after = Set(DICOMIODValidator().validate(try reread(modified)).findings.map(\.description))
        let fresh = after.subtracting(before).filter { !$0.contains("(0008,0060)") }
        XCTAssertTrue(fresh.isEmpty, fresh.sorted().joined(separator: "\n"))
    }

    /// PS3.3 C.12.1.1.9.2: the bytes of a value that does not conform, apart from the conforming ones.
    func testANonconformingValueIsRecordedAsItsBytes() throws {
        let original = try fixture()
        XCTAssertNotNil(original.set(value: "ABDOMEN&PELVIS", forTagName: "BodyPartExamined"))
        XCTAssertNotNil(original.set(value: "AXIAL\\lower", forTagName: "ImageType"))
        for (number, vr, value) in [("0010", VR.VR.LO, "SYNTHETIC"), ("1001", .CS, "not a code"), ("1002", .LO, "fine")] {
            let element = DataElement(withTag: DataTag(withGroup: "0019", element: number))
            element.vr = vr
            XCTAssertTrue(element.setValue(value))
            original.add(element: element)
        }
        original.sortElements()
        let modified = try reread(original)
        XCTAssertNotNil(modified.set(value: "ABDOMEN", forTagName: "BodyPartExamined"))
        XCTAssertNotNil(modified.set(value: "ORIGINAL\\PRIMARY", forTagName: "ImageType"))
        XCTAssertNotNil(modified.set(value: "CORRECTED^NAME", forTagName: "PatientName"))
        for element in modified.datasetElements where ["00191001", "00191002"].contains(element.tagCode()) {
            _ = modified.remove(dataElement: element)
        }

        let recorded = try DICOMModificationTrail.recordOriginalAttributes(
            of: original, in: modified, reason: .correct, modifyingSystem: "DicomiX")
        XCTAssertEqual(recorded.map { $0.tagCode().uppercased() }, ["00080008", "00100010", "00180015", "00191001", "00191002"])

        for syntax in [TransferSyntax.explicitVRLittleEndian, TransferSyntax.implicitVRLittleEndian] {
            let read = try reread(modified, syntax)
            let item = try XCTUnwrap(read.sequence(forTagName: "OriginalAttributesSequence")?.items.first)
            XCTAssertEqual(item.elements.map { $0.tagCode() }, item.elements.map { $0.tagCode() }.sorted())
            let values = try XCTUnwrap((item.elements.first { $0.tagCode() == "04000550" } as? DataSequence)?.items.first)
            XCTAssertEqual(values.elements.map { $0.tagCode() },
                           ["00080008", "00100010", "00180015", "00190010", "00191001", "00191002"], "with the Private Creator")
            XCTAssertEqual(values.elements.map { $0.length > 0 }, [false, true, false, true, false, true], "empty when nonconforming")

            let items = try XCTUnwrap((item.elements.first { $0.name == "NonconformingModifiedAttributesSequence" } as? DataSequence)?.items)
            XCTAssertEqual(items.compactMap { $0.element(withName: "SelectorAttribute")?.data.map { Array($0) } },
                           [[0x08, 0, 0x08, 0], [0x18, 0, 0x15, 0], [0x19, 0, 0x01, 0x10]])
            XCTAssertEqual(items.map { $0.element(withName: "SelectorValueNumber")?.data.map { Array($0) } },
                           [[0, 0], [1, 0], [1, 0]], "every Value of Image Type, the only one of the others")
            XCTAssertEqual(items.map { $0.element(withName: "SelectorAttributePrivateCreator")?.textValues }, [nil, nil, ["SYNTHETIC"]])
            XCTAssertEqual(items.map { $0.element(withName: "NonconformingDataElementValue")?.data.map { String(decoding: $0, as: UTF8.self) } },
                           ["AXIAL\\lower ", "ABDOMEN&PELVIS", "not a code"])
        }
    }

    func testAnAttributeReadAsUNIsNotTakenForNonconforming() throws {
        let spacing = DataElement(withTag: DataTag(withGroup: "0028", element: "0030"))
        spacing.vr = .UN
        XCTAssertTrue(spacing.setValue(Data("0.5\\0.5 ".utf8)))
        XCTAssertFalse(DICOMModificationTrail.isNonconforming(spacing))
    }

    /// Private attributes added: with the creator added with them, or left out when their block had another one.
    func testAPrivateAttributeAddedKeepsItsCreator() throws {
        func add(_ element: String, _ value: String, to dataSet: DataSet) {
            let made = DataElement(withTag: DataTag(withGroup: "0019", element: element))
            made.vr = .LO
            XCTAssertTrue(made.setValue(value))
            if let old = dataSet.datasetElements.first(where: { $0.tagCode() == "0019" + element }) { _ = dataSet.remove(dataElement: old) }
            dataSet.add(element: made)
            dataSet.sortElements()
        }
        func recorded(_ original: DataSet, _ modified: DataSet) throws -> [String: String] {
            try DICOMModificationTrail.recordOriginalAttributes(of: original, in: modified, reason: .correct, modifyingSystem: "DicomiX")
            let item = try XCTUnwrap(try reread(modified).sequence(forTagName: "OriginalAttributesSequence")?.items.first)
            let values = try XCTUnwrap((item.elements.first { $0.tagCode() == "04000550" } as? DataSequence)?.items.first)
            return values.elements.reduce(into: [:]) { $0[$1.tagCode()] = $1.textValues?.first ?? "" }
        }
        let added = try fixture()
        add("0010", "SYNTHETIC", to: added)
        add("1001", "new", to: added)
        XCTAssertEqual(try recorded(try fixture(), added), ["00190010": "SYNTHETIC", "00191001": ""])

        let original = try fixture(), modified = try fixture()
        add("0010", "BEFORE", to: original)
        add("1001", "old", to: original)
        add("0010", "AFTER", to: modified)
        add("1002", "new", to: modified)
        XCTAssertEqual(try recorded(original, modified), ["00190010": "BEFORE", "00191001": "old"])

        // A block without a creator, given one: the orphan is not said to be its element, in either order.
        for (orphan, new) in [("1001", "1002"), ("1002", "1001")] {
            let original = try fixture(), modified = try fixture()
            add(orphan, "orphan", to: original)
            add("0010", "ADDED", to: modified)
            add(new, "new", to: modified)
            XCTAssertEqual(try recorded(original, modified), ["00190010": "", "0019" + orphan: "orphan"])
        }
    }

    func testNothingIsRecordedWhenNothingChanged() throws {
        let modified = try fixture()
        modified.transferSyntax = TransferSyntax(TransferSyntax.implicitVRLittleEndian)
        XCTAssertTrue(try DICOMModificationTrail.recordOriginalAttributes(
            of: try fixture(), in: modified, reason: .correct, modifyingSystem: "DicomiX").isEmpty)
        XCTAssertNil(modified.element(forTagName: "OriginalAttributesSequence"))
    }

    func testAChangeWithinASequenceRecordsTheWholeSequence() throws {
        let original = try fixture()
        _ = try Self.sequence("ReferencedImageSequence", values: [
            [("ReferencedSOPClassUID", "1.2.3"), ("ReferencedSOPInstanceUID", "1.2.3.4")],
            [("ReferencedSOPClassUID", "1.2.3"), ("ReferencedSOPInstanceUID", "1.2.3.5")],
        ], in: original)
        let modified = try reread(original)
        let item = try XCTUnwrap(modified.sequence(forTagName: "ReferencedImageSequence")?.items.last)
        XCTAssertTrue(try XCTUnwrap(item.element(withName: "ReferencedSOPInstanceUID")).setValue("1.2.3.6"))

        try DICOMModificationTrail.recordOriginalAttributes(of: original, in: modified, reason: .correct, modifyingSystem: "DicomiX")
        let read = try reread(modified)
        let values = try XCTUnwrap(((read.sequence(forTagName: "OriginalAttributesSequence")?.items.first?.elements
            .first { $0.name == "ModifiedAttributesSequence" }) as? DataSequence)?.items.first)
        let recorded = try XCTUnwrap(values.elements.first as? DataSequence)
        XCTAssertEqual(recorded.name, "ReferencedImageSequence")
        XCTAssertEqual(recorded.items.compactMap { $0.element(withName: "ReferencedSOPInstanceUID")?.textValues?.first }, ["1.2.3.4", "1.2.3.5"])
    }

    func testTheContributingEquipmentIsAddedAfterTheOthers() throws {
        let dataSet = try fixture()
        let date = Date(timeIntervalSince1970: 1_796_000_000)
        for purpose in [DICOMContributingEquipmentPurpose.modifying, .deidentifying] {
            DICOMModificationTrail.addContributingEquipment(.init(
                purpose: purpose, manufacturer: "OPALE", modelName: "DicomiX", softwareVersions: ["1.0 (42)", "DcmSwift"],
                contributionDescription: "Edited", dateTime: date), to: dataSet)
        }
        let read = try reread(dataSet)
        let items = try XCTUnwrap(read.sequence(forTagName: "ContributingEquipmentSequence")?.items)
        XCTAssertEqual(items.count, 2)
        let codes = items.compactMap { ($0.elements.first { $0.name == "PurposeOfReferenceCodeSequence" } as? DataSequence)?.items.first }
            .compactMap { DICOMCode(item: $0) }
        XCTAssertEqual(codes.map(\.value), ["109103", "109104"])
        XCTAssertEqual(codes.map(\.scheme), ["DCM", "DCM"])
        XCTAssertEqual(codes.first?.meaning, "Modifying Equipment")
        XCTAssertEqual(items[0].element(withName: "Manufacturer")?.textValues, ["OPALE"])
        XCTAssertEqual(items[0].element(withName: "ManufacturerModelName")?.textValues, ["DicomiX"])
        XCTAssertEqual(items[0].element(withName: "SoftwareVersions")?.textValues, ["1.0 (42)", "DcmSwift"])
        XCTAssertEqual(items[0].element(withName: "ContributionDescription")?.textValues, ["Edited"])
        XCTAssertEqual(items[0].element(withName: "ContributionDateTime")?.textValues, [DICOMModificationTrail.dicomDateTime(date)])
        // In ascending order, and nothing the IOD validator did not find before.
        XCTAssertEqual(items[0].elements.map { $0.tagCode() }, items[0].elements.map { $0.tagCode() }.sorted())
        let before = Set(DICOMIODValidator().validate(try fixture()).findings.map(\.description))
        let after = Set(DICOMIODValidator().validate(read).findings.map(\.description))
        XCTAssertTrue(after.subtracting(before).isEmpty, after.subtracting(before).sorted().joined(separator: "\n"))
    }
}
