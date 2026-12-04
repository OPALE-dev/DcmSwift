//
//  DICOMSynchronization.swift
//  DcmSwift
//
//  The Synchronization module (PS3.3 C.7.4.2) and the moments of an
//  acquisition on its clock: the start of each frame of an image (C.7.6.1,
//  C.7.6.5, C.7.6.16.2.2) and of each sample of a waveform (C.10.9), so that
//  a cine and the ECG recorded with it can be placed on one time axis.
//

import Foundation

/// The Synchronization module of an instance (PS3.3 C.7.4.2).
public struct DICOMSynchronization: Sendable, Equatable {
    /// Synchronization Trigger (0018,106A).
    public enum Trigger: String, Sendable, CaseIterable {
        /// The equipment sends the trigger.
        case source = "SOURCE"
        /// The equipment receives it.
        case external = "EXTERNAL"
        /// It receives the trigger and sends it on.
        case passthrough = "PASSTHRU"
        /// Data are not triggered.
        case none = "NO TRIGGER"
    }

    /// Synchronization Frame of Reference UID (0020,0200): instances that share it share a clock.
    public let frameOfReferenceUID: String?
    public let trigger: Trigger?
    /// Synchronization Trigger as stored, when it is not one of the defined terms.
    public let triggerText: String?
    /// Trigger Source or Type (0018,1061).
    public let triggerSource: String?
    /// Synchronization Channel (0018,106C): the multiplex group and the channel, from 1, that carry the trigger.
    public let channel: (group: Int, channel: Int)?
    /// Acquisition Time Synchronized (0018,1800): whether Acquisition DateTime is on the shared clock.
    public let isAcquisitionTimeSynchronized: Bool?
    /// Time Source (0018,1801).
    public let timeSource: String?
    /// Time Distribution Protocol (0018,1802): NTP, IRIG, GPS, SNTP, or PTP.
    public let timeDistributionProtocol: String?

    /// The module of a data set; nil when it holds none of its attributes.
    public init?(dataSet: DataSet) {
        let scope = DICOMAttributeScope(dataset: dataSet)
        func text(_ keyword: String) -> String? { scope.strings(keyword).first.flatMap { $0.isEmpty ? nil : $0 } }
        frameOfReferenceUID = text("SynchronizationFrameOfReferenceUID")
        let trigger = text("SynchronizationTrigger")
        self.trigger = trigger.flatMap(Trigger.init(rawValue:))
        triggerText = trigger
        triggerSource = text("TriggerSourceOrType")
        let words = scope.element("SynchronizationChannel").map(scope.words(of:)) ?? []
        channel = words.count >= 2 ? (Int(words[0]), Int(words[1])) : nil
        isAcquisitionTimeSynchronized = text("AcquisitionTimeSynchronized").flatMap { $0 == "Y" ? true : $0 == "N" ? false : nil }
        timeSource = text("TimeSource")
        timeDistributionProtocol = text("TimeDistributionProtocol")
        if frameOfReferenceUID == nil, trigger == nil, triggerSource == nil, channel == nil,
           isAcquisitionTimeSynchronized == nil, timeSource == nil, timeDistributionProtocol == nil {
            return nil
        }
    }

    /// Whether another instance shares its clock: the same Synchronization Frame of Reference UID.
    public func isShared(with other: DICOMSynchronization) -> Bool {
        frameOfReferenceUID != nil && frameOfReferenceUID == other.frameOfReferenceUID
    }

    public static func == (a: Self, b: Self) -> Bool {
        a.frameOfReferenceUID == b.frameOfReferenceUID && a.triggerText == b.triggerText && a.triggerSource == b.triggerSource
            && a.channel?.group == b.channel?.group && a.channel?.channel == b.channel?.channel
            && a.isAcquisitionTimeSynchronized == b.isAcquisitionTimeSynchronized && a.timeSource == b.timeSource
            && a.timeDistributionProtocol == b.timeDistributionProtocol
    }

    // MARK: - Moments

    /// The instant an instance's times count from, in microseconds since 0001-01-01: Acquisition DateTime
    /// (0008,002A), else Content Date and Time, else Acquisition Date and Time. A value without an offset is
    /// placed by Timezone Offset From UTC (0008,0201), else read as UTC. Nil when the instance is not dated.
    public static func reference(of dataSet: DataSet) -> Int? {
        let scope = DICOMAttributeScope(dataset: dataSet)
        return acquisitionDateTime(scope) ?? dateTime(scope, date: "ContentDate", time: "ContentTime")
            ?? dateTime(scope, date: "AcquisitionDate", time: "AcquisitionTime")
    }

