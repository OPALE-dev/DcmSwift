//
//  DICOMDeformableSpatialRegistration.swift
//  DcmSwift
//
//  A Deformable Spatial Registration (PS3.3 A.39.2, C.20.3): for each
//  source Frame of Reference, where a point of the Registered Frame of
//  Reference lies in the source. A matrix first, then the offset of a grid
//  of vectors interpolated at the point, then another matrix (Equation
//  C.20.3-1). The registration goes one way: from the Registered space to
//  the source, which is what resampling the source over registered images
//  needs. It is not inverted here.
//

import Foundation

public struct DICOMDeformableSpatialRegistration: Sendable {
    public static let sopClassUID = "1.2.840.10008.5.1.4.1.1.66.3"

    /// The Item of a Deformable Registration Grid Sequence (0064,0005): a
    /// grid of vectors in the Registered Frame of Reference (C.20.3.1.2).
    public struct Grid: Sendable {
        /// Image Position (Patient): the center of the first voxel, in millimeters.
        public let position: [Double]
        /// The directions of the grid: along its rows (X), down its columns (Y), and their cross product (Z).
        public let xDirection: [Double]
        public let yDirection: [Double]
        public let zDirection: [Double]
        /// Grid Dimensions (0064,0007): voxels along X, Y and Z.
        public let dimensions: (x: Int, y: Int, z: Int)
        /// Grid Resolution (0064,0008): the size of a voxel along X, Y and Z, in millimeters.
        public let resolution: (x: Double, y: Double, z: Double)
        /// Vector Grid Data (0064,0009): dx, dy, dz of each voxel, in millimeters; index = (k × Y + j) × X + i.
        public let vectors: [Float]

        /// The offset of the voxel (i, j, k); nil when the file says it is undefined (NaN).
        public func vector(_ i: Int, _ j: Int, _ k: Int) -> (Double, Double, Double)? {
            let index = ((k * dimensions.y + j) * dimensions.x + i) * 3
            let x = vectors[index], y = vectors[index + 1], z = vectors[index + 2]
            return x.isNaN || y.isNaN || z.isNaN ? nil : (Double(x), Double(y), Double(z))
        }

        /// The place of a point among the voxels of the grid: 0 at the center of the first one.
        public func place(of point: [Double]) -> (i: Double, j: Double, k: Double) {
            let offset = [point[0] - position[0], point[1] - position[1], point[2] - position[2]]
            func along(_ direction: [Double], _ size: Double) -> Double {
                (offset[0] * direction[0] + offset[1] * direction[1] + offset[2] * direction[2]) / size
            }
            return (along(xDirection, resolution.x), along(yDirection, resolution.y), along(zDirection, resolution.z))
        }

        /// The offset at a point of the Registered Frame of Reference,
        /// interpolated between the eight voxels around it; nil outside
        /// the grid, or where one of those voxels is undefined.
        public func displacement(at point: [Double]) -> [Double]? {
            let place = place(of: point)
            let tolerance = 1e-6
            let limits = (Double(dimensions.x - 1), Double(dimensions.y - 1), Double(dimensions.z - 1))
            guard place.i >= -tolerance, place.j >= -tolerance, place.k >= -tolerance,
                  place.i <= limits.0 + tolerance, place.j <= limits.1 + tolerance, place.k <= limits.2 + tolerance else { return nil }
            let i = min(max(place.i, 0), limits.0), j = min(max(place.j, 0), limits.1), k = min(max(place.k, 0), limits.2)
            let i0 = Int(i), j0 = Int(j), k0 = Int(k)
            let i1 = min(i0 + 1, dimensions.x - 1), j1 = min(j0 + 1, dimensions.y - 1), k1 = min(k0 + 1, dimensions.z - 1)
            let fi = i - Double(i0), fj = j - Double(j0), fk = k - Double(k0)
            var sum = [0.0, 0.0, 0.0]
            for (kk, wk) in [(k0, 1 - fk), (k1, fk)] where wk > 0 {
                for (jj, wj) in [(j0, 1 - fj), (j1, fj)] where wj > 0 {
                    for (ii, wi) in [(i0, 1 - fi), (i1, fi)] where wi > 0 {
                        guard let vector = vector(ii, jj, kk) else { return nil }
                        let weight = wi * wj * wk
                        sum[0] += vector.0 * weight; sum[1] += vector.1 * weight; sum[2] += vector.2 * weight
                    }
                }
            }
            return sum
        }

