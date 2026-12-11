//
//  DICOMShapeInterpolationAcross.swift
//  DcmSwift
//
//  A region drawn on planes of a grid of voxels in its three directions -
//  slices, and rows or columns of every slice across them - made into the
//  voxels of a volume. Along each direction where it is drawn, each plane
//  is estimated: drawn, it is its mask; between two planes drawn, their
//  shape-based interpolation (`masks(between:and:columns:rows:count:)`);
//  elsewhere, the nearest plane drawn, stretched to the extent the planes
//  drawn in the other directions give it on the lines where they cross it,
//  or nothing when they cross it outside the region. A voxel is inside when
//  at least half the directions that estimate it say so; the planes drawn
//  are then kept exactly as they are.
//

import Foundation

extension DICOMShapeInterpolation {
    /// A plane of a grid of voxels where a region is drawn.
    public struct Contour: Sendable, Equatable {
        /// The axis the plane is orthogonal to: a slice, the same row of every slice, or the same column of every slice.
        public var axis: DICOMVolume.Axis
        /// The slice, the row or the column it goes through, from 0.
        public var index: Int
        /// Its pixels inside, row by row: `columns × rows` on a slice; on a row, `columns × depth`, and on a column,
        /// `rows × depth`, a row of the mask a slice of the grid.
        public var mask: [Bool]

        /// - Parameters:
        ///   - axis: the axis the plane is orthogonal to.
        ///   - index: the slice, the row or the column it goes through.
        ///   - mask: its pixels inside, row by row, as described by `mask`.
        public init(axis: DICOMVolume.Axis, index: Int, mask: [Bool]) {
            self.axis = axis
            self.index = index
            self.mask = mask
        }
    }

    /// The width and the height of the planes orthogonal to an axis of a grid: the size of their masks.
    ///
    /// - Parameters:
    ///   - axis: the axis the planes are orthogonal to.
    ///   - columns: the columns of the slices of the grid.
    ///   - rows: the rows of the slices of the grid.
    ///   - depth: the slices of the grid.
    public static func size(across axis: DICOMVolume.Axis, columns: Int, rows: Int, depth: Int) -> (width: Int, height: Int) {
        switch axis {
        case .slice: (columns, rows)
        case .row: (columns, depth)
        case .column: (rows, depth)
        }
    }

