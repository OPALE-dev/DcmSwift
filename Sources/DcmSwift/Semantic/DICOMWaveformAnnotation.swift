import Foundation

/// An annotation of a waveform (PS3.3 C.10.10): a text, a coded concept,
/// or a measurement, on channels of the multiplex groups, over all their
/// time or at points or segments of it (Temporal Range, C.39.8).
public struct DICOMWaveformAnnotation: Sendable, Equatable {
    /// The channels an annotation applies to (C.10.10.1.1).
    public struct ChannelReference: Sendable, Equatable, Hashable {
        /// The multiplex group: the index of its Item of the Waveform Sequence, from 0.
        public let group: Int
        /// The channel: the index of its Item of the Channel Definition Sequence,
        /// from 0; nil for every channel of the group (channel number 0).
        public let channel: Int?

        public init(group: Int, channel: Int?) {
            self.group = group
            self.channel = channel
        }
    }

    /// Temporal Range Type (0040,A130).
    public enum RangeType: String, Sendable, CaseIterable {
        case point = "POINT"
        case multipoint = "MULTIPOINT"
        case segment = "SEGMENT"
        case multisegment = "MULTISEGMENT"
        /// From a point past the end of the data.
        case begin = "BEGIN"
        /// From before the start of the data to a point.
        case end = "END"
    }

    /// Where an annotation lies in time, as the file gives it.
    public enum Location: Sendable, Equatable {
        /// Over the whole of its channels.
        case whole
        /// Sample positions, from 0 (Referenced Sample Positions counts from 1).
        case samples([Int])
        /// Seconds after the start of the data (Referenced Time Offsets).
        case seconds([Double])
        /// Referenced DateTime, as stored.
        case dateTimes([String])
    }

    /// Unformatted Text Value (0070,0006).
    public let text: String?
    /// Concept Name Code Sequence (0040,A043): what the annotation names or measures.
    public let name: DICOMCode?
    public let nameModifier: DICOMCode?
    /// Concept Code Sequence (0040,A168): a coded value.
    public let concept: DICOMCode?
    /// Numeric Value (0040,A30A) and Measurement Units Code Sequence (0040,08EA).
    public let values: [Double]
    public let units: DICOMCode?
    public let channels: [ChannelReference]
    /// Temporal Range Type; nil over the whole of the channels.
    public let rangeType: RangeType?
    /// Its value as stored, when it is not one of the defined terms.
    public let rangeTypeText: String?
    public let location: Location
    /// Annotation Group Number (0040,A180).
    public let groupNumber: Int?

    /// The annotations of a data set, in their order.
    public static func annotations(in dataSet: DataSet) -> [DICOMWaveformAnnotation] {
        guard let sequence = dataSet.element(forTagName: "WaveformAnnotationSequence") as? DataSequence else { return [] }
        return sequence.items.map(DICOMWaveformAnnotation.init(item:))
    }

    init(item: DataItem) {
        func element(_ name: String) -> DataElement? { item.element(withName: name) }
        func code(_ name: String, in item: DataItem) -> DICOMCode? {
            (item.element(withName: name) as? DataSequence)?.items.first.flatMap(DICOMCode.init(item:))
        }
        func modifier(of name: String) -> DICOMCode? {
            (element(name) as? DataSequence)?.items.first.flatMap { code("ModifierCodeSequence", in: $0) }
        }
        text = element("UnformattedTextValue")?.decodedTexts?.first.map { $0.trimmingCharacters(in: .whitespaces) }
        name = code("ConceptNameCodeSequence", in: item)
        nameModifier = modifier(of: "ConceptNameCodeSequence")
        concept = code("ConceptCodeSequence", in: item)
        values = element("NumericValue")?.decodedNumbers ?? []
        units = code("MeasurementUnitsCodeSequence", in: item)
        let numbers = element("ReferencedWaveformChannels")?.decodedNumbers.map { Int($0) } ?? []
        channels = stride(from: 0, to: numbers.count - 1, by: 2).compactMap { index in
            let group = numbers[index], channel = numbers[index + 1]
            guard group > 0 else { return nil }
            return ChannelReference(group: group - 1, channel: channel > 0 ? channel - 1 : nil)
        }
        let range = element("TemporalRangeType")?.decodedTexts?.first?.trimmingCharacters(in: .whitespaces)
        rangeType = range.flatMap(RangeType.init(rawValue:))
        rangeTypeText = range
        if let samples = element("ReferencedSamplePositions")?.decodedNumbers, !samples.isEmpty {
            location = .samples(samples.map { Int($0) - 1 })
        } else if let offsets = element("ReferencedTimeOffsets")?.decodedNumbers, !offsets.isEmpty {
            location = .seconds(offsets)
        } else if let dateTimes = element("ReferencedDateTime")?.decodedTexts, !dateTimes.isEmpty {
            location = .dateTimes(dateTimes)
        } else {
            location = .whole
        }
        groupNumber = element("AnnotationGroupNumber")?.decodedNumbers.first.map { Int($0) }
    }

    /// Whether it applies to a channel of a multiplex group, both from 0.
    public func applies(toGroup group: Int, channel: Int) -> Bool {
        channels.contains { $0.group == group && ($0.channel == nil || $0.channel == channel) }
    }

    /// Whether it applies to every channel of a multiplex group.
    public func appliesToAll(ofGroup group: Int) -> Bool {
        channels.contains { $0.group == group && $0.channel == nil }
    }

    /// Its times in seconds from the start of a multiplex group sampled at
    /// a frequency, in pairs for segments; nil when it lies over the whole
    /// of its channels or at date-times. BEGIN and END run to the end and
    /// from the start of the data.
    public func times(samplingFrequency: Double, duration: Double) -> [ClosedRange<Double>]? {
        let points: [Double]
        switch location {
        case .whole, .dateTimes: return nil
        case .samples(let samples):
            guard samplingFrequency > 0 else { return nil }
            points = samples.map { Double($0) / samplingFrequency }
        case .seconds(let seconds): points = seconds
        }
        guard !points.isEmpty else { return nil }
        switch rangeType {
        case .segment, .multisegment:
            return stride(from: 0, to: points.count - 1, by: 2).map { min(points[$0], points[$0 + 1])...max(points[$0], points[$0 + 1]) }
        case .begin: return [points[0]...max(points[0], duration)]
        case .end: return [min(0, points[0])...points[0]]
        case .point, .multipoint, nil: return points.map { $0...$0 }
        }
    }
}
