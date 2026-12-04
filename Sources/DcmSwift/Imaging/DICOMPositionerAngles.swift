//
//  DICOMPositionerAngles.swift
//  DcmSwift
//
//  The angles of the positioner a frame was taken at: Positioner Primary
//  Angle (0018,1510) and Positioner Secondary Angle (0018,1511), in degrees,
//  of each projection of a Breast Projection X-Ray image (PS3.3 A.86) or of
//  an Enhanced XA (its X-Ray Positioner macro). Read from the
//  Functional Group of the frame that holds them, else the shared ones,
//  else from the top level of the Data Set, the Positioner Primary and
//  Secondary Angle Increments (0018,1520), (0018,1521) of a cine (C.8.7.5)
//  added up to the frame.
//

import Foundation

/// The angles of the positioner a frame was taken at, in degrees.
public struct DICOMPositionerAngles: Sendable, Equatable {
    /// Where the angles were read.
    public enum Source: Sendable, Equatable {
        /// A Functional Group of the frame, or the shared ones: the macro's Sequence by its keyword.
        case functionalGroup(String, DICOMFunctionalGroups.Source)
        /// The top level of the Data Set, the same for every frame.
        case dataSet
        /// The top level of the Data Set, with the increments of the frames before it added.
        case increments
    }

    /// Positioner Primary Angle (0018,1510); nil when not given.
    public let primary: Double?
    /// Positioner Secondary Angle (0018,1511); nil when not given.
    public let secondary: Double?
    public let source: Source

    public init(primary: Double?, secondary: Double?, source: Source) {
        self.primary = primary
        self.secondary = secondary
        self.source = source
    }

    /// The angles of a frame; nil when the image gives none.
    /// - Parameters:
    ///   - dataSet: the image.
    ///   - frame: the frame, from 0.
    public static func of(_ dataSet: DataSet, frame: Int = 0) -> DICOMPositionerAngles? {
        let groups = DICOMFunctionalGroups(dataSet: dataSet)
        if let found = groups.macro(holding: "PositionerPrimaryAngle", frame: frame)
            ?? groups.macro(holding: "PositionerSecondaryAngle", frame: frame) {
            let scope = DICOMAttributeScope(item: found.item)
            return DICOMPositionerAngles(primary: scope.doubles("PositionerPrimaryAngle")?.first ?? number(found.item, "PositionerPrimaryAngle"),
                                         secondary: scope.doubles("PositionerSecondaryAngle")?.first ?? number(found.item, "PositionerSecondaryAngle"),
                                         source: .functionalGroup(found.sequence, found.source))
        }
        let scope = DICOMAttributeScope(dataset: dataSet)
        var primary = scope.doubles("PositionerPrimaryAngle")?.first
        var secondary = scope.doubles("PositionerSecondaryAngle")?.first
        guard primary != nil || secondary != nil else { return nil }
        // The increments of a cine: the change from frame to frame, the first frame's 0 (PS3.3 C.8.7.5).
        var source = Source.dataSet
        func added(_ start: Double?, _ keyword: String) -> Double? {
            guard let start, let increments = scope.doubles(keyword), frame >= 0, frame < increments.count else { return start }
            source = .increments
            return start + increments[0...frame].reduce(0, +)
        }
        primary = added(primary, "PositionerPrimaryAngleIncrement")
        secondary = added(secondary, "PositionerSecondaryAngleIncrement")
        return DICOMPositionerAngles(primary: primary, secondary: secondary, source: source)
    }

    /// The angles of every frame of an image.
    /// - Parameters:
    ///   - dataSet: the image.
    ///   - frames: its number of frames.
    public static func all(in dataSet: DataSet, frames: Int) -> [DICOMPositionerAngles?] {
        (0..<max(0, frames)).map { of(dataSet, frame: $0) }
    }

    /// A number however the element is encoded: a DS, or an FL or FD some writers use.
    private static func number(_ item: DataItem, _ keyword: String) -> Double? {
        item.element(withName: keyword)?.decodedNumbers.first
    }
}
