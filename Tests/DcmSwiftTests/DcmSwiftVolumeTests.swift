//
//  DcmSwiftVolumeTests.swift
//  DcmSwiftTests
//
//  A regular stack as a volume and its orthogonal sections (multiplanar
//  reconstruction, PS3.3 C.7.6.2), on a synthetic volume whose voxels give
//  their own place: 10000 × slice + 100 × row + column. Every pixel of a
//  section is checked against the voxel its patient position falls in.
//

import XCTest
@testable import DcmSwift

final class DcmSwiftVolumeTests: XCTestCase {
    private let columns = 7, rows = 5

    /// An axial slice at z, 1 mm columns and 2 mm rows, from x = −3, y = −4.
    private func geometry(z: Double, orientation: [Double] = [1, 0, 0, 0, 1, 0], x: Double = -3) -> DICOMImageGeometry {
        DICOMImageGeometry(plane: DICOMImagePlane(position: [x, -4, z], orientation: orientation)!,
                           columns: columns, rows: rows, rowSpacing: 2, columnSpacing: 1, frameOfReferenceUID: "1.2.3")!
    }

    /// Slices at the positions given, in any order; the volume as ordered.
    private func volume(_ zs: [Double], maximumBytes: Int = 1 << 30,
                        geometry make: ((Int, Double) -> DICOMImageGeometry)? = nil) throws -> DICOMVolume {
        var geometries: [DICOMImageGeometry] = []
        for (index, z) in zs.enumerated() {
            geometries.append(make?(index, z) ?? geometry(z: z))
        }
        var slices: [DICOMSliceOrder.Slice] = []
        for (index, geometry) in geometries.enumerated() {
            slices.append(DICOMSliceOrder.Slice(plane: geometry.plane, instanceNumber: index + 1, sopInstanceUID: "1.\(index)"))
        }
        let order = DICOMSliceOrder(slices)
        let ordered: [DICOMImageGeometry?] = order.order.map { geometries[$0] }
        let (rows, columns) = (self.rows, self.columns)
        return try DICOMVolume(ordered, order: order, maximumBytes: maximumBytes) { (k: Int) -> [Float] in
            var values: [Float] = []
            for row in 0..<rows {
                for column in 0..<columns { values.append(Float(10000 * k + 100 * row + column)) }
            }
            return values
        }
    }

    private func expected(_ voxel: (column: Int, row: Int, slice: Int)) -> Float {
        Float(10000 * voxel.slice + 100 * voxel.row + voxel.column)
    }

    func testValuesOnAnyPlaneAreInterpolatedBetweenTheVoxelsAround() throws {
        let volume = try volume([0, 3, 6, 9])
        // The voxels give their place: a value interpolated is the place itself.
        func value(_ c: Double, _ r: Double, _ s: Double) -> Float { Float(10000 * s + 100 * r + c) }
        XCTAssertEqual(try XCTUnwrap(volume.value(at: [-3, -4, 0])), 0)
        // Column 2.5 (x = −0.5), row 1.25 (y = −1.5), slice 1.5 (z = 4.5).
        XCTAssertEqual(try XCTUnwrap(volume.value(at: [-0.5, -1.5, 4.5])), value(2.5, 1.25, 1.5), accuracy: 0.01)
        XCTAssertNil(volume.value(at: [-3.5, -4, 0]))
        XCTAssertNil(volume.value(at: [-3, -4, 9.5]))
        // A plane of another series: finer, shifted, and sagittal across the slices.
        let plane = try XCTUnwrap(DICOMImagePlane(position: [-1, -3, 1], orientation: [0, 1, 0, 0, 0, 1]))
        let other = try XCTUnwrap(DICOMImageGeometry(plane: plane, columns: 9, rows: 7, rowSpacing: 1.5, columnSpacing: 0.5,
                                                     frameOfReferenceUID: "1.2.3"))
        for step in [1, 2] {
            let sampled = volume.values(on: other, step: step)
            XCTAssertEqual([sampled.columns, sampled.rows], step == 1 ? [9, 7] : [5, 4])
            for row in 0..<sampled.rows {
                for column in 0..<sampled.columns {
                    let point = other.patientPosition(of: .init(column: Double(column * step), row: Double(row * step)))
                    let got = sampled.values[row * sampled.columns + column]
                    // x = −1 is column 2; y from −3, rows 2 mm apart from −4; z from 1, slices 3 mm apart.
                    let c = point[0] + 3, r = (point[1] + 4) / 2, s = point[2] / 3
                    if c <= 6, r <= 4, s <= 3 {
                        XCTAssertEqual(got, value(c, r, s), accuracy: 0.02, "\(column), \(row)")
                        XCTAssertEqual(try XCTUnwrap(volume.value(at: point)), got, accuracy: 0.02)
                    } else {
                        XCTAssertTrue(got.isNaN, "\(column), \(row)")
                    }
                }
            }
        }
    }

