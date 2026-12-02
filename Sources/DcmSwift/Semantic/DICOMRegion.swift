//
//  DICOMRegion.swift
//  DcmSwift
//
//  A region of the patient as the voxels of a grid it covers: a segment of
//  a Segmentation on its own frames (PS3.3 C.8.20), an ROI of an RT
//  Structure Set filled slice by slice on the planes of a series or of a
//  dose grid (PS3.3 C.8.8.6). Its volume is the voxels counted; the values
//  of a series and the dose are read under it.
//

import Foundation

/// The voxels of a grid a region covers, plane by plane.
public struct DICOMRegion: Sendable {
    /// The pixels of a plane inside the region.
    public struct Plane: Sendable {
        public let geometry: DICOMImageGeometry
        /// Each as `row × columns + column`, in order.
        public let pixels: [Int]

        public init(geometry: DICOMImageGeometry, pixels: [Int]) {
            self.geometry = geometry
            self.pixels = pixels
        }
    }

    /// Where the thickness of a voxel comes from.
    public enum Thickness: Sendable, Equatable {
        /// Spacing Between Slices (0018,0088) of the Pixel Measures.
        case spacingBetweenSlices
        /// The smallest distance between the positions of two frames.
        case framePositions
        /// Slice Thickness (0018,0050): the frames may overlap or leave gaps.
        case sliceThickness
        /// The distance between the planes of the grid the region is filled on.
        case grid
    }

    /// Why a region is not made.
    public enum Refusal: Error, Equatable, Sendable, CustomStringConvertible {
        /// The segmentation holds no segment of that number.
        case unknownSegment(Int)
        /// A frame of the segment lacks its plane or its Pixel Spacing.
        case missingGeometry(frame: Int)
        /// Neither Spacing Between Slices, nor two frame positions, nor Slice Thickness.
        case unknownThickness
        /// The ROI has no CLOSED_PLANAR contour to fill.
        case noClosedContour
        /// A contour of the ROI is not in an axial plane.
        case contourNotAxial
        /// The planes to fill are not axial as the contours are.
        case gridNotAxial

        public var description: String {
            switch self {
            case .unknownSegment(let number): "the segmentation holds no segment \(number)"
            case .missingGeometry(let frame): "frame \(frame + 1) lacks its plane position, orientation, or Pixel Spacing"
            case .unknownThickness: "the frames give neither Spacing Between Slices, nor two positions, nor Slice Thickness"
            case .noClosedContour: "the ROI has no CLOSED_PLANAR contour"
            case .contourNotAxial: "a contour of the ROI is not in an axial plane"
            case .gridNotAxial: "the planes are not axial as the contours are"
            }
        }
    }

    /// The planes with a pixel inside, in the order given.
    public let planes: [Plane]
    /// The thickness of a voxel, in millimeters, and where it comes from.
    public let thickness: Double
    public let thicknessSource: Thickness

    public init(planes: [Plane], thickness: Double, thicknessSource: Thickness) {
        self.planes = planes.filter { !$0.pixels.isEmpty }
        self.thickness = thickness
        self.thicknessSource = thicknessSource
    }

    /// The voxels inside.
    public var voxelCount: Int { planes.reduce(0) { $0 + $1.pixels.count } }

    /// The voxels counted, each worth its spacings by the thickness, in cm³.
    public var volume: Double {
        planes.reduce(0) { $0 + Double($1.pixels.count) * $1.geometry.rowSpacing * $1.geometry.columnSpacing } * thickness / 1000
    }

    /// The statistics of values read under the region.
    ///
    /// - Parameter values: the values at the centers of the pixels of a
    ///   plane, row by row; nan where there is none.
    public func statistics(_ values: (DICOMImageGeometry) -> [Float]) -> DICOMRegionStatistics {
        var found: [Float] = []
        found.reserveCapacity(voxelCount)
        var missing = 0
        for plane in planes {
            let all = values(plane.geometry)
            for pixel in plane.pixels {
                if all.indices.contains(pixel), !all[pixel].isNaN { found.append(all[pixel]) } else { missing += 1 }
            }
        }
        return DICOMRegionStatistics(found, outside: missing)
    }
}

/// The values under a region.
public struct DICOMRegionStatistics: Sendable, Equatable {
    /// The voxels of the region with a value.
    public let count: Int
    /// Those without: outside the volume or the grid read.
    public let outside: Int
    public let mean: Double
    /// Of the population: the voxels are all of the region, not a sample of it.
    public let standardDeviation: Double
    public let minimum: Double
    public let maximum: Double
    /// The middle value; the mean of the two around the middle of an even count.
    public let median: Double

