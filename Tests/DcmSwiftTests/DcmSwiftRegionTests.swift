import Foundation
import XCTest
@testable import DcmSwift

/// Regions of the patient and the values under them: segments (PS3.3
/// C.8.20) and ROIs filled slice by slice (PS3.3 C.8.8.6).
final class DcmSwiftRegionTests: XCTestCase {
    func testStatisticsOfThePopulation() {
        let even = DICOMRegionStatistics([4, 1, 3, 2], outside: 2)
        XCTAssertEqual(even.count, 4)
        XCTAssertEqual(even.outside, 2)
        XCTAssertEqual(even.mean, 2.5)
        XCTAssertEqual(even.standardDeviation, (1.25).squareRoot(), accuracy: 1e-12)
        XCTAssertEqual([even.minimum, even.maximum, even.median], [1, 4, 2.5])
        XCTAssertEqual(DICOMRegionStatistics([7, 1, 100]).median, 7)
        let none = DICOMRegionStatistics([])
        XCTAssertEqual(none.count, 0)
        XCTAssertTrue(none.mean.isNaN && none.median.isNaN)
    }

    private func square(_ low: Double, _ high: Double, z: Double) -> DICOMRTStructureSet.Contour {
        .init(geometricType: "CLOSED_PLANAR", points: [(low, low, z), (high, low, z), (high, high, z), (low, high, z)],
              referencedSOPInstanceUIDs: [])
    }

    private func roi(_ contours: [DICOMRTStructureSet.Contour]) -> DICOMRTStructureSet.ROI {
        .init(number: 1, name: "Box", description: nil, frameOfReferenceUID: nil, generationAlgorithm: nil, color: nil,
              interpretedType: nil, contours: contours)
    }

    /// 40 × 40 voxels of 1 mm on slices 2 mm apart from the origin, each worth its x plus 100 times its slice.
    private func volume(depth: Int = 3) throws -> DICOMVolume {
        let first = try XCTUnwrap(DICOMImageGeometry(plane: XCTUnwrap(DICOMImagePlane(position: [0, 0, 0], orientation: [1, 0, 0, 0, 1, 0])),
                                                     columns: 40, rows: 40, rowSpacing: 1, columnSpacing: 1))
        var values: [Float] = []
        for slice in 0..<depth { for _ in 0..<40 { for column in 0..<40 { values.append(Float(column + 100 * slice)) } } }
        return DICOMVolume(first: first, depth: depth, sliceSpacing: 2, values: values)
    }

    private func mask(_ columns: Int, _ rows: Int, _ inside: (Int, Int) -> Bool) -> [Bool] {
        (0..<columns * rows).map { inside($0 % columns, $0 / columns) }
    }

    func testAShapeBetweenTwoPlanes() {
        // The edge is half a pixel from the pixels on each side of it.
        let small = mask(10, 10) { (4...5).contains($0) && (4...5).contains($1) }
        let distances = DICOMShapeInterpolation.distances(of: small, columns: 10, rows: 10)
        XCTAssertEqual([distances[4 * 10 + 4], distances[4 * 10 + 3], distances[4 * 10 + 2]], [0.5, -0.5, -1.5])
        // Between a square of 2 and one of 6 around it: one of 4.
        let large = mask(10, 10) { (2...7).contains($0) && (2...7).contains($1) }
        let between = DICOMShapeInterpolation.masks(between: small, and: large, columns: 10, rows: 10, count: 1)
        XCTAssertEqual(between, [mask(10, 10) { (3...6).contains($0) && (3...6).contains($1) }])
        // Three planes between them grow from the first to the second.
        let three = DICOMShapeInterpolation.masks(between: small, and: large, columns: 10, rows: 10, count: 3).map { $0.filter { $0 }.count }
        XCTAssertEqual(three.count, 3)
        XCTAssertTrue(three[0] >= 4 && three[0] <= three[1] && three[1] <= three[2] && three[2] <= 36)
        // A square that moves without touching where it was: found half way, whole.
        let left = mask(12, 6) { (1...3).contains($0) && (1...3).contains($1) }
        let right = mask(12, 6) { (7...9).contains($0) && (1...3).contains($1) }
        XCTAssertEqual(DICOMShapeInterpolation.masks(between: left, and: right, columns: 12, rows: 6, count: 1),
                       [mask(12, 6) { (4...6).contains($0) && (1...3).contains($1) }])
        // Discs of radius 4 and 8: half way, a disc of radius 6, within the pixels of its edge.
        func disc(_ radius: Double) -> [Bool] { mask(24, 24) { hypot(Double($0) - 11.5, Double($1) - 11.5) <= radius } }
        let middle = DICOMShapeInterpolation.masks(between: disc(4), and: disc(8), columns: 24, rows: 24, count: 1)[0]
        XCTAssertEqual(Double(middle.filter { $0 }.count), Double.pi * 36, accuracy: 14)
        // No shape from an empty mask, nor from masks of another size.
        XCTAssertTrue(DICOMShapeInterpolation.masks(between: small, and: mask(10, 10) { _, _ in false }, columns: 10, rows: 10, count: 1).isEmpty)
        XCTAssertTrue(DICOMShapeInterpolation.masks(between: small, and: left, columns: 10, rows: 10, count: 1).isEmpty)
    }

