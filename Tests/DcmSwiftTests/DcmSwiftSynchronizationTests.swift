import XCTest
@testable import DcmSwift

/// The Synchronization module (PS3.3 C.7.4.2) and the moments of frames and samples on a shared clock.
final class DcmSwiftSynchronizationTests: XCTestCase {
    private static let sharedUID = "1.2.826.0.1.3680043.10.1561.339.9"

    func testTheSynchronizationModule() throws {
        let builder = DICOMDataSetBuilder()
        builder.set("SynchronizationFrameOfReferenceUID", Self.sharedUID)
        builder.set("SynchronizationTrigger", "EXTERNAL")
        builder.set("TriggerSourceOrType", "ECG LEAD II")
        builder.set("SynchronizationChannel", Data([1, 0, 2, 0]), vr: .US)
        builder.set("AcquisitionTimeSynchronized", "Y")
        builder.set("TimeSource", "CLOCK-1")
        builder.set("TimeDistributionProtocol", "NTP")
        let module = try XCTUnwrap(DICOMSynchronization(dataSet: builder.finish()))
        XCTAssertEqual(module.frameOfReferenceUID, Self.sharedUID)
        XCTAssertEqual(module.trigger, .external)
        XCTAssertEqual(module.triggerSource, "ECG LEAD II")
        XCTAssertEqual(module.channel?.group, 1)
        XCTAssertEqual(module.channel?.channel, 2)
        XCTAssertEqual(module.isAcquisitionTimeSynchronized, true)
        XCTAssertEqual(module.timeSource, "CLOCK-1")
        XCTAssertEqual(module.timeDistributionProtocol, "NTP")

        let other = DICOMDataSetBuilder()
        other.set("SynchronizationFrameOfReferenceUID", Self.sharedUID)
        other.set("SynchronizationTrigger", "PAINT")
        let second = try XCTUnwrap(DICOMSynchronization(dataSet: other.finish()))
        XCTAssertNil(second.trigger)
        XCTAssertEqual(second.triggerText, "PAINT")
        XCTAssertTrue(module.isShared(with: second))
        XCTAssertNil(DICOMSynchronization(dataSet: DICOMDataSetBuilder().finish()))
    }

    func testTheReferenceOfAnInstance() throws {
        // Acquisition DateTime first, with its own offset or that of the instance.
        let dated = DICOMDataSetBuilder()
        dated.set("AcquisitionDateTime", ["20261204101500.250"])
        dated.set("ContentDate", ["20261204"])
        dated.set("ContentTime", ["101400"])
        dated.set("TimezoneOffsetFromUTC", "+0100")
        let image = dated.finish()
        let zoned = DICOMDataSetBuilder()
        zoned.set("AcquisitionDateTime", ["20261204091502.250+0000"])
        let ecg = zoned.finish()
        XCTAssertEqual(try XCTUnwrap(DICOMSynchronization.offset(from: image, to: ecg)), 2, accuracy: 1e-9)
        // Content Date and Time without Acquisition DateTime.
        let content = DICOMDataSetBuilder()
        content.set("ContentDate", ["20261204"])
        content.set("ContentTime", ["10:15:01"])
        content.set("TimezoneOffsetFromUTC", "+0100")
        XCTAssertEqual(try XCTUnwrap(DICOMSynchronization.offset(from: image, to: content.finish())), 0.75, accuracy: 1e-9)
        XCTAssertNil(DICOMSynchronization.reference(of: DICOMDataSetBuilder().finish()))
        XCTAssertEqual(DICOMSynchronization.offset(from: image, to: image), 0)
    }

