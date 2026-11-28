import Foundation

/// The grayscale pipeline of a frame, stage by stage (PS3.4 N.2.1): the
/// Modality transformation (PS3.3 C.11.1), the VOI transformation (C.11.2),
/// the Presentation LUT (C.11.6) and the polarity of MONOCHROME1 (C.7.6.3.1.2).
///
/// ``DICOMImageRenderer/render(frame:options:)`` displays a grayscale frame
/// through ``DICOMGrayscalePipeline/trace(_:stages:)``, so the values it
/// reports are those of the rendered image. Each stage can be skipped, to
/// show what it does.
public struct DICOMGrayscalePipeline: Equatable, Sendable {
    /// The Modality transformation of the frame.
    public enum Modality: Equatable, Sendable {
        /// Floating point Pixel Data: the stored values are the output.
        case none
        /// Rescale Slope and Intercept, the identity when they are absent.
        case rescale(slope: Double, intercept: Double, type: String?)
        /// The first Item of Modality LUT Sequence (0028,3000).
        case lookupTable(DICOMLookupTable, type: String?)
    }

    /// The VOI transformation resolved for the frame.
    public enum VOI: Equatable, Sendable {
        case window(DICOMWindow)
        /// An Item of VOI LUT Sequence (0028,3010).
        case lookupTable(index: Int, table: DICOMLookupTable, explanation: String?)
        /// The possible range of the input mapped to the output range.
        case identity(ClosedRange<Double>)
        /// The range of the values present in the frame mapped to the output range.
        case minimumMaximum(ClosedRange<Double>)
    }

    /// The Presentation LUT of the image (PS3.3 C.11.6).
    public enum Presentation: Equatable, Sendable {
        /// No Presentation LUT, or Presentation LUT Shape IDENTITY.
        case identity
        /// Presentation LUT Shape INVERSE.
        case inverse
        /// The first Item of Presentation LUT Sequence (2050,0010).
        case lookupTable(DICOMLookupTable)
    }

    /// The stages applied; the others pass their input through.
    public struct Stages: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let modality = Stages(rawValue: 1 << 0)
        public static let voi = Stages(rawValue: 1 << 1)
        public static let presentation = Stages(rawValue: 1 << 2)
        /// The inversion of MONOCHROME1, which shows its minimum value as white.
        public static let polarity = Stages(rawValue: 1 << 3)
        public static let all: Stages = [.modality, .voi, .presentation, .polarity]
    }

    /// The value of a pixel after each stage.
    public struct Trace: Equatable, Sendable {
        /// The stored value, or the floating point value.
        public let stored: Double
        /// The output of the Modality transformation, or the stored value when it is skipped.
        public let modality: Double
        /// The output of the VOI transformation, as a fraction of its output range.
        public let voi: Double
        /// The P-Value after the Presentation LUT and the polarity, as a fraction of its range.
        public let presentation: Double
        /// The displayed gray level, after the inversion asked by the viewer.
        public let display: UInt8
    }

    public let modality: Modality
    /// The possible range of the Modality output (PS3.3 C.11.1.1.1).
    public let modalityRange: ClosedRange<Double>
    /// The possible range of the stored values.
    public let storedRange: ClosedRange<Double>
    public let voi: VOI
    public let presentation: Presentation
    public let isMonochrome1: Bool
    /// Inverts the output again, as ``DICOMRenderingOptions/inverts`` asks.
    public let inverts: Bool

    public init(modality: Modality, modalityRange: ClosedRange<Double>, storedRange: ClosedRange<Double>, voi: VOI,
                presentation: Presentation, isMonochrome1: Bool, inverts: Bool) {
        self.modality = modality
        self.modalityRange = modalityRange
        self.storedRange = storedRange
        self.voi = voi
        self.presentation = presentation
        self.isMonochrome1 = isMonochrome1
        self.inverts = inverts
    }

    /// The Modality output of a stored value.
    public func modalityValue(_ stored: Double) -> Double {
        switch modality {
        case .none: stored
        case .rescale(let slope, let intercept, _): stored * slope + intercept
        case .lookupTable(let table, _): Double(table.entry(for: Int(stored)))
        }
    }

    /// The VOI output of a value, on 0...255.
    private func voiOutput(_ value: Double, input: ClosedRange<Double>, stages: Stages) -> Double {
        guard stages.contains(.voi) else { return Self.linear(value, input) }
        switch voi {
        case .window(let window): return window.apply(value)
        case .lookupTable(_, let table, _):
            return Double(table.entry(for: Int(value.rounded(.down)))) * 255 / Double(table.maximumEntryValue)
        case .identity(let range): return Self.linear(value, stages.contains(.modality) ? range : input)
        case .minimumMaximum(let range): return Self.linear(value, range)
        }
    }

    private static func linear(_ value: Double, _ range: ClosedRange<Double>) -> Double {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return value > range.lowerBound ? 255 : 0 }
        return (value - range.lowerBound) / span * 255
    }

    /// Whether the polarity stage inverts: MONOCHROME1, unless an INVERSE
    /// Presentation LUT Shape already does (PS3.3 C.8.11.6.1.2: it is the
    /// shape of a MONOCHROME1 image).
    private func invertsPolarity(_ stages: Stages) -> Bool {
        guard stages.contains(.polarity), isMonochrome1 else { return false }
        return !(stages.contains(.presentation) && presentation == .inverse)
    }

    /// The value of a pixel after each stage.
    ///
    /// - Parameters:
    ///   - stored: The stored value, or the floating point value.
    ///   - stages: The stages applied.
    public func trace(_ stored: Double, stages: Stages = .all) -> Trace {
        let modalityOutput = stages.contains(.modality) ? modalityValue(stored) : stored
        let input = stages.contains(.modality) ? modalityRange : storedRange
        let output = modalityOutput.isFinite ? voiOutput(modalityOutput, input: input, stages: stages) : 0
        let clamped = min(max(output, 0), 255)
        var byte = UInt8(clamping: Int(clamped.rounded()))
        var fraction = clamped / 255
        if stages.contains(.presentation) {
            switch presentation {
            case .identity: break
            case .inverse:
                fraction = 1 - fraction
                byte = 255 - byte
            case .lookupTable(let table):
                // The VOI output addresses the entries of the table (C.11.6.1).
                let count = table.entries.count
                let index = table.firstValueMapped + Int((fraction * Double(count - 1)).rounded())
                fraction = Double(table.entry(for: index)) / Double(table.maximumEntryValue)
                byte = UInt8(clamping: Int((fraction * 255).rounded()))
            }
        }
        if invertsPolarity(stages) {
            fraction = 1 - fraction
            byte = 255 - byte
        }
        if inverts { byte = 255 - byte }
        return Trace(stored: stored, modality: modalityOutput, voi: clamped / 255, presentation: fraction, display: byte)
    }

    /// The displayed gray level of each value of a frame.
    func display(_ values: [Double], stages: Stages) -> [UInt8] {
        values.map { trace($0, stages: stages).display }
    }
}
