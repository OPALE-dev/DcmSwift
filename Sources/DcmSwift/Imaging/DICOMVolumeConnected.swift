//
//  DICOMVolumeConnected.swift
//  DcmSwift
//
//  The voxels of a volume reached from one of them through neighbors of
//  close values: a region grown in the three directions.
//

import Foundation

extension DICOMVolume {
    /// The voxels reached from a seed.
    public struct Connected: Sendable, Equatable {
        /// The pixels of each slice reached, each as `row × columns + column`, in order.
        public let slices: [Int: [Int]]
        public let count: Int
        /// Whether it stopped at its limit: voxels that would be reached are left out.
        public let isLimited: Bool
    }

    /// The voxels reached from a seed through the six neighbors of each,
    /// whose value is within a tolerance of the seed's; the nearest first,
    /// so that a region stopped at its limit is the part around the seed.
    ///
    /// - Parameters:
    ///   - seed: the voxel to start from.
    ///   - tolerance: how far from the value of the seed a voxel may be.
    ///   - limit: the voxels to reach at most.
    ///   - columns: the columns of the box not to leave; all of the volume's when nil.
    ///   - rows: the rows of the box not to leave; all of the volume's when nil.
    ///   - slices: the slices of the box not to leave; all of the volume's when nil.
    /// - Returns: nil when the seed is outside the volume or the box, or has no value.
    public func connected(from seed: (column: Int, row: Int, slice: Int), tolerance: Float, limit: Int,
                          columns: ClosedRange<Int>? = nil, rows: ClosedRange<Int>? = nil,
                          slices: ClosedRange<Int>? = nil) -> Connected? {
        let box = (columns: (columns ?? 0...self.columns - 1).clamped(to: 0...self.columns - 1),
                   rows: (rows ?? 0...self.rows - 1).clamped(to: 0...self.rows - 1),
                   slices: (slices ?? 0...depth - 1).clamped(to: 0...depth - 1))
        guard limit > 0, box.columns.contains(seed.column), box.rows.contains(seed.row), box.slices.contains(seed.slice) else { return nil }
        let plane = self.columns * self.rows, width = self.columns
        let start = seed.slice * plane + seed.row * width + seed.column
        let origin = values[start]
        guard !origin.isNaN else { return nil }
        let low = origin - abs(tolerance), high = origin + abs(tolerance)
        var seen = [UInt64](repeating: 0, count: (values.count + 63) / 64)
        var queue = [start]
        seen[start >> 6] |= 1 << UInt64(start & 63)
        var head = 0, limited = false
        values.withUnsafeBufferPointer { values in
            while head < queue.count {
                let index = queue[head]
                head += 1
                let slice = index / plane, within = index % plane, row = within / width, column = within % width
                func visit(_ next: Int) {
                    guard seen[next >> 6] & (1 << UInt64(next & 63)) == 0 else { return }
                    seen[next >> 6] |= 1 << UInt64(next & 63)
                    let value = values[next]
                    guard value >= low, value <= high else { return }
                    if queue.count >= limit { limited = true } else { queue.append(next) }
                }
                if column > box.columns.lowerBound { visit(index - 1) }
                if column < box.columns.upperBound { visit(index + 1) }
                if row > box.rows.lowerBound { visit(index - width) }
                if row < box.rows.upperBound { visit(index + width) }
                if slice > box.slices.lowerBound { visit(index - plane) }
                if slice < box.slices.upperBound { visit(index + plane) }
            }
        }
        var bySlice: [Int: [Int]] = [:]
        for index in queue { bySlice[index / plane, default: []].append(index % plane) }
        return Connected(slices: bySlice.mapValues { $0.sorted() }, count: queue.count, isLimited: limited)
    }

    /// The voxels whose value lies in an interval, wherever they are: a
    /// threshold. A voxel without a value is in none.
    ///
    /// - Parameters:
    ///   - range: the values kept, both ends included.
    ///   - columns: the columns of the box not to leave; all of the volume's when nil.
    ///   - rows: the rows of the box not to leave; all of the volume's when nil.
    ///   - slices: the slices of the box not to leave; all of the volume's when nil.
    /// - Returns: the pixels of each slice that holds some, each as `row × columns + column`, in order.
    public func voxels(in range: ClosedRange<Float>, columns: ClosedRange<Int>? = nil, rows: ClosedRange<Int>? = nil,
                       slices: ClosedRange<Int>? = nil) -> [Int: [Int]] {
        guard self.columns > 0, self.rows > 0, depth > 0 else { return [:] }
        let whole = (columns: 0...self.columns - 1, rows: 0...self.rows - 1, slices: 0...depth - 1)
        guard (columns ?? whole.columns).overlaps(whole.columns), (rows ?? whole.rows).overlaps(whole.rows),
              (slices ?? whole.slices).overlaps(whole.slices) else { return [:] }
        let box = (columns: (columns ?? whole.columns).clamped(to: whole.columns), rows: (rows ?? whole.rows).clamped(to: whole.rows),
                   slices: (slices ?? whole.slices).clamped(to: whole.slices))
        let plane = self.columns * self.rows, width = self.columns
        var found: [Int: [Int]] = [:]
        values.withUnsafeBufferPointer { values in
            for slice in box.slices {
                var inside: [Int] = []
                for row in box.rows {
                    let base = slice * plane + row * width
                    for column in box.columns {
                        let value = values[base + column]
                        if value >= range.lowerBound, value <= range.upperBound { inside.append(row * width + column) }
                    }
                }
                if !inside.isEmpty { found[slice] = inside }
            }
        }
        return found
    }

    /// The pixels of slices of the volume as a region: its voxels are
    /// those of the volume, thick as the gap between two slices.
    ///
    /// - Parameter slices: the pixels inside on each slice, each as `row × columns + column`.
    public func region(slices: [Int: [Int]]) -> DICOMRegion {
        DICOMRegion(planes: slices.keys.sorted().filter { $0 >= 0 && $0 < depth }.map {
            .init(geometry: geometry(of: .slice, at: $0), pixels: slices[$0]!.sorted())
        }, thickness: sliceSpacing, thicknessSource: .grid)
    }
}
