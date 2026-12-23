import XCTest
@testable import DcmSwift

/// IOD validation (PS3.3): the specification generated from the 2026d
/// DocBook, the validator, and the receive policy of the archive services.
final class DcmSwiftIODValidationTests: XCTestCase {
    static let secondaryCapture = "1.2.840.10008.5.1.4.1.1.7"
    private var secondaryCapture: String { Self.secondaryCapture }

    /// A Secondary Capture Image with every attribute its mandatory modules
    /// require, Pixel Data included.
    static func secondaryCaptureImage() -> DataSet {
        let dataSet = DataSet()
        let values: [(String, Any)] = [
            ("SOPClassUID", secondaryCapture), ("SOPInstanceUID", "1.2.826.0.1.3680043.10.1.1"),
            ("PatientName", "Doe^Jane"), ("PatientID", "P1"), ("PatientBirthDate", ""), ("PatientSex", "F"),
            ("StudyInstanceUID", "1.2.826.0.1.3680043.10.1.2"), ("StudyDate", "20261008"), ("StudyTime", "120000"),
            ("ReferringPhysicianName", ""), ("StudyID", "1"), ("AccessionNumber", ""),
            ("Modality", "OT"), ("SeriesInstanceUID", "1.2.826.0.1.3680043.10.1.3"), ("SeriesNumber", "1"),
            ("ConversionType", "WSD"), ("InstanceNumber", "1"),
            ("SamplesPerPixel", UInt16(1)), ("PhotometricInterpretation", "MONOCHROME2"),
            ("Rows", UInt16(2)), ("Columns", UInt16(2)), ("BitsAllocated", UInt16(8)), ("BitsStored", UInt16(8)),
            ("HighBit", UInt16(7)), ("PixelRepresentation", UInt16(0)), ("PixelData", Data([1, 2, 3, 4])),
        ]
        for (name, value) in values { XCTAssertNotNil(dataSet.set(value: value, forTagName: name), name) }
        return dataSet
    }

    func testSpecificationMapsSOPClassesToTheirIODs() throws {
        let specification = DICOMIODSpecification.shared
        XCTAssertEqual(specification.edition, "2026d")
        XCTAssertGreaterThan(specification.sopClassUIDs.count, 150)
        let ct = try XCTUnwrap(specification.iod(forSOPClass: "1.2.840.10008.5.1.4.1.1.2"))
        XCTAssertTrue(ct.name.hasPrefix("CT Image"), ct.name)
        let patient = try XCTUnwrap(ct.modules.first { $0.name == "Patient" })
        XCTAssertEqual(patient.table, "C.7-1")
        XCTAssertEqual(patient.usage, "M")
        XCTAssertTrue(ct.modules.contains { $0.usage == "C" && $0.condition != nil })
        // Enhanced CT has Functional Group Macros.
        let enhanced = try XCTUnwrap(specification.iod(forSOPClass: "1.2.840.10008.5.1.4.1.1.2.1"))
        XCTAssertTrue(enhanced.functionalGroups.contains { $0.name == "Pixel Measures" && $0.usage == "M" })
        // Patient Sex has Enumerated Values; macros are included by reference.
        let entries = try XCTUnwrap(specification.table("C.7-1")).entries
        XCTAssertEqual(entries.first { $0.tag == "00100040" }?.enumeratedValues, ["M", "F", "O"])
        XCTAssertTrue(entries.contains { $0.include != nil })
    }

    func testCompleteInstanceIsValid() {
        let report = DICOMIODValidator().validate(Self.secondaryCaptureImage())
        XCTAssertTrue(report.isValid, report.findings.map(\.description).joined(separator: "\n"))
        XCTAssertEqual(report.sopClassUID, secondaryCapture)
        XCTAssertTrue(report.checkedModules.contains("SC Equipment"))
    }

