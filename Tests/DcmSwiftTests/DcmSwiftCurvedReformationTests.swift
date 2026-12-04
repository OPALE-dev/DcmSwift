//
//  DcmSwiftCurvedReformationTests.swift
//  DcmSwiftTests
//
//  A volume cut along a curve: the spline through points, sampled evenly;
//  the panoramic of a horseshoe-shaped arch of dense voxels, unrolled; the
//  planes perpendicular to the arch; the centerline of the arch found from
//  its voxels. The volume is synthetic: an arch 8 mm thick, from z = −10 to
//  10 mm, whose value rises with z (1000 + 10 z), in 1 mm voxels.
//

import XCTest
@testable import DcmSwift

final class DcmSwiftCurvedReformationTests: XCTestCase {
    /// The arch: a half circle of 25 mm toward the front (−y), and two arms of 20 mm toward the back.
    private static func distanceToArch(x: Double, y: Double) -> Double {
        let arms = min(hypot(x - 25, y - min(max(y, 0), 20)), hypot(x + 25, y - min(max(y, 0), 20)))
        return y <= 0 ? min(arms, abs(hypot(x, y) - 25)) : arms
    }

    /// 81 × 81 × 41 voxels of 1 mm, centered on the origin, axial.
    private func horseshoe() throws -> DICOMVolume {
        let first = try XCTUnwrap(DICOMImageGeometry(plane: XCTUnwrap(DICOMImagePlane(position: [-40, -40, -20], orientation: [1, 0, 0, 0, 1, 0])),
                                                    columns: 81, rows: 81, rowSpacing: 1, columnSpacing: 1, frameOfReferenceUID: "1.2.3"))
        var values = [Float](repeating: 0, count: 81 * 81 * 41)
        for s in 0..<41 {
            let z = Double(s) - 20
            guard abs(z) <= 10 else { continue }
            for r in 0..<81 { for c in 0..<81 where Self.distanceToArch(x: Double(c) - 40, y: Double(r) - 40) <= 4 {
                values[(s * 81 + r) * 81 + c] = Float(1000 + 10 * z)
            } }
        }
        return DICOMVolume(first: first, depth: 41, sliceSpacing: 1, values: values)
    }

    /// The points of the arch an user would click, at z = 0, from the right arm (−x) to the left one.
    private let drawn: [[Double]] = [[-25, 18, 0], [-25, 0, 0], [-17.68, -17.68, 0], [0, -25, 0], [17.68, -17.68, 0], [25, 0, 0], [25, 18, 0]]

    func testTwoPointsMakeAStraightSegmentSampledEvenly() throws {
        let curve = try XCTUnwrap(DICOMCurve(points: [[0, 0, 0], [10, 0, 0], [10, 0, 0]]))
        XCTAssertEqual(curve.points.count, 2, "a point given twice in a row is one")
        XCTAssertEqual(curve.length, 10, accuracy: 1e-9)
        let samples = curve.samples(spacing: 2.5)
        XCTAssertEqual(samples.count, 5)
        for (index, sample) in samples.enumerated() {
            XCTAssertEqual(sample.position[0], 2.5 * Double(index), accuracy: 1e-9)
            XCTAssertEqual(sample.distance, 2.5 * Double(index), accuracy: 1e-9)
            XCTAssertEqual(sample.tangent[0], 1, accuracy: 1e-9)
        }
        XCTAssertNil(DICOMCurve(points: [[0, 0, 0]]))
        XCTAssertNil(DICOMCurve(points: [[0, 0, 0], [1, 1]]))
        XCTAssertTrue(curve.samples(spacing: 0).isEmpty)
    }

    func testTheSplineGoesThroughItsPointsAndStaysNearTheirCircle() throws {
        // 24 points of a circle of 30 mm, the first repeated at the end: the spline follows the circle.
        let points = (0...24).map { index -> [Double] in
            let angle = Double(index) / 24 * 2 * .pi
            return [30 * cos(angle), 30 * sin(angle), 5]
        }
        let curve = try XCTUnwrap(DICOMCurve(points: points))
        let polyline = curve.polyline(perSegment: 8)
        XCTAssertEqual(polyline.count, 24 * 8 + 1)
        for (index, point) in points.enumerated() {
            for axis in 0..<3 { XCTAssertEqual(polyline[index * 8][axis], point[axis], accuracy: 1e-9) }
        }
        XCTAssertEqual(curve.length, 2 * .pi * 30, accuracy: 0.5)
        let samples = curve.samples(spacing: 1)
        for sample in samples {
            XCTAssertEqual(hypot(sample.position[0], sample.position[1]), 30, accuracy: 0.2)
            XCTAssertEqual(sample.position[2], 5, accuracy: 1e-9)
            // Tangent to the circle: orthogonal to the radius.
            let radial = (sample.position[0] * sample.tangent[0] + sample.position[1] * sample.tangent[1]) / 30
            XCTAssertEqual(radial, 0, accuracy: 0.15)
        }
        for (a, b) in zip(samples, samples.dropFirst()) {
            XCTAssertEqual(hypot(b.position[0] - a.position[0], b.position[1] - a.position[1]), 1, accuracy: 0.01)
        }
    }

