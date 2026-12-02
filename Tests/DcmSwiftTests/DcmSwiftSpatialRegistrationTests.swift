import XCTest
@testable import DcmSwift

final class DcmSwiftSpatialRegistrationTests: XCTestCase {
    /// A quarter turn about z, then (10, -20, 5) mm.
    private let moved: [Double] = [0, -1, 0, 10, 1, 0, 0, -20, 0, 0, 1, 5, 0, 0, 0, 1]

    private func registration(sopClass: String = DICOMSpatialRegistration.sopClassUID,
                              items: [(frame: String, matrices: [(values: [Double], type: String)])]) -> DataSet {
        let builder = DICOMDataSetBuilder()
        builder.set("SOPClassUID", sopClass)
        builder.set("FrameOfReferenceUID", "1.2.1")
        builder.set("ContentLabel", "REG")
        builder.sequence("RegistrationSequence", items: items.map { item in { registration in
            builder.set("FrameOfReferenceUID", item.frame, in: registration)
            builder.sequence("MatrixRegistrationSequence", in: registration, items: [{ matrix in
                builder.set("FrameOfReferenceTransformationComment", "Synthetic", in: matrix)
                builder.sequence("MatrixSequence", in: matrix, items: item.matrices.map { step in { entry in
                    builder.set("FrameOfReferenceTransformationMatrix", step.values.map { String($0) }, in: entry)
                    builder.set("FrameOfReferenceTransformationMatrixType", step.type, in: entry)
                } })
            }])
        } })
        return builder.finish()
    }

