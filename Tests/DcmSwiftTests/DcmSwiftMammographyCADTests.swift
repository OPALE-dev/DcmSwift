import Foundation
import XCTest
@testable import DcmSwift

/// Mammography CAD SR (PS3.3 A.35.5; PS3.16 TID 4000, 4003, 4004, 4006, 4015, 4016, 4020, 4021; CID 6034):
/// synthetic documents written, encoded, read back.
final class DcmSwiftMammographyCADTests: XCTestCase {
    typealias C = DICOMCADReport.Codes

    private let mg = "1.2.840.10008.5.1.4.1.1.1.2"
    private let rcc = "2.25.345.1.1", lcc = "2.25.345.1.2"
    private let mass = DICOMCode("129788004", scheme: "SCT", meaning: "Mammographic breast mass")
    private let cluster = DICOMCode("129769006", scheme: "SCT", meaning: "Calcification Cluster")
    private let calcification = DICOMCode("129770007", scheme: "SCT", meaning: "Individual Calcification")
    private let percent = DICOMCode("%", scheme: "UCUM", meaning: "Percent")

    private func roundTrip(_ document: DICOMStructuredReport) throws -> DICOMStructuredReport {
        let dataSet = document.dataSet()
        dataSet.hasPreamble = true
        _ = dataSet.set(value: "1.2.826.0.1.3680043.10.999", forTagName: "ImplementationClassUID")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cad-\(UUID().uuidString).dcm")
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertTrue(try DicomOutputStream(url: url).write(dataset: dataSet))
        let read = try XCTUnwrap(try DicomInputStream(url: url).readDataset())
        XCTAssertEqual(read.string(forTag: "SOPClassUID"), document.sopClassUID)
        return try XCTUnwrap(DICOMStructuredReport(dataSet: read))
    }

    private func intent(_ intent: DICOMCADReport.RenderingIntent, children: [DICOMSRContentItem] = []) -> DICOMSRContentItem {
        DICOMSRContentItem("HAS CONCEPT MOD", C.renderingIntent, .code(intent.code), children: children)
    }

    private func number(_ concept: DICOMCode, _ value: Double) -> DICOMSRContentItem {
        DICOMSRContentItem("HAS PROPERTIES", concept, .number(value, units: percent, qualifier: nil))
    }

    /// Coordinates selected from an image: by value, or by reference to an item of the Image Library.
    private func scoord(_ concept: DICOMCode, _ type: String, _ points: [Double], image: DICOMSRContentItem) -> DICOMSRContentItem {
        DICOMSRContentItem("HAS PROPERTIES", concept, .spatialCoordinates(graphicType: type, points: points), children: [image])
    }

    private func library(_ uid: String, side: String, view: DICOMCode) -> DICOMSRContentItem {
        DICOMSRContentItem("CONTAINS", nil, .image(DICOMSRReference(sopClassUID: mg, sopInstanceUID: uid)), children: [
            DICOMSRContentItem("HAS ACQ CONTEXT", C.imageLaterality,
                               .code(side == "R" ? DICOMCode("24028007", scheme: "SCT", meaning: "Right")
                                                 : DICOMCode("7771000", scheme: "SCT", meaning: "Left"))),
            DICOMSRContentItem("HAS ACQ CONTEXT", C.imageView, .code(view)),
        ])
    }

