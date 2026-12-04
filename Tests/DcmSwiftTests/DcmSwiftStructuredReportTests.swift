import Foundation
import XCTest
@testable import DcmSwift

/// Structured Reports (PS3.3 C.17) and TID 1500 (PS3.16).
final class DcmSwiftStructuredReportTests: XCTestCase {
    private let volume = DICOMCode("118565006", scheme: "SCT", meaning: "Volume")
    private let cm3 = DICOMCode("cm3", scheme: "UCUM", meaning: "cm3")

    func testMeasurementReportRoundTrip() throws {
        let image = DcmSwiftIODValidationTests.secondaryCaptureImage()
        let reference = DICOMSRReference(sopClassUID: DcmSwiftIODValidationTests.secondaryCapture,
                                         sopInstanceUID: "1.2.826.0.1.3680043.10.1.1")
        let report = DICOMMeasurementReport(
            procedure: DICOMCode("77477000", scheme: "SCT", meaning: "CT"), observerName: "Doe^John", images: [reference],
            groups: [.init(trackingIdentifier: "lesion", trackingUID: "1.2.3.4",
                           finding: DICOMCode("27925004", scheme: "SCT", meaning: "Nodule"),
                           measurements: [.init(concept: volume, value: 12.5, units: cm3)])])
        let dataSet = report.document().dataSet(context: image)
        XCTAssertEqual(dataSet.string(forTag: "SOPClassUID"), DICOMStructuredReport.comprehensive3DSR)
        XCTAssertEqual(dataSet.string(forTag: "StudyInstanceUID"), image.string(forTag: "StudyInstanceUID"))
        let findings = DICOMIODValidator().validate(dataSet).findings
        XCTAssertTrue(findings.isEmpty, findings.map(\.description).joined(separator: "\n"))

        let document = try XCTUnwrap(DICOMStructuredReport(dataSet: dataSet))
        XCTAssertEqual(document.template?.identifier, "1500")
        XCTAssertEqual(document.root.conceptName?.value, "126000")
        let read = try XCTUnwrap(DICOMMeasurementReport(document: document))
        XCTAssertEqual(read.observerName, "Doe^John")
        XCTAssertEqual(read.procedure.value, "77477000")
        XCTAssertEqual(read.images, [reference])
        XCTAssertEqual(read.groups.map(\.trackingIdentifier), ["lesion"])
        XCTAssertEqual(read.groups.first?.trackingUID, "1.2.3.4")
        XCTAssertEqual(read.groups.first?.finding?.meaning, "Nodule")
        XCTAssertEqual(read.groups.first?.measurements.first?.value, 12.5)
        XCTAssertEqual(read.groups.first?.measurements.first?.units.value, "cm3")
    }

    func testMeasurementsWithTheirCoordinatesOnAnImage() throws {
        let image = DcmSwiftIODValidationTests.secondaryCaptureImage()
        let reference = DICOMSRReference(sopClassUID: DcmSwiftIODValidationTests.secondaryCapture,
                                         sopInstanceUID: "1.2.826.0.1.3680043.10.1.1", frames: [3])
        let mm = DICOMCode("mm", scheme: "UCUM", meaning: "mm"), mm2 = DICOMCode("mm2", scheme: "UCUM", meaning: "mm2")
        let length = DICOMCode("410668003", scheme: "SCT", meaning: "Length"), area = DICOMCode("42798000", scheme: "SCT", meaning: "Area")
        var line = DICOMMeasurementReport.Group(trackingIdentifier: "Segment 1", measurements: [.init(concept: length, value: 12.5, units: mm)])
        line.region = .init(graphicType: "POLYLINE", points: [10.5, 20.5, 30.5, 20.5], image: reference, isROI: false)
        var ellipse = DICOMMeasurementReport.Group(trackingIdentifier: "Ellipse 2", measurements: [.init(concept: area, value: 78.5, units: mm2)])
        ellipse.region = .init(graphicType: "ELLIPSE", points: [10, 15, 20, 15, 15, 12, 15, 18], image: reference, isROI: true)
        let plain = DICOMMeasurementReport.Group(trackingIdentifier: "No place", measurements: [.init(concept: volume, value: 1, units: cm3)])
        let report = DICOMMeasurementReport(procedure: DICOMCode("77477000", scheme: "SCT", meaning: "CT"), observerName: "Doe^John",
                                            images: [reference], groups: [line, ellipse, plain])
        let dataSet = report.document().dataSet(context: image)
        let findings = DICOMIODValidator().validate(dataSet).findings
        XCTAssertTrue(findings.isEmpty, findings.map(\.description).joined(separator: "\n"))

        let document = try XCTUnwrap(DICOMStructuredReport(dataSet: dataSet))
        let read = try XCTUnwrap(DICOMMeasurementReport(document: document))
        XCTAssertEqual(read.groups.map(\.region), [line.region, ellipse.region, nil])
        XCTAssertEqual(read.groups.map { $0.measurements.first?.value }, [12.5, 78.5, 1])
        // A length is inferred from its path; a region is of the group, selected from its image.
        let groups = try XCTUnwrap(document.root.children.last).children
        let number = try XCTUnwrap(groups[0].children.last)
        XCTAssertEqual(number.children.map(\.relationship), ["INFERRED FROM"])
        XCTAssertEqual(number.children.first?.children.map(\.relationship), ["SELECTED FROM"])
        XCTAssertEqual(groups[1].children.first { $0.conceptName?.value == "111030" }?.relationship, "CONTAINS")
        XCTAssertTrue(try XCTUnwrap(groups[1].children.last).children.isEmpty)
    }

