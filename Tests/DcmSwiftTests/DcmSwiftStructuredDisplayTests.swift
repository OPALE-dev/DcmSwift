import Foundation
import XCTest
@testable import DcmSwift

/// Basic Structured Display (PS3.3 A.33.5, C.11.16 to C.11.18), written then read back.
final class DcmSwiftStructuredDisplayTests: XCTestCase {
    private typealias SD = DICOMStructuredDisplay

    private let study = "1.2.826.0.1.3680043.10.330.1"
    private let ctClass = "1.2.840.10008.5.1.4.1.1.2"
    private let gspsClass = "1.2.840.10008.5.1.4.1.1.11.1"

    /// An image of the study, the context of the display.
    private func context() -> DataSet {
        let builder = DICOMDataSetBuilder()
        builder.set("SOPClassUID", ctClass)
        builder.set("SOPInstanceUID", "1.2.826.0.1.3680043.10.330.2.1")
        builder.set("PatientName", "Synthetic^Patient")
        builder.set("PatientID", "SD-330")
        builder.set("StudyInstanceUID", study)
        builder.set("StudyDate", "20261205")
        return builder.finish()
    }

    /// Two boxes side by side: a stack of a CT series at its 12th frame with a state applied, and a
    /// tiled box of a prior; synchronized by position, with an annotation.
    private func display() -> SD {
        var display = SD(label: "SIDE_BY_SIDE", description: "Courant et antérieur", creator: "Tests^DcmSwift",
                         screen: SD.Screen(verticalPixels: 1600, horizontalPixels: 2560, colorBitDepth: 8),
                         date: Date(timeIntervalSince1970: 1_796_000_000))
        display.seriesNumber = 900
        display.seriesDescription = "Display"
        display.manufacturer = "DcmSwift"
        display.backgroundColor = DICOMCIELab(scaled: [0, 32896, 32896])
        let image = SD.InstanceReference(sopClassUID: ctClass, sopInstanceUID: "1.2.826.0.1.3680043.10.330.2.1",
                                         seriesInstanceUID: "1.2.826.0.1.3680043.10.330.2", studyInstanceUID: study)
        let state = SD.InstanceReference(sopClassUID: gspsClass, sopInstanceUID: "1.2.826.0.1.3680043.10.330.3.1",
                                         seriesInstanceUID: "1.2.826.0.1.3680043.10.330.3", studyInstanceUID: study)
        let prior = SD.InstanceReference(sopClassUID: ctClass, sopInstanceUID: "1.2.826.0.1.3680043.10.331.2.1",
                                         seriesInstanceUID: "1.2.826.0.1.3680043.10.331.2", studyInstanceUID: "1.2.826.0.1.3680043.10.331.1")
        display.imageBoxes = [
            SD.ImageBox(number: 1, position: SD.Area(left: 0, top: 1, right: 0.5, bottom: 0), layoutType: "STACK",
                        horizontalJustification: .right, verticalJustification: .center,
                        firstFrame: SD.ImageReference(image: image, frames: [12]),
                        images: [SD.ImageReference(image: image, frames: [12], presentationStates: [state])]),
            SD.ImageBox(number: 2, position: SD.Area(left: 0.5, top: 1, right: 1, bottom: 0), layoutType: "TILED",
                        tileColumns: 2, tileRows: 2, images: [SD.ImageReference(image: prior)]),
        ]
        display.synchronizations = [SD.Synchronization(boxes: [1, 2], type: "POSITION")]
        display.textBoxes = [SD.TextBox(text: "Prior: 2025", position: SD.Area(left: 0.5, top: 1, right: 0.8, bottom: 0.95),
                                        justification: .center, color: DICOMCIELab(l: 100, a: 0, b: 0))]
        return display
    }

    func testTwoBoxesRoundTrip() throws {
        let display = display()
        let dataSet = display.makeDataSet(context: context())
        let findings = DICOMIODValidator().validate(dataSet).findings
        XCTAssertTrue(findings.isEmpty, findings.map(\.description).joined(separator: "\n"))
        XCTAssertEqual(dataSet.string(forTag: "SpecificCharacterSet"), "ISO_IR 192")
        XCTAssertEqual(dataSet.string(forTag: "Modality"), "PR")
        // Of modality PR, it is not a presentation state.
        XCTAssertFalse(DICOMPresentationState.isPresentationState(dataSet))
        XCTAssertNil(DICOMPresentationState(dataSet: dataSet))

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sd-\(UUID().uuidString).dcm")
        defer { try? FileManager.default.removeItem(at: url) }
        try display.write(to: url, context: context())
        let file = try XCTUnwrap(DicomFile(forPath: url.path))
        XCTAssertTrue(SD.isStructuredDisplay(file.dataset))
        let read = try XCTUnwrap(SD(dataSet: file.dataset))
        XCTAssertEqual(read.issues, [])
        XCTAssertEqual(read.studyInstanceUID, study)
        XCTAssertEqual(read.imageBoxes.count, 2)
        XCTAssertEqual(read.imageBoxes[0].position, SD.Area(left: 0, top: 1, right: 0.5, bottom: 0))
        XCTAssertEqual(read.imageBoxes[0].images[0].frames, [12])
        XCTAssertEqual(read.imageBoxes[0].images[0].presentationStates.map(\.sopInstanceUID), ["1.2.826.0.1.3680043.10.330.3.1"])
        XCTAssertEqual(read.imageBoxes[1].images[0].image.studyInstanceUID, "1.2.826.0.1.3680043.10.331.1")
        XCTAssertEqual(read.synchronizations, [SD.Synchronization(boxes: [1, 2], type: "POSITION")])
        XCTAssertEqual(read.textBoxes.first?.text, "Prior: 2025")
        XCTAssertEqual(read.backgroundColor?.scaled, [0, 32896, 32896])
        // The study is the context's.
        var expected = display
        expected.studyInstanceUID = study
        expected.textBoxes[0].color = read.textBoxes[0].color
        XCTAssertEqual(read, expected)
    }

    /// A deviant display is read as far as it goes, its deviations reported.
    func testDeviationsAreReportedNotRefused() throws {
        var display = display()
        display.synchronizations = [SD.Synchronization(boxes: [1, 5], type: "FRAME")]
        display.imageBoxes.append(SD.ImageBox(number: 2, layoutType: "SINGLE"))
        display.imageBoxes[1].images[0].image.seriesInstanceUID = nil
        let dataSet = display.makeDataSet()
        _ = dataSet.remove(elementForTagName: "PresentationCreationDate")
        XCTAssertFalse(DICOMIODValidator().validate(dataSet).findings.isEmpty)
        let read = try XCTUnwrap(SD(dataSet: dataSet))
        XCTAssertEqual(read.imageBoxes.count, 3)
        XCTAssertTrue(read.issues.contains(.missing("PresentationCreationDate", in: "")))
        XCTAssertTrue(read.issues.contains(.duplicateImageBox(2)))
        XCTAssertTrue(read.issues.contains(.unknownImageBox(5)))
        // A box left empty is not a deviation: Empty Image Box CIELab Value colors it.
        XCTAssertEqual(read.imageBoxes[2].images, [])
        XCTAssertTrue(read.issues.contains(.unlistedReference("1.2.826.0.1.3680043.10.331.2.1")))

        // Another object is not a structured display.
        let other = DICOMDataSetBuilder()
        other.set("SOPClassUID", ctClass)
        XCTAssertNil(SD(dataSet: other.finish()))
    }
}