    /// The voxels of an ellipsoid on a grid, and its contours on the slice, the row and the column through its center.
    private func ellipsoid(_ grid: (columns: Int, rows: Int, depth: Int), center: (Double, Double, Double), radii: (Double, Double, Double))
        -> (voxels: [Bool], contours: [DICOMShapeInterpolation.Contour]) {
        func inside(_ column: Int, _ row: Int, _ slice: Int) -> Bool {
            let x = (Double(column) - center.0) / radii.0, y = (Double(row) - center.1) / radii.1, z = (Double(slice) - center.2) / radii.2
            return x * x + y * y + z * z <= 1
        }
        var voxels: [Bool] = []
        for slice in 0..<grid.depth { for row in 0..<grid.rows { for column in 0..<grid.columns { voxels.append(inside(column, row, slice)) } } }
        let (column, row, slice) = (Int(center.0), Int(center.1), Int(center.2))
        return (voxels, [
            .init(axis: .slice, index: slice, mask: mask(grid.columns, grid.rows) { inside($0, $1, slice) }),
            .init(axis: .row, index: row, mask: mask(grid.columns, grid.depth) { inside($0, row, $1) }),
            .init(axis: .column, index: column, mask: mask(grid.rows, grid.depth) { inside(column, $0, $1) }),
        ])
    }

