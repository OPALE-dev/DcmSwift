//
//  DICOMVolumePlanes.swift
//  DcmSwift
//
//  Planes of any orientation through a volume: an oblique reconstruction
//  is a stack of parallel planes that covers the volume, each sampled by
//  `DICOMVolume.values(on:step:)`. The planes are turned about an axis
//  through a point, such as the point where three of them meet.
//

import Foundation

extension DICOMImagePlane {
    /// A vector turned about an axis by an angle, the way a right-handed
    /// screw advances along the axis (Rodrigues).
    ///
    /// - Parameter vector: x, y and z.
    /// - Parameter axis: the direction of the axis, of any length but zero.
    /// - Parameter angle: in radians.
    public static func rotated(_ vector: [Double], about axis: [Double], by angle: Double) -> [Double] {
        let length = (axis[0] * axis[0] + axis[1] * axis[1] + axis[2] * axis[2]).squareRoot()
        guard length > 0, vector.count == 3 else { return vector }
        let k = axis.map { $0 / length }
        let cosine = cos(angle), sine = sin(angle)
        let cross = [k[1] * vector[2] - k[2] * vector[1], k[2] * vector[0] - k[0] * vector[2], k[0] * vector[1] - k[1] * vector[0]]
        let along = k[0] * vector[0] + k[1] * vector[1] + k[2] * vector[2]
        return (0..<3).map { vector[$0] * cosine + cross[$0] * sine + k[$0] * along * (1 - cosine) }
    }

    /// The plane turned about an axis through a point: its position and
    /// its two directions.
    public func rotated(about axis: [Double], through point: [Double], by angle: Double) -> DICOMImagePlane {
        let offset = Self.rotated(zip(position, point).map { $0 - $1 }, about: axis, by: angle)
        return DICOMImagePlane(position: zip(point, offset).map { $0 + $1 },
                               orientation: Self.rotated(row, about: axis, by: angle) + Self.rotated(column, about: axis, by: angle)) ?? self
    }

    /// The point where three planes meet; nil when two of them are parallel
    /// or the three share a line.
    public static func intersection(_ a: DICOMImagePlane, _ b: DICOMImagePlane, _ c: DICOMImagePlane) -> [Double]? {
        let normals = [a.normal, b.normal, c.normal]
        let distances = zip(normals, [a.position, b.position, c.position]).map { normal, position in
            normal[0] * position[0] + normal[1] * position[1] + normal[2] * position[2]
        }
        func determinant(_ m: [[Double]]) -> Double {
            m[0][0] * (m[1][1] * m[2][2] - m[1][2] * m[2][1]) - m[0][1] * (m[1][0] * m[2][2] - m[1][2] * m[2][0])
                + m[0][2] * (m[1][0] * m[2][1] - m[1][1] * m[2][0])
        }
        let whole = determinant(normals)
        guard abs(whole) > 1e-9 else { return nil }
        // Cramer: each coordinate from the normals with its column replaced by the distances.
        return (0..<3).map { axis in
            var replaced = normals
            for row in 0..<3 { replaced[row][axis] = distances[row] }
            return determinant(replaced) / whole
        }
    }
}

extension DICOMVolume {
    /// Parallel planes, evenly spaced along their normal.
    public struct PlaneStack: Sendable, Equatable {
        /// The first plane.
        public let first: DICOMImageGeometry
        /// The distance between two planes along the normal of the first, in millimeters.
        public let spacing: Double
        public let count: Int

        /// Parallel planes evenly spaced along the normal of the first.
        ///
        /// - Parameter first: the first plane.
        /// - Parameter spacing: the distance between two planes, in millimeters.
        /// - Parameter count: the planes.
        public init(first: DICOMImageGeometry, spacing: Double, count: Int) {
            self.first = first
            self.spacing = spacing
            self.count = count
        }