    /// The panoramic of the arch drawn at z = 0: every column shows bone from z = −10 to 10, its value its height.
    func testThePanoramicOfAHorseshoeArchUnrollsItsBone() throws {
        let volume = try horseshoe()
        let curve = try XCTUnwrap(DICOMCurve(points: drawn))
        // Half circle and two arms: π 25 + 2 × 18 mm.
        XCTAssertEqual(curve.length, .pi * 25 + 36, accuracy: 1.5)
        let reformation = try XCTUnwrap(volume.curvedReformation(along: curve, up: [0, 0, 2]))
        XCTAssertEqual(reformation.up, [0, 0, 1])
        XCTAssertEqual(reformation.spacing, 1)
        XCTAssertEqual(reformation.rows, 41)
        XCTAssertEqual(reformation.top, 20, accuracy: 1e-9)
        XCTAssertEqual(reformation.columns, Int(curve.length) + 1)
        let values = volume.values(on: reformation)
        XCTAssertEqual(values.count, reformation.columns * reformation.rows)
        for column in 0..<reformation.columns {
            for z in [-8.0, -3, 0, 4, 9] {
                let row = Int(20 - z)
                XCTAssertEqual(values[row * reformation.columns + column], Float(1000 + 10 * z), accuracy: 1e-3, "column \(column), z \(z)")
            }
            // Above and below the arch: nothing.
            XCTAssertEqual(values[2 * reformation.columns + column], 0)
            XCTAssertEqual(values[38 * reformation.columns + column], 0)
        }
        // Moved 10 mm across the arch, out of its 8 mm: nothing either.
        let across = (0..<reformation.columns).map { column in
            reformation.patientPosition(column: Double(column), row: 20, offset: 10)
        }
        for point in across { XCTAssertGreaterThan(Self.distanceToArch(x: point[0], y: point[1]), 5) }
        // Toward the outside: at the front, −y; on the right arm, −x.
        let front = reformation.across(at: reformation.columns / 2)
        XCTAssertEqual(front[1], -1, accuracy: 0.01)
        XCTAssertEqual(reformation.across(at: 0)[0], -1, accuracy: 0.01)

        // A slab of 12 mm across the arch: its maximum is the bone, its mean less.
        let maximum = volume.values(on: reformation, thickness: 12, projection: .maximum)
        let mean = volume.values(on: reformation, thickness: 12, projection: .average)
        let middle = 20 * reformation.columns + reformation.columns / 2
        XCTAssertEqual(maximum[middle], 1000, accuracy: 1e-3)
        XCTAssertEqual(mean[middle], 1000 * 9 / 12, accuracy: 5)
    }

    func testAPointOfTheReformationIsPlacedBack() throws {
        let volume = try horseshoe()
        let reformation = try XCTUnwrap(volume.curvedReformation(along: XCTUnwrap(DICOMCurve(points: drawn)), up: [0, 0, 1], spacing: 0.5))
        for (column, row, offset) in [(10.0, 4.0, 0.0), (75, 30, 2), (120, 60, -3)] {
            let point = reformation.patientPosition(column: column, row: row, offset: offset)
            let placed = try XCTUnwrap(reformation.place(of: point))
            XCTAssertEqual(placed.column, column, accuracy: 0.05)
            XCTAssertEqual(placed.row, row, accuracy: 1e-9)
            XCTAssertEqual(placed.offset, offset, accuracy: 0.05)
        }
    }