    /// A plane turned 30° about the columns of the slices cuts a cylinder tilted as much in a disc (#217).
    func testAnObliquePlaneThroughATiltedCylinderShowsADisc() throws {
        let first = try XCTUnwrap(DICOMImageGeometry(plane: XCTUnwrap(DICOMImagePlane(position: [-20, -20, -20], orientation: [1, 0, 0, 0, 1, 0])),
                                                    columns: 41, rows: 41, rowSpacing: 1, columnSpacing: 1, frameOfReferenceUID: "1.2.3"))
        let angle = Double.pi / 6
        // The axis of the cylinder, through the origin: z turned 30° about y. Radius 6 mm.
        let axis = DICOMImagePlane.rotated([0, 0, 1], about: [0, 1, 0], by: angle)
        XCTAssertEqual(axis[0], 0.5, accuracy: 1e-12)
        XCTAssertEqual(axis[2], 3.0.squareRoot() / 2, accuracy: 1e-12)
        func distance(_ p: [Double]) -> Double {
            let along = p[0] * axis[0] + p[1] * axis[1] + p[2] * axis[2]
            return zip(p, axis).map { $0 - $1 * along }.map { $0 * $0 }.reduce(0, +).squareRoot()
        }
        var values = [Float](repeating: 0, count: 41 * 41 * 41)
        // A ramp as well, exact under a trilinear interpolation: x + 2 y + 4 z, a thousandth of it.
        for s in 0..<41 { for r in 0..<41 { for c in 0..<41 {
            let p = [Double(c) - 20, Double(r) - 20, Double(s) - 20]
            values[(s * 41 + r) * 41 + c] = (distance(p) <= 6 ? 100 : 0) + Float(p[0] + 2 * p[1] + 4 * p[2]) / 1000
        } } }
        let volume = DICOMVolume(first: first, depth: 41, sliceSpacing: 1, values: values)
        XCTAssertEqual(volume.corners.count, 8)
        XCTAssertEqual(volume.corners.first, [-20, -20, -20])
        XCTAssertEqual(volume.corners.last, [20, 20, 20])
        XCTAssertEqual(volume.finestSpacing, 1)

        // The slices turned 30° about their columns, through the origin.
        let row = DICOMImagePlane.rotated([1, 0, 0], about: [0, 1, 0], by: angle)
        let found = try XCTUnwrap(volume.planes(row: row, column: [0, 1, 0], through: [0, 0, 0]))
        let geometry = found.stack.geometry(at: found.index)
        for (a, b) in zip(geometry.plane.normal, axis) { XCTAssertEqual(a, b, accuracy: 1e-12) }
        // The point is the center of the pixel given, on the plane given.
        let center = geometry.patientPosition(of: found.pixel)
        for value in center { XCTAssertEqual(value, 0, accuracy: 1e-9) }
        XCTAssertEqual(geometry.frameOfReferenceUID, "1.2.3")
        // Every corner of the volume lies within the stack.
        for corner in volume.corners {
            let (pixel, depth) = found.stack.first.pixelPosition(of: corner)
            XCTAssertTrue(found.stack.first.contains(pixel))
            XCTAssertTrue(depth >= -1e-6 && depth <= Double(found.stack.count - 1) * found.stack.spacing + 1e-6)
        }

        let sampled = volume.values(on: geometry)
        XCTAssertEqual(sampled.columns, geometry.columns)
        var inside = 0
        for r in 0..<sampled.rows { for c in 0..<sampled.columns {
            let value = sampled.values[r * sampled.columns + c]
            guard !value.isNaN else { continue }
            let p = geometry.patientPosition(of: .init(column: Double(c), row: Double(r)))
            let radius = distance(p), ramp = Float(p[0] + 2 * p[1] + 4 * p[2]) / 1000
            // In the plane, the distance from the axis is the distance from the center: a disc.
            XCTAssertEqual(radius, ((Double(c) - found.pixel.column) * (Double(c) - found.pixel.column)
                                    + (Double(r) - found.pixel.row) * (Double(r) - found.pixel.row)).squareRoot(), accuracy: 1e-9)
            // A voxel and a half from the edge, the eight voxels around are all in, or all out.
            if radius < 4.2 { XCTAssertEqual(value, 100 + ramp, accuracy: 1e-3); inside += 1 }
            if radius > 7.8 { XCTAssertEqual(value, ramp, accuracy: 1e-3) }
        } }
        XCTAssertGreaterThan(inside, 40)
        // The slice through the origin shows an ellipse instead: 6 / cos 30° along x, 6 along y.
        let slice = volume.section(.slice, at: 20)
        XCTAssertEqual(slice.values[20 * 41 + 20 + 6], 100 + 0.006, accuracy: 1e-4)
        XCTAssertEqual(slice.values[(20 + 6) * 41 + 20], 100 + 0.012, accuracy: 1e-4)
        XCTAssertLessThan(slice.values[(20 + 7) * 41 + 20], 1)

        // Turned back, the planes are the slices: the values are those stored.
        let straight = try XCTUnwrap(volume.planes(row: [1, 0, 0], column: [0, 1, 0], through: [3, -4, 5]))
        XCTAssertEqual(straight.stack.count, 41)
        XCTAssertEqual(straight.index, 25)
        XCTAssertEqual(straight.pixel, .init(column: 23, row: 16))
        XCTAssertEqual(volume.values(on: straight.stack.geometry(at: 25)).values, volume.section(.slice, at: 25).values)
        XCTAssertNil(volume.planes(row: [1, 0, 0], column: [1, 1, 0], through: [0, 0, 0]))
    }