    /// A report of TID 4000: two views, a mass seen on both (a composite feature), a cluster of calcifications on the RCC.
    private func report() -> DICOMStructuredReport {
        let cc = DICOMCode("399162004", scheme: "SCT", meaning: "cranio-caudal")
        let onRCC = DICOMSRContentItem("SELECTED FROM", nil, .reference([1, 2, 1]))
        let algorithm = [DICOMSRContentItem("HAS PROPERTIES", C.algorithmName, .text("SyntheticCAD")),
                         DICOMSRContentItem("HAS PROPERTIES", C.algorithmVersion, .text("2.1"))]
        let massRCC = DICOMSRContentItem("INFERRED FROM", C.singleImageFinding, .code(mass), children: [
            intent(.presentationRequired),
            DICOMSRContentItem("HAS OBS CONTEXT", C.trackingIdentifier, .text("Mass 1 RCC")),
            DICOMSRContentItem("HAS OBS CONTEXT", C.trackingUID, .uidReference("2.25.345.9.1")),
        ] + algorithm + [
            number(C.certaintyOfFinding, 87),
            number(C.probabilityOfCancer, 40),
            scoord(C.center, "POINT", [120.5, 80.5], image: onRCC),
            scoord(C.outline, "POLYLINE", [110, 70, 130, 70, 130, 90, 110, 90, 110, 70], image: onRCC),
        ])
        let massLCC = DICOMSRContentItem("INFERRED FROM", C.singleImageFinding, .code(mass), children: [
            intent(.presentationRequired),
            number(C.certaintyOfFinding, 64),
            scoord(C.center, "POINT", [40, 60], image: DICOMSRContentItem("SELECTED FROM", nil,
                .image(DICOMSRReference(sopClassUID: mg, sopInstanceUID: lcc, frames: [1])))),
        ])
        let single = DICOMSRContentItem("INFERRED FROM", C.singleImageFinding, .code(calcification), children: [
            intent(.presentationOptional),
            scoord(C.center, "POINT", [12, 14], image: onRCC),
        ])
        let clusterRCC = DICOMSRContentItem("CONTAINS", C.singleImageFinding, .code(cluster), children: [
            intent(.presentationOptional, children: [
                DICOMSRContentItem("HAS PROPERTIES", C.operatingPoint, .number(2, units: DICOMCode("{1:n}", scheme: "UCUM", meaning: "range: 1:n"), qualifier: nil)),
            ]),
            number(C.certaintyOfFinding, 35),
            scoord(C.center, "POINT", [10, 10], image: onRCC),
            scoord(C.outline, "CIRCLE", [10, 10, 16, 10], image: onRCC),
            single,
        ])
        let impression = DICOMSRContentItem("INFERRED FROM", C.individualImpression, .container(continuity: "SEPARATE"), children: [
            intent(.presentationRequired),
            DICOMSRContentItem("CONTAINS", C.compositeFeature, .code(mass), children: [
                intent(.presentationRequired),
                number(C.certaintyOfFeature, 80),
                massRCC, massLCC,
            ]),
            clusterRCC,
        ])
        func performed(_ concept: DICOMCode, _ code: DICOMCode) -> DICOMSRContentItem {
            DICOMSRContentItem("CONTAINS", concept, .code(code), children: algorithm)
        }
        return DICOMStructuredReport(sopClassUID: DICOMStructuredReport.mammographyCAD, template: ("DCMR", "4000"),
            root: DICOMSRContentItem(nil, C.mammographyCADReport, .container(continuity: "SEPARATE"), children: [
                DICOMSRContentItem("HAS CONCEPT MOD", DICOMSRCodes.language, .code(DICOMCode("en-US", scheme: "RFC5646", meaning: "English (United States)"))),
                DICOMSRContentItem("CONTAINS", C.imageLibrary, .container(continuity: "SEPARATE"), children: [
                    library(rcc, side: "R", view: cc), library(lcc, side: "L", view: cc),
                ]),
                DICOMSRContentItem("CONTAINS", C.summary, .code(DICOMCode("111242", scheme: "DCM", meaning: "All algorithms succeeded; with findings")),
                                   children: [impression]),
                DICOMSRContentItem("CONTAINS", C.summaryOfDetections, .code(DICOMCode("111223", scheme: "DCM", meaning: "Partially Succeeded")), children: [
                    DICOMSRContentItem("INFERRED FROM", C.successfulDetections, .container(continuity: "SEPARATE"), children: [
                        performed(C.detectionPerformed, mass),
                    ]),
                    DICOMSRContentItem("INFERRED FROM", C.failedDetections, .container(continuity: "SEPARATE"), children: [
                        performed(C.detectionPerformed, cluster),
                    ]),
                ]),
                DICOMSRContentItem("CONTAINS", C.summaryOfAnalyses, .code(DICOMCode("111225", scheme: "DCM", meaning: "Not Attempted"))),
            ]))
    }