    func testTheFramesOfACineOnItsClock() throws {
        let builder = DICOMDataSetBuilder()
        builder.set("ContentDate", ["20261204"])
        builder.set("ContentTime", ["101500"])
        builder.set("AcquisitionDateTime", ["20261204101459.900"])
        builder.set("FrameDelay", "50")
        builder.set("FrameTimeVector", ["0", "40", "80", "200"])
        builder.set("ActualFrameDuration", "30")
        builder.set("TriggerTime", "120")
        let timeline = try XCTUnwrap(DICOMFrameTimeline(dataSet: builder.finish(), frameCount: 4))
        XCTAssertEqual(timeline.source, .frameTimeVector)
        // The first frame 50 ms after Content Time, itself 100 ms after the reference.
        let expected = [0.15, 0.19, 0.27, 0.47]
        for (start, wanted) in zip(timeline.starts, expected) { XCTAssertEqual(start, wanted, accuracy: 1e-9) }
        XCTAssertEqual(timeline.durations?.first ?? 0, 0.03, accuracy: 1e-9)
        XCTAssertEqual(timeline.triggerTime ?? 0, 0.12, accuracy: 1e-9)
        XCTAssertEqual(timeline.frame(at: 0), 0)
        XCTAssertEqual(timeline.frame(at: 0.2), 1)
        XCTAssertEqual(timeline.frame(at: 0.3), 2)
        XCTAssertEqual(timeline.frame(at: 9), 3)

        let fixed = DICOMDataSetBuilder()
        fixed.set("FrameTime", "33.3")
        let paced = try XCTUnwrap(DICOMFrameTimeline(dataSet: fixed.finish(), frameCount: 3))
        XCTAssertEqual(paced.source, .frameTime)
        XCTAssertNil(paced.reference)
        XCTAssertEqual(paced.starts[2], 0.0666, accuracy: 1e-9)
        XCTAssertNil(DICOMFrameTimeline(dataSet: DICOMDataSetBuilder().finish(), frameCount: 3))
        XCTAssertEqual(DICOMFrameTimeline(dataSet: DICOMDataSetBuilder().finish(), frameCount: 1)?.source, .single)
    }

    func testTheFramesOfAnEnhancedImageByTheirDateTimes() throws {
        let builder = DICOMDataSetBuilder()
        builder.set("AcquisitionDateTime", ["20261204101500"])
        builder.sequence("PerFrameFunctionalGroupsSequence", items: ["20261204101500.100", "20261204101500.350"].map { time in
            { item in
                builder.sequence("FrameContentSequence", in: item, items: [{ content in
                    builder.set("FrameAcquisitionDateTime", [time], in: content)
                    builder.set("FrameAcquisitionDuration", withUnsafeBytes(of: Double(20).bitPattern.littleEndian) { Data($0) }, vr: .FD, in: content)
                }])
            }
        })
        let timeline = try XCTUnwrap(DICOMFrameTimeline(dataSet: builder.finish(), frameCount: 2))
        XCTAssertEqual(timeline.source, .frameDateTimes)
        XCTAssertEqual(timeline.starts[0], 0.1, accuracy: 1e-9)
        XCTAssertEqual(timeline.starts[1], 0.35, accuracy: 1e-9)
        XCTAssertEqual(timeline.durations ?? [], [0.02, 0.02])
    }

