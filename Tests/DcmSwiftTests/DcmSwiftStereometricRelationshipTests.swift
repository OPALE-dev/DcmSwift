import XCTest
@testable import DcmSwift

/// A Stereometric Relationship (PS3.3 A.43, C.8.18), on synthetic pairs.
final class DcmSwiftStereometricRelationshipTests: XCTestCase {
    private func float(_ value: Float) -> Data {
        withUnsafeBytes(of: value.bitPattern.littleEndian) { Data($0) }
    }

    private typealias PairFill = (DICOMDataSetBuilder, DataItem) -> Void

    private func reference(_ builder: DICOMDataSetBuilder, _ uid: String, frames: [String] = []) -> (DataItem) -> Void {
        { item in
            builder.set("ReferencedSOPClassUID", "1.2.840.10008.5.1.4.1.1.77.1.5.1", in: item)
            builder.set("ReferencedSOPInstanceUID", uid, in: item)
            if !frames.isEmpty { builder.set("ReferencedFrameNumber", frames, in: item) }
        }
    }

    private func relationship(modality: String = "SMR", sopClass: String = DICOMStereometricRelationship.sopClassUID,
                              pairs: [PairFill]) -> DataSet {
        let builder = DICOMDataSetBuilder()
        builder.set("SOPClassUID", sopClass)
        builder.set("Modality", modality)
        builder.set("SeriesDescription", "Stereo")
        builder.sequence("StereoPairsSequence", items: pairs.map { fill in { item in fill(builder, item) } })
        return builder.finish()
    }

    /// A pair of two images, its offsets and its rotation.
    private func pair(left: String = "1.2.3.1", right: String = "1.2.3.2", horizontal: Float = 12, vertical: Float = -3,
                      rotation: Float? = 90) -> PairFill {
        { builder, item in
            builder.set("StereoBaselineAngle", self.float(5.5), in: item)
            builder.set("StereoBaselineDisplacement", self.float(3), in: item)
            builder.set("StereoHorizontalPixelOffset", self.float(horizontal), in: item)
            builder.set("StereoVerticalPixelOffset", self.float(vertical), in: item)
            if let rotation { builder.set("StereoRotation", self.float(rotation), in: item) }
            builder.sequence("LeftImageSequence", in: item, items: [self.reference(builder, left)])
            builder.sequence("RightImageSequence", in: item, items: [self.reference(builder, right)])
        }
    }

    func testEveryAttributeOfAPairIsRead() throws {
        let read = try XCTUnwrap(DICOMStereometricRelationship(dataSet: relationship(pairs: [pair(), pair(left: "1.2.3.3", right: "1.2.3.4", rotation: nil)])))
        XCTAssertEqual(read.issues, [])
        XCTAssertEqual(read.modality, "SMR")
        XCTAssertEqual(read.seriesDescription, "Stereo")
        XCTAssertEqual(read.pairs.count, 2)
        let first = read.pairs[0]
        XCTAssertEqual(first.left, .init(sopClassUID: "1.2.840.10008.5.1.4.1.1.77.1.5.1", sopInstanceUID: "1.2.3.1", frames: []))
        XCTAssertEqual(first.right.sopInstanceUID, "1.2.3.2")
        XCTAssertEqual(first.baselineAngle, 5.5)
        XCTAssertEqual(first.baselineDisplacement, 3)
        XCTAssertEqual(first.horizontalPixelOffset, 12)
        XCTAssertEqual(first.verticalPixelOffset, -3)
        XCTAssertEqual(first.rotation, 90)
        XCTAssertNil(read.pairs[1].rotation)
        XCTAssertEqual(read.pairs[1].left.sopInstanceUID, "1.2.3.3")
    }

    func testTheRightImageIsTurnedThenDisplacedOverTheLeftOne() throws {
        let read = try XCTUnwrap(DICOMStereometricRelationship(dataSet: relationship(pairs: [pair(), pair(rotation: nil)])))
        // Without rotation: displaced to the right by 12 pixels and up by 3.
        let moved = read.pairs[1].leftPoint(ofRightX: 10, y: 20, columns: 100, rows: 50)
        XCTAssertEqual(moved.x, 22, accuracy: 1e-9)
        XCTAssertEqual(moved.y, 17, accuracy: 1e-9)
        // A quarter turn counterclockwise about the center (50, 25): a point right of the center goes above it.
        let turned = read.pairs[0].leftPoint(ofRightX: 60, y: 25, columns: 100, rows: 50)
        XCTAssertEqual(turned.x, 50 + 12, accuracy: 1e-9)
        XCTAssertEqual(turned.y, 15 - 3, accuracy: 1e-9)
    }

    func testFramesOfAMultiFramePair() throws {
        let fill: PairFill = { builder, item in
            builder.sequence("LeftImageSequence", in: item, items: [self.reference(builder, "1.2.3.1", frames: ["1", "2"])])
            builder.sequence("RightImageSequence", in: item, items: [self.reference(builder, "1.2.3.1", frames: ["3"])])
        }
        let read = try XCTUnwrap(DICOMStereometricRelationship(dataSet: relationship(pairs: [fill])))
        XCTAssertEqual(read.pairs.first?.left.frames, [1, 2])
        XCTAssertEqual(read.pairs.first?.right.frames, [3])
        XCTAssertNil(read.pairs.first?.horizontalPixelOffset)
        // The same instance on both sides, and frames that do not match: said, the pair kept.
        XCTAssertEqual(read.issues.count, 2)
        XCTAssertTrue(read.issues[0].contains("same instance"))
        XCTAssertTrue(read.issues[1].contains("2 frames referenced on the left, 1 on the right"))
    }

    func testADeviantObjectIsReadAsFarAsItGoes() throws {
        let noRight: PairFill = { builder, item in
            builder.sequence("LeftImageSequence", in: item, items: [self.reference(builder, "1.2.3.1")])
        }
        let twoLeft: PairFill = { builder, item in
            builder.sequence("LeftImageSequence", in: item, items: [self.reference(builder, "1.2.3.5"), self.reference(builder, "1.2.3.6")])
            builder.sequence("RightImageSequence", in: item, items: [self.reference(builder, "1.2.3.7")])
        }
        let read = try XCTUnwrap(DICOMStereometricRelationship(dataSet: relationship(modality: "OP", pairs: [noRight, twoLeft])))
        XCTAssertEqual(read.pairs.map(\.left.sopInstanceUID), ["1.2.3.5"])
        XCTAssertEqual(read.issues.count, 3)
        XCTAssertTrue(read.issues[0].contains("SMR expected"))
        XCTAssertTrue(read.issues[1].contains("Pair 1: no Right Image Sequence"))
        XCTAssertTrue(read.issues[2].contains("Pair 2: Left Image Sequence holds 2 Items"))

        let empty = try XCTUnwrap(DICOMStereometricRelationship(dataSet: relationship(pairs: [])))
        XCTAssertTrue(empty.pairs.isEmpty)
        XCTAssertEqual(empty.issues, ["Stereo Pairs Sequence (0022,0020) is missing or empty"])
    }

    func testAnotherObjectIsNotARelationship() {
        XCTAssertNil(DICOMStereometricRelationship(dataSet: relationship(sopClass: "1.2.840.10008.5.1.4.1.1.77.1.5.1", pairs: [pair()])))
    }
}