    func testAVolumeFromContoursInItsThreeDirections() throws {
        // A sphere sketched by its contour on the slice, the row and the column through its center; its radius, as
        // a drawn one, is not a whole number of voxels.
        let sphere = ellipsoid((40, 40, 40), center: (20, 20, 20), radii: (11.6, 11.6, 11.6))
        let made = try XCTUnwrap(DICOMShapeInterpolation.volume(from: sphere.contours, columns: 40, rows: 40, depth: 40))
        let expected = sphere.voxels.filter { $0 }.count
        XCTAssertEqual(Double(made.count), Double(expected), accuracy: Double(expected) * 0.05)
        // Most of its voxels are those of the sphere.
        let shared = zip(made.voxels, sphere.voxels).filter { $0 && $1 }.count
        XCTAssertGreaterThan(2 * Double(shared) / Double(made.count + expected), 0.97)
        // The planes drawn are kept exactly.
        func plane(_ voxels: [Bool], _ contour: DICOMShapeInterpolation.Contour, _ grid: (Int, Int, Int)) -> [Bool] {
            let size = DICOMShapeInterpolation.size(across: contour.axis, columns: grid.0, rows: grid.1, depth: grid.2)
            return (0..<size.width * size.height).map { pixel in
                let a = pixel % size.width, b = pixel / size.width
                let (column, row, slice) = switch contour.axis {
                case .slice: (a, b, contour.index)
                case .row: (a, contour.index, b)
                case .column: (contour.index, a, b)
                }
                return voxels[(slice * grid.1 + row) * grid.0 + column]
            }
        }
        for contour in sphere.contours { XCTAssertEqual(plane(made.voxels, contour, (40, 40, 40)), contour.mask) }

        // An ellipsoid stretched unevenly along the three axes of a grid that is not a cube.
        let long = ellipsoid((40, 36, 20), center: (20, 18, 10), radii: (14.3, 9.4, 6.6))
        let stretched = try XCTUnwrap(DICOMShapeInterpolation.volume(from: long.contours, columns: 40, rows: 36, depth: 20))
        let longCount = long.voxels.filter { $0 }.count
        XCTAssertEqual(Double(stretched.count), Double(longCount), accuracy: Double(longCount) * 0.08)
        for contour in long.contours { XCTAssertEqual(plane(stretched.voxels, contour, (40, 36, 20)), contour.mask) }

        // Slices drawn alone: the interpolation between each two of them, nothing beyond them.
        let small = mask(12, 10) { (4...6).contains($0) && (3...5).contains($1) }, large = mask(12, 10) { (1...9).contains($0) && (1...8).contains($1) }
        let axial = try XCTUnwrap(DICOMShapeInterpolation.volume(from: [.init(axis: .slice, index: 2, mask: small), .init(axis: .slice, index: 6, mask: large)],
                                                               columns: 12, rows: 10, depth: 9))
        let between = DICOMShapeInterpolation.masks(between: small, and: large, columns: 12, rows: 10, count: 3)
        let slices = (0..<9).map { Array(axial.voxels[$0 * 120..<($0 + 1) * 120]) }
        let empty = [Bool](repeating: false, count: 120)
        XCTAssertEqual(slices, [empty, empty, small] + between + [large, empty, empty])

        // A plane drawn twice is the later; another size, outside the grid or empty, left out; where two planes
        // drawn disagree, the later prevails.
        let row = DICOMShapeInterpolation.Contour(axis: .row, index: 4, mask: mask(12, 9) { _, _ in true })
        let crossed = try XCTUnwrap(DICOMShapeInterpolation.volume(from: [
            .init(axis: .slice, index: 2, mask: large), .init(axis: .slice, index: 2, mask: small),
            .init(axis: .slice, index: 3, mask: [true]), .init(axis: .slice, index: 9, mask: small),
            .init(axis: .column, index: 1, mask: mask(10, 9) { _, _ in false }), row,
        ], columns: 12, rows: 10, depth: 9))
        XCTAssertTrue(crossed.voxels[(2 * 10 + 4) * 12 + 0])
        XCTAssertFalse(crossed.voxels[(2 * 10 + 3) * 12 + 1])
        let nothing = try XCTUnwrap(DICOMShapeInterpolation.volume(from: [], columns: 3, rows: 3, depth: 3))
        XCTAssertEqual(nothing.count, 0)
        XCTAssertNil(DICOMShapeInterpolation.volume(from: [], columns: 0, rows: 3, depth: 3))
    }

    func testVoxelsReachedFromASeed() throws {
        // 8 × 8 × 4 voxels worth 0, a box of 3 × 2 × 2 worth 100 and, apart from it, a voxel worth 100.
        let first = try XCTUnwrap(DICOMImageGeometry(plane: XCTUnwrap(DICOMImagePlane(position: [0, 0, 0], orientation: [1, 0, 0, 0, 1, 0])),
                                                     columns: 8, rows: 8, rowSpacing: 1, columnSpacing: 1))
        var values = [Float](repeating: 0, count: 8 * 8 * 4)
        for slice in 1...2 { for row in 3...4 { for column in 2...4 { values[(slice * 8 + row) * 8 + column] = 100 + Float(column) } } }
        values[(3 * 8 + 7) * 8 + 7] = 100
        let volume = DICOMVolume(first: first, depth: 4, sliceSpacing: 2, values: values)
        let box = try XCTUnwrap(volume.connected(from: (3, 3, 1), tolerance: 5, limit: 1000))
        XCTAssertEqual(box.count, 12)
        XCTAssertFalse(box.isLimited)
        XCTAssertEqual(box.slices, [1: [26, 27, 28, 34, 35, 36], 2: [26, 27, 28, 34, 35, 36]])
        // As a region: 12 voxels of 1 × 1 × 2 mm, of the values of the volume.
        let region = volume.region(slices: box.slices)
        XCTAssertEqual(region.volume, 0.024, accuracy: 1e-12)
        XCTAssertEqual(volume.statistics(in: region).mean, 103, accuracy: 1e-6)
        // A tolerance too small for the neighbors on each side.
        XCTAssertEqual(volume.connected(from: (3, 3, 1), tolerance: 0.5, limit: 1000)?.count, 4)
        // Stopped at its limit, and said so; within a box, its voxels only.
        let limited = try XCTUnwrap(volume.connected(from: (0, 0, 0), tolerance: 1, limit: 50))
        XCTAssertEqual(limited.count, 50)
        XCTAssertTrue(limited.isLimited)
        XCTAssertEqual(volume.connected(from: (3, 3, 1), tolerance: 5, limit: 1000, slices: 1...1)?.count, 6)
        // A threshold takes the voxels of an interval wherever they are: the box and the voxel apart; within a box, its own.
        XCTAssertEqual(volume.voxels(in: 100...104), [1: [26, 27, 28, 34, 35, 36], 2: [26, 27, 28, 34, 35, 36], 3: [63]])
        XCTAssertEqual(volume.voxels(in: 103...104), [1: [27, 28, 35, 36], 2: [27, 28, 35, 36]])
        XCTAssertEqual(volume.voxels(in: 100...104, columns: 3...7, rows: 4...7, slices: 2...9), [2: [35, 36], 3: [63]])
        XCTAssertEqual(volume.voxels(in: 0...0).values.reduce(0) { $0 + $1.count }, 8 * 8 * 4 - 13)
        XCTAssertTrue(volume.voxels(in: 200...300).isEmpty)
        XCTAssertTrue(volume.voxels(in: 100...104, slices: 4...6).isEmpty)
        // No seed outside the volume or the box.
        XCTAssertNil(volume.connected(from: (8, 0, 0), tolerance: 1, limit: 10))
        XCTAssertNil(volume.connected(from: (3, 3, 1), tolerance: 5, limit: 10, slices: 2...3))
    }

