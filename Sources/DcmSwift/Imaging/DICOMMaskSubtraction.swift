//
//  DICOMMaskSubtraction.swift
//  DcmSwift
//
//  The Mask module (PS3.3 C.7.6.10) of an X-ray angiography or
//  fluoroscopy image: which frames are masks, how they are subtracted from
//  the others (digital subtraction angiography), shifted by how much; and
//  the times of the frames of a cine (C.7.6.5).
//

import Foundation

/// The Mask Subtraction Sequence (0028,6100) of an image, or of an XA/XRF Grayscale Softcopy Presentation State
/// (PS3.3 C.11.19), with the shifts of its masks frame by frame and how the subtraction is recommended to be shown.
///
/// A shift is kept as the mask moves on the image: `column` to the right, `row` down. Mask Sub-pixel Shift
/// (0028,6114) holds the row offset first, positive toward the lower rows, then the column offset, positive toward
/// the left hand side column (C.7.6.10.1.2): the column offset is the opposite of `column`.
public struct DICOMMaskSubtraction: Sendable, Equatable {
    /// Mask Operation (0028,6101).
    public enum Operation: String, Sendable {
        /// Nothing is subtracted.
        case none = "NONE"
        /// The mean of the mask frames is subtracted from each frame of the range.
        case averageSubtraction = "AVG_SUB"
        /// Time Interval Differencing: the frame TID Offset frames before is subtracted.
        case timeIntervalDifferencing = "TID"
        /// Reversed Time Interval Differencing: the frame TID Offset frames after is subtracted.
        case reversedTimeIntervalDifferencing = "REV_TID"
    }

    /// The shift of a mask, in pixels: to the right and down.
    public struct Shift: Sendable, Hashable {
        public var column: Double
        public var row: Double

        public init(column: Double, row: Double) {
            self.column = column
            self.row = row
        }

        public init(_ tuple: (column: Double, row: Double)) { self.init(column: tuple.column, row: tuple.row) }

        public var tuple: (column: Double, row: Double) { (column, row) }

        /// From the values of Mask Sub-pixel Shift: row offset, then column offset; nil without two values.
        public init?(maskSubPixelShift values: [Double]) {
            guard values.count >= 2 else { return nil }
            self.init(column: values[1] == 0 ? 0 : -values[1], row: values[0])
        }

        /// The values of Mask Sub-pixel Shift.
        public var maskSubPixelShift: [Double] { [row, column == 0 ? 0 : -column] }
    }

    /// The shift of some contrast frames: an item of Pixel Shift Sequence (0028,9501) of a presentation state.
    public struct RangeShift: Sendable, Equatable {
        /// Pixel Shift Frame Range (0028,9506): first and last frames, from 1.
        public let frameRanges: [ClosedRange<Int>]
        public let shift: Shift

        public init(frameRanges: [ClosedRange<Int>], shift: Shift) {
            self.frameRanges = frameRanges
            self.shift = shift
        }
    }

    /// An item of the Mask Subtraction Sequence.
    public struct Item: Sendable, Equatable {
        public let operation: Operation
        /// Applicable Frame Range (0028,6102): first and last frames, from 1, of each range; empty for all frames.
        public let frameRanges: [ClosedRange<Int>]
        /// Mask Frame Numbers (0028,6110), from 1.
        public let maskFrames: [Int]
        /// Contrast Frame Averaging (0028,6112): the frames averaged from each one; 1 when absent.
        public let contrastAveraging: Int
        /// Mask Sub-pixel Shift (0028,6114) of the item, to the right and down, in pixels.
        public let shift: (column: Double, row: Double)
        /// TID Offset (0028,6120): frames between a frame and its mask.
        public let tidOffset: Int
        /// Mask Operation Explanation (0028,6190).
        public let explanation: String?
        /// Subtraction Item ID (0028,9416) of an Enhanced XA or XRF image: what Frame Pixel Shift of a frame names.
        public let subtractionItemID: Int?
        /// The shifts of ranges of frames, from Pixel Shift Sequence of a presentation state.
        public let rangeShifts: [RangeShift]
        /// The SOP Instance UIDs of Referenced Image Sequence of a presentation state's item; empty for every image.
        public let references: [String]

        public init(operation: Operation, frameRanges: [ClosedRange<Int>] = [], maskFrames: [Int] = [], contrastAveraging: Int = 1,
                    shift: (column: Double, row: Double) = (0, 0), tidOffset: Int = 1, explanation: String? = nil,
                    subtractionItemID: Int? = nil, rangeShifts: [RangeShift] = [], references: [String] = []) {
            self.operation = operation
            self.frameRanges = frameRanges
            self.maskFrames = maskFrames
            self.contrastAveraging = max(1, contrastAveraging)
            self.shift = shift
            self.tidOffset = tidOffset
            self.explanation = explanation
            self.subtractionItemID = subtractionItemID
            self.rangeShifts = rangeShifts
            self.references = references
        }

