//
//  DICOMVoxelMask.swift
//  DcmSwift
//
//  The voxels of a region as a mask over a grid of columns, rows and
//  slices, and what cleans it: grown or shrunk by a voxel, its holes
//  filled, its largest part kept, its edge smoothed.
//

import Foundation

/// A mask of voxels, one a voxel, row by row, a slice after the other.
public struct DICOMVoxelMask: Sendable, Equatable {
    public let columns: Int
    public let rows: Int
    public let depth: Int
    /// Whether each voxel is inside, at `(slice × rows + row) × columns + column`.
    public private(set) var voxels: [Bool]

    /// Nil unless there is a voxel for each place of the grid.
    public init?(columns: Int, rows: Int, depth: Int, voxels: [Bool]) {
        guard columns > 0, rows > 0, depth > 0, voxels.count == columns * rows * depth else { return nil }
        self.columns = columns
        self.rows = rows
        self.depth = depth
        self.voxels = voxels
    }

    /// The mask of the pixels inside on each slice, each as `row × columns + column`.
    public init?(columns: Int, rows: Int, depth: Int, slices: [Int: [Int]]) {
        guard columns > 0, rows > 0, depth > 0 else { return nil }
        let plane = columns * rows
        var voxels = [Bool](repeating: false, count: plane * depth)
        for (slice, pixels) in slices where slice >= 0 && slice < depth {
            for pixel in pixels where pixel >= 0 && pixel < plane { voxels[slice * plane + pixel] = true }
        }
        self.init(columns: columns, rows: rows, depth: depth, voxels: voxels)
    }

    public var count: Int { voxels.reduce(0) { $0 + ($1 ? 1 : 0) } }

    /// The pixels inside on each slice that holds some, each as `row × columns + column`, in order.
    public var slices: [Int: [Int]] {
        let plane = columns * rows
        var found: [Int: [Int]] = [:]
        for slice in 0..<depth {
            let base = slice * plane
            let inside = (0..<plane).filter { voxels[base + $0] }
            if !inside.isEmpty { found[slice] = inside }
        }
        return found
    }

    /// Calls `visit` with each of the six neighbors of a voxel that are in the grid.
    @inline(__always)
    private func neighbors(of index: Int, _ visit: (Int) -> Void) {
        let plane = columns * rows
        let within = index % plane, column = within % columns, row = within / columns, slice = index / plane
        if column > 0 { visit(index - 1) }
        if column < columns - 1 { visit(index + 1) }
        if row > 0 { visit(index - columns) }
        if row < rows - 1 { visit(index + columns) }
        if slice > 0 { visit(index - plane) }
        if slice < depth - 1 { visit(index + plane) }
    }

    /// Grown by a voxel: each voxel and its six neighbors.
    public func dilated() -> DICOMVoxelMask {
        var made = self
        for index in voxels.indices where voxels[index] {
            neighbors(of: index) { made.voxels[$0] = true }
        }
        return made
    }

    /// Shrunk by a voxel: the voxels whose six neighbors are inside. What
    /// lies beyond the grid is not outside: a mask is not shrunk by the
    /// edge of its grid.
    public func eroded() -> DICOMVoxelMask {
        var made = self
        for index in voxels.indices where voxels[index] {
            var whole = true
            neighbors(of: index) { if !voxels[$0] { whole = false } }
            if !whole { made.voxels[index] = false }
        }
        return made
    }

    /// Its holes filled, slice by slice: on each slice, what is outside
    /// and cannot be reached from the edge of the slice through pixels
    /// outside that share a side.
    public func filled() -> DICOMVoxelMask {
        var made = self
        let plane = columns * rows
        var reached = [Bool](repeating: false, count: plane)
        var queue: [Int] = []
        for slice in 0..<depth {
            let base = slice * plane
            guard (0..<plane).contains(where: { voxels[base + $0] }) else { continue }
            for index in reached.indices { reached[index] = false }
            queue.removeAll(keepingCapacity: true)
            func start(_ pixel: Int) {
                if !voxels[base + pixel], !reached[pixel] { reached[pixel] = true; queue.append(pixel) }
            }
            for column in 0..<columns { start(column); start((rows - 1) * columns + column) }
            for row in 0..<rows { start(row * columns); start(row * columns + columns - 1) }
            var head = 0
            while head < queue.count {
                let pixel = queue[head]
                head += 1
                let column = pixel % columns, row = pixel / columns
                if column > 0 { start(pixel - 1) }
                if column < columns - 1 { start(pixel + 1) }
                if row > 0 { start(pixel - columns) }
                if row < rows - 1 { start(pixel + columns) }
            }
            for pixel in 0..<plane where !reached[pixel] { made.voxels[base + pixel] = true }
        }
        return made
    }

    /// Its largest part: of the sets of voxels joined through their six
    /// neighbors, the one of the most voxels; the first met of equals.
    public func largestComponent() -> DICOMVoxelMask {
        var label = [Int32](repeating: 0, count: voxels.count)
        var best = (label: Int32(0), count: 0), next: Int32 = 0
        var queue: [Int] = []
        for seed in voxels.indices where voxels[seed] && label[seed] == 0 {
            next += 1
            queue.removeAll(keepingCapacity: true)
            queue.append(seed)
            label[seed] = next
            var head = 0
            while head < queue.count {
                let index = queue[head]
                head += 1
                neighbors(of: index) { neighbor in
                    if voxels[neighbor], label[neighbor] == 0 {
                        label[neighbor] = next
                        queue.append(neighbor)
                    }
                }
            }
            if queue.count > best.count { best = (next, queue.count) }
        }
        var made = self
        for index in voxels.indices where voxels[index] && label[index] != best.label { made.voxels[index] = false }
        return made
    }

    /// Its edge smoothed: closed (grown then shrunk), which fills a hole
    /// or a slit of one voxel, then opened (shrunk then grown), which
    /// removes what is thinner than three voxels.
    public func smoothed() -> DICOMVoxelMask {
        dilated().eroded().eroded().dilated()
    }
}