    func testPlanesTurnAboutAnAxisThroughThePointWhereThreeMeet() throws {
        let axial = try XCTUnwrap(DICOMImagePlane(position: [0, 0, 7], orientation: [1, 0, 0, 0, 1, 0]))
        let coronal = try XCTUnwrap(DICOMImagePlane(position: [0, 5, 0], orientation: [1, 0, 0, 0, 0, -1]))
        let sagittal = try XCTUnwrap(DICOMImagePlane(position: [3, 0, 0], orientation: [0, 1, 0, 0, 0, -1]))
        let point = try XCTUnwrap(DICOMImagePlane.intersection(axial, coronal, sagittal))
        for (a, b) in zip(point, [3.0, 5, 7]) { XCTAssertEqual(a, b, accuracy: 1e-12) }
        XCTAssertNil(DICOMImagePlane.intersection(axial, axial, sagittal))
        // The coronal plane turned a quarter about the normal of the slices, through the point, is sagittal.
        let turned = coronal.rotated(about: axial.normal, through: point, by: .pi / 2)
        for (a, b) in zip(turned.normal.map(abs), [1.0, 0, 0]) { XCTAssertEqual(a, b, accuracy: 1e-12) }
        let again = try XCTUnwrap(DICOMImagePlane.intersection(axial, turned, coronal))
        for (a, b) in zip(again, point) { XCTAssertEqual(a, b, accuracy: 1e-9) }
        for (a, b) in zip(DICOMImagePlane.rotated([1, 0, 0], about: [0, 0, 2], by: .pi / 2), [0.0, 1, 0]) { XCTAssertEqual(a, b, accuracy: 1e-12) }
    }

