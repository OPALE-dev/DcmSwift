//
//  DICOMVolumeCurved.swift
//  DcmSwift
//
//  A volume cut along a curve (curved planar reformation): a curve through
//  points of the patient (centripetal Catmull-Rom spline), sampled evenly
//  along its length; the surface it sweeps along a direction, unrolled into
//  an image whose columns follow the curve and whose rows follow that
//  direction (a dental panoramic, a vessel straightened); and the planes
//  perpendicular to the curve along it (cross-sections). Not defined by the
//  standard: the geometry of the planes is that of PS3.3 C.7.6.2.1.1.
//

import Foundation

/// A smooth curve through points of the patient: the centripetal
/// Catmull-Rom spline through them, which neither loops nor overshoots
/// between close points. The first and the last segments are continued by
/// points mirrored beyond the ends; two points make a straight segment.
public struct DICOMCurve: Sendable, Equatable {
    /// A point of the curve sampled along its length.
    public struct Sample: Sendable, Equatable {
        /// x, y and z in the patient, in millimeters.
        public let position: [Double]
        /// The direction the curve goes there, of length 1.
        public let tangent: [Double]
        /// The length of the curve from its start to the point, in millimeters.
        public let distance: Double
    }

    /// The points the curve goes through, in order; two that follow each other at the same place are one.
    public let points: [[Double]]
    /// The curve as short segments, its length along them.
    private let polyline: [[Double]]
    private let lengths: [Double]

    /// The curve through points of the patient; nil with fewer than two
    /// distinct points or a point that is not three finite numbers.
    ///
    /// - Parameter points: x, y and z of each point, in millimeters, in order.
    public init?(points: [[Double]]) {
        var kept: [[Double]] = []
        for point in points {
            guard point.count == 3, point.allSatisfy(\.isFinite) else { return nil }
            if let last = kept.last, Self.distance(last, point) < 1e-9 { continue }
            kept.append(point)
        }
        guard kept.count >= 2 else { return nil }
        self.points = kept
        polyline = Self.spline(through: kept, perSegment: 64)
        var lengths = [0.0]
        for index in 1..<polyline.count { lengths.append(lengths[index - 1] + Self.distance(polyline[index - 1], polyline[index])) }
        self.lengths = lengths
    }

    public static func == (a: DICOMCurve, b: DICOMCurve) -> Bool { a.points == b.points }

    /// The length of the curve, in millimeters.
    public var length: Double { lengths.last ?? 0 }

    /// The curve as a polyline, so many segments between two of its points.
    ///
    /// - Parameter perSegment: the segments between two points, at least 1.
    public func polyline(perSegment: Int = 16) -> [[Double]] {
        Self.spline(through: points, perSegment: max(1, perSegment))
    }

    /// The point of the curve at a length from its start, with its direction;
    /// the ends for a length beyond them.
    ///
    /// - Parameter distance: in millimeters from the first point.
    public func sample(at distance: Double) -> Sample {
        let distance = min(max(distance, 0), length)
        let position = position(at: distance)
        // The direction over a short length around the point, within the curve.
        let h = max(length * 1e-3, 1e-6)
        let before = self.position(at: max(0, distance - h)), after = self.position(at: min(length, distance + h))
        let tangent = Self.unit(zip(after, before).map { $0 - $1 }) ?? [1, 0, 0]
        return Sample(position: position, tangent: tangent, distance: distance)
    }

    /// Points evenly spaced along the curve from its start, the last within
    /// a spacing of its end.
    ///
    /// - Parameter spacing: the length between two samples, in millimeters, above 0.
    public func samples(spacing: Double) -> [Sample] {
        guard spacing > 0, spacing.isFinite else { return [] }
        let count = Int((length / spacing + 1e-9).rounded(.down)) + 1
        return (0..<count).map { sample(at: Double($0) * spacing) }
    }

