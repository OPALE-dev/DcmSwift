//
//  DICOMShapeInterpolation.swift
//  DcmSwift
//
//  The shape of a region on the planes between two planes where it is
//  known, by shape-based interpolation (Raya and Udupa, "Shape-based
//  interpolation of multidimensional objects", IEEE Transactions on Medical
//  Imaging 9(1), 1990; Herman, Zheng and Bucholtz, 1992, for the chamfer
//  distance): each mask becomes the distance of its pixels to its edge,
//  counted positive inside, the distances are interpolated and the mask
//  between is where the result is positive. The two shapes are first
//  brought on their centers, so that a shape that moves from a plane to the
//  other is found between them, not lost.
//

import Foundation

public enum DICOMShapeInterpolation {
    /// The distance of each pixel to the edge of a mask, in pixels: positive
    /// inside, negative outside, half a pixel on each side of the edge
    /// (chamfer 3-4). An empty mask is everywhere as far outside as the
    /// plane is large.
    ///
    /// - Parameters:
    ///   - mask: row by row, `columns × rows` values.
    ///   - columns: the columns of the mask.
    ///   - rows: the rows of the mask.
    public static func distances(of mask: [Bool], columns: Int, rows: Int) -> [Float] {
        guard columns > 0, rows > 0, mask.count == columns * rows else { return [] }
        let far = Int32(3 * (columns + rows))
        /// The chamfer distance of each pixel to the nearest pixel worth `target`.
        func chamfer(to target: Bool) -> [Int32] {
            var found = [Int32](repeating: far, count: mask.count)
            for index in mask.indices where mask[index] == target { found[index] = 0 }
            for row in 0..<rows {
                for column in 0..<columns {
                    let index = row * columns + column
                    var best = found[index]
                    if column > 0 { best = min(best, found[index - 1] + 3) }
                    if row > 0 {
                        best = min(best, found[index - columns] + 3)
                        if column > 0 { best = min(best, found[index - columns - 1] + 4) }
                        if column < columns - 1 { best = min(best, found[index - columns + 1] + 4) }
                    }
                    found[index] = best
                }
            }
            for row in stride(from: rows - 1, through: 0, by: -1) {
                for column in stride(from: columns - 1, through: 0, by: -1) {
                    let index = row * columns + column
                    var best = found[index]
                    if column < columns - 1 { best = min(best, found[index + 1] + 3) }
                    if row < rows - 1 {
                        best = min(best, found[index + columns] + 3)
                        if column < columns - 1 { best = min(best, found[index + columns + 1] + 4) }
                        if column > 0 { best = min(best, found[index + columns - 1] + 4) }
                    }
                    found[index] = best
                }
            }
            return found
        }
        let toOutside = chamfer(to: false), toInside = chamfer(to: true)
        return mask.indices.map { mask[$0] ? Float(toOutside[$0]) / 3 - 0.5 : -(Float(toInside[$0]) / 3 - 0.5) }
    }

    /// The masks of the planes evenly placed between two planes.
    ///
    /// - Parameters:
    ///   - first: the mask of the first plane, row by row; not empty.
    ///   - second: the mask of the second plane, of the same size; not empty.
    ///   - columns: the columns of the masks.
    ///   - rows: the rows of the masks.
    ///   - count: the planes between them.
    /// - Returns: `count` masks, from the one next to `first`; none when a
    ///   mask is empty or of another size.
    public static func masks(between first: [Bool], and second: [Bool], columns: Int, rows: Int, count: Int) -> [[Bool]] {
        guard count > 0, columns > 0, rows > 0, first.count == columns * rows, second.count == first.count,
              let firstCenter = center(of: first, columns: columns), let secondCenter = center(of: second, columns: columns)
        else { return [] }
        let a = distances(of: first, columns: columns, rows: rows), b = distances(of: second, columns: columns, rows: rows)
        let far = -Float(columns + rows)
        return (1...count).map { step in
            let fraction = Double(step) / Double(count + 1)
            // Each shape moved to where its center is on this plane.
            let x = firstCenter.x + (secondCenter.x - firstCenter.x) * fraction
            let y = firstCenter.y + (secondCenter.y - firstCenter.y) * fraction
            let fromFirst = (x: Int((x - firstCenter.x).rounded()), y: Int((y - firstCenter.y).rounded()))
            let fromSecond = (x: Int((x - secondCenter.x).rounded()), y: Int((y - secondCenter.y).rounded()))
            let weight = Float(fraction)
            var mask = [Bool](repeating: false, count: first.count)
            for row in 0..<rows {
                for column in 0..<columns {
                    func read(_ distances: [Float], _ shift: (x: Int, y: Int)) -> Float {
                        let c = column - shift.x, r = row - shift.y
                        return c >= 0 && c < columns && r >= 0 && r < rows ? distances[r * columns + c] : far
                    }
                    mask[row * columns + column] = read(a, fromFirst) * (1 - weight) + read(b, fromSecond) * weight > 0
                }
            }
            return mask
        }
    }

    /// The mean place of the pixels of a mask; nil when it is empty.
    static func center(of mask: [Bool], columns: Int) -> (x: Double, y: Double)? {
        var x = 0.0, y = 0.0, count = 0.0
        for index in mask.indices where mask[index] {
            x += Double(index % columns)
            y += Double(index / columns)
            count += 1
        }
        return count > 0 ? (x / count, y / count) : nil
    }
}