    func testAFrameOnAnAxisAndThePlanesAcrossItAndHoldingIt() throws {
        // A tube of radius 6 mm about an axis from (−8, −6, −4) to (8, 6, 4), closed at its end by a cap: tilted about every axis.
        let start = [-8.0, -6, -4], end = [8.0, 6, 4]
        let frame = try XCTUnwrap(DICOMAxisFrame(from: start, to: end, toward: [0, -1, 0]))
        let length: Double = 464.0.squareRoot() // 16² + 12² + 8²
        XCTAssertEqual(frame.length, length, accuracy: 1e-12)
        for (a, b) in zip(frame.center, [0.0, 0, 0]) { XCTAssertEqual(a, b, accuracy: 1e-12) }
        // Orthonormal and right-handed; the first direction is the reference made orthogonal to the axis.
        func dot(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).map(*).reduce(0, +) }
        for v in [frame.axis, frame.first, frame.second] { XCTAssertEqual(dot(v, v), 1, accuracy: 1e-12) }
        XCTAssertEqual(dot(frame.axis, frame.first), 0, accuracy: 1e-12)
        XCTAssertEqual(dot(frame.axis, frame.second), 0, accuracy: 1e-12)
        XCTAssertEqual(dot(frame.first, frame.second), 0, accuracy: 1e-12)
        XCTAssertLessThan(frame.first[1], 0)
        let reference = [0.0, -1, 0], along = dot(reference, frame.axis)
        XCTAssertEqual(dot(frame.first, zip(reference, frame.axis).map { $0 - $1 * along }),
                       (1 - along * along).squareRoot(), accuracy: 1e-12)
        let corner = frame.point(along: 3, first: -2, second: 5)
        for (a, b) in zip(frame.coordinates(of: corner), [3.0, -2, 5]) { XCTAssertEqual(a, b, accuracy: 1e-12) }
        for (a, b) in zip(frame.point(along: frame.length / 2), end) { XCTAssertEqual(a, b, accuracy: 1e-12) }
        XCTAssertNil(DICOMAxisFrame(from: start, to: start, toward: [0, 1, 0]))
        XCTAssertNil(DICOMAxisFrame(from: start, to: end, toward: [2, 1.5, 1]))
        XCTAssertNil(DICOMAxisFrame(from: [0, 0], to: end, toward: [0, 1, 0]))

        let first = try XCTUnwrap(DICOMImageGeometry(plane: XCTUnwrap(DICOMImagePlane(position: [-20, -20, -20], orientation: [1, 0, 0, 0, 1, 0])),
                                                    columns: 41, rows: 41, rowSpacing: 1, columnSpacing: 1, frameOfReferenceUID: "1.2.3"))
        var values = [Float](repeating: 0, count: 41 * 41 * 41)
        for s in 0..<41 { for r in 0..<41 { for c in 0..<41 {
            let q = frame.coordinates(of: [Double(c) - 20, Double(r) - 20, Double(s) - 20])
            values[(s * 41 + r) * 41 + c] = abs(q[0]) <= 10 && (q[1] * q[1] + q[2] * q[2]).squareRoot() <= 6 ? 100 : 0
        } } }
        let volume = DICOMVolume(first: first, depth: 41, sliceSpacing: 1, values: values)

