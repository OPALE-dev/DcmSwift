//
//  DICOMWaveformAlignment.swift
//  DcmSwift
//
//  A cine and a waveform on one clock: by their dates (PS3.3 C.7.4.2), or,
//  when the dates are missing or disagree, by the cardiac trigger: Trigger
//  Time (0018,1060) of the frames and Trigger Time Offset (0018,1069) of the
//  waveform (C.10.9), else the R waves of the waveform, annotated (C.10.10,
//  CID 3335, CID 3339) or detected.
//

import Foundation

extension DICOMFrameTimeline {
    /// The trigger on the clock of the frames, in seconds from the reference: the first frame less Trigger Time;
    /// without Trigger Time, the first frame when the frames are timed by Frame Time Vector, taken as counted from
    /// the trigger. Nil else.
    public var triggerInstant: Double? {
        guard let first = starts.first else { return nil }
        if let triggerTime { return first - triggerTime }
        return source == .frameTimeVector ? first : nil
    }

    /// The frame whose start is nearest to an instant, in seconds from the reference; the earlier on a tie.
    public func nearestFrame(to time: Double) -> Int {
        let last = frame(at: time)
        guard starts.indices.contains(last + 1), time >= starts[0] else { return last }
        return starts[last + 1] - time < time - starts[last] ? last + 1 : last
    }
}

extension DICOMWaveform {
    /// The synchronization trigger, in seconds from the reference of its instance: the first sample less Trigger
    /// Time Offset; nil without it.
    public var triggerInstant: Double? { triggerTimeOffset.map { start - $0 / 1000 } }

    /// Its first and last sample, in seconds from the reference of its instance.
    public var span: ClosedRange<Double> {
        let duration = samplingFrequency > 0 ? Double(max(0, sampleCount - 1)) / samplingFrequency : 0
        return start...(start + duration)
    }

    /// The R waves of a channel, in seconds from the reference of its instance: those its annotations mark, else
    /// those `DICOMRWaveDetector` finds in its samples.
    /// - Parameters:
    ///   - channel: the channel, from 0.
    ///   - group: the index of this multiplex group in the Waveform Sequence, from 0.
    ///   - annotations: the annotations of its instance (`DICOMWaveformAnnotation.annotations(in:)`).
    /// - Returns: their times, sorted, and whether they were detected rather than annotated.
    public func rWaves(channel: Int, group: Int, annotations: [DICOMWaveformAnnotation]) -> (times: [Double], isDetected: Bool) {
        guard samplingFrequency > 0, channels.indices.contains(channel) else { return ([], false) }
        let duration = Double(sampleCount) / samplingFrequency
        let annotated = annotations
            .filter { $0.isRWave && ($0.channels.isEmpty || $0.applies(toGroup: group, channel: channel)) }
            .flatMap { $0.times(samplingFrequency: samplingFrequency, duration: duration) ?? [] }
            .map { start + $0.lowerBound }
        if !annotated.isEmpty { return (annotated.sorted(), false) }
        let times = sampleTimes(channel: channel)
        let peaks = DICOMRWaveDetector.peaks(in: values(channel: channel), samplingFrequency: samplingFrequency)
        return (peaks.compactMap { times.indices.contains($0) ? times[$0] : nil }, true)
    }

    /// The channel that carries the trigger, both from 0: Synchronization Channel (0018,106C) when it names one of
    /// these groups, else lead II, the usual rhythm lead, else the first channel in volts, else the first.
    /// - Parameters:
    ///   - groups: the multiplex groups of an instance.
    ///   - synchronization: its Synchronization module.
    public static func triggerChannel(in groups: [DICOMWaveform], synchronization: DICOMSynchronization?) -> (group: Int, channel: Int)? {
        if let named = synchronization?.channel, groups.indices.contains(named.group - 1),
           groups[named.group - 1].channels.indices.contains(named.channel - 1) {
            return (named.group - 1, named.channel - 1)
        }
        func isLeadII(_ channel: Channel) -> Bool {
            let names = [channel.label, channel.source?.meaning].compactMap { $0?.lowercased().trimmingCharacters(in: .whitespaces) }
            // Lead II of CID 3001: MDC 2:2.
            return names.contains { $0 == "ii" || $0 == "lead ii" } || (channel.source?.scheme == "MDC" && channel.source?.value == "2:2")
        }
        let all = groups.enumerated().flatMap { group in group.element.channels.enumerated().map { (group.offset, $0.offset, $0.element) } }
        if let lead = all.first(where: { isLeadII($0.2) }) { return (lead.0, lead.1) }
        if let volts = all.first(where: { ["uV", "mV", "V"].contains($0.2.units?.value ?? "") }) { return (volts.0, volts.1) }
        return all.first.map { ($0.0, $0.1) }
    }
}