    func testTheFindingsTheirIntentCertaintyAndPlaceOnTheirImage() throws {
        let read = try XCTUnwrap(DICOMCADReport(document: try roundTrip(report())))
        XCTAssertEqual(read.kind, .mammography)
        XCTAssertEqual(read.issues, [])
        XCTAssertEqual(read.images.map(\.reference.sopInstanceUID), [rcc, lcc])
        XCTAssertEqual(read.images.first?.laterality?.value, "24028007")
        XCTAssertEqual(read.images.first?.view?.value, "399162004")
        XCTAssertEqual(read.summary?.value, "111242")

        let all = read.allFindings
        XCTAssertEqual(all.map(\.category), [.mass, .mass, .mass, .calcificationCluster, .individualCalcification])
        XCTAssertEqual(all.map(\.composite), [true, false, false, false, false])
        XCTAssertEqual(all.map(\.intent), [.presentationRequired, .presentationRequired, .presentationRequired,
                                           .presentationOptional, .presentationOptional])
        XCTAssertEqual(all.map(\.certainty), [80, 87, 64, 35, nil])
        XCTAssertEqual(read.findings.map(\.identifier), [[1, 3, 1, 2], [1, 3, 1, 3]])

        // The mass of the RCC: its center and outline on the image of the library it references.
        let massRCC = all[1]
        XCTAssertEqual(massRCC.center?.points, [120.5, 80.5])
        XCTAssertEqual(massRCC.center?.graphicType, "POINT")
        XCTAssertEqual(massRCC.outline?.graphicType, "POLYLINE")
        XCTAssertEqual(massRCC.outline?.points.count, 10)
        XCTAssertEqual(massRCC.image?.sopInstanceUID, rcc)
        XCTAssertEqual(massRCC.probabilityOfCancer, 40)
        XCTAssertEqual(massRCC.trackingIdentifier, "Mass 1 RCC")
        XCTAssertEqual(massRCC.trackingUID, "2.25.345.9.1")
        XCTAssertEqual(massRCC.algorithm, .init(name: "SyntheticCAD", version: "2.1"))
        // The mass of the LCC: its image by value, with its frame.
        XCTAssertEqual(all[2].image?.sopInstanceUID, lcc)
        XCTAssertEqual(all[2].image?.frames, [1])
        // The cluster: optional, with its operating point; the calcification it is inferred from under it.
        XCTAssertEqual(all[3].operatingPoint, 2)
        XCTAssertEqual(all[3].outline?.graphicType, "CIRCLE")
        XCTAssertEqual(all[3].components.map(\.category), [.individualCalcification])

        XCTAssertEqual(read.summaryOfDetections?.value, "111223")
        XCTAssertEqual(read.detections.map(\.code.value), ["129788004", "129769006"])
        XCTAssertEqual(read.detections.map(\.succeeded), [true, false])
        XCTAssertEqual(read.detections.first?.algorithm?.name, "SyntheticCAD")
        XCTAssertEqual(read.summaryOfAnalyses?.value, "111225")
        XCTAssertEqual(read.analyses, [])
    }

    func testADeviantReportIsReadAsFarAsItGoes() throws {
        let unknown = DICOMCode("99X", scheme: "99LOCAL", meaning: "Show it")
        let document = DICOMStructuredReport(sopClassUID: DICOMStructuredReport.comprehensiveSR,
            root: DICOMSRContentItem(nil, C.mammographyCADReport, .container(continuity: "SEPARATE"), children: [
                DICOMSRContentItem("CONTAINS", C.summary, .code(DICOMCode("111242", scheme: "DCM", meaning: "All algorithms succeeded; with findings")),
                                   children: [
                    // No intent, a center drawn as a circle, its image referenced where there is none.
                    DICOMSRContentItem("INFERRED FROM", C.singleImageFinding, .code(DICOMCode("129792006", scheme: "SCT", meaning: "Architectural distortion of breast")), children: [
                        scoord(C.center, "CIRCLE", [5, 5, 9, 5], image: DICOMSRContentItem("SELECTED FROM", nil, .reference([1, 9]))),
                    ]),
                    // An intent outside CID 6034, coordinates without image, and odd Graphic Data.
                    DICOMSRContentItem("INFERRED FROM", C.singleImageFinding, .code(DICOMCode("F-01796", scheme: "SRT", meaning: "Mass")), children: [
                        DICOMSRContentItem("HAS CONCEPT MOD", C.renderingIntent, .code(unknown)),
                        DICOMSRContentItem("HAS PROPERTIES", C.center, .spatialCoordinates(graphicType: "POINT", points: [3])),
                    ]),
                    // No center at all.
                    DICOMSRContentItem("INFERRED FROM", C.singleImageFinding, .code(cluster), children: [intent(.notForPresentation)]),
                ]),
            ]))
        let read = try XCTUnwrap(DICOMCADReport(document: try roundTrip(document)))
        XCTAssertEqual(read.issues, [
            .unexpectedSOPClass(DICOMStructuredReport.comprehensiveSR),
            .noImageLibrary,
            .noRenderingIntent(finding: [1, 1, 1]),
            .centerNotAPoint(item: [1, 1, 1, 1], graphicType: "CIRCLE"),
            .unresolvedReference(item: [1, 1, 1, 1], target: [1, 9]),
            .unknownRenderingIntent(finding: [1, 1, 2], code: unknown),
            .unreadableGraphicData(item: [1, 1, 2, 2], graphicType: "POINT", count: 1),
            .coordinatesWithoutImage(item: [1, 1, 2, 2]),
            .noCenter(finding: [1, 1, 3]),
        ])
        // Still read: the findings, their types by code or by meaning, the intent known.
        XCTAssertEqual(read.findings.map(\.category), [.architecturalDistortion, .mass, .calcificationCluster])
        XCTAssertEqual(read.findings.map(\.intent), [nil, nil, .notForPresentation])
        XCTAssertEqual(read.findings[0].center?.points, [5, 5, 9, 5])
        XCTAssertNil(read.findings[0].image)
    }