        // Across the axis, from its end back to its start: rows along −second, columns along −first, the normal −axis.
        let across = try XCTUnwrap(frame.planes(row: frame.second.map { -$0 }, column: frame.first.map { -$0 },
                                                from: -frame.length / 2, to: frame.length / 2, count: 5, size: 30, pixelSpacing: 1,
                                                frameOfReferenceUID: "1.2.3"))
        XCTAssertEqual(across.count, 5)
        XCTAssertEqual(across.spacing, frame.length / 4, accuracy: 1e-12)
        XCTAssertEqual(across.first.columns, 31)
        XCTAssertEqual(across.first.frameOfReferenceUID, "1.2.3")
        for (a, b) in zip(across.first.plane.normal, frame.axis) { XCTAssertEqual(a, -b, accuracy: 1e-12) }
        // The first plane is centered on the end, the last on the start; the middle one cuts the tube as a disc on its center.
        for (index, point) in [(0, end), (4, start)] {
            let center = across.geometry(at: index).patientPosition(of: .init(column: 15, row: 15))
            for (a, b) in zip(center, point) { XCTAssertEqual(a, b, accuracy: 1e-9) }
        }
        let middle = volume.values(on: across.geometry(at: 2))
        XCTAssertEqual(middle.values[15 * 31 + 15], 100, accuracy: 1e-3)
        XCTAssertEqual(middle.values[15 * 31 + 15 + 4], 100, accuracy: 1e-3)
        XCTAssertEqual(middle.values[(15 + 4) * 31 + 15], 100, accuracy: 1e-3)
        XCTAssertEqual(middle.values[15 * 31 + 15 + 9], 0, accuracy: 1e-3)

        // Holding the axis, from one side to the other along `second`: the tube lies along the rows of the middle plane.
        let holding = try XCTUnwrap(frame.planes(row: frame.axis, column: frame.first.map { -$0 }, from: -4, to: 4, count: 3,
                                                 size: 30, pixelSpacing: 1))
        for (a, b) in zip(holding.first.plane.normal, frame.second) { XCTAssertEqual(a, -b, accuracy: 1e-12) }
        let band = volume.values(on: holding.geometry(at: 1))
        for column in [7, 15, 23] { XCTAssertEqual(band.values[15 * 31 + column], 100, accuracy: 1e-3) }
        XCTAssertEqual(band.values[(15 + 9) * 31 + 15], 0, accuracy: 1e-3)
        XCTAssertEqual(band.values[15 * 31 + 29], 0, accuracy: 1e-3)
        // The center of the first plane is the middle of the axis moved 4 mm toward `second`.
        let side = holding.geometry(at: 0).patientPosition(of: .init(column: 15, row: 15))
        for (a, b) in zip(frame.coordinates(of: side), [0.0, 0, 4]) { XCTAssertEqual(a, b, accuracy: 1e-9) }

