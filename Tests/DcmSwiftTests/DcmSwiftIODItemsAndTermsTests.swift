import XCTest
@testable import DcmSwift

/// IOD validation, after #401: the terms PS3.3 gives for one Value or under
/// a condition on attributes, the attributes of the Items of a Sequence that
/// the IOD does not give them, and conditions written by hand.
final class DcmSwiftIODItemsAndTermsTests: XCTestCase {
    private func dataSet(_ sopClass: String, _ values: [(String, Any)] = []) -> DataSet {
        let dataSet = DataSet()
        for (name, value) in [("SOPClassUID", sopClass as Any)] + values {
            XCTAssertNotNil(dataSet.set(value: value, forTagName: name), name)
        }
        return dataSet
    }

    /// A Sequence of one Item, added to a data set or to an Item.
    @discardableResult
    private func sequence(_ name: String, in dataSet: DataSet, parent: DataItem? = nil,
                          _ values: [(String, String)] = []) throws -> DataItem {
        let sequence = DataSequence(withTag: try XCTUnwrap(DicomSpec.shared.dataTag(forName: name), name))
        sequence.vr = .SQ
        sequence.length = -1
        let item = DataItem(withTag: DataTag(withGroup: "fffe", element: "e000"), parent: sequence)
        item.length = -1
        sequence.items.append(item)
        for (keyword, text) in values {
            let element = try XCTUnwrap(DataElement(withTagName: keyword, dataset: dataSet, parent: item), keyword)
            XCTAssertTrue(element.setValue(text), keyword)
            item.elements.append(element)
        }
        if let parent { parent.elements.append(sequence) } else { dataSet.add(element: sequence) }
        return item
    }

    private func findings(_ dataSet: DataSet, at path: [String]) -> [DICOMIODFinding] {
        DICOMIODValidator().validate(dataSet).findings.filter { $0.path == path }
    }

    // MARK: Terms for one Value

    func testEnumeratedValuesForOneValue() throws {
        let pet = "1.2.840.10008.5.1.4.1.1.128"
        // Series Type (0054,1000): Value 1 STATIC, DYNAMIC, GATED or WHOLE BODY; Value 2 IMAGE or REPROJECTION.
        XCTAssertEqual(findings(dataSet(pet, [("SeriesType", "WHOLE BODY\\IMAGE")]), at: ["00541000"]), [])
        let found = findings(dataSet(pet, [("SeriesType", "STATIC\\PROJECTION")]), at: ["00541000"])
        XCTAssertEqual(found.map(\.kind), [.unexpectedValue])
        XCTAssertEqual(found.first?.severity, .error)
        XCTAssertEqual(found.first?.diagnostic.template, .notEnumeratedForValue)
        XCTAssertEqual(found.first?.message,
                       "has the Value 2 \"PROJECTION\", not one of the Enumerated Values for that Value: IMAGE, REPROJECTION")
        XCTAssertEqual(found.first?.reference, "PS3.3 Table C.8-60")
        // Both Values wrong: both said.
        XCTAssertEqual(findings(dataSet(pet, [("SeriesType", "TOMO\\PROJECTION")]), at: ["00541000"]).count, 2)
        // A Value that is absent is not a wrong one.
        XCTAssertEqual(findings(dataSet(pet, [("SeriesType", "STATIC")]), at: ["00541000"]), [])
    }

    func testDefinedTermsForOneValue() throws {
        let rtImage = "1.2.840.10008.5.1.4.1.1.481.1"
        XCTAssertEqual(findings(dataSet(rtImage, [("ImageType", "ORIGINAL\\PRIMARY\\PORTAL")]), at: ["00080008"]), [])
        let found = findings(dataSet(rtImage, [("ImageType", "ORIGINAL\\PRIMARY\\SKETCH")]), at: ["00080008"])
        XCTAssertEqual(found.map(\.kind), [.undefinedTerm])
        XCTAssertEqual(found.first?.severity, .warning)
        XCTAssertEqual(found.first?.diagnostic.template, .notDefinedTermForValue)
        XCTAssertTrue(found.first?.message.hasPrefix("has the Value 3 \"SKETCH\", not one of the Defined Terms for that Value: DRR, PORTAL") == true,
                      found.first?.message ?? "")
    }

    // MARK: Terms under a condition

