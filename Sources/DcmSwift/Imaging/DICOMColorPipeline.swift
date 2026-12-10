import Foundation

/// The color pipeline of a frame, stage by stage: where its samples are
/// (Planar Configuration, the pairs of YBR_FULL_422, PS3.3 C.7.6.3.1.3 and
/// C.7.6.3.1.2), their conversion to RGB (YBR_FULL, or the Palette Color
/// Lookup Tables, C.7.6.3.1.5, C.7.9), and the ICC Profile that tells what
/// the RGB values mean (C.11.15).
///
/// ``DICOMImageRenderer/render(frame:options:)`` displays a color frame
/// through ``DICOMColorPipeline/display(_:width:height:stages:channel:)``. The ICC Profile
/// is not applied here: the color management of the platform applies it to
/// the RGB values, as ``iccProfile`` gives it.
public struct DICOMColorPipeline: Equatable, Sendable {
    /// The conversion of the stored samples to RGB.
    public enum Conversion: Equatable, Sendable {
        /// RGB samples, shown as they are.
        case none
        /// YBR_FULL or YBR_FULL_422: the inverse of the CCIR 601-2 equations.
        case ybrFull
        /// The Red, Green and Blue Palette Color Lookup Tables.
        case palette(red: DICOMLookupTable, green: DICOMLookupTable, blue: DICOMLookupTable, segmented: Bool)
    }