    func testTheSamplesOfAWaveformOnTheClockOfACine() throws {
        // An ECG at 1000 Hz starting 250 ms after its Acquisition DateTime, which is 100 ms before the cine's.
        let ecg = DICOMDataSetBuilder()
        ecg.set("AcquisitionDateTime", ["20261204101459.800"])
        ecg.sequence("WaveformSequence", items: [{ group in
            ecg.set("MultiplexGroupTimeOffset", "250", in: group)
            ecg.set("TriggerTimeOffset", "10", in: group)
            ecg.set("NumberOfWaveformChannels", UInt16(1), vr: .US, in: group)
            ecg.set("NumberOfWaveformSamples", UInt32(4), vr: .UL, in: group)
            ecg.set("SamplingFrequency", "1000", in: group)
            ecg.set("WaveformBitsAllocated", UInt16(16), vr: .US, in: group)
            ecg.set("WaveformSampleInterpretation", "SS", in: group)
            ecg.sequence("ChannelDefinitionSequence", in: group, items: [{ channel in
                ecg.set("ChannelSampleSkew", "2", in: channel)
            }])
            ecg.set("WaveformData", Data([1, 0, 2, 0, 3, 0, 4, 0]), vr: .OW, in: group)
        }])
        ecg.sequence("WaveformAnnotationSequence", items: [{ item in
            ecg.code("ConceptNameCodeSequence", DICOMCode("MDC_ECG_WAVC_RWAVE", scheme: "MDC", meaning: "R wave"), in: item)
            ecg.set("ReferencedWaveformChannels", Data([1, 0, 0, 0]), vr: .US, in: item)
            ecg.set("TemporalRangeType", "POINT", in: item)
            ecg.set("ReferencedSamplePositions", UInt32(3), vr: .UL, in: item)
        }, { item in
            ecg.set("UnformattedTextValue", "Pacing spike", in: item)
        }])
        let waveformSet = ecg.finish()
        let cine = DICOMDataSetBuilder()
        cine.set("AcquisitionDateTime", ["20261204101459.900"])
        let imageSet = cine.finish()

        let group = try XCTUnwrap(DICOMWaveform.groups(in: waveformSet).first)
        XCTAssertEqual(group.start, 0.25, accuracy: 1e-12)
        XCTAssertEqual(group.triggerTimeOffset, 10)
        // Two samples of skew: 2 ms.
        let times = group.sampleTimes(channel: 0)
        XCTAssertEqual(times.count, 4)
        XCTAssertEqual(times[1], 0.253, accuracy: 1e-12)
        XCTAssertEqual(group.sample(at: 0.2531), 1)
        XCTAssertNil(group.sample(at: 0.1))
        // On the clock of the cine, the waveform's reference is 100 ms earlier.
        let shift = try XCTUnwrap(DICOMSynchronization.offset(from: imageSet, to: waveformSet))
        XCTAssertEqual(shift, -0.1, accuracy: 1e-9)
        XCTAssertEqual(times[0] + shift, 0.152, accuracy: 1e-9)

        let annotations = DICOMWaveformAnnotation.annotations(in: waveformSet)
        XCTAssertEqual(annotations.map(\.isRWave), [true, false])
    }

    // MARK: - Alignment by the trigger (#364)

    /// A lead at a frequency, R waves at times, with P and T waves, a wandering baseline and a little noise.
    private static func synthetic(frequency: Double, seconds: Double, beats: [Double], inverted: Bool = false) -> [Double] {
        func bump(_ t: Double, _ center: Double, _ width: Double, _ height: Double) -> Double {
            height * exp(-((t - center) * (t - center)) / (2 * width * width))
        }
        var noise: UInt64 = 0x9E37_79B9
        return (0..<Int(seconds * frequency)).map { index in
            let t = Double(index) / frequency
            var value = 0.2 * sin(2 * .pi * 0.3 * t)
            for beat in beats {
                value += bump(t, beat - 0.16, 0.025, 0.15) + bump(t, beat - 0.03, 0.008, -0.1) + bump(t, beat, 0.01, 1)
                    + bump(t, beat + 0.03, 0.01, -0.25) + bump(t, beat + 0.3, 0.04, 0.3)
            }
            noise = noise &* 6364136223846793005 &+ 1442695040888963407
            value += (Double(noise >> 40) / Double(1 << 24) - 0.5) * 0.02
            return inverted ? -value : value
        }
    }

    func testTheRWavesDetected() {
        let beats = stride(from: 0.4, to: 4.9, by: 0.83).map { $0 }
        for inverted in [false, true] {
            let peaks = DICOMRWaveDetector.peaks(in: Self.synthetic(frequency: 500, seconds: 5, beats: beats, inverted: inverted),
                                                 samplingFrequency: 500)
            XCTAssertEqual(peaks.count, beats.count, "inverted: \(inverted)")
            for (peak, beat) in zip(peaks, beats) { XCTAssertEqual(Double(peak) / 500, beat, accuracy: 0.004) }
        }
        XCTAssertEqual(DICOMRWaveDetector.peaks(in: [Double](repeating: 3, count: 500), samplingFrequency: 500), [])
        XCTAssertEqual(DICOMRWaveDetector.peaks(in: [0, 1, 0], samplingFrequency: 500), [])
    }