    /// The point at a length along the polyline.
    private func position(at distance: Double) -> [Double] {
        // The segment the length falls in, by halves.
        var low = 0, high = lengths.count - 1
        while high - low > 1 {
            let middle = (low + high) / 2
            if lengths[middle] <= distance { low = middle } else { high = middle }
        }
        let span = lengths[high] - lengths[low]
        let t = span > 0 ? (distance - lengths[low]) / span : 0
        return zip(polyline[low], polyline[high]).map { $0 + ($1 - $0) * t }
    }

    // MARK: - Spline

    static func distance(_ a: [Double], _ b: [Double]) -> Double {
        zip(a, b).map { ($0 - $1) * ($0 - $1) }.reduce(0, +).squareRoot()
    }

    static func unit(_ v: [Double]) -> [Double]? {
        let length = v.map { $0 * $0 }.reduce(0, +).squareRoot()
        return length > 1e-12 ? v.map { $0 / length } : nil
    }

    /// The centripetal Catmull-Rom spline through points (Barry and Goldman's pyramid, α = 0.5).
    static func spline(through points: [[Double]], perSegment: Int) -> [[Double]] {
        guard points.count >= 2 else { return points }
        let n = points.count
        let before = zip(points[0], points[1]).map { 2 * $0 - $1 }
        let after = zip(points[n - 1], points[n - 2]).map { 2 * $0 - $1 }
        let all = [before] + points + [after]
        var out: [[Double]] = [points[0]]
        for segment in 0..<(n - 1) {
            let p0 = all[segment], p1 = all[segment + 1], p2 = all[segment + 2], p3 = all[segment + 3]
            let t0 = 0.0
            let t1 = t0 + max(distance(p0, p1).squareRoot(), 1e-9)
            let t2 = t1 + max(distance(p1, p2).squareRoot(), 1e-9)
            let t3 = t2 + max(distance(p2, p3).squareRoot(), 1e-9)
            func mix(_ a: [Double], _ b: [Double], _ ta: Double, _ tb: Double, _ t: Double) -> [Double] {
                let w = (t - ta) / (tb - ta)
                return zip(a, b).map { $0 + ($1 - $0) * w }
            }
            for step in 1...perSegment {
                let t = t1 + (t2 - t1) * Double(step) / Double(perSegment)
                let a1 = mix(p0, p1, t0, t1, t), a2 = mix(p1, p2, t1, t2, t), a3 = mix(p2, p3, t2, t3, t)
                let b1 = mix(a1, a2, t0, t2, t), b2 = mix(a2, a3, t1, t3, t)
                out.append(step == perSegment ? p2 : mix(b1, b2, t1, t2, t))
            }
        }
        return out
    }
}


extension DICOMVolume {
    /// The surface a curve sweeps along a direction, unrolled: each column a
    /// point of the curve, each row a height along the direction, the first
    /// row the highest. A point of the surface is moved across the curve,
    /// orthogonally to the direction, for a thick reformation.
    public struct CurvedReformation: Sendable, Equatable {
        /// The points of the curve, one a column, as far apart as the pixels.
        public let samples: [DICOMCurve.Sample]
        /// The direction the rows go up along, of length 1.
        public let up: [Double]
        /// The size of the pixels along the curve and along `up`, in millimeters.
        public let spacing: Double
        public let rows: Int
        /// The height of the first row along `up`, from the origin of the patient, in millimeters.
        public let top: Double

        public var columns: Int { samples.count }

        /// The direction across the curve at a column, orthogonal to the curve
        /// and to `up`: the tangent × `up`, of length 1.
        public func across(at column: Int) -> [Double] {
            let t = samples[min(max(column, 0), samples.count - 1)].tangent
            return Self.across(tangent: t, up: up)
        }