    func testMissingEmptyAndUnexpectedValuesAreReported() throws {
        let dataSet = Self.secondaryCaptureImage()
        _ = dataSet.remove(dataElement: try XCTUnwrap(dataSet.element(forTagName: "PatientID")))
        _ = dataSet.remove(dataElement: try XCTUnwrap(dataSet.element(forTagName: "ConversionType")))
        _ = dataSet.set(value: "", forTagName: "Modality")
        _ = dataSet.set(value: "X", forTagName: "PatientSex")
        _ = dataSet.set(value: UInt16(2), forTagName: "PixelRepresentation")
        let findings = DICOMIODValidator().validate(dataSet).findings

        func finding(_ tag: String) -> DICOMIODFinding? { findings.first { $0.path == [tag] } }
        XCTAssertEqual(finding("00100020")?.kind, .missing, "Patient ID, Type 2")
        XCTAssertEqual(finding("00100020")?.table, "C.7-1")
        XCTAssertEqual(finding("00100020")?.module, "Patient")
        XCTAssertEqual(finding("00080064")?.kind, .missing, "Conversion Type, Type 1")
        XCTAssertEqual(finding("00080060")?.kind, .empty, "Modality, Type 1")
        XCTAssertEqual(finding("00100040")?.kind, .unexpectedValue, "Patient Sex")
        // Binary Enumerated Values are written in hexadecimal: 0000H, 0001H.
        XCTAssertEqual(finding("00280103")?.kind, .unexpectedValue, "Pixel Representation")
        XCTAssertEqual(findings.count, 5, findings.map(\.description).joined(separator: "\n"))
        XCTAssertTrue(finding("00080064")?.description.contains("PS3.3 Table C.8-24") ?? false)
    }

    func testSequenceItemsAreValidated() throws {
        let dataSet = Self.secondaryCaptureImage()
        // Source Image Sequence (General Reference, a user-optional module):
        // its Items need the Referenced SOP Class and Instance UIDs.
        let sequence = DataSequence(withTag: try XCTUnwrap(DicomSpec.shared.dataTag(forName: "SourceImageSequence")))
        sequence.vr = .SQ
        sequence.length = -1
        let item = DataItem(withTag: DataTag(withGroup: "fffe", element: "e000"), parent: sequence)
        item.length = -1
        sequence.items.append(item)
        let uid = try XCTUnwrap(DataElement(withTagName: "ReferencedSOPClassUID", dataset: dataSet, parent: item))
        uid.vr = .UI
        XCTAssertTrue(uid.setValue(secondaryCapture))
        item.elements.append(uid)
        dataSet.add(element: sequence)
        let findings = DICOMIODValidator().validate(dataSet).findings
        XCTAssertEqual(findings.map(\.path), [["00082112", "00081155"]], findings.map(\.description).joined(separator: "\n"))
        XCTAssertEqual(findings.first?.module, "General Reference")
    }

    func testUnknownSOPClassAndFunctionalGroups() {
        let unknown = DataSet()
        _ = unknown.set(value: "1.2.826.0.1.3680043.10.9.9", forTagName: "SOPClassUID")
        XCTAssertEqual(DICOMIODValidator().validate(unknown).findings.map(\.kind), [.unknownIOD])
        XCTAssertEqual(DICOMIODValidator().validate(DataSet()).findings.map(\.kind), [.unknownIOD])

        // An Enhanced CT Image without Functional Groups lacks the
        // mandatory macros.
        let enhanced = DataSet()
        _ = enhanced.set(value: "1.2.840.10008.5.1.4.1.1.2.1", forTagName: "SOPClassUID")
        let modules = Set(DICOMIODValidator().validate(enhanced).findings.map(\.module))
        XCTAssertTrue(modules.isSuperset(of: ["Pixel Measures", "Frame Content", "Plane Position (Patient)"]), "\(modules)")
    }