    func testALengthMeasuredInThePatientIsInferredFromItsCoordinatesIn3D() throws {
        let image = DcmSwiftIODValidationTests.secondaryCaptureImage()
        let mm = DICOMCode("mm", scheme: "UCUM", meaning: "mm")
        let length = DICOMCode("410668003", scheme: "SCT", meaning: "Length")
        var line = DICOMMeasurementReport.Group(trackingIdentifier: "Distance 1", measurements: [.init(concept: length, value: 13, units: mm)])
        line.spatialRegion = .init(graphicType: "POLYLINE", points: [1, 2, -3.5, 6, 14, -3.5], frameOfReferenceUID: "1.2.826.0.1.3680043.10.1.9")
        let report = DICOMMeasurementReport(procedure: DICOMCode("77477000", scheme: "SCT", meaning: "CT"), observerName: "Doe^John", groups: [line])
        let dataSet = report.document().dataSet(context: image)
        XCTAssertEqual(dataSet.string(forTag: "SOPClassUID"), DICOMStructuredReport.comprehensive3DSR)
        let findings = DICOMIODValidator().validate(dataSet).findings
        XCTAssertTrue(findings.isEmpty, findings.map(\.description).joined(separator: "\n"))

        let document = try XCTUnwrap(DICOMStructuredReport(dataSet: dataSet))
        let read = try XCTUnwrap(DICOMMeasurementReport(document: document))
        XCTAssertEqual(read.groups.map(\.spatialRegion), [line.spatialRegion])
        XCTAssertNil(read.groups.first?.region)
        XCTAssertEqual(read.groups.first?.measurements.first?.value, 13)
        let number = try XCTUnwrap(document.root.children.last?.children.first?.children.last)
        XCTAssertEqual(number.children.map(\.relationship), ["INFERRED FROM"])
        XCTAssertEqual(number.children.first?.value.valueType, "SCOORD3D")
        // A region on an image is kept rather than one in the patient.
        var both = line
        both.region = .init(graphicType: "POLYLINE", points: [1, 1, 2, 2],
                            image: DICOMSRReference(sopClassUID: DcmSwiftIODValidationTests.secondaryCapture, sopInstanceUID: "1.2.3"), isROI: false)
        let kept = DICOMMeasurementReport(procedure: report.procedure, observerName: "", groups: [both]).document()
        XCTAssertEqual(kept.root.children.last?.children.first?.children.last?.children.first?.value.valueType, "SCOORD")
    }

    /// A curve drawn in a volume: its path in the patient contained by its group (TID 1501 row 10e), its length
    /// measured along it, and its finding site with a laterality.
    func testAPathInThePatientIsContainedByItsGroup() throws {
        let image = DcmSwiftIODValidationTests.secondaryCaptureImage()
        let mm = DICOMCode("mm", scheme: "UCUM", meaning: "mm")
        let length = DICOMCode("410668003", scheme: "SCT", meaning: "Length")
        let path = DICOMCode("121055", scheme: "DCM", meaning: "Path")
        let points: [Double] = [-20.5, 3.25, -40, -10, 12.5, -41.75, 0, 18, -42, 12.125, 11, -41]
        var canal = DICOMMeasurementReport.Group(trackingIdentifier: "Canal 1", trackingUID: "1.2.826.0.1.3680043.10.1.7",
                                                 finding: DICOMCode("130490", scheme: "DCM", meaning: "Centerline"),
                                                 findingSite: DICOMCode("91609006", scheme: "SCT", meaning: "Mandible"),
                                                 measurements: [.init(concept: length, value: 37.5, units: mm)])
        canal.laterality = DICOMCode("7771000", scheme: "SCT", meaning: "Left")
        canal.spatialContent = [.init(concept: path, region: .init(graphicType: "POLYLINE", points: points,
                                                                   frameOfReferenceUID: "1.2.826.0.1.3680043.10.1.9"))]
        let report = DICOMMeasurementReport(procedure: DICOMCode("77477000", scheme: "SCT", meaning: "CT"), observerName: "Doe^John", groups: [canal])
        XCTAssertEqual(DICOMSRTemplateValidator.validate(report.document()), [])
        let dataSet = report.document().dataSet(context: image)
        XCTAssertEqual(dataSet.string(forTag: "SOPClassUID"), DICOMStructuredReport.comprehensive3DSR)
        let findings = DICOMIODValidator().validate(dataSet).findings
        XCTAssertTrue(findings.isEmpty, findings.map(\.description).joined(separator: "\n"))

        let document = try XCTUnwrap(DICOMStructuredReport(dataSet: dataSet))
        let read = try XCTUnwrap(DICOMMeasurementReport(document: document)).groups
        XCTAssertEqual(read.count, 1)
        XCTAssertEqual(read.first?.spatialContent, canal.spatialContent, "points exact in single precision")
        XCTAssertNil(read.first?.spatialRegion, "the length is not inferred from the path")
        XCTAssertEqual(read.first?.laterality?.value, "7771000")
        XCTAssertEqual(read.first?.findingSite?.value, "91609006")
        XCTAssertEqual(read.first?.finding?.value, "130490")
        XCTAssertEqual(read.first?.trackingUID, "1.2.826.0.1.3680043.10.1.7")
        XCTAssertEqual(read.first?.measurements.first?.value, 37.5)
        // A laterality without a finding site is not written.
        var alone = canal
        alone.findingSite = nil
        let without = DICOMMeasurementReport(procedure: report.procedure, observerName: "", groups: [alone]).document()
        XCTAssertNil(DICOMMeasurementReport(document: without)?.groups.first?.laterality)
    }

