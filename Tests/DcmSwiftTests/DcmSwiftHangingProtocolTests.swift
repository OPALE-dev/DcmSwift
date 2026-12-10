import Foundation
import XCTest
@testable import DcmSwift

/// Hanging Protocols (PS3.3 A.44, C.23), written then read back.
final class DcmSwiftHangingProtocolTests: XCTestCase {
    private typealias HP = DICOMHangingProtocol

    /// Screening mammography: RCC, LCC, RMLO and LMLO side by side, the
    /// right and left views back to back.
    private func mammography() -> HP {
        var hp = HP(name: "MG 4 views", description: "Screening mammography, back to back", level: .site,
                    creator: "DcmSwift tests", creationDateTime: "20261204101500")
        hp.definitions = [HP.Definition(modality: "MG", anatomicRegion: DICOMCode("76752008", scheme: "SCT", meaning: "Breast"),
                                        laterality: "B")]
        hp.imageSets = [HP.ImageSet(selectors: [HP.ImageSetSelector(selector: .text(0x0008_0060, ["MG"]))],
                                    timeBasedSets: [.current(1, label: "Current")])]
        hp.numberOfScreens = 1
        hp.screens = [HP.Screen(verticalPixels: 2560, horizontalPixels: 2048, grayscaleBitDepth: 10)]
        let views: [(laterality: String, view: String, orientation: [String], justification: HP.HorizontalJustification)] = [
            ("R", "CC", ["P", "L"], .right), ("L", "CC", ["A", "R"], .left),
            ("R", "MLO", ["P", "F"], .right), ("L", "MLO", ["A", "F"], .left),
        ]
        hp.displaySets = views.enumerated().map { index, view in
            HP.DisplaySet(
                number: index + 1, label: view.laterality + view.view, imageSetNumber: 1,
                imageBoxes: [HP.ImageBox(number: 1, position: HP.Area(left: Double(index) * 0.25, top: 1,
                                                                      right: Double(index + 1) * 0.25, bottom: 0),
                                         layoutType: "STACK")],
                filters: [HP.FilterOperation(selector: .text(0x0020_0062, [view.laterality]), filterOperator: .memberOf),
                          HP.FilterOperation(selector: .text(0x0018_5101, [view.view]), filterOperator: .memberOf)],
                sorts: [HP.SortingOperation(category: "BY_ACQ_TIME", direction: .decreasing)],
                patientOrientation: view.orientation, horizontalJustification: view.justification,
                verticalJustification: .center, showImageTrueSize: false, showGraphicAnnotation: true)
        }
        hp.partialDataDisplayHandling = .maintainLayout
        hp.synchronizedScrolling = [[1, 2], [3, 4]]
        return hp
    }