    /// Nan for each of them without a value.
    public init(_ values: [Float], outside: Int = 0) {
        count = values.count
        self.outside = outside
        guard !values.isEmpty else {
            mean = .nan; standardDeviation = .nan; minimum = .nan; maximum = .nan; median = .nan
            return
        }
        let sorted = values.sorted()
        var sum = 0.0
        for value in sorted { sum += Double(value) }
        let mean = sum / Double(sorted.count)
        var squares = 0.0
        for value in sorted { squares += (Double(value) - mean) * (Double(value) - mean) }
        self.mean = mean
        standardDeviation = (squares / Double(sorted.count)).squareRoot()
        minimum = Double(sorted[0])
        maximum = Double(sorted[sorted.count - 1])
        let middle = sorted.count / 2
        median = sorted.count % 2 == 1 ? Double(sorted[middle]) : (Double(sorted[middle - 1]) + Double(sorted[middle])) / 2
    }
}

extension DICOMSegmentation {
    /// The plane, size and spacing of a frame, from its functional groups.
    public func geometry(frame: Int) -> DICOMImageGeometry? {
        DICOMImageGeometry(dataset: dataSet, frame: frame)
    }

    /// The voxels of a segment, on the frames of the segmentation: a pixel
    /// of a BINARY frame set, of a LABELMAP frame worth the segment number,
    /// of a FRACTIONAL frame worth at least half the Maximum Fractional
    /// Value. A voxel is as thick as Spacing Between Slices says, else as
    /// the smallest distance between two frame positions, else as Slice
    /// Thickness.
    public func region(segment number: Int) throws -> DICOMRegion {
        guard segments.contains(where: { $0.number == number }) else { throw DICOMRegion.Refusal.unknownSegment(number) }
        let indices = frames.indices.filter { frames[$0].segmentNumber == number || type == .labelMap }
        var planes: [DICOMRegion.Plane] = []
        let threshold = type == .fractional ? max(1, ((maximumFractionalValue ?? 255) + 1) / 2) : 1
        for index in indices {
            guard let geometry = geometry(frame: index) else { throw DICOMRegion.Refusal.missingGeometry(frame: index) }
            let mask = try self.mask(frame: index)
            let pixels = mask.indices.filter { type == .labelMap ? mask[$0] == number : mask[$0] >= threshold }
            planes.append(.init(geometry: geometry, pixels: pixels))
        }
        let (thickness, source) = try voxelThickness()
        return DICOMRegion(planes: planes, thickness: thickness, thicknessSource: source)
    }

    private func voxelThickness() throws -> (Double, DICOMRegion.Thickness) {
        let groups = DICOMFrameGroups(dataSet)
        func measure(_ name: String) -> Double? {
            groups.group("PixelMeasuresSequence", frame: 0)?.element(withName: name)?.decodedNumbers.first.flatMap { $0 > 0 ? $0 : nil }
        }
        if let spacing = measure("SpacingBetweenSlices") { return (spacing, .spacingBetweenSlices) }
        // The positions along the normal of the first frame with a plane.
        if let normal = frames.indices.lazy.compactMap({ self.geometry(frame: $0)?.plane.normal }).first {
            var along: Set<Double> = []
            for frame in frames where frame.position.count == 3 {
                let distance: Double = frame.position[0] * normal[0] + frame.position[1] * normal[1] + frame.position[2] * normal[2]
                along.insert((distance * 1000).rounded() / 1000)
            }
            let places: [Double] = along.sorted()
            if let gap = zip(places, places.dropFirst()).map({ $1 - $0 }).min(), gap > 0 { return (gap, .framePositions) }
        }
        if let thickness = measure("SliceThickness") { return (thickness, .sliceThickness) }
        throw DICOMRegion.Refusal.unknownThickness
    }
}