    func testTheCodesOfAnRWave() throws {
        let terminology = DICOMTerminology.shared
        XCTAssertTrue(terminology.codes(in: 3335).contains { $0.sameConcept(as: DICOMWaveformAnnotation.rWaveCodes[0]) })
        XCTAssertTrue(terminology.codes(in: 3339).contains { $0.sameConcept(as: DICOMWaveformAnnotation.rWaveCodes[2]) })
        let ecg = DICOMDataSetBuilder()
        ecg.sequence("WaveformAnnotationSequence", items: [
            { ecg.code("ConceptNameCodeSequence", DICOMCode("10:576", scheme: "MDC", meaning: "Onde R"), in: $0) },
            { ecg.code("ConceptNameCodeSequence", DICOMCode("109043", scheme: "DCM", meaning: "Onde R"), in: $0) },
            { ecg.code("ConceptNameCodeSequence", DICOMCode("10:640", scheme: "MDC", meaning: "R' wave (second deflection in R Wave)"), in: $0) },
            { ecg.code("ConceptNameCodeSequence", DICOMCode("109041", scheme: "DCM", meaning: "P wave"), in: $0) },
        ])
        XCTAssertEqual(DICOMWaveformAnnotation.annotations(in: ecg.finish()).map(\.isRWave), [true, true, false, false])
    }

    /// An ECG of 2 s at 500 Hz, its R waves at 0.3, 1.1 and 1.9 s, with or without a date and a Trigger Time Offset.
    private static func ecg(dated: String?, triggerOffset: String? = nil, annotated: Bool = false) -> DataSet {
        let ecg = DICOMDataSetBuilder()
        if let dated { ecg.set("AcquisitionDateTime", [dated]) }
        let values = synthetic(frequency: 500, seconds: 2, beats: [0.3, 1.1, 1.9]).map { Int16(($0 * 1000).rounded()) }
        ecg.sequence("WaveformSequence", items: [{ group in
            if let triggerOffset { ecg.set("TriggerTimeOffset", triggerOffset, in: group) }
            ecg.set("NumberOfWaveformChannels", UInt16(2), vr: .US, in: group)
            ecg.set("NumberOfWaveformSamples", UInt32(values.count), vr: .UL, in: group)
            ecg.set("SamplingFrequency", "500", in: group)
            ecg.set("WaveformBitsAllocated", UInt16(16), vr: .US, in: group)
            ecg.set("WaveformSampleInterpretation", "SS", in: group)
            ecg.sequence("ChannelDefinitionSequence", in: group, items: [
                { ecg.set("ChannelLabel", "Pressure", in: $0) },
                { ecg.code("ChannelSourceSequence", DICOMCode("2:2", scheme: "MDC", meaning: "Lead II"), in: $0) },
            ])
            var data = Data()
            for value in values {
                withUnsafeBytes(of: Int16(0).littleEndian) { data.append(contentsOf: $0) }
                withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
            }
            ecg.set("WaveformData", data, vr: .OW, in: group)
        }])
        if annotated {
            ecg.sequence("WaveformAnnotationSequence", items: [{ item in
                ecg.code("ConceptNameCodeSequence", DICOMCode("10:576", scheme: "MDC", meaning: "R wave"), in: item)
                ecg.set("ReferencedWaveformChannels", Data([1, 0, 2, 0]), vr: .US, in: item)
                ecg.set("TemporalRangeType", "MULTIPOINT", in: item)
                ecg.set("ReferencedSamplePositions", Data([151, 0, 0, 0, 0x27, 2, 0, 0]), vr: .UL, in: item)
            }])
        }
        return ecg.finish()
    }

    func testTheRWavesOfTheTriggerChannel() throws {
        let annotated = Self.ecg(dated: nil, annotated: true)
        let groups = try DICOMWaveform.groups(in: annotated)
        let channel = try XCTUnwrap(DICOMWaveform.triggerChannel(in: groups, synchronization: nil))
        XCTAssertEqual(channel.group, 0)
        XCTAssertEqual(channel.channel, 1)
        let marked = groups[0].rWaves(channel: 1, group: 0, annotations: DICOMWaveformAnnotation.annotations(in: annotated))
        XCTAssertFalse(marked.isDetected)
        XCTAssertEqual(marked.times, [0.3, 1.1])
        let detected = groups[0].rWaves(channel: 1, group: 0, annotations: [])
        XCTAssertTrue(detected.isDetected)
        XCTAssertEqual(detected.times.count, 3)
        XCTAssertEqual(detected.times.first ?? 0, 0.3, accuracy: 0.004)
        // Synchronization Channel names the first.
        let named = DICOMDataSetBuilder()
        named.set("SynchronizationChannel", Data([1, 0, 1, 0]), vr: .US)
        let module = DICOMSynchronization(dataSet: named.finish())
        XCTAssertEqual(DICOMWaveform.triggerChannel(in: groups, synchronization: module)?.channel, 0)
    }