        /// The longest offset of the grid, in millimeters; the undefined ones left out.
        /// The point of the grid nearest a point: the point itself when it lies within the grid.
        public func nearestPointWithin(_ point: [Double]) -> [Double] {
            let place = place(of: point)
            let i = min(max(place.i, 0), Double(dimensions.x - 1))
            let j = min(max(place.j, 0), Double(dimensions.y - 1))
            let k = min(max(place.k, 0), Double(dimensions.z - 1))
            guard i != place.i || j != place.j || k != place.k else { return point }
            return (0..<3).map { axis -> Double in
                let alongX: Double = i * resolution.x * xDirection[axis]
                let alongY: Double = j * resolution.y * yDirection[axis]
                let alongZ: Double = k * resolution.z * zDirection[axis]
                return position[axis] + alongX + alongY + alongZ
            }
        }

        public var maximumDisplacement: Double {
            var longest = 0.0
            for index in stride(from: 0, to: vectors.count - 2, by: 3) {
                let x = Double(vectors[index]), y = Double(vectors[index + 1]), z = Double(vectors[index + 2])
                let length = (x * x + y * y + z * z).squareRoot()
                if length.isFinite, length > longest { longest = length }
            }
            return longest
        }
    }

    /// An Item of the Deformable Registration Sequence (0064,0002).
    public struct Registration: Sendable {
        /// Source Frame of Reference UID (0064,0003).
        public let sourceFrameOfReferenceUID: String?
        /// The matrix applied before the offsets, and the one applied after; nil for none.
        public let preDeformation: DICOMAffineTransform?
        public let postDeformation: DICOMAffineTransform?
        /// The grid of offsets; nil when the Item deforms nothing: its matrices alone apply.
        public let grid: Grid?
        /// Frame of Reference Transformation Comment (3006,00C8).
        public let comment: String?
        /// The SOP Instance UIDs of its Referenced Image Sequence.
        public let referencedSOPInstanceUIDs: [String]

        /// Where a point of the Registered Frame of Reference lies in the
        /// source (Equation C.20.3-1): the matrix before, the offset of
        /// the grid at the point, the matrix after. nil where the grid
        /// gives no offset: outside it, or at an undefined voxel.
        /// - Parameter point: x, y and z in the Registered Frame of Reference, in millimeters.
        public func sourcePoint(ofRegistered point: [Double]) -> [Double]? {
            var moved = preDeformation?.apply(to: point) ?? point
            if let grid {
                guard let offset = grid.displacement(at: point) else { return nil }
                moved = [moved[0] + offset[0], moved[1] + offset[1], moved[2] + offset[2]]
            }
            return postDeformation?.apply(to: moved) ?? moved
        }

        /// Where a point of the source lies in the Registered Frame of Reference: the inverse of
        /// ``sourcePoint(ofRegistered:)``, which the standard does not give. The matrix after is
        /// undone, then the point p with Mpre·p + D(p) = q is sought by fixed-point iteration,
        /// p ← Mpre⁻¹·(q − D(p)), from p = Mpre⁻¹·q. It converges where the offsets change less
        /// than the distances between points, as in a field without folds. nil where it does not
        /// reach `tolerance` in `iterations` steps, where the grid gives no offset, or where a
        /// matrix cannot be inverted.
        /// - Parameters:
        ///   - point: x, y and z in the source Frame of Reference, in millimeters.
        ///   - tolerance: how far from the point its image may land, in millimeters.
        ///   - iterations: the most steps tried.
        public func registeredPoint(ofSource point: [Double], tolerance: Double = 0.01, iterations: Int = 30) -> [Double]? {
            guard point.count == 3 else { return nil }
            var target = point
            if let postDeformation {
                guard let inverse = postDeformation.inverse else { return nil }
                target = inverse.apply(to: point)
            }
            let pre = preDeformation.map { $0.inverse } ?? .some(.identity)
            guard let pre else { return nil }
            var guess = pre.apply(to: target)
            guard let grid else { return guess }
            for _ in 0..<iterations {
                // A guess outside the grid takes the offset of the nearest point within it.
                guard let offset = grid.displacement(at: grid.nearestPointWithin(guess)) else { return nil }
                let next = pre.apply(to: [target[0] - offset[0], target[1] - offset[1], target[2] - offset[2]])
                let moved = zip(next, guess).map { abs($0 - $1) }.max() ?? 0
                guess = next
                if moved < tolerance / 4 { break }
            }
            // The point found carries back to the point given, or it is not one.
            guard let back = sourcePoint(ofRegistered: guess) else { return nil }
            let error = zip(back, point).map { ($0 - $1) * ($0 - $1) }.reduce(0, +).squareRoot()
            return error <= tolerance ? guess : nil
        }
    }

