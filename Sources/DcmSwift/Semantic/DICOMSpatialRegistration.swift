//
//  DICOMSpatialRegistration.swift
//  DcmSwift
//
//  A Spatial Registration (PS3.3 A.39, C.20.2): for each Frame of
//  Reference it registers, the matrix that takes a point of that Frame of
//  Reference to the Registered one, which is the Frame of Reference of the
//  object itself. Two registered Frames of Reference are related through
//  it. A Deformable Spatial Registration (A.40) is recognized, not applied.
//

import Foundation

/// A transformation of the points of the patient: a 4 × 4 matrix whose
/// last row is 0 0 0 1 (PS3.3 C.20.2.1.1).
public struct DICOMAffineTransform: Sendable, Equatable {
    /// The sixteen values, row by row.
    public let matrix: [Double]

    public static let identity = DICOMAffineTransform(unchecked: [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1])

    private init(unchecked matrix: [Double]) { self.matrix = matrix }

    /// A transformation from its sixteen values, row by row; nil unless
    /// they are sixteen finite numbers whose last row is 0 0 0 1.
    public init?(_ values: [Double]) {
        guard values.count == 16, values.allSatisfy(\.isFinite),
              abs(values[12]) < 1e-9, abs(values[13]) < 1e-9, abs(values[14]) < 1e-9, abs(values[15] - 1) < 1e-9 else { return nil }
        matrix = values
    }

    /// A point transformed: x, y and z in millimeters.
    public func apply(to point: [Double]) -> [Double] {
        var out = apply(toDirection: point)
        for row in 0..<3 { out[row] += matrix[row * 4 + 3] }
        return out
    }

    /// A direction transformed: turned and scaled, not moved.
    public func apply(toDirection vector: [Double]) -> [Double] {
        var out: [Double] = [0, 0, 0]
        for row in 0..<3 {
            let x: Double = matrix[row * 4] * vector[0], y: Double = matrix[row * 4 + 1] * vector[1], z: Double = matrix[row * 4 + 2] * vector[2]
            out[row] = x + y + z
        }
        return out
    }

    /// This transformation, then another: `other` × `self`.
    public func then(_ other: DICOMAffineTransform) -> DICOMAffineTransform {
        var out = [Double](repeating: 0, count: 16)
        for row in 0..<4 {
            for column in 0..<4 {
                var sum = 0.0
                for k in 0..<4 { sum += other.matrix[row * 4 + k] * matrix[k * 4 + column] }
                out[row * 4 + column] = sum
            }
        }
        return DICOMAffineTransform(unchecked: out)
    }

    /// The transformation back; nil when the matrix flattens the space.
    public var inverse: DICOMAffineTransform? {
        let m = matrix
        let a = m[0], b = m[1], c = m[2], d = m[4], e = m[5], f = m[6], g = m[8], h = m[9], i = m[10]
        // The cofactors of the turning part, transposed.
        let c0: Double = e * i - f * h, c1: Double = c * h - b * i, c2: Double = b * f - c * e
        let c3: Double = f * g - d * i, c4: Double = a * i - c * g, c5: Double = c * d - a * f
        let c6: Double = d * h - e * g, c7: Double = b * g - a * h, c8: Double = a * e - b * d
        let determinant: Double = a * c0 + b * c3 + c * c6
        guard abs(determinant) > 1e-12 else { return nil }
        let r: [Double] = [c0, c1, c2, c3, c4, c5, c6, c7, c8].map { $0 / determinant }
        let t = [m[3], m[7], m[11]]
        var out = [Double](repeating: 0, count: 16)
        for row in 0..<3 {
            for column in 0..<3 { out[row * 4 + column] = r[row * 3 + column] }
            let x: Double = r[row * 3] * t[0], y: Double = r[row * 3 + 1] * t[1], z: Double = r[row * 3 + 2] * t[2]
            out[row * 4 + 3] = -(x + y + z)
        }
        out[15] = 1
        return DICOMAffineTransform(unchecked: out)
    }

    /// The plane and the pixels of an image, transformed: where its pixels
    /// lie in the Frame of Reference the transformation leads to. Its rows
    /// and columns keep their count; their spacings follow the scale of the
    /// matrix, and under a matrix that shears they are no longer orthogonal.
    ///
    /// - Parameters:
    ///   - geometry: the plane and the pixels of the image.
    ///   - frameOfReferenceUID: the Frame of Reference the transformation leads to.
    public func apply(to geometry: DICOMImageGeometry, frameOfReferenceUID: String? = nil) -> DICOMImageGeometry? {
        func length(_ v: [Double]) -> Double { (v[0] * v[0] + v[1] * v[1] + v[2] * v[2]).squareRoot() }
        let row = apply(toDirection: geometry.plane.row), column = apply(toDirection: geometry.plane.column)
        let rowLength = length(row), columnLength = length(column)
        let sourceRow = length(geometry.plane.row), sourceColumn = length(geometry.plane.column)
        guard rowLength > 1e-12, columnLength > 1e-12, sourceRow > 0, sourceColumn > 0,
              let plane = DICOMImagePlane(position: apply(to: geometry.plane.position),
                                          orientation: row.map { $0 / rowLength } + column.map { $0 / columnLength }) else { return nil }
        return DICOMImageGeometry(plane: plane, columns: geometry.columns, rows: geometry.rows,
                                  rowSpacing: geometry.rowSpacing * columnLength / sourceColumn,
                                  columnSpacing: geometry.columnSpacing * rowLength / sourceRow,
                                  frameOfReferenceUID: frameOfReferenceUID)
    }
}