        /// The direction across a curve going along a tangent, orthogonal to it and to `up`: tangent × `up`, of length 1.
        public static func across(tangent t: [Double], up u: [Double]) -> [Double] {
            DICOMCurve.unit([t[1] * u[2] - t[2] * u[1], t[2] * u[0] - t[0] * u[2], t[0] * u[1] - t[1] * u[0]]) ?? [0, 0, 0]
        }

        /// The height of a row along `up`, in millimeters.
        public func height(ofRow row: Double) -> Double { top - row * spacing }

        /// The point of the patient at the center of a pixel, moved across the
        /// curve by an offset; between two columns, between their points.
        ///
        /// - Parameter column: from 0, along the curve.
        /// - Parameter row: from 0, the highest.
        /// - Parameter offset: across the curve, in millimeters, toward `across`.
        public func patientPosition(column: Double, row: Double, offset: Double = 0) -> [Double] {
            let last = samples.count - 1
            let c = min(max(column, 0), Double(last))
            let lower = Int(c.rounded(.down)), upper = min(lower + 1, last)
            let w = c - Double(lower)
            let base = zip(samples[lower].position, samples[upper].position).map { $0 + ($1 - $0) * w }
            let a = zip(across(at: lower), across(at: upper)).map { $0 + ($1 - $0) * w }
            let lift = height(ofRow: row) - Self.dot(base, up)
            return (0..<3).map { base[$0] + up[$0] * lift + a[$0] * offset }
        }

        /// Where a point of the patient falls on the reformation: the column of
        /// the nearest point of the curve, refined along its direction, the row
        /// of its height, and how far across the curve it lies, in millimeters.
        public func place(of point: [Double]) -> (column: Double, row: Double, offset: Double)? {
            guard !samples.isEmpty, point.count == 3 else { return nil }
            // Compared across `up`: the height does not choose the column.
            func flat(_ v: [Double]) -> [Double] {
                let along = Self.dot(v, up)
                return zip(v, up).map { $0 - $1 * along }
            }
            let target = flat(point)
            var best = 0, nearest = Double.infinity
            for (index, sample) in samples.enumerated() {
                let d = DICOMCurve.distance(flat(sample.position), target)
                if d < nearest { nearest = d; best = index }
            }
            let offset = zip(target, flat(samples[best].position)).map { $0 - $1 }
            let along = Self.dot(offset, flat(samples[best].tangent)) / spacing
            let column = min(max(Double(best) + min(max(along, -0.5), 0.5), 0), Double(samples.count - 1))
            return (column, (top - Self.dot(point, up)) / spacing, Self.dot(offset, across(at: best)))
        }

        static func dot(_ a: [Double], _ b: [Double]) -> Double { a[0] * b[0] + a[1] * b[1] + a[2] * b[2] }
    }

    /// How far the volume reaches along a direction, from the origin of the patient: the lowest and the highest of its outer voxels.
    func reach(along direction: [Double]) -> (low: Double, high: Double) {
        let heights = corners.map { CurvedReformation.dot($0, direction) }
        return (heights.min() ?? 0, heights.max() ?? 0)
    }

    /// The reformation of the volume along a curve: square pixels, one
    /// column every `spacing` along the curve, rows from the top of the
    /// volume along `up` to its bottom.
    ///
    /// - Parameter curve: the curve, typically drawn on a slice orthogonal to `up`.
    /// - Parameter up: the direction of the rows, upward; of any length but zero.
    /// - Parameter spacing: the size of the pixels; the finest spacing of the volume by default.
    /// - Returns: nil when `up` is zero or the spacing is not positive.
    public func curvedReformation(along curve: DICOMCurve, up: [Double], spacing: Double? = nil) -> CurvedReformation? {
        let step = spacing ?? finestSpacing
        guard up.count == 3, let u = DICOMCurve.unit(up), step > 0, step.isFinite else { return nil }
        let samples = curve.samples(spacing: step)
        guard !samples.isEmpty else { return nil }
        let (low, high) = reach(along: u)
        let rows = Int(((high - low) / step - 1e-9).rounded(.up)) + 1
        return CurvedReformation(samples: samples, up: u, spacing: step, rows: rows, top: high)
    }

