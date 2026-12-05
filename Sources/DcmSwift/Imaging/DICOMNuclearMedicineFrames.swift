//
//  DICOMNuclearMedicineFrames.swift
//  DcmSwift
//
//  The frames of a Nuclear Medicine image told apart by their vectors
//  (PS3.3 C.8.4.8): Frame Increment Pointer names the vectors of the image,
//  each giving a frame its energy window, detector, phase, rotation, R-R
//  interval, time slot, slice, angular view or time slice; Image Type value
//  3 (C.8.4.9) says which vectors the image has and how its frames follow one
//  another. The Energy Window, Detector, Rotation and Phase Information
//  Sequences (C.8.4.10 to C.8.4.14) say what an index stands for, and the
//  Gated Information Sequence (C.8.4.13) its R-R intervals, their window of
//  beats and its time slots. The time of a frame of a DYNAMIC image follows
//  from its phase, that of a gated one from its time slot, for curves of
//  their values over time. A vector missing or inconsistent is reported, not
//  corrected: the frames are decomposed as far as their vectors go.
//

import Foundation

/// The frames of a Nuclear Medicine image by their vectors.
public struct DICOMNuclearMedicineFrames: Sendable, Equatable {
    /// A vector of the NM Multi-frame Module (PS3.3 C.8.4.8): one value a frame, from 1.
    public enum Vector: String, Sendable, CaseIterable, Comparable {
        case energyWindow, detector, phase, rotation, rrInterval, timeSlot, slice, angularView, timeSlice

        /// Its keyword, such as `EnergyWindowVector`.
        public var keyword: String {
            switch self {
            case .energyWindow: "EnergyWindowVector"
            case .detector: "DetectorVector"
            case .phase: "PhaseVector"
            case .rotation: "RotationVector"
            case .rrInterval: "RRIntervalVector"
            case .timeSlot: "TimeSlotVector"
            case .slice: "SliceVector"
            case .angularView: "AngularViewVector"
            case .timeSlice: "TimeSliceVector"
            }
        }

        /// Its tag, as a code such as `00540010`.
        public var tag: String {
            switch self {
            case .energyWindow: "00540010"
            case .detector: "00540020"
            case .phase: "00540030"
            case .rotation: "00540050"
            case .rrInterval: "00540060"
            case .timeSlot: "00540070"
            case .slice: "00540080"
            case .angularView: "00540090"
            case .timeSlice: "00540100"
            }
        }

        /// The attribute that counts its values, such as Number of Energy Windows (0054,0011); none for the
        /// Angular View Vector, bounded by Number of Frames in Rotation (0054,0053).
        public var countKeyword: String? {
            switch self {
            case .energyWindow: "NumberOfEnergyWindows"
            case .detector: "NumberOfDetectors"
            case .phase: "NumberOfPhases"
            case .rotation: "NumberOfRotations"
            case .rrInterval: "NumberOfRRIntervals"
            case .timeSlot: "NumberOfTimeSlots"
            case .slice: "NumberOfSlices"
            case .angularView: nil
            case .timeSlice: "NumberOfTimeSlices"
            }
        }

        public static func < (lhs: Vector, rhs: Vector) -> Bool {
            allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
        }
    }

    /// Image Type (0008,0008) value 3 of an NM image (PS3.3 C.8.4.9.1.1).
    public enum Kind: String, Sendable, CaseIterable {
        case staticImage = "STATIC"
        case dynamic = "DYNAMIC"
        case gated = "GATED"
        case wholeBody = "WHOLE BODY"
        case tomo = "TOMO"
        case gatedTomo = "GATED TOMO"
        case reconTomo = "RECON TOMO"
        case reconGatedTomo = "RECON GATED TOMO"

        /// The vectors Frame Increment Pointer gives for it (PS3.3 C.8.4.8.1.1).
        public var vectors: [Vector] {
            switch self {
            case .staticImage, .wholeBody: [.energyWindow, .detector]
            case .dynamic: [.energyWindow, .detector, .phase, .timeSlice]
            case .gated: [.energyWindow, .detector, .rrInterval, .timeSlot]
            case .tomo: [.energyWindow, .detector, .rotation, .angularView]
            case .gatedTomo: [.energyWindow, .detector, .rotation, .rrInterval, .timeSlot, .angularView]
            case .reconTomo: [.slice]
            case .reconGatedTomo: [.rrInterval, .timeSlot, .slice]
            }
        }