extension DICOMRTStructureSet.ROI {
    /// The voxels of a grid inside the ROI, its CLOSED_PLANAR contours
    /// filled plane by plane: a plane of the grid takes the contours of the
    /// nearest contour plane, no farther than half the distance between two
    /// of them (half the thickness of the grid for an ROI of one plane); a
    /// pixel is inside when its center is inside an odd number of contours,
    /// so a contour within another is a hole.
    ///
    /// - Parameter geometries: the planes of the grid, axial as the contours.
    /// - Parameter thickness: the distance between two planes of the grid, in millimeters.
    public func region(on geometries: [DICOMImageGeometry], thickness: Double) throws -> DICOMRegion {
        let closed = contours.filter { $0.geometricType == "CLOSED_PLANAR" && $0.points.count >= 3 }
        guard !closed.isEmpty else { throw DICOMRegion.Refusal.noClosedContour }
        guard closed.allSatisfy(\.isAxial) else { throw DICOMRegion.Refusal.contourNotAxial }
        let byPlane = Dictionary(grouping: closed) { ($0.points[0].z * 100).rounded() / 100 }
        let positions = byPlane.keys.sorted()
        let gap = zip(positions, positions.dropFirst()).map { $1 - $0 }.min() ?? thickness
        var planes: [DICOMRegion.Plane] = []
        for geometry in geometries {
            guard abs(geometry.plane.normal[2]) > 0.999 else { throw DICOMRegion.Refusal.gridNotAxial }
            let z = geometry.plane.position[2]
            guard let nearest = positions.min(by: { abs($0 - z) < abs($1 - z) }), abs(nearest - z) <= gap / 2 + 1e-6 else { continue }
            let shapes = byPlane[nearest]!
            // The pixels around the contours only.
            var low = (column: Double.infinity, row: Double.infinity), high = (column: -Double.infinity, row: -Double.infinity)
            for shape in shapes {
                for point in shape.points {
                    let pixel = geometry.pixelPosition(of: [point.x, point.y, z]).point
                    low = (min(low.column, pixel.column), min(low.row, pixel.row))
                    high = (max(high.column, pixel.column), max(high.row, pixel.row))
                }
            }
            // Contours beside the grid hold none of its pixels.
            guard [low.column, low.row, high.column, high.row].allSatisfy(\.isFinite) else { continue }
            let firstColumn = Int(max(0, low.column.rounded(.down))), lastColumn = Int(min(Double(geometry.columns - 1), high.column.rounded(.up)))
            let firstRow = Int(max(0, low.row.rounded(.down))), lastRow = Int(min(Double(geometry.rows - 1), high.row.rounded(.up)))
            guard firstColumn <= lastColumn, firstRow <= lastRow else { continue }
            var pixels: [Int] = []
            for row in firstRow...lastRow {
                for column in firstColumn...lastColumn {
                    let point = geometry.patientPosition(of: .init(column: Double(column), row: Double(row)))
                    var inside = false
                    for shape in shapes where shape.contains(x: point[0], y: point[1]) { inside.toggle() }
                    if inside { pixels.append(row * geometry.columns + column) }
                }
            }
            planes.append(.init(geometry: geometry, pixels: pixels))
        }
        return DICOMRegion(planes: planes, thickness: thickness, thicknessSource: .grid)
    }

    /// The voxels of a volume inside the ROI.
    public func region(on volume: DICOMVolume) throws -> DICOMRegion {
        try region(on: (0..<volume.depth).map { volume.geometry(of: .slice, at: $0) }, thickness: volume.sliceSpacing)
    }

    /// The voxels of a dose grid inside the ROI.
    public func region(on grid: DICOMRTDoseGrid) throws -> DICOMRegion {
        let geometries = (0..<grid.frames).compactMap { grid.geometry(frame: $0) }
        guard geometries.count == grid.frames else { throw DICOMRegion.Refusal.gridNotAxial }
        let places = grid.frameDistances.sorted()
        let spacing = zip(places, places.dropFirst()).map { $1 - $0 }.min() ?? min(grid.rowSpacing, grid.columnSpacing)
        return try region(on: geometries, thickness: spacing)
    }
}

extension DICOMRTDoseGrid {
    /// The plane, size and spacing of a frame of the grid.
    public func geometry(frame: Int) -> DICOMImageGeometry? {
        guard frameDistances.indices.contains(frame) else { return nil }
        let origin = (0..<3).map { position[$0] + normal[$0] * frameDistances[frame] }
        return DICOMImagePlane(position: origin, orientation: rowDirection + columnDirection).flatMap {
            DICOMImageGeometry(plane: $0, columns: columns, rows: rows, rowSpacing: rowSpacing, columnSpacing: columnSpacing)
        }
    }

    /// The dose under a region, in Dose Units: at the centers of its voxels,
    /// interpolated between those of the grid when they are not the same.
    public func statistics(in region: DICOMRegion) -> DICOMRegionStatistics {
        region.statistics { doses(on: $0).values.map { Float($0) } }
    }
}