    func testAMaskOfVoxelsCleaned() throws {
        // A cube of 4 × 4 × 4 voxels in a grid of 10 × 10 × 8, away from its edges.
        func mask(_ inside: (Int, Int, Int) -> Bool) throws -> DICOMVoxelMask {
            try XCTUnwrap(DICOMVoxelMask(columns: 10, rows: 10, depth: 8, voxels: (0..<800).map { inside($0 % 10, $0 / 10 % 10, $0 / 100) }))
        }
        let cube = try mask { (3...6).contains($0) && (3...6).contains($1) && (2...5).contains($2) }
        XCTAssertEqual(cube.count, 64)
        XCTAssertEqual(cube.slices.keys.sorted(), [2, 3, 4, 5])
        XCTAssertEqual(DICOMVoxelMask(columns: 10, rows: 10, depth: 8, slices: cube.slices), cube)
        // Grown by a voxel on each face, not at the edges and corners: 64 + 6 × 16; shrunk back, the cube.
        XCTAssertEqual(cube.dilated().count, 64 + 96)
        XCTAssertEqual(cube.dilated().eroded(), cube)
        // Shrunk: 2 × 2 × 2; grown back, the cube less its edges.
        XCTAssertEqual(cube.eroded().count, 8)
        XCTAssertEqual(cube.eroded().dilated().count, 8 + 24)
        // A mask that fills its grid is not shrunk by its edges.
        let whole = try mask { _, _, _ in true }
        XCTAssertEqual(whole.eroded(), whole)
        // A hole in a slice is filled; a notch open to the outside is not.
        let holed = try mask { (3...6).contains($0) && (3...6).contains($1) && (2...5).contains($2) && !($0 == 4 && $1 == 4 && $2 == 3) && !($0 == 3 && $1 == 5 && $2 == 4) }
        XCTAssertEqual(holed.count, 62)
        XCTAssertEqual(holed.filled().count, 63)
        XCTAssertFalse(holed.filled().voxels[(4 * 10 + 5) * 10 + 3])
        // The largest part: the cube, without a voxel apart nor one that touches it by a corner only.
        let scattered = try mask { ((3...6).contains($0) && (3...6).contains($1) && (2...5).contains($2)) || ($0 == 0 && $1 == 0 && $2 == 7) || ($0 == 7 && $1 == 7 && $2 == 6) }
        XCTAssertEqual(scattered.count, 66)
        XCTAssertEqual(scattered.largestComponent(), cube)
        // Smoothed: the end of what sticks out by two voxels goes, a voxel missing inside comes back.
        let rough = try mask { ((3...6).contains($0) && (3...6).contains($1) && (2...5).contains($2) && !($0 == 4 && $1 == 4 && $2 == 3)) || ($0 == 7 && $1 == 4 && $2 == 3) || ($0 == 8 && $1 == 4 && $2 == 3) }
        let smooth = rough.smoothed()
        XCTAssertTrue(smooth.voxels[(3 * 10 + 4) * 10 + 4])
        XCTAssertFalse(smooth.voxels[(3 * 10 + 4) * 10 + 8])
        // No mask of another size than its grid; an empty one stays empty.
        XCTAssertNil(DICOMVoxelMask(columns: 10, rows: 10, depth: 8, voxels: [true]))
        let empty = try mask { _, _, _ in false }
        XCTAssertEqual(empty.dilated().count + empty.filled().count + empty.largestComponent().count + empty.smoothed().count, 0)
    }