    /// The voxels of a region drawn on planes of a grid in its three directions.
    ///
    /// Along each axis where a plane is drawn, every plane orthogonal to it is estimated: a plane drawn is its mask;
    /// a plane between two planes drawn, their shape-based interpolation; another plane, the mask of the nearest
    /// plane drawn along the axis stretched, along each of its two directions, to the extent that the planes drawn
    /// along the other axes give on the lines where they cross it (by the same ratio in both directions when they
    /// give one), and empty when those lines hold nothing; a plane no other plane crosses is not estimated. A voxel
    /// is inside when at least half of the axes that estimate it say so. The planes drawn are kept exactly; where two
    /// of them share voxels and disagree, the later in `contours` prevails. The planes drawn along one axis alone
    /// give the same voxels as the shape-based interpolation between each two of them.
    ///
    /// - Parameters:
    ///   - contours: the planes drawn; a plane outside the grid, of a mask of another size or empty is left out, and
    ///     a plane drawn twice is the later one.
    ///   - columns: the columns of the slices of the grid.
    ///   - rows: the rows of the slices of the grid.
    ///   - depth: the slices of the grid.
    /// - Returns: the voxels of the region; nil when the grid has no voxel.
    public static func volume(from contours: [Contour], columns: Int, rows: Int, depth: Int) -> DICOMVoxelMask? {
        guard columns > 0, rows > 0, depth > 0 else { return nil }
        let full = Grid(columns: columns, rows: rows, depth: depth)
        // The planes kept, the later of two alike, in their order.
        var kept: [Contour] = []
        for contour in contours {
            let size = full.size(of: contour.axis)
            guard contour.index >= 0, contour.index < full.count(along: contour.axis), contour.mask.count == size.width * size.height
            else { continue }
            kept.removeAll { $0.axis == contour.axis && $0.index == contour.index }
            if contour.mask.contains(true) { kept.append(contour) }
        }
        // Along each axis, the interpolation between each two planes drawn, on the whole planes.
        var between: [Contour] = []
        for axis in DICOMVolume.Axis.allCases {
            let drawn = kept.filter { $0.axis == axis }.sorted { $0.index < $1.index }, size = full.size(of: axis)
            for (low, high) in zip(drawn, drawn.dropFirst()) where high.index - low.index > 1 {
                let masks = Self.masks(between: low.mask, and: high.mask, columns: size.width, rows: size.height, count: high.index - low.index - 1)
                between += masks.enumerated().map { Contour(axis: axis, index: low.index + 1 + $0.offset, mask: $0.element) }
            }
        }
        var voxels = [Bool](repeating: false, count: columns * rows * depth)
        // The region lies within the box of the voxels drawn and interpolated between them: worked out there alone.
        guard let box = full.box(of: kept + between) else { return DICOMVoxelMask(columns: columns, rows: rows, depth: depth, voxels: voxels) }
        let grid = Grid(columns: box.columns.count, rows: box.rows.count, depth: box.slices.count)
        let offset = (column: box.columns.lowerBound, row: box.rows.lowerBound, slice: box.slices.lowerBound)
        let drawn = kept.map { full.crop($0, to: grid, at: offset) }, interpolated = between.map { full.crop($0, to: grid, at: offset) }

        var estimated = [UInt8](repeating: 0, count: grid.voxelCount), inside = [UInt8](repeating: 0, count: grid.voxelCount)
        for axis in DICOMVolume.Axis.allCases {
            var templates: [Int: [Bool]] = [:], known: [Int: [Bool]] = [:]
            for contour in drawn where contour.axis == axis { templates[contour.index] = contour.mask }
            guard !templates.isEmpty else { continue }
            for contour in interpolated where contour.axis == axis { known[contour.index] = contour.mask }
            let size = grid.size(of: axis), keys = templates.keys.sorted()
            let others = drawn.filter { $0.axis != axis }
            for index in 0..<grid.count(along: axis) {
                let estimate: [Bool]
                if let mask = templates[index] ?? known[index] {
                    estimate = mask
                } else if keys.first! < index && index < keys.last! {
                    // Between two planes drawn whose interpolation is empty here.
                    estimate = [Bool](repeating: false, count: size.width * size.height)
                } else if let nearest = keys.min(by: { abs($0 - index) < abs($1 - index) }),
                          let swept = sweep(templates[nearest]!, across: axis, at: index, crossedBy: others, in: grid) {
                    estimate = swept
                } else {
                    continue
                }
                for b in 0..<size.height {
                    for a in 0..<size.width {
                        let voxel = grid.index(of: grid.voxel(a, b, on: axis, at: index))
                        estimated[voxel] += 1
                        if estimate[b * size.width + a] { inside[voxel] += 1 }
                    }
                }
            }
        }
        var region = [Bool](repeating: false, count: grid.voxelCount)
        for voxel in region.indices where estimated[voxel] > 0 && inside[voxel] * 2 >= estimated[voxel] { region[voxel] = true }
        // The planes drawn, exactly.
        for contour in drawn {
            let size = grid.size(of: contour.axis)
            for b in 0..<size.height {
                for a in 0..<size.width {
                    region[grid.index(of: grid.voxel(a, b, on: contour.axis, at: contour.index))] = contour.mask[b * size.width + a]
                }
            }
        }
        for slice in 0..<grid.depth {
            for row in 0..<grid.rows {
                let from = (slice * grid.rows + row) * grid.columns
                let to = ((slice + offset.slice) * rows + row + offset.row) * columns + offset.column
                voxels.replaceSubrange(to..<to + grid.columns, with: region[from..<from + grid.columns])
            }
        }
        return DICOMVoxelMask(columns: columns, rows: rows, depth: depth, voxels: voxels)
    }