    func testAnImageOutsideTheLibraryAndAReferencedFinding() throws {
        let image = DICOMSRReference(sopClassUID: mg, sopInstanceUID: rcc)
        let elsewhere = DICOMSRReference(sopClassUID: mg, sopInstanceUID: "2.25.345.404")
        let document = DICOMStructuredReport(sopClassUID: DICOMStructuredReport.mammographyCAD,
            root: DICOMSRContentItem(nil, C.mammographyCADReport, .container(continuity: "SEPARATE"), children: [
                DICOMSRContentItem("CONTAINS", C.imageLibrary, .container(continuity: "SEPARATE"), children: [
                    DICOMSRContentItem("CONTAINS", nil, .image(image)),
                ]),
                DICOMSRContentItem("CONTAINS", C.summary, .code(DICOMCode("111242", scheme: "DCM", meaning: "All algorithms succeeded; with findings")),
                                   children: [
                    DICOMSRContentItem("INFERRED FROM", C.individualImpression, .container(continuity: "SEPARATE"), children: [
                        intent(.presentationRequired),
                        // Its intent from the impression, its image outside the library.
                        DICOMSRContentItem("CONTAINS", C.singleImageFinding, .code(mass), children: [
                            scoord(C.center, "POINT", [1, 2], image: DICOMSRContentItem("SELECTED FROM", nil, .image(elsewhere))),
                        ]),
                        // A composite feature whose component is the finding above, by reference.
                        DICOMSRContentItem("CONTAINS", C.compositeFeature, .code(mass), children: [
                            intent(.presentationRequired),
                            DICOMSRContentItem("INFERRED FROM", nil, .reference([1, 2, 1, 2])),
                        ]),
                    ]),
                ]),
            ]))
        let read = try XCTUnwrap(DICOMCADReport(document: try roundTrip(document)))
        XCTAssertEqual(read.issues, [.noRenderingIntent(finding: [1, 2, 1, 2]),
                                     .imageNotInLibrary(item: [1, 2, 1, 2, 1], sopInstanceUID: elsewhere.sopInstanceUID)])
        XCTAssertEqual(read.findings.first?.intent, .presentationRequired)
        XCTAssertEqual(read.findings.last?.components.map(\.identifier), [[1, 2, 1, 2]])
        // Once each, though referenced twice.
        XCTAssertEqual(read.allFindings.map(\.identifier), [[1, 2, 1, 2], [1, 2, 1, 3]])
    }

    func testTheCodesAreThoseOfTheStandard() throws {
        let terminology = DICOMTerminology.shared
        let codes: [DICOMCode] = [
            C.certaintyOfFeature, C.probabilityOfCancer, C.operatingPoint, C.center, C.outline, C.imageLibrary, C.imageLaterality,
            C.imageView, C.individualImpression, C.trackingIdentifier, C.trackingUID, C.summaryOfDetections, C.summaryOfAnalyses,
            C.successfulDetections, C.failedDetections, C.successfulAnalyses, C.failedAnalyses, C.detectionPerformed, C.analysisPerformed,
        ]
        for code in codes { XCTAssertEqual(terminology.meaning(of: code), code.meaning, "\(code)") }
        let intents = try XCTUnwrap(terminology.contextGroup(6034)).codes
        XCTAssertEqual(intents, DICOMCADReport.RenderingIntent.allCases.map(\.code))
        // The finding types of CID 6015 and 6017 that have a category of their own.
        for code in terminology.codes(in: 6015) + terminology.codes(in: 6017) {
            let category = DICOMCADReport.Category(type: code)
            if ["129788004", "129769006", "129770007", "129792006", "129793001"].contains(code.value) {
                XCTAssertNotEqual(category, .other, "\(code)")
            }
        }
        XCTAssertNil(DICOMCADReport(document: DICOMKeyObjectSelection(references: [DICOMSRReference(sopClassUID: mg, sopInstanceUID: rcc)]).document()))
    }
}