        public static func == (a: Item, b: Item) -> Bool {
            a.operation == b.operation && a.frameRanges == b.frameRanges && a.maskFrames == b.maskFrames
                && a.contrastAveraging == b.contrastAveraging && a.shift.column == b.shift.column && a.shift.row == b.shift.row
                && a.tidOffset == b.tidOffset && a.explanation == b.explanation && a.subtractionItemID == b.subtractionItemID
                && a.rangeShifts == b.rangeShifts && a.references == b.references
        }

        /// Whether it applies to a frame, from 0.
        public func applies(to frame: Int) -> Bool {
            frameRanges.isEmpty || frameRanges.contains { $0.contains(frame + 1) }
        }
    }

    /// An item of Frame Display Sequence (0008,9458): how some frames are recommended to be shown (C.8.19.7, C.11.21).
    public struct Display: Sendable, Equatable {
        /// Start Trim (0008,2142) to Stop Trim (0008,2143), from 1.
        public let frames: ClosedRange<Int>
        /// Recommended Viewing Mode (0028,1090): SUB or NAT; nil when empty.
        public let viewingMode: String?
        /// Mask Visibility Percentage (0028,9478): 0 subtracts the whole mask, 100 shows the native frame.
        public let maskVisibility: Double?
        /// Recommended Display Frame Rate in Float (0008,9459), frames a second.
        public let frameRate: Double?
    }

    /// What is wrong in the module; the items readable are kept.
    public enum Issue: Sendable, Equatable {
        case unknownOperation(String)
        case noMaskFrames
        case maskFrameOutOfRange(Int)
        case oddFrameRange
        /// A shift limited to a region (Vertices of the Region): the shift of the whole frame is applied.
        case regionShiftIgnored
        /// A Frame Pixel Shift of a frame, from 1, names a Subtraction Item ID no item has.
        case unknownSubtractionItem(frame: Int, id: Int)
        /// Mask Visibility Percentage outside 0 to 100: kept within.
        case visibilityOutOfRange(Double)
    }

    public let items: [Item]
    /// Recommended Viewing Mode (0028,1090) is SUB: the image is meant to be seen subtracted.
    public let isRecommended: Bool
    /// Frame Display Sequence of the image, or of the first item of Multi-frame Presentation Sequence of a state.
    public let displays: [Display]
    /// The shifts of the frames of an Enhanced XA or XRF image (Frame Pixel Shift, C.7.6.16.2.14), by frame from 0,
    /// then by Subtraction Item ID.
    public let frameShifts: [Int: [Int: Shift]]
    public let issues: [Issue]

    public init(items: [Item], isRecommended: Bool, displays: [Display] = [], frameShifts: [Int: [Int: Shift]] = [:],
                issues: [Issue] = []) {
        self.items = items
        self.isRecommended = isRecommended
        self.displays = displays
        self.frameShifts = frameShifts
        self.issues = issues
    }

