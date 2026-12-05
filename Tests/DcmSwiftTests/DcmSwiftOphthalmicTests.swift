import XCTest
import simd
@testable import DcmSwift

/// Ophthalmic images (PS3.3 C.8.17.10.1, C.8.28.2, C.8.17.11, C.8.17.12): where the B-scans of a tomography lie
/// on their photograph, a thickness map on its localizer, the points of a wide field photograph on the retina.
final class DcmSwiftOphthalmicTests: XCTestCase {
    private func floats(_ values: [Double]) -> Data {
        values.reduce(Data()) { data, value in
            let bits = Float(value).bitPattern
            return data + Data((0..<4).map { UInt8(truncatingIfNeeded: bits >> UInt32($0 * 8)) })
        }
    }

    private func location(_ image: DICOMDataSetBuilder, in item: DataItem, instance: String?, orientation: String?, points: [Double]) {
        image.sequence("OphthalmicFrameLocationSequence", in: item, items: [{ location in
            image.set("ReferencedSOPClassUID", "1.2.840.10008.5.1.4.1.1.77.1.5.1", in: location)
            if let instance { image.set("ReferencedSOPInstanceUID", instance, in: location) }
            image.set("ReferenceCoordinates", self.floats(points), vr: .FL, in: location)
            if let orientation { image.set("OphthalmicImageOrientation", orientation, in: location) }
        }])
    }

    func testTheLineOfEachBScanOnItsPhotograph() throws {
        let image = DICOMDataSetBuilder()
        image.set("SOPClassUID", DICOMOphthalmicFrameLocation.tomographyClass)
        image.set("Columns", UInt16(4), vr: .US)
        image.sequence("PerFrameFunctionalGroupsSequence", items: [
            { frame in self.location(image, in: frame, instance: "2.25.1", orientation: "LINEAR", points: [10, 2, 10, 30]) },
            { frame in self.location(image, in: frame, instance: "2.25.1", orientation: "NONLINEAR", points: [20, 2, 21, 10, 22, 20, 23, 30]) },
            // Deviant: odd count, an orientation not enumerated, no instance.
            { frame in self.location(image, in: frame, instance: nil, orientation: "CIRCULAR", points: [1, 2, 3]) },
        ])
        let dataSet = image.finish()
        let all = DICOMOphthalmicFrameLocation.all(in: dataSet, frames: 3)
        XCTAssertEqual(all.map(\.count), [1, 1, 1])
        let first = try XCTUnwrap(all[0].first)
        XCTAssertEqual(first.referencedSOPInstanceUID, "2.25.1")
        XCTAssertEqual(first.orientation, .linear)
        XCTAssertEqual(first.source, .perFrame)
        XCTAssertEqual(first.points, [.init(row: 10, column: 2), .init(row: 10, column: 30)])
        XCTAssertEqual(first.deviations, [])
        // Row first: a point 3 rows below the middle of the line is 3 pixels away.
        XCTAssertEqual(first.distance(to: .init(row: 13, column: 16)), 3, accuracy: 1e-9)
        XCTAssertEqual(first.distance(to: .init(row: 10, column: 34)), 4, accuracy: 1e-9)

        let path = try XCTUnwrap(all[1].first)
        XCTAssertEqual(path.orientation, .nonlinear)
        XCTAssertEqual(path.path.count, 4)
        XCTAssertEqual(path.deviations, [])

        let deviant = try XCTUnwrap(all[2].first)
        XCTAssertNil(deviant.orientation)
        XCTAssertEqual(deviant.points, [.init(row: 1, column: 2)])
        XCTAssertEqual(deviant.deviations, [.oddCoordinates(3), .unknownOrientation("CIRCULAR"), .noReferencedInstance])
    }

    func testASharedOrTopLevelLocationAndATransverseRectangle() throws {
        let image = DICOMDataSetBuilder()
        image.set("Columns", UInt16(8), vr: .US)
        image.sequence("SharedFunctionalGroupsSequence", items: [{ shared in
            self.location(image, in: shared, instance: "2.25.2", orientation: "TRANSVERSE", points: [4, 6, 14, 26])
        }])
        let shared = try XCTUnwrap(DICOMOphthalmicFrameLocation.of(image.finish(), frame: 5).first)
        XCTAssertEqual(shared.source, .shared)
        XCTAssertEqual(shared.path, [.init(row: 4, column: 6), .init(row: 4, column: 26), .init(row: 14, column: 26),
                                     .init(row: 14, column: 6), .init(row: 4, column: 6)])
        XCTAssertEqual(shared.distance(to: .init(row: 9, column: 3)), 3, accuracy: 1e-9)

        // An en face image holds it at its top level; NONLINEAR with fewer points than columns is said.
        let enFace = DICOMDataSetBuilder()
        enFace.set("Columns", UInt16(8), vr: .US)
        enFace.sequence("OphthalmicFrameLocationSequence", items: [{ location in
            enFace.set("ReferencedSOPInstanceUID", "2.25.3", in: location)
            enFace.set("ReferenceCoordinates", self.floats([0, 0, 1, 1]), vr: .FL, in: location)
            enFace.set("OphthalmicImageOrientation", "NONLINEAR", in: location)
        }])
        let top = try XCTUnwrap(DICOMOphthalmicFrameLocation.of(enFace.finish()).first)
        XCTAssertEqual(top.source, .dataSet)
        XCTAssertEqual(top.deviations, [.pointsAgainstColumns(points: 2, columns: 8)])
        XCTAssertTrue(DICOMOphthalmicFrameLocation.of(DataSet()).isEmpty)
    }