        /// The vectors along which the frames of a stack follow one another: time, angle or slice; the
        /// others tell the stacks apart.
        public var stackedVectors: [Vector] {
            switch self {
            case .staticImage, .wholeBody: []
            case .dynamic: [.phase, .timeSlice]
            case .gated: [.timeSlot]
            case .tomo, .gatedTomo: [.angularView]
            case .reconTomo, .reconGatedTomo: [.slice]
            }
        }

        /// Whether its frames are reconstructed slices, placed in the patient.
        public var isReconstruction: Bool { self == .reconTomo || self == .reconGatedTomo }
    }

    /// A frame and its index in each vector the image has, from 1.
    public struct Frame: Sendable, Equatable {
        /// The frame, from 0.
        public let index: Int
        public let indices: [Vector: Int]

        public subscript(_ vector: Vector) -> Int? { indices[vector] }
    }

    /// An Item of the Detector Information Sequence (0054,0022), PS3.3 C.8.4.11.
    public struct Detector: Sendable, Equatable {
        /// Image Position (Patient) and Image Orientation (Patient), as written.
        public let position: [Double]?
        public let orientation: [Double]?
        /// Start Angle (0054,0200), in degrees.
        public let startAngle: Double?
        /// The Code Meaning of View Code Sequence (0054,0220), such as "anterior".
        public let view: String?
    }

    /// An Item of the Energy Window Information Sequence (0054,0012), PS3.3 C.8.4.10.
    public struct EnergyWindow: Sendable, Equatable {
        /// Energy Window Name (0054,0018).
        public let name: String?
        /// The lower and upper limits of each range, in keV.
        public let ranges: [[Double]]
    }

    /// An Item of the Rotation Information Sequence (0054,0052), PS3.3 C.8.4.12.
    public struct Rotation: Sendable, Equatable {
        /// Start Angle (0054,0200) and Angular Step (0018,1144), in degrees.
        public let startAngle: Double?
        public let angularStep: Double?
        /// Rotation Direction (0018,1140): CW or CC.
        public let direction: String?
        /// Number of Frames in Rotation (0054,0053).
        public let frames: Int?
        /// Scan Arc (0018,1143), in degrees.
        public let scanArc: Double?
        /// Actual Frame Duration (0018,1242): the time of each projection, in milliseconds.
        public var frameDuration: Double? = nil
    }

    /// An Item of the Phase Information Sequence (0054,0032), PS3.3 C.8.4.14.
    public struct Phase: Sendable, Equatable {
        /// Phase Delay (0054,0036) and Actual Frame Duration (0018,1242), in milliseconds.
        public let delay: Double?
        public let frameDuration: Double?
        /// Number of Frames in Phase (0054,0033).
        public let frames: Int?
        /// Pause Between Frames (0054,0038), in milliseconds: the time between two frames of the phase.
        public var pause: Double? = nil
    }

    /// An Item of the Data Information Sequence (0054,0063), PS3.3 C.8.4.13: the beats of an R-R interval, for
    /// the sum of all angular views or for one of them (GATED TOMO).
    public struct GatedData: Sendable, Equatable {
        /// Frame Time (0018,1063), the nominal time of a frame, and Nominal Interval (0018,1062), in milliseconds.
        public let frameTime: Double?
        public let nominalInterval: Double?
        /// Low and High R-R Value (0018,1081), (0018,1082), in milliseconds.
        public let lowRR: Double?
        public let highRR: Double?
        /// Intervals Acquired (0018,1083) and Intervals Rejected (0018,1084): the beats accepted and rejected.
        public let intervalsAcquired: Int?
        public let intervalsRejected: Int?
        /// Time Slot Time (0054,0073) of each Item of Time Slot Information Sequence (0054,0072), in milliseconds:
        /// the time the time slot accumulated events; nil where an Item has none.
        public let timeSlotTimes: [Double?]
        /// Beat Rejection Flag (0018,1080), Skip Beats (0018,1086), the beats skipped after a rejected one, and
        /// Heart Rate (0018,1088), in beats per minute.
        public var beatRejection: String? = nil
        public var skipBeats: Int? = nil
        public var heartRate: Int? = nil
    }