    /// A plane where nothing is drawn along its axis but beyond the planes drawn: the template stretched to the
    /// extent the planes drawn along the other axes give it; empty when they cross it outside the region, nil when
    /// none crosses it.
    private static func sweep(_ template: [Bool], across axis: DICOMVolume.Axis, at index: Int, crossedBy others: [Contour], in grid: Grid) -> [Bool]? {
        let size = grid.size(of: axis)
        // The extent along each direction of the plane, from the lines where other planes cross it.
        var alongA: ClosedRange<Int>?, alongB: ClosedRange<Int>?
        var crossed = false
        for other in others {
            crossed = true
            // The other plane fixes one of the two directions of this one: the line runs along the other.
            let (fixesA, count) = grid.fixes(other.axis, inPlaneAcross: axis) ? (true, size.height) : (false, size.width)
            var low = Int.max, high = Int.min
            for step in 0..<count {
                let voxel = fixesA ? grid.voxel(other.index, step, on: axis, at: index) : grid.voxel(step, other.index, on: axis, at: index)
                if grid.isInside(voxel, of: other) {
                    low = min(low, step)
                    high = max(high, step)
                }
            }
            guard low <= high else { continue }
            if fixesA {
                alongB = alongB.map { min($0.lowerBound, low)...max($0.upperBound, high) } ?? low...high
            } else {
                alongA = alongA.map { min($0.lowerBound, low)...max($0.upperBound, high) } ?? low...high
            }
        }
        guard crossed else { return nil }
        var made = [Bool](repeating: false, count: template.count)
        guard alongA != nil || alongB != nil, let shape = box(of: template, width: size.width) else { return made }
        /// The ratio of the extent seen to that of the template, and where a pixel of the plane falls on the template.
        func ratio(_ seen: ClosedRange<Int>?, _ own: ClosedRange<Int>) -> Double? {
            seen.map { Double($0.count) / Double(own.count) }
        }
        let ratioA = ratio(alongA, shape.a), ratioB = ratio(alongB, shape.b)
        func place(_ pixel: Int, seen: ClosedRange<Int>?, own: ClosedRange<Int>, ratio: Double) -> Int {
            let position: Double
            if let seen {
                position = Double(own.lowerBound) + (Double(pixel - seen.lowerBound) + 0.5) / ratio - 0.5
            } else {
                // Stretched about its middle.
                let middle = Double(own.lowerBound + own.upperBound) / 2
                position = middle + (Double(pixel) - middle) / ratio
            }
            return Int((position + 0.5).rounded(.down))
        }
        let byA = ratioA ?? ratioB!, byB = ratioB ?? ratioA!
        let columnsOf = (0..<size.width).map { place($0, seen: alongA, own: shape.a, ratio: byA) }
        for b in 0..<size.height {
            let row = place(b, seen: alongB, own: shape.b, ratio: byB)
            guard row >= 0, row < size.height else { continue }
            for a in 0..<size.width {
                let column = columnsOf[a]
                if column >= 0, column < size.width, template[row * size.width + column] { made[b * size.width + a] = true }
            }
        }
        return made
    }

    /// The columns and the rows of a mask that hold a pixel inside; nil when it is empty.
    private static func box(of mask: [Bool], width: Int) -> (a: ClosedRange<Int>, b: ClosedRange<Int>)? {
        var a0 = Int.max, a1 = Int.min, b0 = Int.max, b1 = Int.min
        for index in mask.indices where mask[index] {
            let a = index % width, b = index / width
            (a0, a1, b0, b1) = (min(a0, a), max(a1, a), min(b0, b), max(b1, b))
        }
        return a0 <= a1 ? (a0...a1, b0...b1) : nil
    }