    func testAThicknessMapInMicrometersOnItsLocalizer() throws {
        let map = DICOMDataSetBuilder()
        map.set("SOPClassUID", DICOMOphthalmicThicknessMap.sopClass)
        map.set("ImageLaterality", "R")
        map.set("OphthalmicMappingDeviceType", "OCT")
        map.code("OphthalmicThicknessMapTypeCodeSequence", DICOMCode("111930", scheme: "DCM", meaning: "Absolute ophthalmic thickness"))
        map.sequence("RealWorldValueMappingSequence", items: [{ item in
            map.set("RealWorldValueFirstValueMapped", UInt16(0), vr: .US, in: item)
            map.set("RealWorldValueLastValueMapped", UInt16(1000), vr: .US, in: item)
            map.set("RealWorldValueSlope", "2", in: item)
            map.set("RealWorldValueIntercept", "0", in: item)
            map.set("LUTLabel", "THICKNESS", in: item)
            map.code("MeasurementUnitsCodeSequence", DICOMCode("um", scheme: "UCUM", meaning: "micrometer"), in: item)
        }])
        map.sequence("ReferencedInstanceSequence", items: [
            { item in
                map.set("ReferencedSOPClassUID", "1.2.840.10008.5.1.4.1.1.77.1.5.4", in: item)
                map.set("ReferencedSOPInstanceUID", "2.25.9", in: item)
                map.code("PurposeOfReferenceCodeSequence", DICOMCode("121322", scheme: "DCM", meaning: "Source image"), in: item)
            },
            { item in
                map.set("ReferencedSOPClassUID", "1.2.840.10008.5.1.4.1.1.77.1.5.1", in: item)
                map.set("ReferencedSOPInstanceUID", "2.25.1", in: item)
                map.code("PurposeOfReferenceCodeSequence", DICOMCode("121311", scheme: "DCM", meaning: "Localizer"), in: item)
            },
        ])
        map.sequence("RegistrationToLocalizerSequence", items: [{ item in
            map.set("RegisteredLocalizerUnits", "PIXEL", in: item)
            map.set("RegisteredLocalizerTopLeftHandCorner", self.floats([8, 4]), vr: .FL, in: item)
            map.set("RegisteredLocalizerBottomRightHandCorner", self.floats([24, 20]), vr: .FL, in: item)
        }])
        let read = try XCTUnwrap(DICOMOphthalmicThicknessMap(dataSet: map.finish()))
        XCTAssertEqual(read.mapType?.value, "111930")
        XCTAssertEqual(read.laterality, "R")
        XCTAssertEqual(read.deviceType, "OCT")
        XCTAssertEqual(read.localizer?.sopInstanceUID, "2.25.1")
        XCTAssertEqual(read.thickness(ofStored: 150), 300)
        XCTAssertEqual(read.mapping?.unitText, "um")
        XCTAssertEqual(read.deviations, [])
        // Column first: the middle of an 8 × 8 map is the middle of the rectangle on the localizer.
        let registration = try XCTUnwrap(read.registration)
        let middle = registration.localizerPoint(column: 4, row: 4, columns: 8, rows: 8)
        XCTAssertEqual(middle.column, 16, accuracy: 1e-6)
        XCTAssertEqual(middle.row, 12, accuracy: 1e-6)

        // No mapping, corners in another unit: read still, said.
        let deviant = DICOMDataSetBuilder()
        deviant.set("SOPClassUID", DICOMOphthalmicThicknessMap.sopClass)
        deviant.sequence("RegistrationToLocalizerSequence", items: [{ item in deviant.set("RegisteredLocalizerUnits", "MM", in: item) }])
        let other = try XCTUnwrap(DICOMOphthalmicThicknessMap(dataSet: deviant.finish()))
        XCTAssertEqual(other.deviations, [.noMapping, .registrationUnits("MM")])
        XCTAssertNil(other.registration)
        XCTAssertNil(other.localizer)
        XCTAssertEqual(other.thickness(ofStored: 7), 7)
        XCTAssertNil(DICOMOphthalmicThicknessMap(dataSet: DataSet()))
    }