    func testAnROIFilledOnTheSlicesOfAVolume() throws {
        let volume = try volume()
        // A box from 9.5 to 29.5 mm on three planes: the voxels 10 to 29, 400 a slice.
        let box = roi([0, 2, 4].map { square(9.5, 29.5, z: $0) })
        let region = try box.region(on: volume)
        XCTAssertEqual(region.planes.count, 3)
        XCTAssertEqual(region.voxelCount, 1200)
        XCTAssertEqual(region.thicknessSource, .grid)
        XCTAssertEqual(region.volume, 2.4, accuracy: 1e-9)
        XCTAssertEqual(region.planes[0].pixels.first, 10 * 40 + 10)
        XCTAssertTrue(volume.holds(region.planes[1].geometry))
        let statistics = volume.statistics(in: region)
        XCTAssertEqual(statistics.count, 1200)
        XCTAssertEqual(statistics.outside, 0)
        XCTAssertEqual(statistics.mean, 19.5 + 100, accuracy: 1e-6)
        XCTAssertEqual([statistics.minimum, statistics.maximum], [10, 229])
        XCTAssertEqual(statistics.median, 119.5, accuracy: 1e-6)

        // A contour within another is a hole: 5 × 5 voxels less on each plane.
        let hollow = roi([0, 2, 4].flatMap { [square(9.5, 29.5, z: $0), square(14.5, 19.5, z: $0)] })
        XCTAssertEqual(try hollow.region(on: volume).voxelCount, 1200 - 75)

        // Contours every 4 mm: the slice between two takes the nearest, none beyond half their distance.
        let sparse = roi([0, 4].map { square(9.5, 29.5, z: $0) })
        XCTAssertEqual(try sparse.region(on: try self.volume(depth: 6)).planes.map { $0.geometry.plane.position[2] }, [0, 2, 4, 6])

        // Contours beside the grid, on any side, or far beyond it: no voxel, and no fault.
        for (low, high) in [(100.0, 120.0), (-50.0, -20.0), (1e12, 2e12)] {
            XCTAssertEqual(try roi([0, 2, 4].map { square(low, high, z: $0) }).region(on: volume).voxelCount, 0)
        }
        // Contours across the edge of the grid: the voxels inside both.
        XCTAssertEqual(try roi([square(29.5, 80, z: 0)]).region(on: volume).voxelCount, 100)

        // One plane of contours on a thicker grid: the slices within half the thickness of the grid.
        XCTAssertEqual(try roi([square(9.5, 29.5, z: 2)]).region(on: volume).planes.map { $0.geometry.plane.position[2] }, [2])
    }

    func testAnROIIsRefusedWithItsReason() throws {
        let volume = try volume()
        let open = DICOMRTStructureSet.Contour(geometricType: "OPEN_PLANAR", points: [(0, 0, 0), (1, 0, 0), (1, 1, 0)], referencedSOPInstanceUIDs: [])
        XCTAssertThrowsError(try roi([open]).region(on: volume)) { XCTAssertEqual($0 as? DICOMRegion.Refusal, .noClosedContour) }
        let tilted = DICOMRTStructureSet.Contour(geometricType: "CLOSED_PLANAR", points: [(0, 0, 0), (10, 0, 5), (10, 10, 5), (0, 10, 0)],
                                                 referencedSOPInstanceUIDs: [])
        XCTAssertThrowsError(try roi([tilted]).region(on: volume)) { XCTAssertEqual($0 as? DICOMRegion.Refusal, .contourNotAxial) }
        let coronal = try XCTUnwrap(DICOMImageGeometry(plane: XCTUnwrap(DICOMImagePlane(position: [0, 0, 0], orientation: [1, 0, 0, 0, 0, -1])),
                                                       columns: 8, rows: 8, rowSpacing: 1, columnSpacing: 1))
        XCTAssertThrowsError(try roi([square(1, 5, z: 0)]).region(on: [coronal], thickness: 1)) {
            XCTAssertEqual($0 as? DICOMRegion.Refusal, .gridNotAxial)
        }
        XCTAssertFalse(volume.holds(try XCTUnwrap(DICOMImageGeometry(
            plane: XCTUnwrap(DICOMImagePlane(position: [0.5, 0, 0], orientation: [1, 0, 0, 0, 1, 0])),
            columns: 8, rows: 8, rowSpacing: 1, columnSpacing: 1))))
    }