    func testConditionsAreReadFromTheirSentence() throws {
        let spec = DICOMIODSpecification.shared
        func entry(_ table: String, _ tag: String) throws -> DICOMIODSpecification.Entry {
            try XCTUnwrap(spec.table(table)?.entries.first { $0.tag == tag }, "\(table) \(tag)")
        }
        // "Required if Pixel Data Provider URL (0028,7FE0) is not present."
        let pixelData = try entry("C.7-11a", "7FE00010").when
        XCTAssertEqual(pixelData?.terms.map(\.tag), ["00287FE0"])
        XCTAssertEqual(pixelData?.terms.first?.test, .absent)
        // "Required if Image Type (0008,0008) Value 1 is ORIGINAL or MIXED."
        let original = try XCTUnwrap(spec.table("C.8-87")?.entries.compactMap(\.when).first {
            $0.terms.contains { $0.tag == "00080008" && $0.values == ["ORIGINAL", "MIXED"] }
        })
        XCTAssertEqual(original.terms.first { $0.tag == "00080008" }?.index, 0)
        // Prose before the attribute: "Required if the Patient is a
        // non-human organism and if Patient Species Code Sequence
        // (0010,2202) is not present" is not evaluated.
        XCTAssertNotNil(try entry("C.7-1", "00102201").condition)
        XCTAssertNil(try entry("C.7-1", "00102201").when)
        // Conditional inclusions: Numeric Measurement attributes belong to
        // NUM Content Items.
        let numeric = try XCTUnwrap(spec.table("C.17-5")?.entries.first { $0.include == "C.18.1-1" })
        XCTAssertEqual(numeric.includeCondition, "if and only if Value Type (0040,A040) is NUM")
        XCTAssertEqual(numeric.when?.terms.first?.values, ["NUM"])
    }

    func testConditionalTypesAreRequiredWhenTheirConditionHolds() throws {
        let dataSet = Self.secondaryCaptureImage()
        _ = dataSet.remove(dataElement: try XCTUnwrap(dataSet.element(forTagName: "PixelData")))
        let missing = DICOMIODValidator().validate(dataSet).findings
        XCTAssertEqual(missing.map(\.path), [["7FE00010"]], missing.map(\.description).joined(separator: "\n"))
        XCTAssertEqual(missing.first?.kind, .missing)
        XCTAssertTrue(missing.first?.message.contains("Type 1C") ?? false)

        // With Pixel Data Provider URL, Pixel Data is not required.
        _ = dataSet.set(value: "https://example.org/pixels", forTagName: "PixelDataProviderURL")
        let provided = DICOMIODValidator().validate(dataSet).findings
        XCTAssertFalse(provided.contains { $0.path == ["7FE00010"] }, provided.map(\.description).joined(separator: "\n"))

        // Planar Configuration (0028,0006) is required when Samples per
        // Pixel (0028,0002) has a Value greater than 1.
        let color = Self.secondaryCaptureImage()
        _ = color.set(value: UInt16(3), forTagName: "SamplesPerPixel")
        _ = color.set(value: "RGB", forTagName: "PhotometricInterpretation")
        XCTAssertTrue(DICOMIODValidator().validate(color).findings.contains { $0.path == ["00280006"] })
    }

    // MARK: Conditions in prose, Defined Terms, Context Groups, attributes outside the IOD (#390)

    /// A Code Sequence of one Item, as written in a data set.
    static func codeSequence(_ name: String, _ value: String, _ scheme: String, _ meaning: String,
                             in dataSet: DataSet) throws -> DataSequence {
        let sequence = DataSequence(withTag: try XCTUnwrap(DicomSpec.shared.dataTag(forName: name)))
        sequence.vr = .SQ
        sequence.length = -1
        let item = DataItem(withTag: DataTag(withGroup: "fffe", element: "e000"), parent: sequence)
        item.length = -1
        sequence.items.append(item)
        for (keyword, text) in [("CodeValue", value), ("CodingSchemeDesignator", scheme), ("CodeMeaning", meaning)] {
            let element = try XCTUnwrap(DataElement(withTagName: keyword, dataset: dataSet, parent: item))
            element.vr = keyword == "CodeMeaning" ? .LO : .SH
            XCTAssertTrue(element.setValue(text))
            item.elements.append(element)
        }
        dataSet.add(element: sequence)
        return sequence
    }

    func testSupplementaryRulesApplyAndCoverageGrows() throws {
        let spec = DICOMIODSpecification.shared
        XCTAssertEqual(spec.unappliedRules, [])
        // 1229 of 2406 conditions had a test before #390.
        let coverage = spec.conditionCoverage
        XCTAssertEqual(coverage.conditions, 2406)
        XCTAssertGreaterThanOrEqual(coverage.evaluated, 1400)
        // A rule: the Palette Color descriptors follow Photometric
        // Interpretation or Pixel Presentation.
        let descriptor = try XCTUnwrap(spec.table("C.7-11c")?.entries.first { $0.tag == "00281101" }?.when)
        XCTAssertFalse(descriptor.requiresAll)
        XCTAssertEqual(descriptor.terms.map(\.tag), ["00280004", "00089205"])
    }