extension DICOMWaveformAnnotation {
    /// The codes of an R wave: MDC 10:576 of CID 3335 ECG Annotation, also written as its context-free code
    /// 655936 or its reference identifier MDC_ECG_WAVC_RWAVE, and DCM 109043 of CID 3339 Electrophysiology
    /// Annotation.
    public static let rWaveCodes: [DICOMCode] = [
        DICOMCode("10:576", scheme: "MDC", meaning: "R wave"),
        DICOMCode("655936", scheme: "MDC", meaning: "R wave"),
        DICOMCode("109043", scheme: "DCM", meaning: "R wave"),
    ]

    /// Whether it marks R waves: its concept coded as an R wave (`rWaveCodes`, MDC_ECG_WAVC_RWAVE), or its meaning
    /// or text starting with R wave or R peak (not R' wave, the second deflection).
    public var isRWave: Bool {
        let codes = [name, concept].compactMap { $0 }
        if codes.contains(where: { code in
            code.value.uppercased().hasPrefix("MDC_ECG_WAVC_RWAVE") || Self.rWaveCodes.contains { $0.sameConcept(as: code) }
        }) {
            return true
        }
        let words = (codes.map(\.meaning) + [text ?? ""]).map { $0.lowercased().replacingOccurrences(of: "-", with: " ") }
        return words.contains { $0.trimmingCharacters(in: .whitespaces).hasPrefix("r wave") || $0.trimmingCharacters(in: .whitespaces).hasPrefix("r peak") }
    }
}

/// A simple R wave detector, after Pan and Tompkins (IEEE Trans Biomed Eng 1985;32:230): the slope of the signal
/// squared and integrated over 80 ms marks the QRS complexes above 30 % of its 98th percentile; the R wave of each is
/// its sample farthest from the mean of the 200 ms around it, on the side of the lead's main deflection; two R waves
/// are at least 200 ms apart. Meant to place a trigger, not to analyse a rhythm: no band-pass filter, no adaptive
/// threshold, no search back for missed beats.
public enum DICOMRWaveDetector {
    /// The samples of the R waves of a channel, in order.
    /// - Parameters:
    ///   - values: the samples.
    ///   - samplingFrequency: in hertz.
    public static func peaks(in values: [Double], samplingFrequency: Double) -> [Int] {
        let count = values.count
        guard samplingFrequency >= 20, count >= 5, Double(count) / samplingFrequency >= 0.2 else { return [] }
        // The slope squared, integrated.
        var energy = [Double](repeating: 0, count: count)
        for index in 1..<(count - 1) {
            let slope = values[index + 1] - values[index - 1]
            energy[index] = slope * slope
        }
        let window = max(1, Int((0.08 * samplingFrequency).rounded()))
        var integrated = [Double](repeating: 0, count: count)
        var sum = 0.0
        for index in 0..<count {
            sum += energy[index]
            if index >= window { sum -= energy[index - window] }
            // Centered on the window.
            integrated[max(0, index - window / 2)] = sum / Double(window)
        }
        let sorted = integrated.sorted()
        let level = sorted[min(count - 1, Int(Double(count - 1) * 0.98))]
        let top = sorted[count - 1]
        let threshold = 0.3 * (level > 0 ? level : top)
        guard threshold > 0 else { return [] }
        // The QRS complexes: runs above the threshold.
        var regions: [ClosedRange<Int>] = []
        var begin: Int?
        for index in 0..<count {
            if integrated[index] > threshold {
                if begin == nil { begin = index }
            } else if let start = begin {
                regions.append(start...(index - 1))
                begin = nil
            }
        }
        if let begin { regions.append(begin...(count - 1)) }
        guard !regions.isEmpty else { return [] }
        // In each, the extremes around the local mean; the side of the lead's main deflection.
        let around = max(1, Int((0.1 * samplingFrequency).rounded()))
        var extremes: [(high: Int, low: Int, rise: Double, fall: Double, energy: Double)] = []
        for region in regions {
            let lower = max(0, region.lowerBound - window), upper = min(count - 1, region.upperBound + window)
            let context = values[max(0, lower - around)...min(count - 1, upper + around)]
            let mean = context.reduce(0, +) / Double(context.count)
            var high = lower, low = lower
            for index in lower...upper {
                if values[index] > values[high] { high = index }
                if values[index] < values[low] { low = index }
            }
            extremes.append((high, low, values[high] - mean, mean - values[low], integrated[region].max() ?? 0))
        }
        let upward = extremes.reduce(0) { $0 + $1.rise } >= extremes.reduce(0) { $0 + $1.fall }
        // At least 200 ms apart: the stronger complex is kept.
        let refractory = Int((0.2 * samplingFrequency).rounded())
        var peaks: [(sample: Int, energy: Double)] = []
        for extreme in extremes {
            let sample = upward ? extreme.high : extreme.low
            if let last = peaks.last, sample - last.sample < refractory {
                if extreme.energy > last.energy { peaks[peaks.count - 1] = (sample, extreme.energy) }
            } else {
                peaks.append((sample, extreme.energy))
            }
        }
        return peaks.map(\.sample)
    }
}