    func testEveryValueTypeRoundTrips() throws {
        let concept = DICOMCode("121071", scheme: "DCM", meaning: "Finding")
        let image = DICOMSRReference(sopClassUID: "1.2.840.10008.5.1.4.1.1.2", sopInstanceUID: "1.2.3", frames: [2])
        let children: [DICOMSRContentItem] = [
            DICOMSRContentItem("CONTAINS", concept, .text("free text")),
            DICOMSRContentItem("CONTAINS", concept, .code(DICOMCode("27925004", scheme: "SCT", meaning: "Nodule"))),
            DICOMSRContentItem("CONTAINS", volume, .number(0.125, units: cm3, qualifier: nil)),
            DICOMSRContentItem("CONTAINS", volume, .number(nil, units: nil,
                                                           qualifier: DICOMCode("114006", scheme: "DCM", meaning: "Measurement failure"))),
            DICOMSRContentItem("CONTAINS", concept, .dateTime("20261008120000")),
            DICOMSRContentItem("CONTAINS", concept, .date("20261008")),
            DICOMSRContentItem("CONTAINS", concept, .time("120000")),
            DICOMSRContentItem("CONTAINS", concept, .uidReference("1.2.3.4")),
            DICOMSRContentItem("CONTAINS", concept, .personName("Doe^Jane")),
            DICOMSRContentItem("CONTAINS", concept, .image(image), children: [
                DICOMSRContentItem("HAS PROPERTIES", concept, .spatialCoordinates(graphicType: "POINT", points: [1.5, 2.25])),
            ]),
            DICOMSRContentItem("CONTAINS", concept, .spatialCoordinates3D(graphicType: "POINT", points: [1, 2, 3],
                                                                         frameOfReferenceUID: "1.2.5")),
            DICOMSRContentItem("CONTAINS", concept, .temporalCoordinates(rangeType: "POINT", samplePositions: [10],
                                                                        timeOffsets: [], dateTimes: [])),
            DICOMSRContentItem("INFERRED FROM", nil, .reference([1, 3])),
        ]
        let report = DICOMStructuredReport(root: DICOMSRContentItem(
            nil, DICOMCode("126000", scheme: "DCM", meaning: "Imaging Measurement Report"),
            .container(continuity: "SEPARATE"), children: children))
        let read = try XCTUnwrap(DICOMStructuredReport(dataSet: report.dataSet()))
        let items = read.root.children
        XCTAssertEqual(items.map(\.value.valueType), children.map(\.value.valueType))
        XCTAssertEqual(items.map(\.relationship), children.map(\.relationship))
        guard case .text("free text") = items[0].value,
              case .code(let code) = items[1].value, code.value == "27925004",
              case .number(0.125?, let units?, nil) = items[2].value, units.value == "cm3",
              case .number(nil, nil, let qualifier?) = items[3].value, qualifier.value == "114006",
              case .dateTime("20261008120000") = items[4].value,
              case .personName("Doe^Jane") = items[8].value,
              case .image(let reference) = items[9].value, reference == image,
              case .spatialCoordinates("POINT", [1.5, 2.25]) = items[9].children.first?.value,
              case .spatialCoordinates3D("POINT", [1, 2, 3], "1.2.5") = items[10].value,
              case .temporalCoordinates("POINT", [10], [], []) = items[11].value,
              case .reference([1, 3]) = items[12].value else {
            return XCTFail("values differ: \(items.map(\.value))")
        }
        XCTAssertEqual(read.root.flattened().map(\.identifier).last, [1, 13])
    }

    func testDecimalStrings() {
        XCTAssertEqual(DICOMSRContentItem.decimalString(12), "12")
        XCTAssertEqual(DICOMSRContentItem.decimalString(0.125), "0.125")
        XCTAssertLessThanOrEqual(DICOMSRContentItem.decimalString(1.0 / 3.0).count, 16)
        XCTAssertEqual(Double(DICOMSRContentItem.decimalString(1.0 / 3.0)) ?? 0, 1.0 / 3.0, accuracy: 1e-12)
    }
}
