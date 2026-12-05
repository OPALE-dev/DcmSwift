//
//  DICOMPatientOrientation.swift
//  DcmSwift
//
//  The directions of the rows and columns of an image named by letters
//  (PS3.3 C.7.6.1.1.1), what a projection radiograph has in place of an
//  Image Orientation (Patient), and the laterality of what it shows.
//

import Foundation

/// Patient Orientation (0020,0020): the patient direction toward which the rows go (to the right of the image)
/// and the columns go (to its bottom), each one to three letters among A, P, R, L, H, F.
public struct DICOMPatientOrientation: Sendable, Equatable {
    /// The direction of the rows: toward the right edge of the image.
    public let row: String
    /// The direction of the columns: toward the bottom edge of the image.
    public let column: String

    /// Nil unless two values are given, each made of the letters of the standard.
    public init?(values: [String]) {
        let cleaned = values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
        guard cleaned.count == 2, cleaned.allSatisfy({ !$0.isEmpty && $0.allSatisfy { "APRLHF".contains($0) } }) else { return nil }
        row = cleaned[0]
        column = cleaned[1]
    }

    /// The orientation of a frame, from 0: that of the Patient Orientation in Frame macro (C.7.6.16.2.15) of an
    /// enhanced image, else that of the image; nil when absent or not made of letters of the standard.
    public static func of(_ dataSet: DataSet, frame: Int = 0) -> DICOMPatientOrientation? {
        if let macro = DICOMFunctionalGroups(dataSet: dataSet).macro("PatientOrientationInFrameSequence", frame: frame),
           let found = DICOMPatientOrientation(values: DICOMAttributeScope(item: macro.item).strings("PatientOrientation")) {
            return found
        }
        return DICOMPatientOrientation(values: DICOMAttributeScope(dataset: dataSet).strings("PatientOrientation"))
    }

    /// The letters of the opposite direction: A for P, L for R, H for F, letter by letter.
    public static func opposite(_ letters: String) -> String {
        let pairs: [Character: Character] = ["A": "P", "P": "A", "R": "L", "L": "R", "H": "F", "F": "H"]
        return String(letters.compactMap { pairs[$0] })
    }

    /// The letters of the edges of the image, as `DICOMImageGeometry.edgeLabels` gives them.
    public var edgeLabels: (top: String, bottom: String, left: String, right: String) {
        (Self.opposite(column), column, Self.opposite(row), row)
    }
}

/// The laterality of what an image shows (R, L, U unpaired, B both).
public enum DICOMLaterality {
    /// Frame Laterality (0020,9072) of the Frame Anatomy macro of a frame, else Image Laterality (0020,0062),
    /// else the Laterality (0020,0060) of the series; nil when none is given.
    public static func of(_ dataSet: DataSet, frame: Int = 0) -> String? {
        func first(_ scope: DICOMAttributeScope, _ keyword: String) -> String? {
            scope.strings(keyword).first.flatMap { $0.isEmpty ? nil : $0.uppercased() }
        }
        if let macro = DICOMFunctionalGroups(dataSet: dataSet).macro("FrameAnatomySequence", frame: frame),
           let found = first(DICOMAttributeScope(item: macro.item), "FrameLaterality") {
            return found
        }
        let scope = DICOMAttributeScope(dataset: dataSet)
        return first(scope, "ImageLaterality") ?? first(scope, "Laterality")
    }
}

/// View Position (0018,5101) of a frame: of a projection radiograph, such as “PA”, “CC” or “MLO”.
public enum DICOMViewPosition {
    /// View Position of a frame, from 0: in the Functional Group of the frame that holds it, else the shared ones,
    /// whichever macro it is (some breast tomosynthesis and projection images write it per frame), else the top
    /// level of the Data Set; nil when absent or empty.
    /// - Parameters:
    ///   - dataSet: the image.
    ///   - frame: the frame, from 0.
    /// - Returns: the value as written, upper-cased, and where it was read.
    public static func of(_ dataSet: DataSet, frame: Int = 0) -> (value: String, source: DICOMFunctionalGroups.Source)? {
        func value(_ scope: DICOMAttributeScope) -> String? {
            scope.strings("ViewPosition").first.flatMap { $0.isEmpty ? nil : $0.uppercased() }
        }
        if let found = DICOMFunctionalGroups(dataSet: dataSet).macro(holding: "ViewPosition", frame: frame),
           let written = value(DICOMAttributeScope(item: found.item)) {
            return (written, found.source)
        }
        return value(DICOMAttributeScope(dataset: dataSet)).map { ($0, .dataSet) }
    }
}