        /// The geometry of a plane, from 0; planes beyond the stack are given as well.
        public func geometry(at index: Int) -> DICOMImageGeometry {
            let normal = first.plane.normal
            let position = zip(first.plane.position, normal).map { $0 + $1 * Double(index) * spacing }
            return DICOMImageGeometry(plane: DICOMImagePlane(position: position, orientation: first.plane.row + first.plane.column)!,
                                      columns: first.columns, rows: first.rows, rowSpacing: first.rowSpacing,
                                      columnSpacing: first.columnSpacing, frameOfReferenceUID: first.frameOfReferenceUID)!
        }
    }

    /// The centers of the eight outer voxels of the volume, in the patient.
    public var corners: [[Double]] {
        let normal = first.plane.normal
        var corners: [[Double]] = []
        for slice in [0, depth - 1] {
            for row in [0, rows - 1] {
                for column in [0, columns - 1] {
                    let inPlane = first.patientPosition(of: .init(column: Double(column), row: Double(row)))
                    corners.append(zip(inPlane, normal).map { $0 + $1 * Double(slice) * sliceSpacing })
                }
            }
        }
        return corners
    }

    /// The smallest distance between two voxels along the columns, the rows or the slices.
    public var finestSpacing: Double { min(first.columnSpacing, first.rowSpacing, sliceSpacing) }

    /// The planes of an orientation that cover the volume: square pixels,
    /// planes as far apart as their pixels, and a pixel of one of them
    /// centered on a point, so that turning the planes about that point
    /// keeps it in sight.
    ///
    /// - Parameter row: the direction of the rows of the planes, as Image Orientation (Patient) gives it.
    /// - Parameter column: the direction of their columns, orthogonal to `row`.
    /// - Parameter point: a point of the patient that a pixel of a plane is centered on.
    /// - Parameter spacing: the size of the pixels and the distance between planes; the finest spacing of the volume by default.
    /// - Returns: the planes, the one through the point, and the pixel of the point; nil when the directions are not orthogonal.
    public func planes(row: [Double], column: [Double], through point: [Double],
                       spacing: Double? = nil) -> (stack: PlaneStack, index: Int, pixel: DICOMImageGeometry.Point)? {
        func dot(_ a: [Double], _ b: [Double]) -> Double { a[0] * b[0] + a[1] * b[1] + a[2] * b[2] }
        func unit(_ v: [Double]) -> [Double]? {
            let length = dot(v, v).squareRoot()
            return length > 1e-9 ? v.map { $0 / length } : nil
        }
        guard row.count == 3, column.count == 3, point.count == 3, let u = unit(row), let v = unit(column), abs(dot(u, v)) < 1e-6
        else { return nil }
        let step = spacing ?? finestSpacing
        guard step > 0, step.isFinite else { return nil }
        let n = [u[1] * v[2] - u[2] * v[1], u[2] * v[0] - u[0] * v[2], u[0] * v[1] - u[1] * v[0]]
        // How far the volume reaches from the point along each direction, the point included.
        var low = [0.0, 0.0, 0.0], high = [0.0, 0.0, 0.0]
        for corner in corners {
            let offset = zip(corner, point).map { $0 - $1 }
            for (axis, direction) in [u, v, n].enumerated() {
                let reach = dot(offset, direction)
                low[axis] = min(low[axis], reach)
                high[axis] = max(high[axis], reach)
            }
        }
        let before = low.map { Int((-$0 / step - 1e-9).rounded(.up)) }
        let after = high.map { Int(($0 / step - 1e-9).rounded(.up)) }
        let back: [Double] = [Double(before[0]) * step, Double(before[1]) * step, Double(before[2]) * step]
        var position = point
        for axis in 0..<3 {
            let along: Double = u[axis] * back[0] + v[axis] * back[1] + n[axis] * back[2]
            position[axis] = point[axis] - along
        }
        guard let plane = DICOMImagePlane(position: position, orientation: u + v),
              let geometry = DICOMImageGeometry(plane: plane, columns: before[0] + after[0] + 1, rows: before[1] + after[1] + 1,
                                                rowSpacing: step, columnSpacing: step, frameOfReferenceUID: first.frameOfReferenceUID)
        else { return nil }
        return (PlaneStack(first: geometry, spacing: step, count: before[2] + after[2] + 1), before[2],
                .init(column: Double(before[0]), row: Double(before[1])))
    }
}