/// How the frames of an image and the samples of a waveform are placed on one clock.
public struct DICOMWaveformAlignment: Sendable, Equatable {
    public enum Method: Sendable, Equatable {
        /// The waveform is in the image: they share their reference.
        case sameInstance
        /// By their dates (`DICOMSynchronization.reference(of:)`).
        case dateTime
        /// By the cardiac trigger: Trigger Time of the frames, and Trigger Time Offset or the R waves of the waveform.
        case trigger
    }

    /// What places an instance in time.
    public struct Clock: Sendable, Equatable {
        /// `DICOMSynchronization.reference(of:)`, or that of its frames.
        public let reference: Int?
        /// Acquisition Time Synchronized (0018,1800).
        public let isSynchronized: Bool?

        /// The clock of an instance.
        /// - Parameters:
        ///   - dataSet: the instance.
        ///   - frames: its frames, whose reference stands for that of an instance not dated.
        public init(dataSet: DataSet, frames: DICOMFrameTimeline? = nil) {
            reference = frames?.reference ?? DICOMSynchronization.reference(of: dataSet)
            isSynchronized = DICOMSynchronization(dataSet: dataSet)?.isAcquisitionTimeSynchronized
        }

        public init(reference: Int?, isSynchronized: Bool?) {
            self.reference = reference
            self.isSynchronized = isSynchronized
        }
    }

    public let method: Method
    /// The seconds from the reference of the frames to that of the waveform: an instant t of the waveform is
    /// t + shift on the clock of the frames.
    public let shift: Double

    public init(method: Method, shift: Double) {
        self.method = method
        self.shift = shift
    }

    /// The frames and a waveform of another instance on one clock: by date when both are dated, unless their dates
    /// disagree (either clock not synchronized, or frames outside the waveform) and the trigger places them; else by
    /// the trigger; nil when neither does.
    /// - Parameters:
    ///   - frames: the frames of the image.
    ///   - image: the clock of the image.
    ///   - waveform: the clock of the waveform.
    ///   - groups: its multiplex groups.
    ///   - rWaves: the R waves of its trigger channel, in seconds from its reference: the first is the trigger when no
    ///     group has a Trigger Time Offset.
    public init?(frames: DICOMFrameTimeline?, image: Clock, waveform: Clock, groups: [DICOMWaveform], rWaves: [Double]) {
        var byDate: Double?
        if let from = image.reference, let to = waveform.reference { byDate = Double(to - from) / 1_000_000 }
        var byTrigger: Double?
        if let imageTrigger = frames?.triggerInstant,
           let waveformTrigger = groups.lazy.compactMap(\.triggerInstant).first ?? rWaves.min() {
            byTrigger = imageTrigger - waveformTrigger
        }
        if let byDate {
            let unsynchronized = image.isSynchronized == false || waveform.isSynchronized == false
            var outside = false
            if let frames, let first = frames.starts.first, let last = frames.starts.last, !groups.isEmpty {
                let lower = groups.map(\.span.lowerBound).min()!, upper = groups.map(\.span.upperBound).max()!
                outside = last - byDate < lower || first - byDate > upper
            }
            if byTrigger == nil || !(unsynchronized || outside) {
                self.init(method: .dateTime, shift: byDate)
                return
            }
        }
        guard let byTrigger else { return nil }
        self.init(method: .trigger, shift: byTrigger)
    }

    /// The frames of an image and a waveform on one clock: the waveform of the image itself, or of another instance,
    /// whose R waves are read on its trigger channel (`DICOMWaveform.triggerChannel`).
    /// - Parameters:
    ///   - image: the image.
    ///   - frames: its frames.
    ///   - waveform: the waveform, which may be the image.
    public init?(image: DataSet, frames: DICOMFrameTimeline?, waveform: DataSet) {
        if image === waveform {
            self.init(method: .sameInstance, shift: 0)
            return
        }
        let groups = (try? DICOMWaveform.groups(in: waveform)) ?? []
        var rWaves: [Double] = []
        if let channel = DICOMWaveform.triggerChannel(in: groups, synchronization: DICOMSynchronization(dataSet: waveform)) {
            rWaves = groups[channel.group].rWaves(channel: channel.channel, group: channel.group,
                                                  annotations: DICOMWaveformAnnotation.annotations(in: waveform)).times
        }
        self.init(frames: frames, image: Clock(dataSet: image, frames: frames), waveform: Clock(dataSet: waveform),
                  groups: groups, rWaves: rWaves)
    }
}