    /// The seconds from the reference of one instance to that of another; nil when either is not dated.
    public static func offset(from dataSet: DataSet, to other: DataSet) -> Double? {
        if dataSet === other { return 0 }
        guard let from = reference(of: dataSet), let to = reference(of: other) else { return nil }
        return Double(to - from) / 1_000_000
    }

    /// A DT value in microseconds since 0001-01-01, placed by an offset from UTC when it has none.
    static func instant(_ text: String, zone: String?) -> Int? {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        let hasZone = text.dropFirst(4).contains { $0 == "+" || $0 == "-" }
        let zoned = hasZone || zone == nil ? text : text + zone!
        return DICOMDateTimeValue.parse(zoned, vr: "DT")?.lower ?? DICOMDateTimeValue.parse(text, vr: "DT")?.lower
    }

    /// The first value of a DA, TM, or DT attribute as written: their `value` is a Date.
    static func text(_ scope: DICOMAttributeScope, _ keyword: String) -> String? {
        scope.element(keyword)?.decodedTexts?.first
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0"))) }
            .flatMap { $0.isEmpty ? nil : $0 }
    }

    static func zone(_ scope: DICOMAttributeScope) -> String? {
        scope.strings("TimezoneOffsetFromUTC").first.flatMap { $0.count == 5 ? $0 : nil }
    }

    private static func acquisitionDateTime(_ scope: DICOMAttributeScope) -> Int? {
        text(scope, "AcquisitionDateTime").flatMap { instant($0, zone: zone(scope)) }
    }

    private static func dateTime(_ scope: DICOMAttributeScope, date: String, time: String) -> Int? {
        guard let day = text(scope, date), day.count == 8, var clock = text(scope, time) else {
            return nil
        }
        clock = clock.replacingOccurrences(of: ":", with: "")
        // DT wants the seconds before a fraction.
        if let dot = clock.firstIndex(of: "."), clock.distance(from: clock.startIndex, to: dot) < 6 { return nil }
        return instant(day + clock, zone: zone(scope))
    }
}

/// The start of each frame of an image on its clock (PS3.3 C.7.6.5, C.7.6.16.2.2).
public struct DICOMFrameTimeline: Sendable, Equatable {
    /// Where the times of the frames come from.
    public enum Source: Sendable, Equatable {
        /// Frame Acquisition DateTime or Frame Reference DateTime of each frame (Frame Content macro).
        case frameDateTimes
        /// Frame Time Vector (0018,1065).
        case frameTimeVector
        /// Frame Time (0018,1063).
        case frameTime
        /// Cine Rate (0018,0040).
        case cineRate
        /// An image of one frame.
        case single
    }

    /// The instant the starts count from (`DICOMSynchronization.reference(of:)`); nil when the image is not dated.
    public let reference: Int?
    /// The seconds from the reference to the start of each frame.
    public let starts: [Double]
    /// Actual Frame Duration (0018,1242) or Frame Acquisition Duration (0018,9220) of each frame, in seconds; nil
    /// when not given.
    public let durations: [Double]?
    /// Trigger Time (0018,1060): the seconds from the trigger, such as the R wave, to the image.
    public let triggerTime: Double?
    public let source: Source