    /// The module of an image of so many frames, or of a presentation state (any frame count); nil without a Mask
    /// Subtraction Sequence.
    public init?(dataSet: DataSet, frameCount: Int) {
        let scope = DICOMAttributeScope(dataset: dataSet)
        let sequence = scope.items("MaskSubtractionSequence")
        guard !sequence.isEmpty else { return nil }
        var issues: [Issue] = []
        func ranges(_ bounds: [Int]) -> [ClosedRange<Int>] {
            if bounds.count % 2 == 1 { issues.append(.oddFrameRange) }
            return stride(from: 0, to: bounds.count - 1, by: 2).map { min(bounds[$0], bounds[$0 + 1])...max(bounds[$0], bounds[$0 + 1]) }
        }
        items = sequence.compactMap { entry in
            let item = DICOMAttributeScope(item: entry)
            let name = item.strings("MaskOperation").first ?? ""
            guard let operation = Operation(rawValue: name) else {
                issues.append(.unknownOperation(name))
                return nil
            }
            let frameRanges = ranges(item.numbers("ApplicableFrameRange").map { Int($0) })
            let masks = item.numbers("MaskFrameNumbers").map { Int($0) }
            if operation == .averageSubtraction, masks.isEmpty { issues.append(.noMaskFrames) }
            for mask in masks where mask < 1 || mask > frameCount { issues.append(.maskFrameOutOfRange(mask)) }
            // A presentation state's shifts: by ranges of frames, the first region without vertices (the whole frame).
            let rangeShifts = item.items("PixelShiftSequence").compactMap { entry -> RangeShift? in
                let pixelShift = DICOMAttributeScope(item: entry)
                let regions = pixelShift.items("RegionPixelShiftSequence").map(DICOMAttributeScope.init(item:))
                if regions.contains(where: { $0.element("VerticesOfTheRegion") != nil }) { issues.append(.regionShiftIgnored) }
                guard let whole = regions.first(where: { $0.element("VerticesOfTheRegion") == nil }) ?? regions.first,
                      let shift = Shift(maskSubPixelShift: whole.numbers("MaskSubPixelShift")) else { return nil }
                return RangeShift(frameRanges: ranges(pixelShift.numbers("PixelShiftFrameRange").map { Int($0) }), shift: shift)
            }
            let shift = Shift(maskSubPixelShift: item.numbers("MaskSubPixelShift")) ?? Shift(column: 0, row: 0)
            return Item(operation: operation, frameRanges: frameRanges, maskFrames: masks.filter { $0 >= 1 && $0 <= frameCount },
                        contrastAveraging: item.integer("ContrastFrameAveraging") ?? 1, shift: shift.tuple,
                        tidOffset: item.integer("TIDOffset") ?? 1,
                        explanation: item.strings("MaskOperationExplanation").first.flatMap { $0.isEmpty ? nil : $0 },
                        subtractionItemID: item.integer("SubtractionItemID"), rangeShifts: rangeShifts,
                        references: item.items("ReferencedImageSequence").compactMap {
                            DICOMAttributeScope(item: $0).strings("ReferencedSOPInstanceUID").first })
        }
        // Frame Display Sequence: of the image (C.8.19.7), else of Multi-frame Presentation Sequence (C.11.21).
        var displayItems = scope.items("FrameDisplaySequence")
        if displayItems.isEmpty, let presentation = scope.items("MultiFramePresentationSequence").first {
            displayItems = DICOMAttributeScope(item: presentation).items("FrameDisplaySequence")
        }
        displays = displayItems.compactMap { entry in
            let display = DICOMAttributeScope(item: entry)
            guard let start = display.integer("StartTrim"), let stop = display.integer("StopTrim") else { return nil }
            var visibility = display.numbers("MaskVisibilityPercentage").first
            if let value = visibility, !(0...100).contains(value) {
                issues.append(.visibilityOutOfRange(value))
                visibility = min(max(value, 0), 100)
            }
            return Display(frames: min(start, stop)...max(start, stop),
                           viewingMode: display.strings("RecommendedViewingMode").first.flatMap { $0.isEmpty ? nil : $0 },
                           maskVisibility: visibility, frameRate: display.numbers("RecommendedDisplayFrameRateInFloat").first)
        }
        if let mode = scope.strings("RecommendedViewingMode").first, !mode.isEmpty {
            isRecommended = mode == "SUB"
        } else {
            isRecommended = displays.first?.viewingMode == "SUB"
        }
        // Frame Pixel Shift of each frame of an Enhanced XA or XRF image.
        let groups = DICOMFrameGroups(dataSet)
        var frameShifts: [Int: [Int: Shift]] = [:]
        let ids = Set(items.compactMap(\.subtractionItemID))
        let sharedShifts = (groups.shared?.element(withName: "FramePixelShiftSequence") as? DataSequence)?.items ?? []
        for frame in 0..<max(groups.perFrame.count, sharedShifts.isEmpty ? 0 : min(frameCount, 1 << 16)) {
            let perFrame = frame < groups.perFrame.count
                ? (groups.perFrame[frame].element(withName: "FramePixelShiftSequence") as? DataSequence)?.items ?? [] : []
            var shifts: [Int: Shift] = [:]
            for entry in perFrame.isEmpty ? sharedShifts : perFrame {
                let pixelShift = DICOMAttributeScope(item: entry)
                guard let id = pixelShift.integer("SubtractionItemID"),
                      let shift = Shift(maskSubPixelShift: pixelShift.numbers("MaskSubPixelShift")) else { continue }
                if !ids.contains(id), !issues.contains(.unknownSubtractionItem(frame: frame + 1, id: id)), perFrame.isEmpty == false {
                    issues.append(.unknownSubtractionItem(frame: frame + 1, id: id))
                }
                shifts[id] = shift
            }
            if !shifts.isEmpty { frameShifts[frame] = shifts }
        }
        self.frameShifts = frameShifts
        self.issues = issues
    }

    /// The items that apply to an image: those that reference it, or reference none.
    public func restricted(to sopInstanceUID: String) -> DICOMMaskSubtraction {
        DICOMMaskSubtraction(items: items.filter { $0.references.isEmpty || $0.references.contains(sopInstanceUID) },
                             isRecommended: isRecommended, displays: displays, frameShifts: frameShifts, issues: issues)
    }

    /// The item that applies to a frame, from 0, and subtracts something.
    public func item(for frame: Int) -> Item? {
        items.first { $0.operation != .none && $0.applies(to: frame) }
    }