    /// Ten planes across the arch: each stands along the arch, its middle column on it, the bone in its middle.
    func testTenCrossSectionsAlongTheArch() throws {
        let volume = try horseshoe()
        let curve = try XCTUnwrap(DICOMCurve(points: drawn))
        let interval = curve.length / 9.5
        let sections = try XCTUnwrap(volume.crossSections(along: curve, up: [0, 0, 1], interval: interval, width: 20))
        XCTAssertEqual(sections.count, 10)
        XCTAssertNil(volume.crossSections(along: curve, up: [0, 0, 0], interval: interval, width: 20))
        for (index, section) in sections.enumerated() {
            let geometry = section.geometry
            XCTAssertEqual(section.sample.distance, Double(index) * interval, accuracy: 1e-9)
            XCTAssertEqual(geometry.columns, 21)
            XCTAssertEqual(geometry.rows, 41)
            XCTAssertEqual(geometry.frameOfReferenceUID, "1.2.3")
            // Its normal is the direction of the arch, its columns go down.
            for (a, b) in zip(geometry.plane.normal, section.sample.tangent) { XCTAssertEqual(a, b, accuracy: 1e-6) }
            XCTAssertEqual(geometry.plane.column, [0, 0, -1])
            XCTAssertEqual(section.center.column, 10)
            XCTAssertEqual(section.center.row, 20, accuracy: 1e-9)
            let center = geometry.patientPosition(of: section.center)
            for axis in 0..<3 { XCTAssertEqual(center[axis], section.sample.position[axis], accuracy: 1e-9) }
            let values = volume.values(on: geometry).values
            for z in [-9.0, 0, 7] {
                XCTAssertEqual(values[Int(20 - z) * 21 + 10], Float(1000 + 10 * z), accuracy: 1e-3, "section \(index + 1), z \(z)")
            }
            // 2 mm on either side of the arch: still bone; 9 mm: none.
            XCTAssertEqual(values[20 * 21 + 8], 1000, accuracy: 1e-3)
            XCTAssertEqual(values[20 * 21 + 12], 1000, accuracy: 1e-3)
            XCTAssertEqual(values[20 * 21 + 1], 0)
            XCTAssertEqual(values[20 * 21 + 19], 0)
            XCTAssertEqual(values[3 * 21 + 10], 0)
        }
        // A thick section along the arch, 4 mm: the same bone, by its mean.
        let thick = volume.values(on: sections[4].geometry, thickness: 4, projection: .average)
        XCTAssertEqual(thick[20 * 21 + 10], 1000, accuracy: 1)
        XCTAssertEqual(volume.values(on: sections[4].geometry, thickness: 0, projection: .average), volume.values(on: sections[4].geometry).values)
    }

    /// The centerline of the bone seen through the slices follows the arch, from one arm to the other.
    func testTheCenterlineOfAHorseshoeFollowsItsArch() throws {
        let volume = try horseshoe()
        let points = volume.angularCenterline(slices: 15...25, threshold: 500)
        XCTAssertGreaterThanOrEqual(points.count, 10)
        for point in points {
            XCTAssertLessThanOrEqual(Self.distanceToArch(x: point[0], y: point[1]), 4, "\(point)")
            XCTAssertEqual(point[2], 0, accuracy: 1e-9)
        }
        // From the back of one arm to the back of the other, through the front.
        let ends = [points.first!, points.last!]
        XCTAssertTrue(ends.allSatisfy { $0[1] > 0 })
        XCTAssertLessThan(ends[0][0] * ends[1][0], 0)
        XCTAssertTrue(points.contains { $0[1] < -20 })
        // Each point beside the next: no jump across the opening.
        for (a, b) in zip(points, points.dropFirst()) { XCTAssertLessThan(hypot(b[0] - a[0], b[1] - a[1]), 20) }
        XCTAssertTrue(volume.angularCenterline(slices: 0...5, threshold: 500).isEmpty)
    }

    /// The same horseshoe acquired in coronal slices: its centerline through its rows, those of the patient's height,
    /// is the one found through the axial slices.
    func testTheCenterlineAlongAnotherAxisOfAStackAcquiredAcrossTheArch() throws {
        let axial = try horseshoe()
        // Rows along x, columns down along z; the slices go forward along y.
        let first = try XCTUnwrap(DICOMImageGeometry(plane: XCTUnwrap(DICOMImagePlane(position: [-40, -40, 20], orientation: [1, 0, 0, 0, 0, -1])),
                                                    columns: 81, rows: 41, rowSpacing: 1, columnSpacing: 1, frameOfReferenceUID: "1.2.3"))
        var values = [Float](repeating: 0, count: 81 * 41 * 81)
        for s in 0..<81 { for r in 0..<41 { for c in 0..<81 {
            // The voxel of the axial stack at the same point: x = c − 40, y = s − 40, z = 20 − r.
            values[(s * 41 + r) * 81 + c] = axial.value(column: c, row: s, slice: 40 - r)
        } } }
        let coronal = DICOMVolume(first: first, depth: 81, sliceSpacing: 1, values: values)
        XCTAssertEqual(coronal.first.plane.normal.map { ($0 * 1e9).rounded() / 1e9 }, [0, 1, 0])
        // Rows 15 to 25 are the heights of the axial slices 15 to 25.
        let expected = axial.angularCenterline(slices: 15...25, threshold: 500)
        let found = coronal.angularCenterline(along: .row, slices: 15...25, threshold: 500)
        XCTAssertEqual(found.count, expected.count)
        for (a, b) in zip(found, expected) {
            for axis in 0..<3 { XCTAssertEqual(a[axis], b[axis], accuracy: 1e-9) }
        }
        // Through its columns, those of x: no band around a center of the sagittal planes.
        XCTAssertNotEqual(coronal.angularCenterline(along: .column, slices: 38...42, threshold: 500).count, expected.count)
    }
}