    func testDistancesAndAreasOnTheRetinaOfAStereographicPhotograph() throws {
        let image = DICOMDataSetBuilder()
        image.set("SOPClassUID", DICOMWideFieldProjection.stereographicClass)
        image.set("Columns", UInt16(200), vr: .US)
        image.set("Rows", UInt16(200), vr: .US)
        image.set("XCoordinatesCenterPixelViewAngle", floats([1]), vr: .FL)
        image.set("YCoordinatesCenterPixelViewAngle", floats([1]), vr: .FL)
        image.set("OphthalmicAxialLength", floats([24]), vr: .FL)
        image.set("OphthalmicAxialLengthMethod", "POPULATION")
        let projection = try XCTUnwrap(DICOMWideFieldProjection(dataSet: image.finish()))
        XCTAssertEqual(projection.radius, 12)
        XCTAssertEqual(projection.axialLengthMethod, "POPULATION")
        // Near the center, a pixel covers its angle: 10 pixels of 1° are 10° of a sphere of 12 mm.
        let near = try XCTUnwrap(projection.distance(from: (100, 100), to: (101, 100)))
        XCTAssertEqual(near, 12 * .pi / 180, accuracy: 1e-4)
        // From the center, θ = 2·atan(r/2) exactly: 90 pixels of 1° are r = π/2.
        let far = try XCTUnwrap(projection.distance(from: (100, 100), to: (190, 100)))
        XCTAssertEqual(far, 12 * 2 * atan(.pi / 4), accuracy: 1e-9)
        // Farther from the center, a pixel covers less of the retina.
        let edge = try XCTUnwrap(projection.distance(from: (189, 100), to: (190, 100)))
        XCTAssertLessThan(edge, near)
        // A square of 2 × 2 pixels at the center is about 2° × 2° of the sphere.
        let area = try XCTUnwrap(projection.area(of: [(99, 99), (101, 99), (101, 101), (99, 101)]))
        XCTAssertEqual(area, pow(2 * 12 * .pi / 180, 2), accuracy: 1e-4)
        // Without an axial length, nothing in millimeters.
        let unknown = DICOMWideFieldProjection(method: .stereographic(horizontal: 1, vertical: 1), axialLength: nil, columns: 200, rows: 200)
        XCTAssertNil(unknown.distance(from: (0, 0), to: (1, 1)))
    }

    func testDistancesFromATwoDimensionalToThreeDimensionalMap() throws {
        // Points on a sphere of 12 mm around (0, 0, 12): a column is 1° of longitude along the equator.
        func point(_ column: Double) -> [Double] {
            let angle = (column - 50) * .pi / 180
            return [column, 10, 12 * sin(angle), 0, 12 - 12 * cos(angle)]
        }
        let image = DICOMDataSetBuilder()
        image.set("SOPClassUID", DICOMWideFieldProjection.coordinatesClass)
        image.set("Columns", UInt16(100), vr: .US)
        image.set("Rows", UInt16(20), vr: .US)
        image.set("OphthalmicAxialLength", floats([24]), vr: .FL)
        image.code("TransformationMethodCodeSequence", DICOMCode("111791", scheme: "DCM", meaning: "Spherical projection"))
        image.sequence("TwoDimensionalToThreeDimensionalMapSequence", items: [{ item in
            image.set("NumberOfMapPoints", UInt32(101), vr: .UL, in: item)
            image.set("TwoDimensionalToThreeDimensionalMapData", self.floats((0...100).flatMap { point(Double($0)) }), vr: .OF, in: item)
        }])
        let projection = try XCTUnwrap(DICOMWideFieldProjection(dataSet: image.finish()))
        guard case .map(let points, let spherical) = projection.method else { return XCTFail("a map") }
        XCTAssertEqual(points.count, 101)
        XCTAssertTrue(spherical)
        // On map points: the great circle, 40° of 12 mm.
        let arc = try XCTUnwrap(projection.distance(from: (30, 10), to: (70, 10)))
        XCTAssertEqual(arc, 12 * 40 * .pi / 180, accuracy: 1e-3)
        XCTAssertNil(projection.area(of: [(0, 0), (10, 0), (10, 10)]))

        // A surface contour: along the line drawn, between the points interpolated.
        let contour = DICOMWideFieldProjection(method: .map(points: points, spherical: false), axialLength: 24, columns: 100, rows: 20)
        let along = try XCTUnwrap(contour.distance(from: (30, 10), to: (70, 10)))
        XCTAssertEqual(along, 12 * 40 * .pi / 180, accuracy: 0.05)
        XCTAssertNil(DICOMWideFieldProjection(dataSet: DataSet()))
    }
}