    /// An Item of the Gated Information Sequence (0054,0062), PS3.3 C.8.4.13: an R-R interval.
    public struct GatedInterval: Sendable, Equatable {
        /// Trigger Time (0018,1060), in milliseconds, and Cardiac Framing Type (0018,1064).
        public let triggerTime: Double?
        public let framingType: String?
        public let data: [GatedData]
    }

    /// What keeps the frames from being decomposed as their Image Type says.
    public enum Issue: Sendable, Equatable, CustomStringConvertible {
        /// Image Type value 3 is absent or not an NM one: its value; the kind is inferred from the vectors.
        case imageType(String?)
        /// A vector its Image Type gives is not pointed to by Frame Increment Pointer, or is absent.
        case missingVector(Vector)
        /// Frame Increment Pointer points to an attribute that is not an NM vector: its tag.
        case notAVector(String)
        /// A vector has another number of values than Number of Frames.
        case length(Vector, values: Int, frames: Int)
        /// A frame's value is 0 or above the count of its vector.
        case outOfRange(Vector, frame: Int, value: Int, count: Int)
        /// A frame has the same indices as an earlier one.
        case duplicate(frame: Int, of: Int)

        public var description: String {
            switch self {
            case .imageType(let value): "Image Type value 3 is \(value.map { "\"\($0)\"" } ?? "absent"), not an NM type"
            case .missingVector(let vector): "\(vector.keyword) is not given by Frame Increment Pointer"
            case .notAVector(let tag): "Frame Increment Pointer points to (\(tag.prefix(4)),\(tag.suffix(4))), not an NM vector"
            case .length(let vector, let values, let frames): "\(vector.keyword) has \(values) values for \(frames) frames"
            case .outOfRange(let vector, let frame, let value, let count):
                "\(vector.keyword) gives frame \(frame + 1) the value \(value), " + (count > 0 ? "out of 1 to \(count)" : "below 1")
            case .duplicate(let frame, let other): "frame \(frame + 1) has the indices of frame \(other + 1)"
            }
        }
    }

    /// What its Image Type value 3 says, or what its vectors suggest when it says nothing usable.
    public let kind: Kind
    /// Image Type value 3, as written.
    public let imageType: String?
    /// The tags Frame Increment Pointer (0028,0009) points to, as written.
    public let frameIncrementPointer: [String]
    /// The vectors read, in the order of Frame Increment Pointer.
    public let vectors: [Vector]
    /// Each frame, in the order of the file.
    public let frames: [Frame]
    public let detectors: [Detector]
    public let energyWindows: [EnergyWindow]
    public let rotations: [Rotation]
    public let phases: [Phase]
    /// The R-R intervals of a gated image, in the order of the R-R Interval Vector.
    public let gatedIntervals: [GatedInterval]
    /// Spacing Between Slices (0018,0088), else Slice Thickness (0018,0050), in millimeters.
    public let sliceSpacing: Double?
    /// The plane of the image at the top level, when written there.
    public let plane: DICOMImagePlane?
    /// Rows, Columns, Pixel Spacing (row, column) and Frame of Reference UID, for the geometry of a slice.
    private let rows: Int?
    private let columns: Int?
    private let pixelSpacing: [Double]?
    private let frameOfReferenceUID: String?
    public let issues: [Issue]

    /// Reads the vectors of an image; nil when it has none, nor a Frame Increment Pointer to one.
    ///
    /// - Parameter dataSet: an NM image.
    public init?(dataSet: DataSet) {
        let scope = DICOMAttributeScope(dataset: dataSet)
        let pointers = (scope.element("FrameIncrementPointer")?.attributeTagValues ?? []).map { $0.code.uppercased() }
        let pointed = pointers.compactMap { pointer in Vector.allCases.first { $0.tag == pointer } }
        let present = Vector.allCases.filter { scope.element($0.keyword) != nil }
        guard !pointed.isEmpty || !present.isEmpty else { return nil }
        var issues: [Issue] = pointers.filter { pointer in !Vector.allCases.contains { $0.tag == pointer } }.map { .notAVector($0) }

        // The kind written, else inferred.
        let written = scope.strings("ImageType").dropFirst(2).first.flatMap { $0.isEmpty ? nil : $0 }
        let all = Set(pointed + present)
        if let written, let kind = Kind(rawValue: written.uppercased()) {
            self.kind = kind
        } else {
            issues.append(.imageType(written))
            kind = all.contains(.slice) ? (all.contains(.rrInterval) || all.contains(.timeSlot) ? .reconGatedTomo : .reconTomo)
                : all.contains(.angularView) ? (all.contains(.rrInterval) || all.contains(.timeSlot) ? .gatedTomo : .tomo)
                : all.contains(.timeSlice) || all.contains(.phase) ? .dynamic
                : all.contains(.timeSlot) || all.contains(.rrInterval) ? .gated : .staticImage
        }
        imageType = written
        frameIncrementPointer = pointers
        issues += kind.vectors.filter { !pointed.contains($0) }.map { .missingVector($0) }

        // The vectors pointed to, then those written without being pointed to.
        let count = max(1, scope.integer("NumberOfFrames") ?? 1)
        var vectors: [Vector] = []
        var values: [Vector: [Int]] = [:]
        for vector in pointed + present.filter({ !pointed.contains($0) }) where !vectors.contains(vector) {
            guard let element = scope.element(vector.keyword) else { continue }
            let read = element.decodedNumbers.map { Int($0) }
            if read.count != count { issues.append(.length(vector, values: read.count, frames: count)) }
            guard !read.isEmpty else { continue }
            vectors.append(vector)
            values[vector] = read
            let bound = vector == .angularView ? nil : vector.countKeyword.flatMap { scope.integer($0) }
            for (frame, value) in read.prefix(count).enumerated() where value < 1 || bound.map({ value > $0 }) == true {
                issues.append(.outOfRange(vector, frame: frame, value: value, count: bound ?? 0))
            }
        }
        self.vectors = vectors
        frames = (0..<count).map { frame in
            Frame(index: frame, indices: values.compactMapValues { $0.indices.contains(frame) ? $0[frame] : nil })
        }
        var seen: [[Vector: Int]: Int] = [:]
        for frame in frames where !frame.indices.isEmpty {
            if let other = seen[frame.indices] { issues.append(.duplicate(frame: frame.index, of: other)) } else { seen[frame.indices] = frame.index }
        }

        func items(_ keyword: String) -> [DICOMAttributeScope] { scope.items(keyword).map { DICOMAttributeScope(item: $0) } }
        func text(_ item: DICOMAttributeScope, _ keyword: String) -> String? { item.strings(keyword).first.flatMap { $0.isEmpty ? nil : $0 } }
        detectors = items("DetectorInformationSequence").map { item in
            let view = item.items("ViewCodeSequence").first.map { DICOMAttributeScope(item: $0) }.flatMap { text($0, "CodeMeaning") }
            return Detector(position: item.doubles("ImagePositionPatient"), orientation: item.doubles("ImageOrientationPatient"),
                            startAngle: item.doubles("StartAngle")?.first, view: view)
        }
        energyWindows = items("EnergyWindowInformationSequence").map { item in
            EnergyWindow(name: text(item, "EnergyWindowName"), ranges: item.items("EnergyWindowRangeSequence").map { range in
                let range = DICOMAttributeScope(item: range)
                return [range.doubles("EnergyWindowLowerLimit")?.first, range.doubles("EnergyWindowUpperLimit")?.first].compactMap { $0 }
            })
        }
        rotations = items("RotationInformationSequence").map { item in
            Rotation(startAngle: item.doubles("StartAngle")?.first, angularStep: item.doubles("AngularStep")?.first,
                     direction: text(item, "RotationDirection")?.uppercased(), frames: item.integer("NumberOfFramesInRotation"),
                     scanArc: item.doubles("ScanArc")?.first, frameDuration: item.doubles("ActualFrameDuration")?.first)
        }
        phases = items("PhaseInformationSequence").map { item in
            Phase(delay: item.doubles("PhaseDelay")?.first, frameDuration: item.doubles("ActualFrameDuration")?.first,
                  frames: item.integer("NumberOfFramesInPhase"), pause: item.doubles("PauseBetweenFrames")?.first)
        }
        gatedIntervals = items("GatedInformationSequence").map { item in
            GatedInterval(triggerTime: item.doubles("TriggerTime")?.first, framingType: text(item, "CardiacFramingType"),
                          data: item.items("DataInformationSequence").map { data in
                let data = DICOMAttributeScope(item: data)
                return GatedData(frameTime: data.doubles("FrameTime")?.first, nominalInterval: data.doubles("NominalInterval")?.first,
                                 lowRR: data.doubles("LowRRValue")?.first, highRR: data.doubles("HighRRValue")?.first,
                                 intervalsAcquired: data.integer("IntervalsAcquired"), intervalsRejected: data.integer("IntervalsRejected"),
                                 timeSlotTimes: data.items("TimeSlotInformationSequence").map { DICOMAttributeScope(item: $0).doubles("TimeSlotTime")?.first },
                                 beatRejection: text(data, "BeatRejectionFlag")?.uppercased(), skipBeats: data.integer("SkipBeats"),
                                 heartRate: data.integer("HeartRate"))
            })
        }
        sliceSpacing = (scope.doubles("SpacingBetweenSlices") ?? scope.doubles("SliceThickness"))?.first.flatMap { $0 > 0 ? $0 : nil }
        plane = scope.doubles("ImagePositionPatient").flatMap { position in
            scope.doubles("ImageOrientationPatient").flatMap { DICOMImagePlane(position: position, orientation: $0) }
        }
        rows = scope.integer("Rows")
        columns = scope.integer("Columns")
        pixelSpacing = scope.doubles("PixelSpacing").flatMap { $0.count == 2 ? $0 : nil }
        frameOfReferenceUID = scope.strings("FrameOfReferenceUID").first.flatMap { $0.isEmpty ? nil : $0 }
        self.issues = issues
    }

    // MARK: - Groups

    /// The frames grouped by their indices in some vectors, in the order of those indices; within a group, in
    /// the order of the file. A frame without one of the vectors counts as at 1 in it.
    ///
    /// - Parameter vectors: the vectors that tell the groups apart.
    public func groups(by vectors: [Vector]) -> [(indices: [Int], frames: [Int])] {
        let byIndices = Dictionary(grouping: frames) { frame in vectors.map { frame[$0] ?? 1 } }
        return byIndices.keys.sorted { $0.lexicographicallyPrecedes($1) }.map { ($0, byIndices[$0]!.map(\.index)) }
    }

    /// The stacks of the image: the frames that follow one another in time, angle or slice, by the indices
    /// of the vectors of its kind, told apart by its other vectors. A stack of one frame for each frame of a
    /// STATIC or WHOLE BODY image.
    public func stacks() -> [(key: [Vector: Int], frames: [Int])] {
        let stacked = kind.stackedVectors
        let apart = vectors.filter { !stacked.contains($0) }.sorted()
        let along = stacked.filter(vectors.contains)
        return groups(by: apart).flatMap { group -> [(key: [Vector: Int], frames: [Int])] in
            let key = Dictionary(uniqueKeysWithValues: zip(apart, group.indices))
            let ordered = group.frames.sorted { a, b in
                let first = along.map { frames[a][$0] ?? 1 }, second = along.map { frames[b][$0] ?? 1 }
                return first == second ? a < b : first.lexicographicallyPrecedes(second)
            }
            // A kind whose frames do not follow one another: each frame a stack of its own.
            return stacked.isEmpty ? ordered.map { (key, [$0]) } : [(key, ordered)]
        }
    }

    // MARK: - Time

    /// When a frame was acquired, in milliseconds.
    public struct Timing: Sendable, Equatable {
        /// From the start of the acquisition (DYNAMIC) or of the cardiac cycle, at the trigger (gated), to the
        /// start of the frame.
        public let start: Double
        /// What the frame spans: its Actual Frame Duration, or the Frame Time of a time slot.
        public let duration: Double
        /// The time the frame accumulated events: its duration for DYNAMIC; for a time slot its Time Slot Time,
        /// else Frame Time × Intervals Acquired, approximately the same; nil without either.
        public let acquired: Double?

        /// The middle of the frame, where a curve places its value.
        public var middle: Double { start + duration / 2 }
    }

    /// The R-R interval and the time slot of a frame of a gated image (PS3.3 C.8.4.13), and what the file says of them.
    public struct Gate: Sendable, Equatable {
        /// From 1.
        public let rrInterval: Int
        public let timeSlot: Int
        /// The Gated Information Item of its R-R interval, when written.
        public let interval: GatedInterval?
        /// Its Data Information Item: of its angular view for GATED TOMO when there is one a view, else the first.
        public let data: GatedData?

        /// Time Slot Time (0054,0073) of its time slot, in milliseconds, when written.
        public var timeSlotTime: Double? {
            guard let times = data?.timeSlotTimes, times.indices.contains(timeSlot - 1) else { return nil }
            return times[timeSlot - 1]
        }
    }

    /// The R-R interval and time slot of a frame of a GATED, GATED TOMO or RECON GATED TOMO image; nil for
    /// another kind.
    ///
    /// - Parameter frame: the frame, from 0.
    public func gate(frame: Int) -> Gate? {
        guard [.gated, .gatedTomo, .reconGatedTomo].contains(kind), frames.indices.contains(frame) else { return nil }
        let indices = frames[frame]
        let rr = indices[.rrInterval] ?? 1, slot = indices[.timeSlot] ?? 1
        let interval = gatedIntervals.indices.contains(rr - 1) ? gatedIntervals[rr - 1] : nil
        let data = interval.flatMap { interval -> GatedData? in
            let view = kind == .gatedTomo && interval.data.count > 1 ? (indices[.angularView] ?? 1) : 1
            return interval.data.indices.contains(view - 1) ? interval.data[view - 1] : nil
        }
        return Gate(rrInterval: rr, timeSlot: slot, interval: interval, data: data)
    }

    /// When a frame was acquired, for a curve of its values over time; nil for a kind whose frames do not
    /// follow one another in time, or without what places the frame.
    ///
    /// DYNAMIC (C.8.4.14): each phase starts Phase Delay (0054,0036) after the end of the previous one, or after
    /// the start of the acquisition; its frames last Actual Frame Duration (0018,1242), Pause Between Frames
    /// (0054,0038) apart. A frame is placed by its Time Slice Vector, else by its rank among the frames of its
    /// phase; an absent delay or pause counts as 0, an earlier phase without its duration or its Number of
    /// Frames in Phase (0054,0033) places nothing after it.
    ///
    /// Gated (C.8.4.13): a time slot starts (slot − 1) × Frame Time (0018,1063) after the trigger and lasts Frame
    /// Time; the time it accumulated events is its Time Slot Time (0054,0073), else Frame Time × Intervals
    /// Acquired (0018,1083).
    ///
    /// - Parameter frame: the frame, from 0.
    public func timing(frame: Int) -> Timing? {
        guard frames.indices.contains(frame) else { return nil }
        let positive = { (value: Double?) in value.flatMap { $0 > 0 && $0.isFinite ? $0 : nil } }
        let zeroOrMore = { (value: Double?) in value.flatMap { $0 >= 0 && $0.isFinite ? $0 : nil } ?? 0 }
        switch kind {
        case .dynamic:
            let phase = frames[frame][.phase] ?? 1
            guard phases.indices.contains(phase - 1), let duration = positive(phases[phase - 1].frameDuration) else { return nil }
            var start = 0.0
            for earlier in phases.prefix(phase - 1) {
                guard let length = positive(earlier.frameDuration), let count = earlier.frames, count > 0 else { return nil }
                start += zeroOrMore(earlier.delay) + Double(count) * length + Double(count - 1) * zeroOrMore(earlier.pause)
            }
            let current = phases[phase - 1]
            let rank = frames[frame][.timeSlice]
                ?? (frames.prefix(frame + 1).filter { ($0[.phase] ?? 1) == phase }.count)
            guard rank >= 1 else { return nil }
            start += zeroOrMore(current.delay) + Double(rank - 1) * (duration + zeroOrMore(current.pause))
            return Timing(start: start, duration: duration, acquired: duration)
        case .gated, .gatedTomo, .reconGatedTomo:
            guard let gate = gate(frame: frame), let frameTime = positive(gate.data?.frameTime) else { return nil }
            let beats = gate.data?.intervalsAcquired.flatMap { $0 > 0 ? Double($0) : nil }
            let acquired = positive(gate.timeSlotTime) ?? beats.map { $0 * frameTime }
            return Timing(start: Double(gate.timeSlot - 1) * frameTime, duration: frameTime, acquired: acquired)
        case .staticImage, .wholeBody, .tomo, .reconTomo:
            return nil
        }
    }

    // MARK: - Angles and planes

    /// The angle of the detector for a frame of a TOMO or GATED TOMO image, in degrees from 0 to 360: the
    /// Start Angle of its detector, else of its rotation, plus the Angular Step for each view before it,
    /// clockwise for CW and counterclockwise for CC (PS3.3 C.8.4.12); nil without the angles.
    ///
    /// - Parameter frame: the frame, from 0.
    public func angle(frame: Int) -> Double? {
        guard frames.indices.contains(frame), let view = frames[frame][.angularView] else { return nil }
        let rotation = rotations.indices.contains((frames[frame][.rotation] ?? 1) - 1) ? rotations[(frames[frame][.rotation] ?? 1) - 1] : nil
        let detector = detectors.indices.contains((frames[frame][.detector] ?? 1) - 1) ? detectors[(frames[frame][.detector] ?? 1) - 1] : nil
        guard let start = detector?.startAngle ?? rotation?.startAngle, let step = rotation?.angularStep else { return nil }
        let sign = rotation?.direction == "CC" ? -1.0 : 1
        let angle = (start + sign * abs(step) * Double(view - 1)).truncatingRemainder(dividingBy: 360)
        return angle < 0 ? angle + 360 : angle
    }

    /// The plane of a frame of a reconstructed image: Image Position and Orientation (Patient) of its
    /// Detector Information Item (the first one), else of the top level, for the first slice; each slice
    /// after it the slice spacing further along the normal, row × column (PS3.3 C.8.4.11, C.7.6.2.1.1).
    /// Nil for projections or without a plane.
    ///
    /// - Parameter frame: the frame, from 0.
    public func plane(frame: Int) -> DICOMImagePlane? {
        guard kind.isReconstruction, frames.indices.contains(frame) else { return nil }
        let detector = detectors.first
        guard let first = detector.flatMap({ item in
            item.position.flatMap { position in item.orientation.flatMap { DICOMImagePlane(position: position, orientation: $0) } }
        }) ?? plane else { return nil }
        let slice = frames[frame][.slice] ?? frame + 1
        guard slice > 1 else { return first }
        guard let spacing = sliceSpacing else { return nil }
        let normal = first.normal
        let position = (0..<3).map { first.position[$0] + normal[$0] * spacing * Double(slice - 1) }
        return DICOMImagePlane(position: position, orientation: first.row + first.column)
    }

    /// The geometry of a frame of a reconstructed image: its plane, Rows, Columns and Pixel Spacing, and the
    /// Frame of Reference; nil without one of them.
    ///
    /// - Parameter frame: the frame, from 0.
    public func geometry(frame: Int) -> DICOMImageGeometry? {
        guard let plane = plane(frame: frame), let rows, let columns, let pixelSpacing else { return nil }
        return DICOMImageGeometry(plane: plane, columns: columns, rows: rows, rowSpacing: pixelSpacing[0],
                                  columnSpacing: pixelSpacing[1], frameOfReferenceUID: frameOfReferenceUID)
    }
}
