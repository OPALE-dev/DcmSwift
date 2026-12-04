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

/// The Mask Subtraction Sequence (0028,6100) of an image, and its Recommended Viewing Mode.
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

    /// An item of the Mask Subtraction Sequence.
    public struct Item: Sendable, Equatable {
        public let operation: Operation
        /// Applicable Frame Range (0028,6102): first and last frames, from 1, of each range; empty for all frames.
        public let frameRanges: [ClosedRange<Int>]
        /// Mask Frame Numbers (0028,6110), from 1.
        public let maskFrames: [Int]
        /// Contrast Frame Averaging (0028,6112): the frames averaged from each one; 1 when absent.
        public let contrastAveraging: Int
        /// Mask Sub-pixel Shift (0028,6114): column and row shift of the mask, in pixels.
        public let shift: (column: Double, row: Double)
        /// TID Offset (0028,6120): frames between a frame and its mask.
        public let tidOffset: Int
        /// Mask Operation Explanation (0028,6190).
        public let explanation: String?

        public init(operation: Operation, frameRanges: [ClosedRange<Int>] = [], maskFrames: [Int] = [], contrastAveraging: Int = 1,
                    shift: (column: Double, row: Double) = (0, 0), tidOffset: Int = 1, explanation: String? = nil) {
            self.operation = operation
            self.frameRanges = frameRanges
            self.maskFrames = maskFrames
            self.contrastAveraging = max(1, contrastAveraging)
            self.shift = shift
            self.tidOffset = tidOffset
            self.explanation = explanation
        }

        public static func == (a: Item, b: Item) -> Bool {
            a.operation == b.operation && a.frameRanges == b.frameRanges && a.maskFrames == b.maskFrames
                && a.contrastAveraging == b.contrastAveraging && a.shift.column == b.shift.column && a.shift.row == b.shift.row
                && a.tidOffset == b.tidOffset && a.explanation == b.explanation
        }

        /// Whether it applies to a frame, from 0.
        public func applies(to frame: Int) -> Bool {
            frameRanges.isEmpty || frameRanges.contains { $0.contains(frame + 1) }
        }
    }

    /// What is wrong in the module; the items readable are kept.
    public enum Issue: Sendable, Equatable {
        case unknownOperation(String)
        case noMaskFrames
        case maskFrameOutOfRange(Int)
        case oddFrameRange
    }

    public let items: [Item]
    /// Recommended Viewing Mode (0028,1090) is SUB: the image is meant to be seen subtracted.
    public let isRecommended: Bool
    public let issues: [Issue]

    /// The module of an image of so many frames; nil without a Mask Subtraction Sequence.
    public init?(dataSet: DataSet, frameCount: Int) {
        let scope = DICOMAttributeScope(dataset: dataSet)
        let sequence = scope.items("MaskSubtractionSequence")
        guard !sequence.isEmpty else { return nil }
        var issues: [Issue] = []
        items = sequence.compactMap { entry in
            let item = DICOMAttributeScope(item: entry)
            let name = item.strings("MaskOperation").first ?? ""
            guard let operation = Operation(rawValue: name) else {
                issues.append(.unknownOperation(name))
                return nil
            }
            let bounds = item.numbers("ApplicableFrameRange").map { Int($0) }
            if bounds.count % 2 == 1 { issues.append(.oddFrameRange) }
            let ranges = stride(from: 0, to: bounds.count - 1, by: 2).map { min(bounds[$0], bounds[$0 + 1])...max(bounds[$0], bounds[$0 + 1]) }
            let masks = item.numbers("MaskFrameNumbers").map { Int($0) }
            if operation == .averageSubtraction, masks.isEmpty { issues.append(.noMaskFrames) }
            for mask in masks where mask < 1 || mask > frameCount { issues.append(.maskFrameOutOfRange(mask)) }
            let shift = item.numbers("MaskSubPixelShift")
            return Item(operation: operation, frameRanges: ranges, maskFrames: masks.filter { $0 >= 1 && $0 <= frameCount },
                        contrastAveraging: item.integer("ContrastFrameAveraging") ?? 1,
                        shift: shift.count >= 2 ? (shift[0], shift[1]) : (0, 0),
                        tidOffset: item.integer("TIDOffset") ?? 1,
                        explanation: item.strings("MaskOperationExplanation").first.flatMap { $0.isEmpty ? nil : $0 })
        }
        isRecommended = scope.strings("RecommendedViewingMode").first == "SUB"
        self.issues = issues
    }

    /// The item that applies to a frame, from 0, and subtracts something.
    public func item(for frame: Int) -> Item? {
        items.first { $0.operation != .none && $0.applies(to: frame) }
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

    /// The contrast minus the mask shifted by a fraction of a pixel (bilinear; outside the mask, its nearest edge).
    public static func subtract(contrast: [Float], mask: [Float], columns: Int, rows: Int,
                                shift: (column: Double, row: Double)) -> [Float] {
        guard contrast.count == columns * rows, mask.count == columns * rows, columns > 0, rows > 0 else { return contrast }
        if shift.column == 0, shift.row == 0 { return zip(contrast, mask).map { $0 - $1 } }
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
                result[row * columns + column] = contrast[row * columns + column] - (top * (1 - fy) + bottom * fy)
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