    /// The Registered Frame of Reference: that of the object (0020,0052).
    public let frameOfReferenceUID: String?
    public let contentLabel: String?
    public let contentDescription: String?
    public let registrations: [Registration]
    /// What was left out, and why.
    public let issues: [String]

    /// The Item that registers a source Frame of Reference.
    /// - Parameter source: the Source Frame of Reference UID.
    public func registration(fromSource source: String) -> Registration? {
        registrations.first { $0.sourceFrameOfReferenceUID == source }
    }

    /// A Deformable Spatial Registration; nil unless the Data Set is one, by its SOP Class.
    /// - Parameter dataSet: the Data Set of the object.
    public init?(dataSet: DataSet) {
        typealias R = DICOMSpatialReading
        guard R.trimmed(dataSet.string(forTag: "SOPClassUID")) == Self.sopClassUID else { return nil }
        frameOfReferenceUID = R.trimmed(dataSet.string(forTag: "FrameOfReferenceUID"))
        contentLabel = R.trimmed(dataSet.string(forTag: "ContentLabel"))
        contentDescription = R.trimmed(dataSet.string(forTag: "ContentDescription"))
        var registrations: [Registration] = []
        var issues: [String] = []
        for (index, item) in R.items(dataSet.element(forTagName: "DeformableRegistrationSequence")).enumerated() {
            let name = "Item \(index + 1)"
            var isValid = true
            func matrix(_ sequence: String) -> DICOMAffineTransform? {
                guard let entry = R.items(item.element(withName: sequence)).first else { return nil }
                guard let transform = DICOMAffineTransform(entry.element(withName: "FrameOfReferenceTransformationMatrix")?.decodedNumbers ?? []) else {
                    issues.append("\(name): the matrix of \(sequence) is not sixteen numbers whose last row is 0 0 0 1")
                    isValid = false
                    return nil
                }
                return transform
            }
            let pre = matrix("PreDeformationMatrixRegistrationSequence")
            let post = matrix("PostDeformationMatrixRegistrationSequence")
            var grid: Grid?
            if let entry = R.items(item.element(withName: "DeformableRegistrationGridSequence")).first {
                let position = entry.element(withName: "ImagePositionPatient")?.decodedNumbers ?? []
                let orientation = entry.element(withName: "ImageOrientationPatient")?.decodedNumbers ?? []
                let dimensions = entry.element(withName: "GridDimensions")?.decodedNumbers.map { Int($0) } ?? []
                let resolution = entry.element(withName: "GridResolution")?.decodedNumbers ?? []
                let vectors = R.floats(entry.element(withName: "VectorGridData"))
                if position.count == 3, orientation.count == 6, dimensions.count == 3, resolution.count == 3,
                   dimensions.allSatisfy({ $0 > 0 }), resolution.allSatisfy({ $0 > 0 }),
                   vectors.count == dimensions[0] * dimensions[1] * dimensions[2] * 3 {
                    let x = Array(orientation[0..<3]), y = Array(orientation[3..<6])
                    let z = [x[1] * y[2] - x[2] * y[1], x[2] * y[0] - x[0] * y[2], x[0] * y[1] - x[1] * y[0]]
                    grid = Grid(position: position, xDirection: x, yDirection: y, zDirection: z,
                                dimensions: (dimensions[0], dimensions[1], dimensions[2]),
                                resolution: (resolution[0], resolution[1], resolution[2]), vectors: vectors)
                } else {
                    let expected = dimensions.count == 3 ? dimensions[0] * dimensions[1] * dimensions[2] * 3 : 0
                    issues.append("\(name): its grid does not hold together (\(vectors.count) values of Vector Grid Data, \(expected) expected from Grid Dimensions)")
                    isValid = false
                }
            }
            guard isValid else { continue }
            let images = R.items(item.element(withName: "ReferencedImageSequence")).compactMap { R.text($0, "ReferencedSOPInstanceUID") }
            registrations.append(Registration(sourceFrameOfReferenceUID: R.text(item, "SourceFrameOfReferenceUID"),
                                              preDeformation: pre, postDeformation: post, grid: grid,
                                              comment: R.text(item, "FrameOfReferenceTransformationComment"),
                                              referencedSOPInstanceUIDs: images))
        }
        if registrations.isEmpty, issues.isEmpty { issues.append("Deformable Registration Sequence (0064,0002) is missing or empty") }
        self.registrations = registrations
        self.issues = issues
    }
}