    /// A grid of voxels and the planes across its axes.
    private struct Grid {
        let columns: Int
        let rows: Int
        let depth: Int

        var voxelCount: Int { columns * rows * depth }

        func size(of axis: DICOMVolume.Axis) -> (width: Int, height: Int) {
            DICOMShapeInterpolation.size(across: axis, columns: columns, rows: rows, depth: depth)
        }

        func count(along axis: DICOMVolume.Axis) -> Int {
            switch axis {
            case .slice: depth
            case .row: rows
            case .column: columns
            }
        }

        /// The voxel of a pixel of a plane.
        func voxel(_ a: Int, _ b: Int, on axis: DICOMVolume.Axis, at index: Int) -> (column: Int, row: Int, slice: Int) {
            switch axis {
            case .slice: (a, b, index)
            case .row: (a, index, b)
            case .column: (index, a, b)
            }
        }

        func index(of voxel: (column: Int, row: Int, slice: Int)) -> Int {
            (voxel.slice * rows + voxel.row) * columns + voxel.column
        }

        /// Whether a plane orthogonal to `other` fixes the first direction of a plane orthogonal to `axis`.
        func fixes(_ other: DICOMVolume.Axis, inPlaneAcross axis: DICOMVolume.Axis) -> Bool {
            switch axis {
            case .slice, .row: other == .column
            case .column: other == .row
            }
        }

        /// Whether a voxel is inside on a plane drawn; false when the plane does not hold it.
        func isInside(_ voxel: (column: Int, row: Int, slice: Int), of contour: Contour) -> Bool {
            let width = size(of: contour.axis).width
            switch contour.axis {
            case .slice: return voxel.slice == contour.index && contour.mask[voxel.row * width + voxel.column]
            case .row: return voxel.row == contour.index && contour.mask[voxel.slice * width + voxel.column]
            case .column: return voxel.column == contour.index && contour.mask[voxel.slice * width + voxel.row]
            }
        }

        /// The columns, the rows and the slices that hold a voxel drawn; nil when none is.
        func box(of contours: [Contour]) -> (columns: ClosedRange<Int>, rows: ClosedRange<Int>, slices: ClosedRange<Int>)? {
            var low = (column: Int.max, row: Int.max, slice: Int.max), high = (column: Int.min, row: Int.min, slice: Int.min)
            for contour in contours {
                let width = size(of: contour.axis).width
                for pixel in contour.mask.indices where contour.mask[pixel] {
                    let voxel = self.voxel(pixel % width, pixel / width, on: contour.axis, at: contour.index)
                    low = (min(low.column, voxel.column), min(low.row, voxel.row), min(low.slice, voxel.slice))
                    high = (max(high.column, voxel.column), max(high.row, voxel.row), max(high.slice, voxel.slice))
                }
            }
            guard low.column <= high.column else { return nil }
            return (low.column...high.column, low.row...high.row, low.slice...high.slice)
        }

        /// A plane drawn on this grid, on a part of it that starts at a voxel.
        func crop(_ contour: Contour, to part: Grid, at offset: (column: Int, row: Int, slice: Int)) -> Contour {
            let size = size(of: contour.axis), cropped = part.size(of: contour.axis)
            let (a, b, index): (Int, Int, Int) = switch contour.axis {
            case .slice: (offset.column, offset.row, contour.index - offset.slice)
            case .row: (offset.column, offset.slice, contour.index - offset.row)
            case .column: (offset.row, offset.slice, contour.index - offset.column)
            }
            var mask = [Bool](repeating: false, count: cropped.width * cropped.height)
            for y in 0..<cropped.height {
                let from = (y + b) * size.width + a
                mask.replaceSubrange(y * cropped.width..<(y + 1) * cropped.width, with: contour.mask[from..<from + cropped.width])
            }
            return Contour(axis: contour.axis, index: index, mask: mask)
        }
    }
}