    /// The stages applied; the others pass their input through.
    public struct Stages: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        /// YBR to RGB, or the palette.
        public static let conversion = Stages(rawValue: 1 << 0)
        /// The ICC Profile, applied by the color management of the platform.
        public static let iccProfile = Stages(rawValue: 1 << 1)
        public static let all: Stages = [.conversion, .iccProfile]
    }

    /// The value of a pixel after each stage.
    public struct Trace: Equatable, Sendable {
        /// Its stored samples: R G B, Y Cb Cr (the chroma of its pair for
        /// YBR_FULL_422) or the palette index.
        public let stored: [Int64]
        /// Where they are among the samples of the frame, in samples.
        public let cells: [Int]
        /// The entries of the palette, for PALETTE COLOR.
        public let entries: [Int]?
        /// The RGB values after the conversion, as fractions of their range:
        /// the stored samples when it is skipped.
        public let rgb: [Double]
        /// The bytes displayed: three, or one for a channel or an index shown alone.
        public let display: [UInt8]
    }

    public let photometricInterpretation: DICOMPhotometricInterpretation
    public let planarConfiguration: Int
    public let bitsStored: Int
    public let pixelsPerFrame: Int
    public let conversion: Conversion
    /// ICC Profile (0028,2000), of the Data Set or of its first Optical Path.
    public let iccProfile: Data?
    /// Color Space (0028,2002), such as SRGB.
    public let colorSpace: String?

    public init(photometricInterpretation: DICOMPhotometricInterpretation, planarConfiguration: Int, bitsStored: Int,
                pixelsPerFrame: Int, conversion: Conversion, iccProfile: Data?, colorSpace: String?) {
        self.photometricInterpretation = photometricInterpretation
        self.planarConfiguration = planarConfiguration
        self.bitsStored = bitsStored
        self.pixelsPerFrame = pixelsPerFrame
        self.conversion = conversion
        self.iccProfile = iccProfile
        self.colorSpace = colorSpace
    }

    /// The number of stored samples of a pixel.
    public var samplesPerPixel: Int { if case .palette = conversion { 1 } else { 3 } }

    /// Where the samples of a pixel are among the samples of the frame.
    public func cells(ofPixel pixel: Int) -> [Int] {
        if photometricInterpretation == .ybrFull422 {
            let pair = (pixel / 2) * 4
            return [pair + pixel % 2, pair + 2, pair + 3]
        }
        if samplesPerPixel > 1, planarConfiguration == 1 {
            return (0..<samplesPerPixel).map { $0 * pixelsPerFrame + pixel }
        }
        return (0..<samplesPerPixel).map { pixel * samplesPerPixel + $0 }
    }

    private var maximum: Double { Double((Int64(1) << bitsStored) - 1) }

    /// The RGB values of stored samples, on 0...255 before rounding, and the
    /// palette entries.
    private func rgb(_ samples: ArraySlice<Int64>, stages: Stages) -> (values: [Double], entries: [Int]?) {
        let scale = 255 / maximum
        guard stages.contains(.conversion) else {
            return (samples.map { min(max(Double($0), 0), maximum) * scale }, nil)
        }
        switch conversion {
        case .none:
            return (samples.map { min(max(Double($0), 0), maximum) * scale }, nil)
        case .ybrFull:
            // YBR_FULL: black is Y = 0 and no color is half full scale
            // (PS3.3 C.7.6.3.1.2).
            let half = Double(Int64(1) << (bitsStored - 1))
            let start = samples.startIndex
            let y = Double(samples[start])
            let cb = Double(samples[start + 1]) - half
            let cr = Double(samples[start + 2]) - half
            return ([y + 1.402 * cr, y - 0.344136 * cb - 0.714136 * cr, y + 1.772 * cb]
                .map { min(max($0, 0), maximum) * scale }, nil)
        case .palette(let red, let green, let blue, _):
            let index = Int(samples[samples.startIndex])
            let entries = [red, green, blue].map { Int($0.entry(for: index)) }
            let values = zip(entries, [red, green, blue]).map { entry, table in
                // 16-bit entries span 0...65535; keep the most significant byte.
                table.bitsPerEntry > 8 ? Double(entry >> (table.bitsPerEntry - 8)) : Double(entry)
            }
            return (values, entries)
        }
    }

    /// The value of a pixel after each stage.
    ///
    /// - Parameters:
    ///   - samples: The stored samples of the frame, `samplesPerPixel` a pixel,
    ///     in pixel order (``DICOMNativePixelData/storedValues(frame:)``).
    ///   - pixel: The pixel, in row-major order.
    ///   - stages: The stages applied.
    ///   - channel: A channel shown alone as gray, 0 to 2.
    public func trace(_ samples: [Int64], pixel: Int, stages: Stages = .all, channel: Int? = nil) -> Trace {
        let count = samplesPerPixel
        let stored = samples[(pixel * count)..<((pixel + 1) * count)]
        let (values, entries) = rgb(stored, stages: stages)
        let bytes = values.map { UInt8(clamping: Int($0.rounded())) }
        let display: [UInt8] = if let channel, bytes.indices.contains(channel) { [bytes[channel]] } else { bytes }
        return Trace(stored: Array(stored), cells: cells(ofPixel: pixel), entries: entries, rgb: values.map { $0 / 255 },
                     display: display)
    }

    /// Whether the frame displays as gray: an index shown without its
    /// palette, or a channel alone.
    public func displaysGray(stages: Stages, channel: Int?) -> Bool {
        channel != nil || (samplesPerPixel == 1 && !stages.contains(.conversion))
    }

    /// The displayed image of a frame.
    ///
    /// - Parameters:
    ///   - samples: The stored samples of the frame, in pixel order.
    ///   - width: The columns of the frame.
    ///   - height: The rows of the frame.
    ///   - stages: The stages applied.
    ///   - channel: A channel shown alone as gray, 0 to 2.
    public func display(_ samples: [Int64], width: Int, height: Int, stages: Stages = .all, channel: Int? = nil)
        -> DICOMRenderedImage {
        let count = samplesPerPixel
        let gray = displaysGray(stages: stages, channel: channel)
        var pixels = [UInt8](repeating: 0, count: pixelsPerFrame * (gray ? 1 : 3))
        for pixel in 0..<pixelsPerFrame {
            let (values, _) = rgb(samples[(pixel * count)..<((pixel + 1) * count)], stages: stages)
            if gray {
                pixels[pixel] = UInt8(clamping: Int(values[min(channel ?? 0, values.count - 1)].rounded()))
            } else {
                for index in 0..<3 { pixels[pixel * 3 + index] = UInt8(clamping: Int(values[index].rounded())) }
            }
        }
        return DICOMRenderedImage(width: width, height: height, format: gray ? .gray8 : .rgb8, pixels: pixels)
    }
}
