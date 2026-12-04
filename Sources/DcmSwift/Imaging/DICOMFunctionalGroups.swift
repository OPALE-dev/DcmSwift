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

    /// The macro of a frame that holds an attribute, whichever macro it is: the first Item of a Sequence of
    /// the frame's Item of the Per-Frame Functional Groups Sequence, else of the Shared one, that holds it.
    /// For attributes an IOD places in a macro of its own, such as Positioner Primary Angle (0018,1510) or
    /// View Code Sequence (0054,0220) of breast images, whose macro differs from one IOD or writer to another.
    ///
    /// - Parameter keyword: the keyword of the attribute.
    /// - Parameter frame: the frame, from 0.
    /// - Returns: the Item that holds it, the keyword of its macro's Sequence, and where the macro is written.
    public func macro(holding keyword: String, frame: Int) -> (item: DataItem, sequence: String, source: Source)? {
        func search(_ group: DataItem?) -> (DataItem, String)? {
            for case let sequence as DataSequence in group?.elements ?? [] {
                if let item = sequence.items.first, item.element(withName: keyword) != nil { return (item, sequence.name) }
            }
            return nil
        }
        if frame >= 0, frame < groups.perFrame.count, let found = search(groups.perFrame[frame]) { return (found.0, found.1, .perFrame) }
        return search(groups.shared).map { ($0.0, $0.1, .shared) }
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

    /// A dimension of the Multi-frame Dimension Module (PS3.3 C.7.6.17):
    /// what an index of Dimension Index Values (0020,9157) points to.
    public struct Dimension: Sendable, Equatable {
        /// Dimension Index Pointer (0020,9165), as a tag code such as `00200032`.
        public let pointer: String
        /// The keyword of the attribute it points to, from the dictionary.
        public let keyword: String?
        /// Functional Group Pointer (0020,9167), as a tag code.
        public let functionalGroup: String?
        /// Dimension Description Label (0020,9421).
        public let label: String?

        /// Whether it places a frame in space: Image Position (Patient), In-Stack Position Number, or a
        /// position in the Total Pixel Matrix.
        public var isSpatial: Bool { ["00200032", "00209057", "0048021E", "0048021F", "0040073A"].contains(pointer.uppercased()) }
    }

    /// The dimensions of Dimension Index Sequence (0020,9222), in order.
    public var dimensions: [Dimension] {
        ((dataSet.element(forTagName: "DimensionIndexSequence") as? DataSequence)?.items ?? []).compactMap { item in
            guard let pointer = item.element(withName: "DimensionIndexPointer")?.attributeTagValues?.first else { return nil }
            let keyword = DicomSpec.shared.nameForTag(withCode: pointer.code)
            return Dimension(pointer: pointer.code.uppercased(), keyword: keyword,
                             functionalGroup: item.element(withName: "FunctionalGroupPointer")?.attributeTagValues?.first?.code.uppercased(),
                             label: item.element(withName: "DimensionDescriptionLabel")?.decodedTexts?.first.flatMap { $0.isEmpty ? nil : $0 })
        }
    }

    /// The frames of the image by phase: the values of the dimensions other than space (time, b-value,
    /// stack…), each phase a set of frames placed in space, in the order of their values. Without dimensions,
    /// a phase is a Stack ID and a Temporal Position Index (C.7.6.16.2.2). Frames left at a position already
    /// held in their phase, by a dimension the image does not index, make a phase after it.
    ///
    /// - Parameter frames: the number of frames of the image.
    public func phases(frames: Int) -> [(values: [Int], frames: [Int])] {
        let dimensions = dimensions
        let kept = dimensions.indices.filter { !dimensions[$0].isSpatial }
        var stacks: [String] = []
        var byValues: [[Int]: [Int]] = [:]
        for frame in 0..<frames {
            let content = frameContent(frame: frame)
            var values: [Int]
            if let indexes = content?.dimensionIndexValues, !dimensions.isEmpty, indexes.count == dimensions.count {
                values = kept.map { indexes[$0] }
            } else {
                let stack = content?.stackID ?? ""
                if !stacks.contains(stack) { stacks.append(stack) }
                values = [stacks.firstIndex(of: stack)! + 1, content?.temporalPositionIndex ?? 0]
            }
            byValues[values, default: []].append(frame)
        }
        // A position twice in a phase: its frames apart, by their order in the phase.
        var phases: [(values: [Int], frames: [Int])] = []
        for values in byValues.keys.sorted(by: { $0.lexicographicallyPrecedes($1) }) {
            var rounds: [[Int]] = []
            var seen: [String: Int] = [:]
            for frame in byValues[values]! {
                let position = numbers("ImagePositionPatient", in: "PlanePositionSequence", frame: frame)?.values
                    .map { String(format: "%.3f", $0) }.joined(separator: ",") ?? "\(frame)"
                let round = seen[position, default: 0]
                seen[position] = round + 1
                if round == rounds.count { rounds.append([]) }
                rounds[round].append(frame)
            }
            for (index, round) in rounds.enumerated() { phases.append((rounds.count > 1 ? values + [index + 1] : values, round)) }
        }
        return phases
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