    func testConditionsOnModulesValueIndexesAndNestedGroupsAreRead() throws {
        let spec = DICOMIODSpecification.shared
        func entry(_ table: String, _ tag: String) throws -> DICOMIODSpecification.Entry {
            try XCTUnwrap(spec.table(table)?.entries.first { $0.tag == tag }, "\(table) \(tag)")
        }
        // "Value 3 of Image Type (0008,0008)": the third Value.
        let portal = try XCTUnwrap(spec.table("C.8-38")?.entries.compactMap(\.when).first {
            $0.terms.contains { $0.tag == "00080008" && $0.values.contains("PORTAL") }
        })
        XCTAssertEqual(portal.terms.first?.index, 2)
        // "Exposure in mAs (0018,9332) is not present": a name with lowercase letters.
        XCTAssertEqual(try entry("C.8.19.3-1", "00189328").when?.terms.first?.test, .absent)
        // "… is TILED, and … (0072,0306) or … (0072,0308) is greater than 1": a group within the condition.
        let tiled = try XCTUnwrap(spec.table("C.23.3-1")?.entries.compactMap(\.when).first {
            $0.terms.contains { $0.values == ["TILED"] } && !$0.subconditions.isEmpty
        })
        XCTAssertTrue(tiled.requiresAll)
        XCTAssertEqual(tiled.subconditions.first?.terms.map(\.tag), ["00720306", "00720308"])
        // "Required if the Enhanced Contrast/Bolus Module is present": a module.
        let modules = spec.sopClassUIDs.compactMap { spec.iod(forSOPClass: $0) }.flatMap { $0.modules + $0.functionalGroups }
        XCTAssertTrue(modules.contains { $0.when?.terms.contains { $0.module == "C.7-12b" } == true })
        // A name of PS3.6 without its tag: "Number of Frames is greater than 1".
        XCTAssertTrue(modules.contains { $0.when?.terms.contains { $0.tag == "00280008" && $0.test == .greater } == true })
    }

    func testConditionsFromRulesAndModulesAreEvaluated() throws {
        // PALETTE COLOR without its descriptors: required by the rule.
        let palette = Self.secondaryCaptureImage()
        _ = palette.set(value: "PALETTE COLOR", forTagName: "PhotometricInterpretation")
        let report = DICOMIODValidator().validate(palette)
        let missing = Set(report.findings.filter { $0.kind == .missing }.map(\.path))
        XCTAssertTrue(missing.isSuperset(of: [["00281101"], ["00281102"], ["00281103"]]), "\(missing)")

        // Frame Increment Pointer to Frame Time: the Cine Module and Frame
        // Time are required (AT values).
        let multiFrame = Self.secondaryCaptureImage()
        _ = multiFrame.set(value: "1.2.840.10008.5.1.4.1.1.7.2", forTagName: "SOPClassUID")
        XCTAssertNotNil(multiFrame.set(value: [DataTag(withGroup: "0018", element: "1063")],
                                       forTagName: "FrameIncrementPointer"))
        _ = multiFrame.set(value: "1", forTagName: "NumberOfFrames")
        let cine = DICOMIODValidator().validate(multiFrame).findings
        XCTAssertTrue(cine.contains { $0.path == ["00181063"] && $0.kind == .missing }, cine.map(\.description).joined(separator: "\n"))
        _ = multiFrame.set(value: "40", forTagName: "FrameTime")
        XCTAssertFalse(DICOMIODValidator().validate(multiFrame).findings.contains { $0.path == ["00181063"] })
    }

    func testDefinedTermsAreWarnings() throws {
        let spec = DICOMIODSpecification.shared
        XCTAssertEqual(spec.table("C.8-24")?.entries.first { $0.tag == "00080064" }?.definedTerms?.contains("WSD"), true)
        let dataSet = Self.secondaryCaptureImage()
        _ = dataSet.set(value: "SCANNER", forTagName: "ConversionType")
        let report = DICOMIODValidator().validate(dataSet)
        let finding = try XCTUnwrap(report.findings.first { $0.path == ["00080064"] })
        XCTAssertEqual(finding.kind, .undefinedTerm)
        XCTAssertEqual(finding.severity, .warning)
        XCTAssertEqual(finding.diagnostic.template, .notDefinedTerm)
        XCTAssertTrue(report.isValid, "a warning does not make the instance invalid")
    }

