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
}