    /// The values of a reformation, row by row: each interpolated between the
    /// eight voxels around its point (trilinear), nan outside the volume. A
    /// thickness projects the points across the curve, as far apart as the
    /// pixels, by their maximum, their minimum or their mean; nan only where
    /// all of them are outside.
    ///
    /// - Parameter reformation: from `curvedReformation(along:up:spacing:)`.
    /// - Parameter thickness: across the curve, in millimeters; 0 for the surface alone.
    /// - Parameter projection: how the points across the curve become one value.
    public func values(on reformation: CurvedReformation, thickness: Double = 0,
                       projection: Projection = .maximum) -> [Float] {
        let offsets = Self.offsets(thickness: thickness, spacing: reformation.spacing)
        let columns = reformation.columns, rows = reformation.rows
        var out = [Float](repeating: .nan, count: columns * rows)
        values.withUnsafeBufferPointer { voxels in
            for column in 0..<columns {
                let top = place(of: reformation.patientPosition(column: Double(column), row: 0))
                let down = place(of: reformation.patientPosition(column: Double(column), row: 1))
                let perRow = (down.column - top.column, down.row - top.row, down.slice - top.slice)
                let side = place(of: reformation.patientPosition(column: Double(column), row: 0, offset: 1))
                let perMillimeter = (side.column - top.column, side.row - top.row, side.slice - top.slice)
                for row in 0..<rows {
                    let y = Double(row)
                    var kept: [Float] = []
                    kept.reserveCapacity(offsets.count)
                    for offset in offsets {
                        let value = interpolated(voxels, top.column + perRow.0 * y + perMillimeter.0 * offset,
                                                 top.row + perRow.1 * y + perMillimeter.1 * offset,
                                                 top.slice + perRow.2 * y + perMillimeter.2 * offset)
                        if !value.isNaN { kept.append(value) }
                    }
                    out[row * columns + column] = Self.project(kept, projection)
                }
            }
        }
        return out
    }

    /// The values on an image plane (see `values(on:step:)`) projected over a
    /// thickness along its normal: planes as far apart as the smaller of its
    /// pixel spacings, centered on it, by their maximum, their minimum or their mean.
    ///
    /// - Parameter geometry: the plane at the middle of the thickness.
    /// - Parameter thickness: in millimeters; 0 for the plane alone.
    /// - Parameter projection: how the values along the normal become one.
    public func values(on geometry: DICOMImageGeometry, thickness: Double,
                       projection: Projection) -> [Float] {
        let step = min(geometry.rowSpacing, geometry.columnSpacing)
        let offsets = Self.offsets(thickness: thickness, spacing: step)
        guard offsets.count > 1 else { return values(on: geometry).values }
        let normal = geometry.plane.normal
        let layers = offsets.map { offset -> [Float] in
            let position = zip(geometry.plane.position, normal).map { $0 + $1 * offset }
            guard let plane = DICOMImagePlane(position: position, orientation: geometry.plane.row + geometry.plane.column),
                  let moved = DICOMImageGeometry(plane: plane, columns: geometry.columns, rows: geometry.rows,
                                                 rowSpacing: geometry.rowSpacing, columnSpacing: geometry.columnSpacing,
                                                 frameOfReferenceUID: geometry.frameOfReferenceUID)
            else { return [] }
            return values(on: moved).values
        }
        let count = geometry.columns * geometry.rows
        return (0..<count).map { pixel in
            Self.project(layers.compactMap { $0.count == count && !$0[pixel].isNaN ? $0[pixel] : nil }, projection)
        }
    }

    /// The offsets of a thickness, centered on 0, `spacing` apart.
    static func offsets(thickness: Double, spacing: Double) -> [Double] {
        guard thickness > 0, spacing > 0 else { return [0] }
        let count = max(1, Int((thickness / spacing).rounded()))
        return (0..<count).map { (Double($0) - Double(count - 1) / 2) * spacing }
    }

