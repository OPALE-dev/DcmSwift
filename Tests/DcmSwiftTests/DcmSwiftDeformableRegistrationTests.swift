import XCTest
@testable import DcmSwift

/// A Deformable Spatial Registration (PS3.3 A.39.2, C.20.3), on a synthetic
/// grid whose offsets are known.
final class DcmSwiftDeformableRegistrationTests: XCTestCase {
    private func floats(_ values: [Float]) -> Data {
        var data = Data()
        for value in values { withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) } }
        return data
    }

    private func longs(_ values: [UInt32]) -> Data {
        var data = Data()
        for value in values { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        return data
    }

    private func doubles(_ values: [Double]) -> Data {
        var data = Data()
        for value in values { withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) } }
        return data
    }

    /// A grid of 3 × 2 × 2 voxels of 10 mm from the origin: the offset along x grows with i (0, 2, 4 mm),
    /// 1 mm along y on the second plane.
    private func vectors(undefinedAt broken: Int? = nil) -> [Float] {
        var vectors: [Float] = []
        for k in 0..<2 {
            for _ in 0..<2 {
                for i in 0..<3 { vectors += [Float(i * 2), Float(k), 0] }
            }
        }
        if let broken { for axis in 0..<3 { vectors[broken * 3 + axis] = .nan } }
        return vectors
    }

    private func registration(vectors: [Float], dimensions: [UInt32] = [3, 2, 2], pre: [Double]? = nil, post: [Double]? = nil,
                              sopClass: String = DICOMDeformableSpatialRegistration.sopClassUID) -> DataSet {
        let builder = DICOMDataSetBuilder()
        builder.set("SOPClassUID", sopClass)
        builder.set("FrameOfReferenceUID", "1.2.1")
        builder.set("ContentLabel", "DEFORM")
        builder.sequence("DeformableRegistrationSequence", items: [{ (item: DataItem) in
            builder.set("SourceFrameOfReferenceUID", "1.2.2", in: item)
            builder.set("FrameOfReferenceTransformationComment", "Synthetic", in: item)
            for (name, values) in [("PreDeformationMatrixRegistrationSequence", pre), ("PostDeformationMatrixRegistrationSequence", post)] {
                guard let values else { continue }
                builder.sequence(name, in: item, items: [{ (matrix: DataItem) in
                    builder.set("FrameOfReferenceTransformationMatrix", values.map { String($0) }, in: matrix)
                    builder.set("FrameOfReferenceTransformationMatrixType", "RIGID", in: matrix)
                }])
            }
            builder.sequence("DeformableRegistrationGridSequence", in: item, items: [{ (grid: DataItem) in
                builder.set("ImagePositionPatient", ["0", "0", "0"], in: grid)
                builder.set("ImageOrientationPatient", ["1", "0", "0", "0", "1", "0"], in: grid)
                builder.set("GridDimensions", self.longs(dimensions), in: grid)
                builder.set("GridResolution", self.doubles([10, 10, 10]), in: grid)
                builder.set("VectorGridData", self.floats(vectors), in: grid)
            }])
        }])
        return builder.finish()
    }

    private func assertEqual(_ a: [Double]?, _ b: [Double], accuracy: Double = 1e-6, line: UInt = #line) {
        guard let a else { return XCTFail("no point", line: line) }
        for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: accuracy, line: line) }
    }

    func testAPointOfTheRegisteredSpaceIsCarriedByTheGrid() throws {
        let object = try XCTUnwrap(DICOMDeformableSpatialRegistration(dataSet: registration(vectors: vectors())))
        XCTAssertEqual(object.frameOfReferenceUID, "1.2.1")
        XCTAssertEqual(object.issues, [])
        let item = try XCTUnwrap(object.registration(fromSource: "1.2.2"))
        XCTAssertNil(object.registration(fromSource: "1.2.9"))
        let grid = try XCTUnwrap(item.grid)
        XCTAssertEqual(grid.dimensions.x, 3)
        XCTAssertEqual(grid.maximumDisplacement, (16.0 + 1).squareRoot(), accuracy: 1e-6)
        // At the center of a voxel, its own vector: (i, j, k) = (2, 1, 0) moves 4 mm along x.
        assertEqual(item.sourcePoint(ofRegistered: [20, 10, 0]), [24, 10, 0])
        // Between voxels, interpolated: halfway from i = 0 to i = 1 and from k = 0 to k = 1.
        assertEqual(item.sourcePoint(ofRegistered: [5, 0, 5]), [6, 0.5, 5])
        // Outside the grid, the point is carried nowhere.
        XCTAssertNil(item.sourcePoint(ofRegistered: [31, 0, 0]))
        XCTAssertNil(item.sourcePoint(ofRegistered: [0, 0, -1]))
    }

    func testTheMatricesApplyBeforeAndAfterTheOffsets() throws {
        // Before: 100 mm along z, which does not move where the grid is read. After: twice the size.
        let pre: [Double] = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 100, 0, 0, 0, 1]
        let post: [Double] = [2, 0, 0, 0, 0, 2, 0, 0, 0, 0, 2, 0, 0, 0, 0, 1]
        let object = try XCTUnwrap(DICOMDeformableSpatialRegistration(dataSet: registration(vectors: vectors(), pre: pre, post: post)))
        let item = try XCTUnwrap(object.registrations.first)
        // (20, 10, 0) → (20, 10, 100) → + (4, 0, 0) → × 2.
        assertEqual(item.sourcePoint(ofRegistered: [20, 10, 0]), [48, 20, 200])
    }

    func testAPointOfTheSourceIsCarriedBackToTheRegisteredSpace() throws {
        let object = try XCTUnwrap(DICOMDeformableSpatialRegistration(dataSet: registration(vectors: vectors())))
        let item = try XCTUnwrap(object.registrations.first)
        // x moves by a fifth of itself, y by a tenth of z: (15, 9.5, 5) is carried to (18, 10, 5).
        assertEqual(item.registeredPoint(ofSource: [18, 10, 5]), [15, 9.5, 5], accuracy: 0.01)
        // Back and forth, where the grid holds.
        for point in [[3.0, 2, 1], [12, 7, 9], [19, 0, 4]] {
            let source = try XCTUnwrap(item.sourcePoint(ofRegistered: point))
            assertEqual(item.registeredPoint(ofSource: source), point, accuracy: 0.01)
        }
        // A point no point of the grid is carried to.
        XCTAssertNil(item.registeredPoint(ofSource: [100, 0, 0]))

        // With matrices before and after, undone too.
        let pre: [Double] = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 100, 0, 0, 0, 1]
        let post: [Double] = [2, 0, 0, 0, 0, 2, 0, 0, 0, 0, 2, 0, 0, 0, 0, 1]
        let both = try XCTUnwrap(DICOMDeformableSpatialRegistration(dataSet: registration(vectors: vectors(), pre: pre, post: post)))
        assertEqual(try XCTUnwrap(both.registrations.first).registeredPoint(ofSource: [48, 20, 200]), [20, 10, 0], accuracy: 0.01)
    }

    func testAnUndefinedVoxelCarriesNothingAroundIt() throws {
        // The voxel (1, 0, 0) is NaN.
        let object = try XCTUnwrap(DICOMDeformableSpatialRegistration(dataSet: registration(vectors: vectors(undefinedAt: 1))))
        let item = try XCTUnwrap(object.registrations.first)
        XCTAssertNil(item.sourcePoint(ofRegistered: [10, 0, 0]))
        XCTAssertNil(item.sourcePoint(ofRegistered: [5, 0, 0]))
        // Away from it, the grid still carries.
        assertEqual(item.sourcePoint(ofRegistered: [20, 10, 0]), [24, 10, 0])
        XCTAssertTrue(try XCTUnwrap(item.grid).maximumDisplacement.isFinite)
    }

    func testAGridThatDoesNotHoldTogetherIsLeftOutAndSaid() throws {
        let object = try XCTUnwrap(DICOMDeformableSpatialRegistration(dataSet: registration(vectors: vectors(), dimensions: [3, 3, 2])))
        XCTAssertTrue(object.registrations.isEmpty)
        XCTAssertEqual(object.issues.count, 1)
        XCTAssertTrue(object.issues[0].contains("36 values") && object.issues[0].contains("54 expected"))
        // A rigid registration is another object.
        XCTAssertNil(DICOMDeformableSpatialRegistration(dataSet: registration(vectors: vectors(), sopClass: DICOMSpatialRegistration.sopClassUID)))
    }

    func testAVolumeIsSampledThroughTheRegistration() throws {
        // A volume of the source space whose value is its x in millimeters: 4 × 4 × 3 voxels of 10 mm.
        let plane = try XCTUnwrap(DICOMImagePlane(position: [0, 0, 0], orientation: [1, 0, 0, 0, 1, 0]))
        let first = try XCTUnwrap(DICOMImageGeometry(plane: plane, columns: 4, rows: 4, rowSpacing: 10, columnSpacing: 10, frameOfReferenceUID: "1.2.2"))
        var values: [Float] = []
        for _ in 0..<3 { for _ in 0..<4 { for column in 0..<4 { values.append(Float(column * 10)) } } }
        let volume = try XCTUnwrap(DICOMVolume(first: first, depth: 3, sliceSpacing: 10, values: values))
        let object = try XCTUnwrap(DICOMDeformableSpatialRegistration(dataSet: registration(vectors: vectors())))
        let item = try XCTUnwrap(object.registrations.first)
        // An image of the registered space, 3 × 2 pixels of 10 mm at z = 0: its pixel i reads the source at x = 10 i + 2 i.
        let image = try XCTUnwrap(DICOMImageGeometry(plane: plane, columns: 3, rows: 2, rowSpacing: 10, columnSpacing: 10, frameOfReferenceUID: "1.2.1"))
        let sampled = volume.values(on: image) { item.sourcePoint(ofRegistered: $0) }
        XCTAssertEqual(sampled.columns, 3)
        XCTAssertEqual(sampled.values[0], 0, accuracy: 1e-4)
        XCTAssertEqual(sampled.values[1], 12, accuracy: 1e-4)
        XCTAssertEqual(sampled.values[2], 24, accuracy: 1e-4)
    }
}