    private func assertEqual(_ a: [Double], _ b: [Double], accuracy: Double = 1e-9, line: UInt = #line) {
        XCTAssertEqual(a.count, b.count, line: line)
        for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: accuracy, line: line) }
    }

    func testAffineTransformAppliesComposesAndInverts() throws {
        let transform = try XCTUnwrap(DICOMAffineTransform(moved))
        assertEqual(transform.apply(to: [1, 2, 3]), [8, -19, 8])
        assertEqual(transform.apply(toDirection: [1, 0, 0]), [0, 1, 0])
        let inverse = try XCTUnwrap(transform.inverse)
        assertEqual(inverse.apply(to: [8, -19, 8]), [1, 2, 3])
        assertEqual(transform.then(inverse).matrix, DICOMAffineTransform.identity.matrix)
        // Then: the second applies to what the first gives.
        let doubled = try XCTUnwrap(DICOMAffineTransform([2, 0, 0, 0, 0, 2, 0, 0, 0, 0, 2, 0, 0, 0, 0, 1]))
        assertEqual(transform.then(doubled).apply(to: [1, 2, 3]), [16, -38, 16])
        assertEqual(doubled.then(transform).apply(to: [1, 2, 3]), [6, -18, 11])
        XCTAssertNil(DICOMAffineTransform([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 1, 1]))
        XCTAssertNil(DICOMAffineTransform([1, 0, 0]))
        XCTAssertNil(DICOMAffineTransform([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1])?.inverse)
    }

    func testAnImageGeometryIsCarriedToTheOtherFrameOfReference() throws {
        let geometry = try XCTUnwrap(DICOMImageGeometry(plane: XCTUnwrap(DICOMImagePlane(position: [1, 2, 3], orientation: [1, 0, 0, 0, 1, 0])),
                                                       columns: 4, rows: 6, rowSpacing: 2, columnSpacing: 0.5, frameOfReferenceUID: "a"))
        let transform = try XCTUnwrap(DICOMAffineTransform(moved))
        let carried = try XCTUnwrap(transform.apply(to: geometry, frameOfReferenceUID: "b"))
        XCTAssertEqual(carried.frameOfReferenceUID, "b")
        XCTAssertEqual(carried.columns, 4)
        XCTAssertEqual(carried.rowSpacing, 2, accuracy: 1e-12)
        // Every pixel is where the transformation takes its point.
        for (column, row) in [(0.0, 0.0), (3, 0), (0, 5), (2, 4)] {
            let point = DICOMImageGeometry.Point(column: column, row: row)
            assertEqual(carried.patientPosition(of: point), transform.apply(to: geometry.patientPosition(of: point)))
        }
        // A scale changes the spacings, not the counts.
        let scaled = try XCTUnwrap(DICOMAffineTransform([2, 0, 0, 0, 0, 3, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1])?.apply(to: geometry))
        XCTAssertEqual(scaled.columnSpacing, 1, accuracy: 1e-12)
        XCTAssertEqual(scaled.rowSpacing, 6, accuracy: 1e-12)
        assertEqual(scaled.patientPosition(of: .init(column: 3, row: 5)), [5.0, 36.0, 3.0])
    }

    func testTwoFramesOfReferenceAreRelatedThroughTheRegisteredOne() throws {
        let identity = DICOMAffineTransform.identity.matrix
        let dataSet = registration(items: [("1.2.1", [(identity, "RIGID")]), ("1.2.2", [(moved, "RIGID")])])
        let registration = try XCTUnwrap(DICOMSpatialRegistration(dataSet: dataSet))
        XCTAssertFalse(registration.isDeformable)
        XCTAssertEqual(registration.frameOfReferenceUID, "1.2.1")
        XCTAssertEqual(registration.contentLabel, "REG")
        XCTAssertEqual(registration.registrations.map(\.frameOfReferenceUID), ["1.2.1", "1.2.2"])
        XCTAssertEqual(registration.registrations[1].comment, "Synthetic")
        XCTAssertEqual(registration.registrations[1].type, .rigid)
        // The matrix of an Item takes its Frame of Reference to the Registered one (PS3.3 C.20.2.1.1).
        let toRegistered = try XCTUnwrap(registration.relation(from: "1.2.2", to: "1.2.1"))
        assertEqual(toRegistered.transform.apply(to: [1, 2, 3]), [8, -19, 8])
        XCTAssertEqual(toRegistered.type, .rigid)
        let back = try XCTUnwrap(registration.relation(from: "1.2.1", to: "1.2.2"))
        assertEqual(back.transform.apply(to: [8, -19, 8]), [1, 2, 3])
        XCTAssertNil(registration.relation(from: "1.2.1", to: "1.2.9"))
        XCTAssertNil(registration.relation(from: "1.2.1", to: "1.2.1"))
    }

    func testMatricesOfAnItemApplyInOrderAndTheRegisteredFrameNeedsNoItem() throws {
        let doubled: [Double] = [2, 0, 0, 0, 0, 2, 0, 0, 0, 0, 2, 0, 0, 0, 0, 1]
        let dataSet = registration(items: [("1.2.2", [(moved, "RIGID"), (doubled, "RIGID_SCALE")]),
                                           ("1.2.3", [([1, 0.5, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1], "AFFINE")]),
                                           ("1.2.4", [([1, 0, 0], "RIGID")])])
        let registration = try XCTUnwrap(DICOMSpatialRegistration(dataSet: dataSet))
        // The Item of an invalid matrix is left out.
        XCTAssertEqual(registration.registrations.count, 2)
        let relation = try XCTUnwrap(registration.relation(from: "1.2.2", to: "1.2.1"))
        assertEqual(relation.transform.apply(to: [1, 2, 3]), [16, -38, 16])
        XCTAssertEqual(relation.type, .rigidScale)
        let across = try XCTUnwrap(registration.relation(from: "1.2.2", to: "1.2.3"))
        XCTAssertEqual(across.type, .affine)
        // To the registered frame, then back through the shear: x − 0.5 y.
        assertEqual(across.transform.apply(to: [1, 2, 3]), [35.0, -38.0, 16.0])
        XCTAssertTrue(DICOMSpatialRegistration.MatrixType.rigid < .affine)
    }

    func testADeformableRegistrationIsRecognizedAndRelatesNothing() throws {
        let dataSet = registration(sopClass: DICOMSpatialRegistration.deformableSOPClassUID, items: [("1.2.2", [(moved, "RIGID")])])
        let registration = try XCTUnwrap(DICOMSpatialRegistration(dataSet: dataSet))
        XCTAssertTrue(registration.isDeformable)
        XCTAssertNil(registration.relation(from: "1.2.2", to: "1.2.1"))
        let other = DICOMDataSetBuilder()
        other.set("SOPClassUID", "1.2.840.10008.5.1.4.1.1.2")
        XCTAssertNil(DICOMSpatialRegistration(dataSet: other.finish()))
    }
}