    static func project(_ values: [Float], _ projection: Projection) -> Float {
        guard let first = values.first else { return .nan }
        switch projection {
        case .maximum: return values.max() ?? first
        case .minimum: return values.min() ?? first
        case .average: return values.reduce(0, +) / Float(values.count)
        }
    }

    /// A plane perpendicular to a curve at one of its points, and where along the curve it is.
    public struct CrossSection: Sendable, Equatable {
        /// Its pixels: rows across the curve, toward the tangent × `up`; columns down along `up`.
        public let geometry: DICOMImageGeometry
        /// The point of the curve it is centered on.
        public let sample: DICOMCurve.Sample
        /// The pixel of that point, moved to the height of the curve.
        public let center: DICOMImageGeometry.Point
    }

    /// The planes perpendicular to a curve at points evenly spaced along it:
    /// each a section of the volume `width` wide across the curve, centered
    /// on it, and as high as the volume along `up`, its normal the direction
    /// of the curve. Square pixels.
    ///
    /// - Parameter curve: the curve the planes are perpendicular to.
    /// - Parameter up: the direction their columns go up along, of any length but zero.
    /// - Parameter interval: the length of the curve between two planes, in millimeters.
    /// - Parameter width: across the curve, in millimeters.
    /// - Parameter start: the length of the curve before the first plane.
    /// - Parameter spacing: the size of the pixels; the finest spacing of the volume by default.
    /// - Returns: the planes, from the start of the curve; nil when an argument is not valid.
    public func crossSections(along curve: DICOMCurve, up: [Double], interval: Double, width: Double,
                              start: Double = 0, spacing: Double? = nil) -> [CrossSection]? {
        let step = spacing ?? finestSpacing
        guard up.count == 3, let u = DICOMCurve.unit(up), step > 0, step.isFinite, interval > 0, interval.isFinite,
              width > 0, width.isFinite, start >= 0 else { return nil }
        let (low, high) = reach(along: u)
        let rows = Int(((high - low) / step - 1e-9).rounded(.up)) + 1
        let half = Int((width / 2 / step).rounded())
        let columns = 2 * half + 1
        var sections: [CrossSection] = []
        var distance = start
        while distance <= curve.length + 1e-9 {
            let sample = curve.sample(at: distance)
            // The tangent flattened across `up`: the planes stand along it.
            let along = CurvedReformation.dot(sample.tangent, u)
            let tangent = DICOMCurve.unit(zip(sample.tangent, u).map { $0 - $1 * along }) ?? sample.tangent
            let across = CurvedReformation.across(tangent: tangent, up: u)
            let lift = high - CurvedReformation.dot(sample.position, u)
            let position = (0..<3).map { sample.position[$0] + u[$0] * lift - across[$0] * Double(half) * step }
            guard let plane = DICOMImagePlane(position: position, orientation: across + u.map { -$0 }),
                  let geometry = DICOMImageGeometry(plane: plane, columns: columns, rows: rows, rowSpacing: step,
                                                    columnSpacing: step, frameOfReferenceUID: first.frameOfReferenceUID)
            else { return nil }
            sections.append(CrossSection(geometry: geometry, sample: sample, center: .init(column: Double(half), row: lift / step)))
            distance += interval
        }
        return sections
    }

