import XCTest
@testable import DcmSwift

/// Patient Orientation and laterality (PS3.3 C.7.6.1.1.1, C.7.6.16.2.15, C.7.6.16.2.8).
final class DcmSwiftPatientOrientationTests: XCTestCase {
    func testTheEdgesOfAProjectionFromItsPatientOrientation() throws {
        // A right cranio-caudal mammogram: its rows go toward the anterior, its columns toward the right of the patient.
        let image = DICOMDataSetBuilder()
        image.set("PatientOrientation", ["A", "R"])
        image.set("ImageLaterality", "R")
        let dataSet = image.finish()
        let orientation = try XCTUnwrap(DICOMPatientOrientation.of(dataSet))
        XCTAssertEqual(orientation.row, "A")
        XCTAssertEqual(orientation.column, "R")
        let edges = orientation.edgeLabels
        XCTAssertEqual([edges.top, edges.bottom, edges.left, edges.right], ["L", "R", "P", "A"])
        XCTAssertEqual(DICOMPatientOrientation.opposite("AFL"), "PHR")
        XCTAssertEqual(DICOMLaterality.of(dataSet), "R")
        XCTAssertNil(DICOMPatientOrientation(values: ["A"]))
        XCTAssertNil(DICOMPatientOrientation(values: ["X", "R"]))
    }

    func testTheOrientationAndLateralityOfAFrame() throws {
        let frames = DICOMDataSetBuilder()
        frames.set("NumberOfFrames", "2")
        frames.set("Laterality", "L")
        frames.sequence("PerFrameFunctionalGroupsSequence", items: [{ _ in }, { group in
            frames.sequence("PatientOrientationInFrameSequence", in: group, items: [{ item in
                frames.set("PatientOrientation", ["P", "F"], in: item)
            }])
            frames.sequence("FrameAnatomySequence", in: group, items: [{ item in
                frames.set("FrameLaterality", "R", in: item)
            }])
        }])
        let dataSet = frames.finish()
        XCTAssertNil(DICOMPatientOrientation.of(dataSet, frame: 0))
        XCTAssertEqual(DICOMPatientOrientation.of(dataSet, frame: 1)?.row, "P")
        XCTAssertEqual(DICOMLaterality.of(dataSet, frame: 0), "L")
        XCTAssertEqual(DICOMLaterality.of(dataSet, frame: 1), "R")
    }
}