        // One plane alone, at its distance; nothing for directions not orthogonal, distances out of order or no size.
        XCTAssertEqual(frame.planes(row: frame.first, column: frame.second, from: 2, to: 2, count: 1, size: 10, pixelSpacing: 2)?.count, 1)
        XCTAssertNil(frame.planes(row: frame.first, column: frame.first, from: 0, to: 1, count: 2, size: 10, pixelSpacing: 1))
        XCTAssertNil(frame.planes(row: frame.first, column: frame.second, from: 1, to: 0, count: 2, size: 10, pixelSpacing: 1))
        XCTAssertNil(frame.planes(row: frame.first, column: frame.second, from: 0, to: 1, count: 2, size: 0, pixelSpacing: 1))
    }

    func testSectionsAlongEachAxisAreTheVoxelsTheyCross() throws {
        // Given out of order: the volume follows the position, 3 mm apart.
        let volume = try volume([6, 0, 9, 3])
        XCTAssertEqual([volume.columns, volume.rows, volume.depth], [7, 5, 4])
        XCTAssertEqual(volume.sliceSpacing, 3, accuracy: 1e-12)
        for axis in DICOMVolume.Axis.allCases {
            for index in 0..<volume.count(along: axis) {
                let section = volume.section(axis, at: index)
                XCTAssertFalse(section.isInterpolated)
                XCTAssertEqual(volume.geometry(of: axis, at: index), section.geometry)
                for r in 0..<section.height {
                    for c in 0..<section.width {
                        let point = section.geometry.patientPosition(of: .init(column: Double(c), row: Double(r)))
                        let voxel = try XCTUnwrap(volume.voxel(at: point), "\(axis) \(index) \(c) \(r)")
                        XCTAssertEqual(section.values[r * section.width + c], expected(voxel), "\(axis) \(index) \(c) \(r)")
                    }
                }
            }
        }
        // Across the slices, the last slice at the top: the head up for an axial stack.
        let coronal = volume.section(.row, at: 2)
        XCTAssertEqual([coronal.width, coronal.height], [7, 4])
        XCTAssertEqual(coronal.values[0], 30200)
        XCTAssertEqual(coronal.geometry.plane.position, [-3, 0, 9])
        XCTAssertEqual(coronal.geometry.rowSpacing, 3)
        XCTAssertEqual(coronal.geometry.edgeLabels.top, "H")
        let sagittal = volume.section(.column, at: 4)
        XCTAssertEqual([sagittal.width, sagittal.height], [5, 4])
        XCTAssertEqual(sagittal.values[sagittal.width * 3 + 1], 104)
        XCTAssertEqual(sagittal.geometry.plane.position, [1, -4, 9])
        XCTAssertEqual([sagittal.geometry.edgeLabels.left, sagittal.geometry.edgeLabels.right], ["A", "P"])
    }

    /// A thick section is exactly the maximum, the minimum or the mean of the voxels it crosses (MIP, MinIP).
    func testThickSectionsProjectTheVoxelsTheyCross() throws {
        let columns = self.columns, rows = self.rows, depth = 12
        var values = [Float](repeating: 0, count: columns * rows * depth)
        var seed: UInt64 = 42
        for at in values.indices {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            values[at] = Float((seed >> 33) % 4000) - 1000
        }
        let volume = DICOMVolume(first: geometry(z: 0), depth: depth, sliceSpacing: 2, values: values)
        // 10 mm of slices 2 mm apart: five slices around the sixth, slices 3 to 7.
        XCTAssertEqual(volume.slabRange(along: .slice, at: 5, count: 5), 3...7)
        XCTAssertEqual(volume.slabRange(along: .slice, at: 0, count: 5), 0...2)
        XCTAssertEqual(volume.slabRange(along: .slice, at: 11, count: 4), 10...11)
        for projection in DICOMVolume.Projection.allCases {
            func expected(_ crossed: [Float]) -> Float {
                switch projection {
                case .maximum: crossed.max()!
                case .minimum: crossed.min()!
                case .average: crossed.reduce(0, +) / Float(crossed.count)
                }
            }
            let slice = volume.slab(.slice, at: 5, count: 5, projection: projection)
            for row in 0..<rows {
                for column in 0..<columns {
                    let crossed = (3...7).map { volume.value(column: column, row: row, slice: $0) }
                    XCTAssertEqual(slice.values[row * columns + column], expected(crossed), accuracy: 0.001)
                }
            }
            // Across the slices, as stored: one row a slice, from the last; rows 1 to 3 crossed.
            let across = volume.slab(.row, at: 2, count: 3, projection: projection)
            XCTAssertEqual(across.width, columns)
            XCTAssertEqual(across.height, depth)
            for line in 0..<depth {
                for column in 0..<columns {
                    let crossed = (1...3).map { volume.value(column: column, row: $0, slice: depth - 1 - line) }
                    XCTAssertEqual(across.values[line * columns + column], expected(crossed), accuracy: 0.001)
                }
            }
            let side = volume.slab(.column, at: 4, count: 2, projection: projection)
            XCTAssertEqual(side.width, rows)
            let crossed = (4...5).map { volume.value(column: $0, row: 3, slice: depth - 1) }
            XCTAssertEqual(side.values[3], expected(crossed), accuracy: 0.001)
        }
        // One section thick: the section itself; its geometry is that of the section at its middle.
        XCTAssertEqual(volume.slab(.row, at: 2, count: 1, projection: .maximum).values, volume.section(.row, at: 2).values)
        XCTAssertEqual(volume.slab(.slice, at: 5, count: 5, projection: .maximum).geometry.plane.position,
                       volume.geometry(of: .slice, at: 5).plane.position)
        // Interpolated between the slices after the projection.
        let isotropic = volume.slab(.row, at: 2, count: 3, projection: .maximum, isotropic: true)
        XCTAssertTrue(isotropic.isInterpolated)
        XCTAssertEqual(isotropic.height, volume.section(.row, at: 2, isotropic: true).height)
    }

    func testIsotropicSectionsInterpolateBetweenSlices() throws {
        let volume = try volume([0, 3, 6, 9])
        // Columns 1 mm apart: 9 mm across the slices make 10 rows.
        let section = volume.section(.row, at: 0, isotropic: true)
        XCTAssertTrue(section.isInterpolated)
        XCTAssertEqual(section.height, 10)
        XCTAssertEqual(section.geometry.rowSpacing, 1)
        // Row 1 is 1 mm below the last slice: two thirds of slice 3, one third of slice 2.
        XCTAssertEqual(section.values[section.width * 1], Float(30000) - 10000 / 3, accuracy: 0.01)
        XCTAssertEqual(section.values[section.width * 9], 0)
        // Rows 2 mm apart: interpolated every 2 mm, 9 mm give 5 rows.
        XCTAssertEqual(volume.section(.column, at: 0, isotropic: true).height, 5)
        // Rows 3 mm apart, as the slices: nothing to interpolate.
        let even = DICOMVolume(first: geometry(z: 0), depth: 2, sliceSpacing: 2, values: [Float](repeating: 1, count: 70))
        XCTAssertFalse(even.section(.column, at: 0, isotropic: true).isInterpolated)
    }

    func testStacksThatAreNotRegularAreRefusedWithTheirReason() throws {
        XCTAssertThrowsError(try volume([0])) {
            XCTAssertEqual($0 as? DICOMVolume.Refusal, .tooFewSlices(1))
        }
        XCTAssertThrowsError(try volume([0, 3, 7])) {
            XCTAssertEqual($0 as? DICOMVolume.Refusal, .notAStack([.irregularSpacing(smallest: 3, largest: 4)]))
            XCTAssertTrue(String(describing: $0).contains("gaps from 3.000 to 4.000 mm"))
        }
        XCTAssertThrowsError(try volume([0, 3, 3])) {
            guard case .notAStack(let issues)? = $0 as? DICOMVolume.Refusal else { return XCTFail("\($0)") }
            XCTAssertTrue(issues.contains(.duplicatePositions(count: 1)))
        }
        XCTAssertThrowsError(try volume([0, 3, 6]) { index, z in
            index == 1 ? self.geometry(z: z, orientation: [0, 1, 0, 0, 0, -1]) : self.geometry(z: z)
        }) {
            guard case .notAStack(let issues)? = $0 as? DICOMVolume.Refusal else { return XCTFail("\($0)") }
            XCTAssertTrue(issues.contains(.mixedOrientations(count: 1)))
        }
        // A gantry tilt: each slice 1 mm further along x.
        XCTAssertThrowsError(try volume([0, 3, 6]) { index, z in self.geometry(z: z, x: -3 + Double(index)) }) {
            guard case .sheared(let degrees)? = $0 as? DICOMVolume.Refusal else { return XCTFail("\($0)") }
            XCTAssertEqual(degrees, atan(1.0 / 3) * 180 / .pi, accuracy: 1e-9)
        }
        XCTAssertThrowsError(try volume([0, 3, 6], maximumBytes: 100)) {
            XCTAssertEqual($0 as? DICOMVolume.Refusal, .tooLarge(bytes: 7 * 5 * 3 * 4, limit: 100))
        }
    }

    func testFiveHundredSlicesFitTheDefaultLimit() {
        // 500 slices of 512 × 512, four bytes a value: 500 MiB, under 1 GiB.
        XCTAssertEqual(DICOMVolume.byteCount(columns: 512, rows: 512, depth: 500), 500 << 20)
        XCTAssertLessThan(DICOMVolume.byteCount(columns: 512, rows: 512, depth: 500), 1 << 30)
    }
}