    func testEnumeratedValuesUnderACondition() throws {
        let segmentation = "1.2.840.10008.5.1.4.1.1.66.4"
        // Bits Allocated of a Segmentation: 1 if BINARY, 8 if FRACTIONAL.
        XCTAssertEqual(findings(dataSet(segmentation, [("SegmentationType", "BINARY"), ("BitsAllocated", UInt16(1))]), at: ["00280100"]), [])
        XCTAssertEqual(findings(dataSet(segmentation, [("SegmentationType", "FRACTIONAL"), ("BitsAllocated", UInt16(8))]), at: ["00280100"]), [])
        let found = findings(dataSet(segmentation, [("SegmentationType", "BINARY"), ("BitsAllocated", UInt16(8))]), at: ["00280100"])
        XCTAssertEqual(found.map(\.kind), [.unexpectedValue])
        XCTAssertEqual(found.first?.message, "has the value \"8\", not one of the Enumerated Values 1")
        // Without the attribute the condition tests, the Values of every case are accepted.
        XCTAssertEqual(findings(dataSet(segmentation, [("BitsAllocated", UInt16(8))]), at: ["00280100"]), [])
        XCTAssertEqual(findings(dataSet(segmentation, [("BitsAllocated", UInt16(12))]), at: ["00280100"]).map(\.kind), [.unexpectedValue])
    }

    func testNoListHoldsWhenNoConditionDoes() throws {
        // Number of Frames of a whole slide image: 1 for a thumbnail, a label or an overview; any for a volume.
        let slide = "1.2.840.10008.5.1.4.1.1.77.1.6"
        XCTAssertEqual(findings(dataSet(slide, [("ImageType", "ORIGINAL\\PRIMARY\\VOLUME\\NONE"), ("NumberOfFrames", "256")]),
                                at: ["00280008"]), [])
        let found = findings(dataSet(slide, [("ImageType", "ORIGINAL\\PRIMARY\\LABEL\\NONE"), ("NumberOfFrames", "2")]), at: ["00280008"])
        XCTAssertEqual(found.map(\.kind), [.unexpectedValue])
    }

    func testTheResourceHoldsTheListsForOneValueAndUnderACondition() throws {
        let specification = DICOMIODSpecification.shared
        let seriesType = try XCTUnwrap(specification.table("C.8-60")?.entries.first { $0.tag == "00541000" })
        XCTAssertEqual(seriesType.valueTerms.map(\.index), [0, 1])
        XCTAssertTrue(seriesType.valueTerms.allSatisfy { $0.isEnumerated && $0.when == nil })
        XCTAssertEqual(seriesType.valueTerms.last?.terms, ["IMAGE", "REPROJECTION"])
        let bits = try XCTUnwrap(specification.table("C.8.20-2")?.entries.first { $0.tag == "00280100" })
        XCTAssertEqual(bits.valueTerms.count, 3)
        XCTAssertTrue(bits.valueTerms.allSatisfy { $0.index == nil && $0.when != nil })
    }

    // MARK: Attributes of the Items of a Sequence

    func testAnAttributeTheItemsOfASequenceDoNotHaveInTheIOD() throws {
        let image = DcmSwiftIODValidationTests.secondaryCaptureImage()
        // Procedure Code Sequence (General Study): the attributes of a code, a private one, and Patient's Name.
        let item = try sequence("ProcedureCodeSequence", in: image, [
            ("CodeValue", "P1"), ("CodingSchemeDesignator", "99DCMX"), ("CodeMeaning", "Procedure"), ("PatientName", "Doe^Jane"),
        ])
        let privateElement = DataElement(withTag: DataTag(withGroup: "0009", element: "1001"), parent: nil)
        privateElement.vr = .LO
        XCTAssertTrue(privateElement.setValue("private"))
        item.elements.append(privateElement)
        let report = DICOMIODValidator().validate(image)
        let found = report.findings.filter { $0.diagnostic.template == .notInSequenceItem }
        XCTAssertEqual(found.map(\.path), [["00081032", "00100010"]])
        XCTAssertEqual(found.first?.kind, .notInIOD)
        XCTAssertEqual(found.first?.severity, .information)
        XCTAssertEqual(found.first?.module, "General Study")
        XCTAssertEqual(found.first?.reference, "PS3.3 Table C.7-3")
        XCTAssertTrue(report.isValid, "information does not make the data set invalid")
        // At the top level the finding still names the section of the IOD.
        XCTAssertNotNil(image.set(value: "1", forTagName: "EchoNumbers"))
        let top = try XCTUnwrap(DICOMIODValidator().validate(image).findings.first { $0.path == ["00180086"] })
        XCTAssertEqual(top.diagnostic.template, .notInIOD)
        XCTAssertTrue(top.reference.hasPrefix("PS3.3 Section A."), top.reference)
    }