    /// Points along a band of dense voxels seen across the sections of an
    /// axis, such as a dental arch: the voxels at or above a threshold in
    /// any of the sections given, grouped by their angle around the center
    /// of them all, in as many sectors; the center of each sector that holds
    /// enough of them, in order of angle, from the end of the widest gap
    /// between sectors. The points lie on the middle section of those given.
    ///
    /// - Parameter axis: the axis the sections are orthogonal to: the slices
    ///   by default, the rows or the columns for a stack acquired across the band.
    /// - Parameter slices: the sections looked through, by their index along `axis`.
    /// - Parameter threshold: the least value of a dense voxel.
    /// - Parameter sectors: how many sectors the turn is cut into, at least 4.
    /// - Parameter minimumVoxels: the least a sector holds to give a point.
    /// - Returns: x, y and z of each point, in millimeters; empty without dense voxels.
    public func angularCenterline(along axis: Axis = .slice, slices: ClosedRange<Int>, threshold: Float, sectors: Int = 24,
                                  minimumVoxels: Int = 4) -> [[Double]] {
        let count = count(along: axis)
        guard count > 0 else { return [] }
        let range = max(0, slices.lowerBound)...min(count - 1, max(0, slices.upperBound))
        let sectors = max(4, sectors)
        // The two directions of a section, by voxel index: (size, stride, spacing, direction).
        let normal = first.plane.normal
        typealias Direction = (size: Int, stride: Int, spacing: Double, vector: [Double])
        let column: Direction = (columns, 1, first.columnSpacing, first.plane.row)
        let row: Direction = (rows, columns, first.rowSpacing, first.plane.column)
        let slice: Direction = (depth, rows * columns, sliceSpacing, normal)
        let (u, v, w): (Direction, Direction, Direction) = switch axis {
        case .slice: (column, row, slice)
        case .row: (column, slice, row)
        case .column: (row, slice, column)
        }
        var dense = [Bool](repeating: false, count: u.size * v.size)
        values.withUnsafeBufferPointer { voxels in
            for section in range {
                for b in 0..<v.size {
                    let start = section * w.stride + b * v.stride
                    for a in 0..<u.size where !dense[b * u.size + a] && voxels[start + a * u.stride] >= threshold {
                        dense[b * u.size + a] = true
                    }
                }
            }
        }
        var sumA = 0.0, sumB = 0.0, total = 0
        for pixel in dense.indices where dense[pixel] {
            sumA += Double(pixel % u.size); sumB += Double(pixel / u.size); total += 1
        }
        guard total > 0 else { return [] }
        let center = (a: sumA / Double(total), b: sumB / Double(total))
        var sums = [(a: Double, b: Double, count: Int)](repeating: (0, 0, 0), count: sectors)
        for pixel in dense.indices where dense[pixel] {
            let a = Double(pixel % u.size), b = Double(pixel / u.size)
            // In millimeters: the angles of a band are those of the patient.
            let angle = atan2((b - center.b) * v.spacing, (a - center.a) * u.spacing)
            let sector = min(sectors - 1, Int((angle + .pi) / (2 * .pi) * Double(sectors)))
            sums[sector].a += a; sums[sector].b += b; sums[sector].count += 1
        }
        let full = sums.indices.filter { sums[$0].count >= max(1, minimumVoxels) }
        guard !full.isEmpty else { return [] }
        // The widest gap between two sectors that give a point, around the turn: the band starts after it.
        var startAt = 0, widest = -1
        for (index, sector) in full.enumerated() {
            let next = full[(index + 1) % full.count]
            let gap = (next - sector + sectors) % sectors
            if gap > widest { widest = gap; startAt = (index + 1) % full.count }
        }
        let ordered = (0..<full.count).map { full[($0 + startAt) % full.count] }
        let middle = Double(range.lowerBound + range.upperBound) / 2
        let origin = first.plane.position
        return ordered.map { sector in
            let sum = sums[sector]
            let a = sum.a / Double(sum.count), b = sum.b / Double(sum.count)
            let (da, db, dw) = (a * u.spacing, b * v.spacing, middle * w.spacing)
            return (0..<3).map { (axis: Int) -> Double in
                let inPlane: Double = u.vector[axis] * da + v.vector[axis] * db
                return origin[axis] + inPlane + w.vector[axis] * dw
            }
        }
    }
}