    /// Chest CT beside its most recent prior, on two screens, with a 3D view
    /// in a second presentation group, and selectors of every value form.
    private func withPrior() -> HP {
        var hp = HP(name: "CT chest prior", description: "Chest CT and its last prior", level: .userGroup,
                    creator: "Équipe thorax", creationDateTime: "20261204101500.000000+0100")
        hp.definitions = [HP.Definition(modality: "CT", procedures: [DICOMCode("CTCHEST", scheme: "99DCMSWIFT", meaning: "CT chest")],
                                        reasons: [DICOMCode("NODULE", scheme: "99DCMSWIFT", meaning: "Nodule follow-up")])]
        hp.numberOfPriorsReferenced = 1
        hp.imageSets = [HP.ImageSet(
            selectors: [
                HP.ImageSetSelector(selector: .text(0x0008_0060, ["CT"])),
                HP.ImageSetSelector(selector: .text(0x0018_0015, ["CHEST", "THORAX"])),
                HP.ImageSetSelector(usage: .noMatch, selector: HP.Selector(attribute: 0x0028_0010, vr: "US", valueNumber: 1,
                                                                            values: .integers([256]))),
                HP.ImageSetSelector(selector: HP.Selector(attribute: 0x0018_9327, vr: "FD", valueNumber: 1, values: .reals([-120.5]),
                                                          functionalGroupPointer: 0x0018_9326)),
                HP.ImageSetSelector(selector: HP.Selector(attribute: 0x0028_0009, vr: "AT", valueNumber: 0,
                                                          values: .tags([0x0018_1063]))),
                HP.ImageSetSelector(selector: HP.Selector(attribute: 0x0008_0100, vr: "SH", valueNumber: 1,
                                                          values: .texts(["T-D3000"]), sequencePointers: [0x0008_2218])),
            ],
            timeBasedSets: [.current(1, label: "Current"),
                            HP.TimeBasedImageSet(number: 2, selection: .abstractPrior(start: 1, end: 1), label: "Prior")])]
        hp.userGroupName = "Thoracic"
        hp.sourceProtocols = [HP.InstanceReference(sopClassUID: HP.sopClassUID, sopInstanceUID: "1.2.826.0.1.3680043.10.9.1")]
        hp.numberOfScreens = 2
        hp.screens = [HP.Screen(verticalPixels: 1600, horizontalPixels: 2560, position: HP.Area(left: 0, top: 1, right: 0.5, bottom: 0),
                                colorBitDepth: 8, maximumRepaintTime: 40),
                      HP.Screen(verticalPixels: 1600, horizontalPixels: 2560, position: HP.Area(left: 0.5, top: 1, right: 1, bottom: 0),
                                colorBitDepth: 8)]
        let axial = { (number: Int, imageSet: Int, left: Double) in
            HP.DisplaySet(
                number: number, label: imageSet == 1 ? "Current" : "Prior", presentationGroupDescription: "Axial",
                imageSetNumber: imageSet,
                imageBoxes: [HP.ImageBox(number: 1, position: HP.Area(left: left, top: 1, right: left + 0.5, bottom: 0),
                                         layoutType: "TILED", tileColumns: 2, tileRows: 2, scrollDirection: .vertical,
                                         smallScrollType: .image, smallScrollAmount: 1, largeScrollType: .page,
                                         largeScrollAmount: 1, overlapPriority: 1)],
                filters: [HP.FilterOperation(selector: HP.Selector(vr: "CS", valueNumber: 1, values: .texts(["AXIAL"])),
                                             category: "IMAGE_PLANE", filterOperator: .memberOf),
                          HP.FilterOperation(selector: HP.Selector(attribute: 0x0008_0008), presence: .present, usage: .match)],
                sorts: [HP.SortingOperation(category: "ALONG_AXIS"),
                        HP.SortingOperation(selector: HP.Selector(attribute: 0x0020_0013, valueNumber: 1), direction: .decreasing)],
                reformatting: HP.Reformatting(type: "MPR", thickness: 2.5, interval: 1.25, initialViewDirection: "TRANSVERSE"),
                patientOrientation: ["L", "P"], voiType: "LUNG", showGrayscaleInverted: false,
                showPatientDemographics: true, showAcquisitionTechniques: false)
        }
        hp.displaySets = [
            axial(1, 1, 0), axial(2, 2, 0.5),
            HP.DisplaySet(number: 3, label: "Volume", presentationGroup: 2, imageSetNumber: 1,
                          imageBoxes: [HP.ImageBox(number: 1, layoutType: "CINE", playbackSequencing: 0, frameRate: 25)],
                          blendingOperationType: "COLOR",
                          reformatting: HP.Reformatting(type: "3D_RENDERING", initialViewDirection: "CORONAL",
                                                        renderingTypes: ["VOLUME"]),
                          pseudoColorType: "HOT_IRON",
                          pseudoColorPalette: HP.InstanceReference(sopClassUID: "1.2.840.10008.5.1.4.39.1",
                                                                   sopInstanceUID: "1.2.840.10008.1.5.2")),
        ]
        hp.partialDataDisplayHandling = .adaptLayout
        hp.synchronizedScrolling = [[1, 2]]
        hp.navigationIndicators = [HP.NavigationIndicator(navigationDisplaySet: 3, referenceDisplaySets: [1, 2])]
        return hp
    }

    private func roundTrip(_ hp: HP, file: String) throws -> HP {
        let dataSet = hp.makeDataSet()
        let findings = DICOMIODValidator().validate(dataSet).findings
        XCTAssertTrue(findings.isEmpty, findings.map(\.description).joined(separator: "\n"))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(file)-\(UUID().uuidString).dcm")
        defer { try? FileManager.default.removeItem(at: url) }
        try hp.write(to: url)
        let read = try XCTUnwrap(DicomFile(forPath: url.path))
        XCTAssertTrue(HP.isHangingProtocol(read.dataset))
        return try XCTUnwrap(HP(dataSet: read.dataset))
    }