    /// The frames of an image of so many frames on its clock: each frame's own date-time when every frame has one,
    /// else the first frame at Content Time plus Frame Delay (0018,1066), or at the reference, and the others after
    /// it by Frame Time Vector, Frame Time, or Cine Rate. Nil when frames after the first cannot be placed.
    public init?(dataSet: DataSet, frameCount: Int) {
        let scope = DICOMAttributeScope(dataset: dataSet)
        let frameCount = max(1, frameCount)
        let reference = DICOMSynchronization.reference(of: dataSet)
        triggerTime = scope.doubles("TriggerTime")?.first.map { $0 / 1000 }
        // Enhanced images: a date-time for each frame.
        let groups = DICOMFunctionalGroups(dataSet: dataSet)
        if groups.perFrameCount == frameCount {
            let zone = DICOMSynchronization.zone(scope)
            var instants: [Int] = []
            var durations: [Double] = []
            for frame in 0..<frameCount {
                guard let item = groups.macro("FrameContentSequence", frame: frame)?.item else { break }
                let content = DICOMAttributeScope(item: item)
                let text = DICOMSynchronization.text(content, "FrameAcquisitionDateTime")
                    ?? DICOMSynchronization.text(content, "FrameReferenceDateTime")
                guard let text, let instant = DICOMSynchronization.instant(text, zone: zone) else { break }
                instants.append(instant)
                if let duration = content.element("FrameAcquisitionDuration")?.decodedNumbers.first { durations.append(duration / 1000) }
            }
            if instants.count == frameCount {
                let origin = reference ?? instants.min()!
                self.reference = origin
                starts = instants.map { Double($0 - origin) / 1_000_000 }
                self.durations = durations.count == frameCount ? durations : nil
                source = .frameDateTimes
                return
            }
        }
        self.reference = reference
        // The first frame: Frame Delay is counted from Content Time.
        var first = 0.0
        if let delay = scope.doubles("FrameDelay")?.first {
            let content = DICOMSynchronization.reference(ofContent: scope)
            if let content, let reference { first = Double(content - reference) / 1_000_000 + delay / 1000 }
            else { first = delay / 1000 }
        }
        let increments: [Double]
        if frameCount == 1 {
            increments = []
            source = .single
        } else if let vector = scope.doubles("FrameTimeVector"), vector.count == frameCount {
            increments = vector.dropFirst().map { $0 / 1000 }
            source = .frameTimeVector
        } else if let time = scope.doubles("FrameTime")?.first, time > 0 {
            increments = [Double](repeating: time / 1000, count: frameCount - 1)
            source = .frameTime
        } else if let rate = scope.doubles("CineRate")?.first, rate > 0 {
            increments = [Double](repeating: 1 / rate, count: frameCount - 1)
            source = .cineRate
        } else {
            return nil
        }
        var starts = [first]
        for increment in increments { starts.append(starts[starts.count - 1] + increment) }
        self.starts = starts
        durations = scope.doubles("ActualFrameDuration")?.first.map { [Double](repeating: $0 / 1000, count: frameCount) }
    }

    /// The seconds from another reference to the start of each frame.
    public func starts(from other: Int) -> [Double]? {
        guard let reference else { return nil }
        let shift = Double(reference - other) / 1_000_000
        return starts.map { $0 + shift }
    }

    /// The frame shown at an instant, in seconds from the reference: the last to start at or before it; the first
    /// before them all.
    public func frame(at time: Double) -> Int {
        var low = 0, high = starts.count - 1
        guard high > 0, time >= starts[0] else { return 0 }
        while low < high {
            let middle = (low + high + 1) / 2
            if starts[middle] <= time { low = middle } else { high = middle - 1 }
        }
        return low
    }
}

extension DICOMSynchronization {
    /// Content Date and Time, the origin of Frame Delay.
    static func reference(ofContent scope: DICOMAttributeScope) -> Int? {
        dateTime(scope, date: "ContentDate", time: "ContentTime")
    }
}

extension DICOMWaveform {
    /// The seconds from the reference of its instance (`DICOMSynchronization.reference(of:)`, the Acquisition
    /// DateTime of a waveform) to its first sample: Multiplex Group Time Offset (0018,1068), else 0.
    public var start: Double { (timeOffset ?? 0) / 1000 }

    /// The seconds from the reference of its instance to each sample of a channel: the group start, the sample
    /// over the Sampling Frequency, and the Channel Time Skew, or the Channel Sample Skew over the frequency.
    public func sampleTimes(channel: Int) -> [Double] {
        guard samplingFrequency > 0, channels.indices.contains(channel) else { return [] }
        let definition = channels[channel]
        let skew = definition.timeSkew ?? definition.sampleSkew.map { $0 / samplingFrequency } ?? 0
        let start = start + skew
        return (0..<sampleCount).map { start + Double($0) / samplingFrequency }
    }

    /// The sample of a channel at an instant in seconds from the reference of its instance, the nearest; nil
    /// outside its samples.
    public func sample(at time: Double, channel: Int = 0) -> Int? {
        guard samplingFrequency > 0, channels.indices.contains(channel), sampleCount > 0 else { return nil }
        let definition = channels[channel]
        let skew = definition.timeSkew ?? definition.sampleSkew.map { $0 / samplingFrequency } ?? 0
        let index = ((time - start - skew) * samplingFrequency).rounded()
        guard index >= 0, index < Double(sampleCount) else { return nil }
        return Int(index)
    }
}

extension DICOMWaveformAnnotation {
    /// Whether it marks R waves: its concept named or coded R wave, R peak, or MDC_ECG_WAVC_RWAVE.
    public var isRWave: Bool {
        let codes = [name, concept].compactMap { $0 }
        if codes.contains(where: { $0.value.uppercased().hasPrefix("MDC_ECG_WAVC_RWAVE") }) {
            return true
        }
        let words = (codes.map(\.meaning) + [text ?? ""]).map { $0.lowercased().replacingOccurrences(of: "-", with: " ") }
        return words.contains { $0.contains("r wave") || $0.contains("r peak") }
    }
}