    func testCodesAreCheckedAgainstTheirContextGroup() throws {
        // View Code Sequence (0054,0220) of the SC Image Module: Baseline CID 26.
        let dataSet = Self.secondaryCaptureImage()
        _ = try Self.codeSequence("ViewCodeSequence", "99", "99LOCAL", "Local view", in: dataSet)
        let baseline = try XCTUnwrap(DICOMIODValidator().validate(dataSet).findings.first { $0.path == ["00540220"] })
        XCTAssertEqual(baseline.kind, .codeOutsideContextGroup)
        XCTAssertEqual(baseline.severity, .warning)
        XCTAssertEqual(baseline.contextGroup, 26)
        XCTAssertEqual(baseline.reference, "PS3.3 Table 10-25, PS3.16 CID 26")

        let member = Self.secondaryCaptureImage()
        _ = try Self.codeSequence("ViewCodeSequence", "81654009", "SCT", "Coronal", in: member)
        XCTAssertFalse(DICOMIODValidator().validate(member).findings.contains { $0.kind == .codeOutsideContextGroup })

        // The view of an ultrasound image: the groups of PS3.3 C.8.5.6.1.19 in place of CID 26, in both its IODs.
        for sopClass in ["1.2.840.10008.5.1.4.1.1.6.1", "1.2.840.10008.5.1.4.1.1.6.2"] {
            for (value, scheme, meaning, expected) in [("38717003", "SCT", "Longitudinal", false), ("49370004", "SCT", "Lateral", false),
                                                       ("399067008", "SCT", "Lateral projection", true)] {
                let ultrasound = Self.secondaryCaptureImage()
                _ = ultrasound.set(value: sopClass, forTagName: "SOPClassUID")
                _ = try Self.codeSequence("ViewCodeSequence", value, scheme, meaning, in: ultrasound)
                let found = DICOMIODValidator().validate(ultrasound).findings.first { $0.path == ["00540220"] && $0.kind == .codeOutsideContextGroup }
                XCTAssertEqual(found != nil, expected, "\(sopClass) \(meaning)")
                if let found {
                    XCTAssertTrue(found.message.contains("4, 5, 6, 7, 12226"), found.message)
                    XCTAssertEqual(found.reference, "PS3.3 C.8.5.6.1.19, PS3.16 CID 4, 5, 6, 7, 12226")
                }
            }
        }

        // Patient Species Code Sequence (0010,2202): Defined CID 7454, an
        // error when the group is not extensible, a warning otherwise.
        func terminology(extensible: Bool) throws -> DICOMTerminology {
            let json: [String: Any] = ["edition": "test", "contextGroups": [[
                "cid": 7454, "name": "Animal Taxonomic Rank Value", "extensible": extensible,
                "codes": [["SCT", "388626009", "Felis"]],
            ]]]
            return try DICOMTerminology(data: JSONSerialization.data(withJSONObject: json))
        }
        let animal = Self.secondaryCaptureImage()
        _ = try Self.codeSequence("PatientSpeciesCodeSequence", "1", "99LOCAL", "Unicorn", in: animal)
        let closed = DICOMIODValidator(terminology: try terminology(extensible: false)).validate(animal)
        let error = try XCTUnwrap(closed.findings.first { $0.kind == .codeOutsideContextGroup })
        XCTAssertEqual(error.severity, .error)
        XCTAssertEqual(error.diagnostic.template, .codeNotInDefinedGroup)
        XCTAssertFalse(closed.isValid)
        let open = DICOMIODValidator(terminology: try terminology(extensible: true)).validate(animal)
        XCTAssertEqual(open.findings.first { $0.kind == .codeOutsideContextGroup }?.severity, .warning)
    }