    func testASegmentOnItsFramesAndTheValuesUnderIt() throws {
        // Three slices of 3 × 3 pixels of 0.5 mm, 2 mm apart.
        let images: [DataSet] = (0..<3).map { index in
            let builder = DICOMDataSetBuilder()
            builder.set("SOPClassUID", "1.2.840.10008.5.1.4.1.1.2")
            builder.set("SOPInstanceUID", "1.2.826.0.1.3680043.10.2.\(index + 1)")
            builder.set("SeriesInstanceUID", "1.2.826.0.1.3680043.10.2")
            builder.set("StudyInstanceUID", "1.2.826.0.1.3680043.10.1")
            builder.set("FrameOfReferenceUID", "1.2.826.0.1.3680043.10.3")
            builder.set("PatientName", "Doe^Jane")
            builder.set("Rows", UInt16(3), vr: .US)
            builder.set("Columns", UInt16(3), vr: .US)
            builder.set("PixelSpacing", ["0.5", "0.5"])
            builder.set("ImageOrientationPatient", ["1", "0", "0", "0", "1", "0"])
            builder.set("ImagePositionPatient", ["0", "0", String(index * 2)])
            return builder.finish()
        }
        let cross: [Bool] = [false, true, false, true, true, true, false, true, false]
        let corner: [Bool] = [true, false, false, false, false, false, false, false, true]
        let code = DICOMCode("85756007", scheme: "SCT", meaning: "Tissue")
        let dataSet = try DICOMSegmentation.binary(sources: images,
                                                   segments: [.init(label: "cross", category: code, type: code),
                                                              .init(label: "corner", category: code, type: code)],
                                                   masks: [[cross, nil, cross], [nil, corner, nil]])
        let segmentation = try XCTUnwrap(DICOMSegmentation(dataSet: dataSet))
        let region = try segmentation.region(segment: 1)
        XCTAssertEqual(region.planes.map { $0.geometry.plane.position[2] }, [0, 4])
        XCTAssertEqual(region.planes[0].pixels, [1, 3, 4, 5, 7])
        XCTAssertEqual(region.voxelCount, 10)
        // 10 voxels of 0.5 × 0.5 × 2 mm.
        XCTAssertEqual(region.thickness, 2)
        XCTAssertEqual(region.volume, 0.005, accuracy: 1e-12)
        XCTAssertEqual(try segmentation.region(segment: 2).voxelCount, 2)
        XCTAssertThrowsError(try segmentation.region(segment: 3)) { XCTAssertEqual($0 as? DICOMRegion.Refusal, .unknownSegment(3)) }

        // The series under it: each voxel worth its index in its slice plus 10 times the slice.
        let first = try XCTUnwrap(DICOMImageGeometry(dataset: images[0]))
        let volume = DICOMVolume(first: first, depth: 3, sliceSpacing: 2,
                                 values: (0..<3).flatMap { slice in (0..<9).map { Float($0 + 10 * slice) } })
        XCTAssertTrue(volume.holds(region.planes[1].geometry))
        let statistics = volume.statistics(in: region)
        XCTAssertEqual(statistics.count, 10)
        XCTAssertEqual(statistics.mean, 14, accuracy: 1e-6)
        XCTAssertEqual([statistics.minimum, statistics.maximum], [1, 27])
        // A volume of the first two slices only: the frame at z = 4 is outside.
        let short = DICOMVolume(first: first, depth: 2, sliceSpacing: 2, values: [Float](repeating: 1, count: 18))
        XCTAssertEqual(short.statistics(in: region).outside, 5)
    }
}