    /// A cine of four frames 100 ms apart, dated or not, with a Trigger Time.
    private static func cine(dated: String?, synchronized: String? = nil, triggerTime: String? = "50") -> DataSet {
        let cine = DICOMDataSetBuilder()
        if let dated { cine.set("AcquisitionDateTime", [dated]) }
        if let synchronized { cine.set("AcquisitionTimeSynchronized", synchronized) }
        if let triggerTime { cine.set("TriggerTime", triggerTime) }
        cine.set("FrameTime", "100")
        return cine.finish()
    }

    func testACineAndAnECGAlignedByTheirTrigger() throws {
        // Not dated: the first frame 50 ms after the first R wave, at 0.3 s of the ECG.
        let image = Self.cine(dated: nil)
        let frames = try XCTUnwrap(DICOMFrameTimeline(dataSet: image, frameCount: 4))
        XCTAssertEqual(frames.triggerInstant ?? 1, -0.05, accuracy: 1e-9)
        let ecg = Self.ecg(dated: nil)
        let aligned = try XCTUnwrap(DICOMWaveformAlignment(image: image, frames: frames, waveform: ecg))
        XCTAssertEqual(aligned.method, .trigger)
        XCTAssertEqual(frames.starts[0] - aligned.shift, 0.35, accuracy: 0.004)
        // Trigger Time Offset places the trigger itself: 1 s after the first sample.
        let offset = try XCTUnwrap(DICOMWaveformAlignment(image: image, frames: frames, waveform: Self.ecg(dated: nil, triggerOffset: "-1000")))
        XCTAssertEqual(frames.starts[0] - offset.shift, 1.05, accuracy: 1e-9)

        // Dated and in agreement: by date.
        let dated = Self.cine(dated: "20261204101500")
        let datedFrames = try XCTUnwrap(DICOMFrameTimeline(dataSet: dated, frameCount: 4))
        let byDate = try XCTUnwrap(DICOMWaveformAlignment(image: dated, frames: datedFrames, waveform: Self.ecg(dated: "20261204101459.500")))
        XCTAssertEqual(byDate.method, .dateTime)
        XCTAssertEqual(byDate.shift, -0.5, accuracy: 1e-9)
        // The ECG a minute away, or the clocks not synchronized: by the trigger.
        let away = try XCTUnwrap(DICOMWaveformAlignment(image: dated, frames: datedFrames, waveform: Self.ecg(dated: "20261204101400")))
        XCTAssertEqual(away.method, .trigger)
        let unsynchronized = Self.cine(dated: "20261204101500", synchronized: "N")
        let loose = try XCTUnwrap(DICOMWaveformAlignment(image: unsynchronized, frames: datedFrames,
                                                         waveform: Self.ecg(dated: "20261204101459.500")))
        XCTAssertEqual(loose.method, .trigger)
        // Neither dated nor triggered: not placed; the waveform of the image itself is.
        let plain = Self.cine(dated: nil, triggerTime: nil)
        let plainFrames = try XCTUnwrap(DICOMFrameTimeline(dataSet: plain, frameCount: 4))
        XCTAssertNil(plainFrames.triggerInstant)
        XCTAssertNil(DICOMWaveformAlignment(image: plain, frames: plainFrames, waveform: ecg))
        XCTAssertEqual(DICOMWaveformAlignment(image: plain, frames: plainFrames, waveform: plain)?.method, .sameInstance)
    }

    func testTheNearestFrame() throws {
        let timeline = try XCTUnwrap(DICOMFrameTimeline(dataSet: Self.cine(dated: nil), frameCount: 4))
        XCTAssertEqual(timeline.nearestFrame(to: -1), 0)
        XCTAssertEqual(timeline.nearestFrame(to: 0.04), 0)
        XCTAssertEqual(timeline.nearestFrame(to: 0.06), 1)
        XCTAssertEqual(timeline.nearestFrame(to: 0.05), 0)
        XCTAssertEqual(timeline.nearestFrame(to: 0.29), 3)
        XCTAssertEqual(timeline.nearestFrame(to: 9), 3)
    }
}