    func testMammographyRoundTrip() throws {
        let hp = mammography()
        let read = try roundTrip(hp, file: "mg")
        XCTAssertEqual(read.issues, [])
        XCTAssertEqual(read.displaySets.map(\.label), ["RCC", "LCC", "RMLO", "LMLO"])
        XCTAssertEqual(read.displaySets[2].filters[1].selector.values, .texts(["MLO"]))
        XCTAssertEqual(read.displaySets[1].imageBoxes[0].position, HP.Area(left: 0.25, top: 1, right: 0.5, bottom: 0))
        XCTAssertEqual(read, hp)
    }

    func testProtocolWithPriorRoundTrip() throws {
        let hp = withPrior()
        let dataSet = hp.makeDataSet()
        XCTAssertEqual(dataSet.string(forTag: "SpecificCharacterSet"), "ISO_IR 192")
        let read = try roundTrip(hp, file: "prior")
        XCTAssertEqual(read.issues, [])
        XCTAssertEqual(read.creator, "Équipe thorax")
        XCTAssertEqual(read.imageSets[0].timeBasedSets[1].selection, .abstractPrior(start: 1, end: 1))
        XCTAssertEqual(read.imageSets[0].selectors[4].selector.values, .tags([0x0018_1063]))
        XCTAssertEqual(read.displaySets[2].reformatting?.renderingTypes, ["VOLUME"])
        XCTAssertEqual(read, hp)
    }

    /// An Item of Sorting Operations Sequence has Selector Attribute, its context and Selector Value
    /// Number, but no Selector Attribute VR and no value (PS3.3 Table C.23.3-1): a sort selector
    /// given with them is written without them, and the protocol stays valid.
    func testASortHasNoSelectorAttributeVR() throws {
        var hp = mammography()
        hp.displaySets[0].sorts = [HP.SortingOperation(selector: HP.Selector(attribute: 0x0020_0013, vr: "IS", valueNumber: 1,
                                                                             values: .texts(["1"])))]
        let dataSet = hp.makeDataSet()
        let findings = DICOMIODValidator().validate(dataSet).findings
        XCTAssertTrue(findings.isEmpty, findings.map(\.description).joined(separator: "\n"))
        let displaySet = try XCTUnwrap(dataSet.sequence(forTagName: "DisplaySetsSequence")?.items.first)
        let sort = try XCTUnwrap(displaySet.element(withName: "SortingOperationsSequence") as? DataSequence)
        let item = try XCTUnwrap(sort.items.first)
        XCTAssertNotNil(item.element(withName: "SelectorAttribute"))
        XCTAssertNotNil(item.element(withName: "SelectorValueNumber"))
        XCTAssertNil(item.element(withName: "SelectorAttributeVR"))
        XCTAssertNil(item.element(withName: "SelectorISValue"))
        let read = try XCTUnwrap(HP(dataSet: dataSet))
        XCTAssertEqual(read.displaySets[0].sorts, [HP.SortingOperation(selector: HP.Selector(attribute: 0x0020_0013, valueNumber: 1))])
    }

    /// A deviant protocol is read as far as it goes, its deviations reported.
    func testDeviationsAreReportedNotRefused() throws {
        var hp = mammography()
        hp.displaySets[0].imageSetNumber = 7
        hp.synchronizedScrolling = [[1, 9]]
        let dataSet = hp.makeDataSet()
        _ = dataSet.set(value: "EVERYONE", forTagName: "HangingProtocolLevel")
        _ = dataSet.remove(elementForTagName: "HangingProtocolCreator")
        XCTAssertFalse(DICOMIODValidator().validate(dataSet).findings.isEmpty)
        let read = try XCTUnwrap(HP(dataSet: dataSet))
        XCTAssertEqual(read.displaySets.count, 4)
        XCTAssertTrue(read.issues.contains(.invalid("HangingProtocolLevel", value: "EVERYONE", in: "")))
        XCTAssertTrue(read.issues.contains(.missing("HangingProtocolCreator", in: "")))
        XCTAssertTrue(read.issues.contains(.unknownImageSet(displaySet: 1, imageSet: 7)))
        XCTAssertTrue(read.issues.contains(.unknownDisplaySet(9)))

        // Another object is not a protocol.
        let other = DICOMDataSetBuilder()
        other.set("SOPClassUID", "1.2.840.10008.5.1.4.1.1.2")
        XCTAssertNil(HP(dataSet: other.finish()))
    }
}