/// A Spatial Registration: the Frames of Reference it registers.
public struct DICOMSpatialRegistration: Sendable {
    public static let sopClassUID = "1.2.840.10008.5.1.4.1.1.66.1"
    /// Deformable Spatial Registration Storage (PS3.3 A.39.2): recognized here, read by `DICOMDeformableSpatialRegistration`.
    public static let deformableSOPClassUID = "1.2.840.10008.5.1.4.1.1.66.3"

    /// Frame of Reference Transformation Matrix Type (0070,030C), from the least general.
    public enum MatrixType: String, Sendable, Comparable, CaseIterable {
        case rigid = "RIGID"
        case rigidScale = "RIGID_SCALE"
        case affine = "AFFINE"

        public static func < (a: MatrixType, b: MatrixType) -> Bool {
            allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)!
        }
    }

    /// An Item of the Registration Sequence (0070,0308).
    public struct Registration: Sendable {
        /// The Frame of Reference registered; nil when the Item gives none: its images are then listed instead.
        public let frameOfReferenceUID: String?
        /// From a point of that Frame of Reference to the Registered one: the matrices of its Matrix Sequence, applied in the order of their Items.
        public let transform: DICOMAffineTransform
        /// The most general type among its matrices.
        public let type: MatrixType
        /// Frame of Reference Transformation Comment (3006,00C8).
        public let comment: String?
        /// The SOP Instance UIDs of its Referenced Image Sequence.
        public let referencedSOPInstanceUIDs: [String]
    }

    /// What relates two Frames of Reference.
    public struct Relation: Sendable {
        /// From a point of the first Frame of Reference to the second.
        public let transform: DICOMAffineTransform
        /// The most general type of the matrices gone through.
        public let type: MatrixType
    }

    /// The Registered Frame of Reference: that of the object (0020,0052).
    public let frameOfReferenceUID: String?
    public let registrations: [Registration]
    public let contentLabel: String?
    public let contentDescription: String?
    /// Whether the object is a Deformable Spatial Registration: its grids are not read.
    public let isDeformable: Bool

    /// A Spatial Registration; nil unless the Data Set is one, or a
    /// deformable one, by its SOP Class. Items whose matrix is missing or
    /// invalid are left out.
    public init?(dataSet: DataSet) {
        func trimmed(_ text: String?) -> String? {
            let value = text?.trimmingCharacters(in: CharacterSet(charactersIn: " \0"))
            return value?.isEmpty == false ? value : nil
        }
        let sopClass = trimmed(dataSet.string(forTag: "SOPClassUID"))
        guard sopClass == Self.sopClassUID || sopClass == Self.deformableSOPClassUID else { return nil }
        isDeformable = sopClass == Self.deformableSOPClassUID
        frameOfReferenceUID = trimmed(dataSet.string(forTag: "FrameOfReferenceUID"))
        contentLabel = trimmed(dataSet.string(forTag: "ContentLabel"))
        contentDescription = trimmed(dataSet.string(forTag: "ContentDescription"))
        var registrations: [Registration] = []
        for item in (dataSet.element(forTagName: "RegistrationSequence") as? DataSequence)?.items ?? [] {
            var transform = DICOMAffineTransform.identity
            var type: MatrixType?
            var comment: String?
            var isValid = false
            for registration in (item.element(withName: "MatrixRegistrationSequence") as? DataSequence)?.items ?? [] {
                comment = comment ?? trimmed(registration.element(withName: "FrameOfReferenceTransformationComment")?.decodedTexts?.first)
                for matrix in (registration.element(withName: "MatrixSequence") as? DataSequence)?.items ?? [] {
                    guard let values = matrix.element(withName: "FrameOfReferenceTransformationMatrix")?.decodedNumbers,
                          let step = DICOMAffineTransform(values) else { isValid = false; break }
                    transform = transform.then(step)
                    let written = trimmed(matrix.element(withName: "FrameOfReferenceTransformationMatrixType")?.decodedTexts?.first)
                    // A type that is not written, or not one of the three, is taken as the most general.
                    let stepType = written.flatMap(MatrixType.init(rawValue:)) ?? .affine
                    type = max(type ?? .rigid, stepType)
                    isValid = true
                }
            }
            guard isValid, let type else { continue }
            let images = ((item.element(withName: "ReferencedImageSequence") as? DataSequence)?.items ?? []).compactMap {
                trimmed($0.element(withName: "ReferencedSOPInstanceUID")?.decodedTexts?.first)
            }
            registrations.append(Registration(frameOfReferenceUID: trimmed(item.element(withName: "FrameOfReferenceUID")?.decodedTexts?.first),
                                              transform: transform, type: type, comment: comment, referencedSOPInstanceUIDs: images))
        }
        self.registrations = registrations
    }

    /// From a Frame of Reference to the Registered one; the identity for the Registered one when no Item gives it.
    private func toRegistered(_ frameOfReferenceUID: String) -> (DICOMAffineTransform, MatrixType)? {
        if let found = registrations.first(where: { $0.frameOfReferenceUID == frameOfReferenceUID }) { return (found.transform, found.type) }
        return frameOfReferenceUID == self.frameOfReferenceUID ? (.identity, .rigid) : nil
    }

    /// What takes a point of a Frame of Reference to another, through the
    /// Registered one; nil when the object does not register both, or when
    /// a matrix cannot be inverted.
    public func relation(from source: String, to target: String) -> Relation? {
        guard !isDeformable, source != target, let (out, outType) = toRegistered(source), let (back, backType) = toRegistered(target),
              let inverse = back.inverse else { return nil }
        return Relation(transform: out.then(inverse), type: max(outType, backType))
    }
}