    func testNestedItemsAreLookedInto() throws {
        let image = DcmSwiftIODValidationTests.secondaryCaptureImage()
        // Source Image Sequence > Purpose of Reference Code Sequence > an attribute that is not of a code.
        let source = try sequence("SourceImageSequence", in: image, [
            ("ReferencedSOPClassUID", "1.2.840.10008.5.1.4.1.1.7"), ("ReferencedSOPInstanceUID", "1.2.826.0.1.3680043.10.1.9"),
        ])
        try sequence("PurposeOfReferenceCodeSequence", in: image, parent: source, [
            ("CodeValue", "121322"), ("CodingSchemeDesignator", "DCM"), ("CodeMeaning", "Source image for image processing operation"),
            ("StudyDescription", "misplaced"),
        ])
        let found = DICOMIODValidator().validate(image).findings.filter { $0.diagnostic.template == .notInSequenceItem }
        XCTAssertEqual(found.map(\.path), [["00082112", "0040A170", "00081030"]])
    }

    func testTheContentTreeOfAStructuredReportIsFollowed() throws {
        // Content Sequence within Content Sequence: the Document Content Macro includes itself.
        let report = dataSet("1.2.840.10008.5.1.4.1.1.88.33", [("ValueType", "CONTAINER")])
        let container = try sequence("ContentSequence", in: report, [("RelationshipType", "CONTAINS"), ("ValueType", "CONTAINER")])
        let image = try sequence("ContentSequence", in: report, parent: container, [("RelationshipType", "CONTAINS"), ("ValueType", "IMAGE")])
        // Referenced Frame Number is nested under the Referenced SOP Sequence the Image Reference Macro includes.
        try sequence("ReferencedSOPSequence", in: report, parent: image, [
            ("ReferencedSOPClassUID", "1.2.840.10008.5.1.4.1.1.7"), ("ReferencedSOPInstanceUID", "1.2.826.0.1.3680043.10.1.9"),
            ("ReferencedFrameNumber", "1"),
        ])
        let text = try sequence("ContentSequence", in: report, parent: image, [
            ("RelationshipType", "HAS PROPERTIES"), ("ValueType", "TEXT"), ("TextValue", "a note"), ("SeriesDescription", "misplaced"),
        ])
        _ = text
        let found = DICOMIODValidator().validate(report).findings.filter { $0.diagnostic.template == .notInSequenceItem }
        XCTAssertEqual(found.map(\.path), [["0040A730", "0040A730", "0040A730", "0008103E"]])
    }

    func testTheFunctionalGroupsHoldTheMacrosOfTheIOD() throws {
        let enhancedCT = dataSet("1.2.840.10008.5.1.4.1.1.2.1")
        let shared = try sequence("SharedFunctionalGroupsSequence", in: enhancedCT)
        try sequence("PixelMeasuresSequence", in: enhancedCT, parent: shared, [("PixelSpacing", "1\\1"), ("SliceThickness", "1"), ("PatientName", "Doe^Jane")])
        // MR Echo Sequence is a macro of the Enhanced MR IOD, not of Enhanced CT.
        try sequence("MREchoSequence", in: enhancedCT, parent: shared, [("EffectiveEchoTime", "10")])
        let found = DICOMIODValidator().validate(enhancedCT).findings.filter { $0.diagnostic.template == .notInSequenceItem }
        XCTAssertEqual(Set(found.map(\.path)), [["52009229", "00289110", "00100010"], ["52009229", "00189114"]])
    }

    // MARK: Conditions written by hand

    func testConditionsWrittenByHand() throws {
        let specification = DICOMIODSpecification.shared
        XCTAssertEqual(specification.unappliedRules, [])
        // 1,430 conditions had a test before #401.
        XCTAssertGreaterThanOrEqual(specification.conditionCoverage.evaluated, 1460)
        // NM Multi-frame: Slice Vector is required when Frame Increment Pointer points to it.
        let nm = "1.2.840.10008.5.1.4.1.1.20"
        let pointer = DataElement(withTag: DataTag(withGroup: "0028", element: "0009"), parent: nil)
        pointer.vr = .AT
        pointer.data = Data([0x54, 0x00, 0x80, 0x00])
        pointer.length = 4
        let image = dataSet(nm)
        image.add(element: pointer)
        XCTAssertEqual(findings(image, at: ["00540080"]).map(\.kind), [.missing])
        XCTAssertEqual(findings(dataSet(nm), at: ["00540080"]), [])
        // NM Image: Scan Velocity follows Image Type Value 3.
        XCTAssertEqual(findings(dataSet(nm, [("ImageType", "ORIGINAL\\PRIMARY\\WHOLE BODY\\EMISSION")]), at: ["00181300"]).map(\.kind), [.missing])
        XCTAssertEqual(findings(dataSet(nm, [("ImageType", "ORIGINAL\\PRIMARY\\STATIC\\EMISSION")]), at: ["00181300"]), [])
    }
}