    /// The shift of the mask of a frame, from 0: its Frame Pixel Shift, else that of the range of its item that
    /// holds it, else that of its item; nil when nothing is subtracted from it.
    public func shift(for frame: Int) -> (column: Double, row: Double)? {
        guard let item = item(for: frame) else { return nil }
        if let id = item.subtractionItemID, let shift = frameShifts[frame]?[id] { return shift.tuple }
        if let range = item.rangeShifts.first(where: { $0.frameRanges.isEmpty || $0.frameRanges.contains { $0.contains(frame + 1) } }) {
            return range.shift.tuple
        }
        return item.shift
    }

    /// How much of the mask is seen through the subtraction of a frame, from 0, as a fraction: 0 subtracts it
    /// whole (Mask Visibility Percentage of the display item that holds the frame, 0 without one).
    public func visibility(for frame: Int) -> Double {
        let display = displays.first { $0.frames.contains(frame + 1) }
        guard display?.viewingMode != "NAT" else { return 0 }
        return (display?.maskVisibility ?? 0) / 100
    }

    /// The frames, from 0, whose mean is the mask of a frame, and those averaged as its contrast; nil when nothing
    /// is subtracted from it.
    public func frames(for frame: Int, frameCount: Int) -> (masks: [Int], contrast: [Int])? {
        guard let item = item(for: frame) else { return nil }
        let contrast = (frame..<min(frameCount, frame + item.contrastAveraging)).map { $0 }
        let masks: [Int]
        switch item.operation {
        case .none: return nil
        case .averageSubtraction: masks = item.maskFrames.map { $0 - 1 }
        case .timeIntervalDifferencing: masks = [frame - item.tidOffset]
        case .reversedTimeIntervalDifferencing: masks = [frame + item.tidOffset]
        }
        let kept = masks.filter { $0 >= 0 && $0 < frameCount }
        return kept.isEmpty ? nil : (kept, contrast)
    }

    /// The contrast minus the mask shifted by a fraction of a pixel (bilinear; outside the mask, its nearest edge),
    /// the mask weighed by what is not seen of it (C.8.19.7.1.1: Psub = Pcontrast - (1 - X/100) Pmask).
    public static func subtract(contrast: [Float], mask: [Float], columns: Int, rows: Int,
                                shift: (column: Double, row: Double), visibility: Double = 0) -> [Float] {
        guard contrast.count == columns * rows, mask.count == columns * rows, columns > 0, rows > 0 else { return contrast }
        let weight = Float(1 - min(max(visibility, 0), 1))
        if shift.column == 0, shift.row == 0 { return zip(contrast, mask).map { $0 - weight * $1 } }
        var result = [Float](repeating: 0, count: contrast.count)
        for row in 0..<rows {
            // The mask moved by the shift: the value at a pixel is the one the shift brings there.
            let y = min(max(Double(row) - shift.row, 0), Double(rows - 1))
            let y0 = Int(y), y1 = min(y0 + 1, rows - 1), fy = Float(y - Double(y0))
            for column in 0..<columns {
                let x = min(max(Double(column) - shift.column, 0), Double(columns - 1))
                let x0 = Int(x), x1 = min(x0 + 1, columns - 1), fx = Float(x - Double(x0))
                let top = mask[y0 * columns + x0] * (1 - fx) + mask[y0 * columns + x1] * fx
                let bottom = mask[y1 * columns + x0] * (1 - fx) + mask[y1 * columns + x1] * fx
                result[row * columns + column] = contrast[row * columns + column] - weight * (top * (1 - fy) + bottom * fy)
            }
        }
        return result
    }

    /// The mean of frames of equal size.
    public static func mean(_ frames: [[Float]]) -> [Float] {
        guard let first = frames.first else { return [] }
        if frames.count == 1 { return first }
        var sum = [Float](repeating: 0, count: first.count)
        for frame in frames where frame.count == sum.count { for index in sum.indices { sum[index] += frame[index] } }
        let count = Float(frames.count)
        return sum.map { $0 / count }
    }
}

/// The times of the frames of a cine (PS3.3 C.7.6.5).
public enum DICOMFrameTimes {
    /// The milliseconds from each frame to the next, from Frame Time Vector (0018,1065), whose first value (that of
    /// the first frame, 0) is dropped; else Frame Time (0018,1063) for each. Nil without either or when the vector
    /// does not have a value a frame.
    public static func intervals(of dataSet: DataSet, frameCount: Int) -> [Double]? {
        let scope = DICOMAttributeScope(dataset: dataSet)
        if let vector = scope.doubles("FrameTimeVector") {
            guard vector.count == frameCount, frameCount > 1 else { return nil }
            return Array(vector.dropFirst())
        }
        if let time = scope.doubles("FrameTime")?.first, time > 0, frameCount > 1 {
            return [Double](repeating: time, count: frameCount - 1)
        }
        return nil
    }
}