    func testAttributesOutsideTheIODAreInformation() throws {
        let dataSet = Self.secondaryCaptureImage()
        _ = dataSet.set(value: "2000", forTagName: "RepetitionTime")
        let creator = try XCTUnwrap(DataElement(withTag: DataTag(withGroup: "0009", element: "0010"), dataset: dataSet))
        creator.vr = .LO
        XCTAssertTrue(creator.setValue("ACME"))
        dataSet.add(element: creator)
        let report = DICOMIODValidator().validate(dataSet)
        let outside = report.findings.filter { $0.kind == .notInIOD }
        XCTAssertEqual(outside.map(\.path), [["00180080"]], "private attributes are left out")
        XCTAssertEqual(outside.first?.severity, .information)
        XCTAssertEqual(outside.first?.reference, "PS3.3 Section A.8.1.3")
        XCTAssertTrue(report.isValid)
        // Conditions in prose of absent attributes are counted, not guessed.
        XCTAssertGreaterThan(report.unevaluatedConditions, 0)
    }

    func testReceivePolicy() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("dcmswift-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let incomplete = Self.secondaryCaptureImage()
        _ = incomplete.remove(dataElement: try XCTUnwrap(incomplete.element(forTagName: "ConversionType")))
        func received(_ dataSet: DataSet) throws -> DICOMReceivedInstance {
            let item = try DICOMRetrieveItem(dataSet: dataSet)
            return DICOMReceivedInstance(
                sopClassUID: item.sopClassUID, sopInstanceUID: item.sopInstanceUID,
                transferSyntaxUID: item.transferSyntaxUID, payload: item.payload, moveOriginatorAETitle: nil,
                moveOriginatorMessageID: nil, sourceAETitle: "TEST")
        }
        let instance = try received(incomplete)
        let validDataSet = Self.secondaryCaptureImage()
        _ = validDataSet.set(value: "1.2.826.0.1.3680043.10.1.4", forTagName: "SOPInstanceUID")
        let valid = try received(validDataSet)
        let context = DICOMwebRequestContext(baseURI: "/dicomweb")

        XCTAssertNil(DICOMIODValidationPolicy.off.report(for: instance))
        XCTAssertNil(DICOMIODValidationPolicy.warn.report(for: valid))
        XCTAssertEqual(DICOMIODValidationPolicy.warn.report(for: instance)?.findings.count, 1)

        let archive = DICOMArchive(directory: directory)
        let rejecting = DICOMArchiveServices(archive: archive, validation: .reject)
        let result = try await rejecting.store(instance, context: context)
        XCTAssertEqual(result, .failed(DICOMwebStoreResponse.dataSetDoesNotMatchSOPClass))
        let refused = try await archive.record(instance.sopInstanceUID)
        XCTAssertNil(refused)
        let stored = try await rejecting.store(valid, context: context)
        XCTAssertEqual(stored, .stored)

        let warning = DICOMArchiveServices(archive: archive, validation: .warn)
        let warned = try await warning.store(instance, context: context)
        XCTAssertEqual(warned, .storedWithWarning(DICOMwebStoreResponse.dataSetDoesNotMatchSOPClassWarning))
        let kept = try await archive.record(instance.sopInstanceUID)
        XCTAssertNotNil(kept)
    }

    /// PS3.3 A.75: a Parametric Map holds the pixel module of its element, integer, float or double; without any, it is said.
    func testAParametricMapHoldsOneOfThePixelModules() throws {
        func modules(_ pixels: String?) throws -> DICOMIODValidationReport {
            let dataSet = DataSet()
            _ = dataSet.set(value: "1.2.840.10008.5.1.4.1.1.30", forTagName: "SOPClassUID")
            if let pixels { _ = dataSet.set(value: Data(count: 8), forTagName: pixels) }
            return DICOMIODValidator().validate(dataSet)
        }
        let none = try modules(nil)
        XCTAssertTrue(none.checkedModules.contains("Image Pixel"))
        XCTAssertTrue(none.findings.contains { $0.module == "Image Pixel" && $0.path == ["7FE00010"] || $0.path == ["00280100"] }, "\(none.findings.map(\.message))")
        let float = try modules("FloatPixelData")
        XCTAssertTrue(float.checkedModules.contains("Floating Point Image Pixel"))
        XCTAssertFalse(float.checkedModules.contains("Image Pixel"))
        XCTAssertFalse(float.checkedModules.contains("Double Floating Point Image Pixel"))
    }
}
