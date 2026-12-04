//
//  DICOMAxisFrame.swift
//  DcmSwift
//
//  An orthonormal frame set on an axis between two points of the patient,
//  the way an organ is reoriented along its own long axis (a ventricle from
//  its base to its apex): the axis, the direction across it nearest to a
//  reference, and the third. Planes across the axis, or holding it, are
//  laid evenly between two distances from the middle of the axis, centered
//  on it, and sampled by `DICOMVolume.values(on:step:)`.
//

import Foundation

/// An orthonormal frame on an axis between two points, in the coordinates of the patient (PS3.3 C.7.6.2.1.1).
public struct DICOMAxisFrame: Sendable, Equatable {
    /// Where the axis begins, in millimeters.
    public let start: [Double]
    /// Where it ends.
    public let end: [Double]
    /// The direction from the start to the end, of length 1.
    public let axis: [Double]
    /// The direction across the axis nearest to the reference given, of length 1.
    public let first: [Double]
    /// `axis` × `first`: the three make a right-handed frame.
    public let second: [Double]

    /// The frame of an axis from one point to another.
    ///
    /// - Parameter start: x, y and z of the start of the axis.
    /// - Parameter end: x, y and z of its end, apart from the start.
    /// - Parameter reference: a direction not along the axis; its part across the axis is `first`.
    /// - Returns: nil when a point is not three finite numbers, when the points meet, or when the reference lies along the axis.
    public init?(from start: [Double], to end: [Double], toward reference: [Double]) {
        guard start.count == 3, end.count == 3, reference.count == 3,
              (start + end + reference).allSatisfy(\.isFinite) else { return nil }
        guard let axis = Self.unit(zip(end, start).map { $0 - $1 }) else { return nil }
        let along = Self.dot(reference, axis)
        // Less than about half a degree off the axis: no direction across it.
        guard let first = Self.unit(zip(reference, axis).map { $0 - $1 * along }),
              Self.dot(reference, reference).squareRoot() * 0.01 < Self.dot(reference, first) else { return nil }
        self.start = start
        self.end = end
        self.axis = axis
        self.first = first
        second = Self.cross(axis, first)
    }

    /// The distance between the two points, in millimeters.
    public var length: Double {
        Self.dot(zip(end, start).map { $0 - $1 }, zip(end, start).map { $0 - $1 }).squareRoot()
    }

    /// The middle of the axis.
    public var center: [Double] { zip(start, end).map { ($0 + $1) / 2 } }

    /// A point given by its distances from the middle of the axis along `axis`, `first` and `second`.
    public func point(along: Double, first a: Double = 0, second b: Double = 0) -> [Double] {
        (0..<3).map { center[$0] + axis[$0] * along + first[$0] * a + second[$0] * b }
    }

    /// The distances of a point from the middle of the axis along `axis`, `first` and `second`.
    public func coordinates(of point: [Double]) -> [Double] {
        let offset = zip(point, center).map { $0 - $1 }
        return [Self.dot(offset, axis), Self.dot(offset, first), Self.dot(offset, second)]
    }

    /// Parallel square planes centered on the axis: the center of each is the middle of the axis moved along
    /// their normal (`row` × `column`), from one distance to another; a plane across the axis is centered on it,
    /// a plane holding it is centered on the middle of its part across.
    ///
    /// - Parameter row: the direction of the rows of the planes, as Image Orientation (Patient) gives it.
    /// - Parameter column: the direction of their columns, orthogonal to `row`.
    /// - Parameter from: the distance of the first plane from the middle of the axis, along the normal, in millimeters.
    /// - Parameter to: that of the last plane, beyond `from` when there are several.
    /// - Parameter count: the planes, at least one; a single plane lies at `from`.
    /// - Parameter size: the width and the height of each plane, in millimeters.
    /// - Parameter pixelSpacing: the size of its square pixels; a pixel is centered on the center of the plane.
    /// - Parameter frameOfReferenceUID: the Frame of Reference of the planes, that of the volume they cut.
    /// - Returns: the planes, nil when the directions are not orthogonal, the distances not in order or a size not positive.
    public func planes(row: [Double], column: [Double], from: Double, to: Double, count: Int, size: Double,
                       pixelSpacing: Double, frameOfReferenceUID: String? = nil) -> DICOMVolume.PlaneStack? {
        guard row.count == 3, column.count == 3, let u = Self.unit(row), let v = Self.unit(column), abs(Self.dot(u, v)) < 1e-6,
              count >= 1, from.isFinite, to.isFinite, count == 1 || to > from,
              size > 0, size.isFinite, pixelSpacing > 0, pixelSpacing.isFinite else { return nil }
        let normal = Self.cross(u, v)
        // An odd number of pixels: the middle one is centered on the center of the plane.
        let half = max(0, Int((size / 2 / pixelSpacing).rounded()))
        let center = (0..<3).map { self.center[$0] + normal[$0] * from }
        let position = (0..<3).map { center[$0] - (u[$0] + v[$0]) * Double(half) * pixelSpacing }
        guard let plane = DICOMImagePlane(position: position, orientation: u + v),
              let first = DICOMImageGeometry(plane: plane, columns: 2 * half + 1, rows: 2 * half + 1, rowSpacing: pixelSpacing,
                                             columnSpacing: pixelSpacing, frameOfReferenceUID: frameOfReferenceUID)
        else { return nil }
        let spacing = count > 1 ? (to - from) / Double(count - 1) : pixelSpacing
        return DICOMVolume.PlaneStack(first: first, spacing: spacing, count: count)
    }

    static func dot(_ a: [Double], _ b: [Double]) -> Double { a[0] * b[0] + a[1] * b[1] + a[2] * b[2] }

    static func cross(_ a: [Double], _ b: [Double]) -> [Double] {
        [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]
    }

    static func unit(_ v: [Double]) -> [Double]? {
        let length = dot(v, v).squareRoot()
        return length > 1e-9 && length.isFinite ? v.map { $0 / length } : nil
    }
}
