//
//  DICOMFunctionalGroups.swift
//  DcmSwift
//
//  The Functional Groups of a multi-frame image (PS3.3 C.7.6.16): each
//  macro applies to a frame from its Item of the Per-Frame Functional
//  Groups Sequence, else from the Shared one. What applies to a frame is
//  given with where it comes from.
//

import Foundation

/// The Functional Groups of a multi-frame image.
public struct DICOMFunctionalGroups {
    /// Where what applies to a frame is written.
    public enum Source: Sendable, Equatable {
        /// Its Item of the Per-Frame Functional Groups Sequence (5200,9230).
        case perFrame
        /// The Shared Functional Groups Sequence (5200,9229).
        case shared
        /// The top level of the Data Set: no Functional Group holds it.
        case dataSet
    }

    /// The Frame Content of a frame (PS3.3 C.7.6.16.2.2).
    public struct FrameContent: Sendable, Equatable {
        /// Dimension Index Values (0020,9157).
        public let dimensionIndexValues: [Int]
        /// Stack ID (0020,9056) and In-Stack Position Number (0020,9057).
        public let stackID: String?
        public let inStackPosition: Int?
        /// Temporal Position Index (0020,9128).
        public let temporalPositionIndex: Int?
        /// Frame Acquisition DateTime (0018,9074), as written.
        public let acquisitionDateTime: String?
    }

    private let groups: DICOMFrameGroups
    private let dataSet: DataSet

    public init(dataSet: DataSet) {
        self.dataSet = dataSet
        groups = DICOMFrameGroups(dataSet)
    }

    /// Whether the Data Set holds Functional Groups at all.
    public var isPresent: Bool { groups.shared != nil || !groups.perFrame.isEmpty }

    /// The Items of the Per-Frame Functional Groups Sequence: one a frame.
    public var perFrameCount: Int { groups.perFrame.count }

    /// The Item of a Functional Group macro that applies to a frame, and where it is written.
    ///
    /// - Parameter sequence: the keyword of the macro's Sequence, such as `PlanePositionSequence`.
    /// - Parameter frame: the frame, from 0.
    public func macro(_ sequence: String, frame: Int) -> (item: DataItem, source: Source)? {
        if frame >= 0, frame < groups.perFrame.count,
           let item = (groups.perFrame[frame].element(withName: sequence) as? DataSequence)?.items.first {
            return (item, .perFrame)
        }
        return (groups.shared?.element(withName: sequence) as? DataSequence)?.items.first.map { ($0, .shared) }
    }

    /// Where an attribute that applies to a frame is written: in the macro
    /// of the frame, in the shared one, or at the top level of the Data
    /// Set; nil when it is nowhere.
    public func source(of keyword: String, in sequence: String, frame: Int) -> Source? {
        if let found = macro(sequence, frame: frame), found.item.element(withName: keyword) != nil { return found.source }
        return dataSet.element(forTagName: keyword) != nil ? .dataSet : nil
    }

    /// The numbers of an attribute of a macro that applies to a frame, and
    /// where the macro is written; nil without the macro or the attribute.
    public func numbers(_ keyword: String, in sequence: String, frame: Int) -> (values: [Double], source: Source)? {
        guard let found = macro(sequence, frame: frame), let element = found.item.element(withName: keyword) else { return nil }
        return (element.decodedNumbers, found.source)
    }

    /// The Frame Content of a frame; nil without the macro.
    public func frameContent(frame: Int) -> FrameContent? {
        guard let item = macro("FrameContentSequence", frame: frame)?.item else { return nil }
        func number(_ keyword: String) -> Int? { item.element(withName: keyword)?.decodedNumbers.first.map { Int($0) } }
        func text(_ keyword: String) -> String? {
            item.element(withName: keyword)?.decodedTexts?.first.flatMap { $0.isEmpty ? nil : $0 }
        }
        return FrameContent(dimensionIndexValues: item.element(withName: "DimensionIndexValues")?.decodedNumbers.map { Int($0) } ?? [],
                            stackID: text("StackID"), inStackPosition: number("InStackPositionNumber"),
                            temporalPositionIndex: number("TemporalPositionIndex"), acquisitionDateTime: text("FrameAcquisitionDateTime"))
    }
}
