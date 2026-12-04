//
//  DICOMNuclearMedicineQuantitation.swift
//  DcmSwift
//
//  What the values of an NM image stand for: counts, or an activity
//  concentration when Units (0054,1001) is BQML or a Real World Value
//  Mapping (PS3.3 C.7.6.16.2.11) maps them to Bq/ml; the time a frame was
//  acquired from Actual Frame Duration (0018,1242) by Image Type (PS3.3
//  C.8.4.8 to C.8.4.14), for counts per second; and the entries of the
//  radiopharmaceutical (PS3.3 C.8.4.10) and of its decay correction, as
//  written. Nothing is guessed: what is missing is said.
//

import Foundation

/// The quantities of a Nuclear Medicine image.
public struct DICOMNuclearMedicineQuantitation: Sendable, Equatable {
    /// What gives the values an activity concentration, in Bq/ml.
    public enum Activity: Sendable, Equatable {
        /// Units (0054,1001) is BQML: the Modality values are Bq/ml.
        case units
        /// A Real World Value Mapping of the image maps its stored values to Bq/ml.
        case mapping(DICOMRealWorldValueMapping)
    }

    /// An Item of the Radiopharmaceutical Information Sequence (0054,0016), as written.
    public struct Radiopharmaceutical: Sendable, Equatable {
        /// Radiopharmaceutical (0018,0031).
        public let name: String?
        /// The Code Meaning of Radionuclide Code Sequence (0054,0300).
        public let radionuclide: String?
        /// Radionuclide Total Dose (0018,1074): in MBq in an NM image (PS3.3 C.8.4.10), in Bq in a PET one.
        public let totalDose: Double?
        /// Radionuclide Half Life (0018,1075), in seconds.
        public let halfLife: Double?
        /// Radiopharmaceutical Start DateTime (0018,1078), else Radiopharmaceutical Start Time (0018,1072).
        public let start: String?
    }

    /// The time a frame was acquired, and how it was found.
    public struct AcquisitionTime: Sendable, Equatable {
        /// In seconds.
        public let seconds: Double
        /// The Actual Frame Duration read, in milliseconds: of the frame, of its phase, or of each projection.
        public let frameDuration: Double
        /// The projections summed for a reconstruction: Number of Frames in Rotation (0054,0053) over the
        /// rotations; nil for a frame acquired by itself.
        public let projections: Int?
    }

    /// Why no acquisition time is given for a frame.
    public enum TimeRefusal: Error, Sendable, Equatable, CustomStringConvertible {
        /// An attribute is absent: its keyword.
        case missing(String)
        /// An attribute cannot be used: its keyword and its value.
        case invalid(String, String)
        /// A gated image: the share of the acquisition each time slot received is not written.
        case gated(DICOMNuclearMedicineFrames.Kind)

        public var description: String {
            switch self {
            case .missing(let keyword): "\(keyword) is absent"
            case .invalid(let keyword, let value): "\(keyword) is \(value)"
            case .gated(let kind): "a \(kind.rawValue) image does not give the time of each time slot"
            }
        }
    }

    /// Units (0054,1001), as written.
    public let units: String?
    /// What gives the values in Bq/ml; nil when nothing does.
    public let activity: Activity?
    /// Rescale Slope (0028,1053) and Intercept (0028,1052): 1 and 0 when absent.
    public let rescaleSlope: Double
    public let rescaleIntercept: Double
    /// Decay Correction (0054,1102) and Corrected Image (0028,0051), as written.
    public let decayCorrection: String?
    public let correctedImage: [String]
    public let radiopharmaceuticals: [Radiopharmaceutical]
    /// The vectors of the frames, when the image has some.
    public let frames: DICOMNuclearMedicineFrames?
    /// Actual Frame Duration (0018,1242) at the top level, in milliseconds.
    public let frameDuration: Double?

    /// Whether the values are counts: Units absent or CNTS.
    public var valuesAreCounts: Bool { units == nil || units == "CNTS" }

    /// Reads an NM image; nil unless its Modality is NM or its SOP Class is NM Image Storage.
    ///
    /// - Parameter dataSet: the NM image.
    public init?(dataSet: DataSet) {
        let scope = DICOMAttributeScope(dataset: dataSet)
        func text(_ scope: DICOMAttributeScope, _ keyword: String) -> String? {
            scope.strings(keyword).joined(separator: "\\").nilIfEmpty
        }
        // A date or a time as written, not read as a moment of this Mac.
        func written(_ scope: DICOMAttributeScope, _ keyword: String) -> String? {
            scope.element(keyword)?.decodedTexts?.first?.trimmingCharacters(in: CharacterSet(charactersIn: " \0")).nilIfEmpty
        }
        guard text(scope, "Modality")?.uppercased() == "NM" || text(scope, "SOPClassUID") == "1.2.840.10008.5.1.4.1.1.20" else { return nil }
        units = text(scope, "Units")?.uppercased()
        rescaleSlope = scope.doubles("RescaleSlope")?.first.flatMap { $0 != 0 && $0.isFinite ? $0 : nil } ?? 1
        rescaleIntercept = scope.doubles("RescaleIntercept")?.first.flatMap { $0.isFinite ? $0 : nil } ?? 0
        if units == "BQML" {
            activity = .units
        } else if let mapping = DICOMRealWorldValueMapping.mappings(of: dataSet).first(where: Self.isActivity) {
            activity = .mapping(mapping)
        } else {
            activity = nil
        }
        decayCorrection = text(scope, "DecayCorrection")?.uppercased()
        correctedImage = scope.strings("CorrectedImage").filter { !$0.isEmpty }
        radiopharmaceuticals = scope.items("RadiopharmaceuticalInformationSequence").map { item in
            let item = DICOMAttributeScope(item: item)
            let radionuclide = item.items("RadionuclideCodeSequence").first.map { DICOMAttributeScope(item: $0) }
                .flatMap { text($0, "CodeMeaning") ?? text($0, "CodeValue") }
            return Radiopharmaceutical(name: text(item, "Radiopharmaceutical"), radionuclide: radionuclide,
                                       totalDose: item.doubles("RadionuclideTotalDose")?.first,
                                       halfLife: item.doubles("RadionuclideHalfLife")?.first,
                                       start: written(item, "RadiopharmaceuticalStartDateTime") ?? written(item, "RadiopharmaceuticalStartTime"))
        }
        frames = DICOMNuclearMedicineFrames(dataSet: dataSet)
        frameDuration = scope.doubles("ActualFrameDuration")?.first
    }

    /// Whether a mapping gives Bq/ml: its unit, UCUM Bq/mL, in any case.
    static func isActivity(_ mapping: DICOMRealWorldValueMapping) -> Bool {
        mapping.units?.value.lowercased() == "bq/ml"
    }

    /// The activity concentration of a Modality value, in Bq/ml; nil when nothing gives one, or outside
    /// the range the mapping maps. A mapping maps stored values: the rescale is undone first.
    ///
    /// - Parameter value: a Modality value of the image.
    public func activity(ofModality value: Double) -> Double? {
        switch activity {
        case .units?: value
        case .mapping(let mapping)?: mapping.value(ofStored: ((value - rescaleIntercept) / rescaleSlope).rounded())
        case nil: nil
        }
    }

    /// The time a frame was acquired, from its Actual Frame Duration (0018,1242): at the top level for STATIC
    /// and WHOLE BODY; of its Phase Information Item for DYNAMIC (C.8.4.14); of its Rotation Information Item
    /// for a TOMO projection (C.8.4.12, the time of each projection). For RECON TOMO, the slices hold the counts
    /// of every projection: the time of each projection times Number of Frames in Rotation (0054,0053), summed
    /// over the rotations. A gated image is refused: the time of each time slot is not written.
    ///
    /// - Parameter frame: the frame, from 0.
    /// - Throws: what is missing or unusable.
    public func acquisitionTime(frame: Int = 0) throws(TimeRefusal) -> AcquisitionTime {
        func milliseconds(_ value: Double?, _ keyword: String = "ActualFrameDuration") throws(TimeRefusal) -> Double {
            guard let value else { throw .missing(keyword) }
            guard value > 0, value.isFinite else { throw .invalid(keyword, String(value)) }
            return value
        }
        guard let frames else {
            let duration = try milliseconds(frameDuration)
            return AcquisitionTime(seconds: duration / 1000, frameDuration: duration, projections: nil)
        }
        let indices = frames.frames.indices.contains(frame) ? frames.frames[frame] : nil
        switch frames.kind {
        case .staticImage, .wholeBody:
            let duration = try milliseconds(frameDuration)
            return AcquisitionTime(seconds: duration / 1000, frameDuration: duration, projections: nil)
        case .dynamic:
            let index = (indices?[.phase] ?? 1) - 1
            guard frames.phases.indices.contains(index) else { throw .missing("PhaseInformationSequence") }
            let duration = try milliseconds(frames.phases[index].frameDuration)
            return AcquisitionTime(seconds: duration / 1000, frameDuration: duration, projections: nil)
        case .tomo:
            let index = (indices?[.rotation] ?? 1) - 1
            guard frames.rotations.indices.contains(index) else { throw .missing("RotationInformationSequence") }
            let duration = try milliseconds(frames.rotations[index].frameDuration)
            return AcquisitionTime(seconds: duration / 1000, frameDuration: duration, projections: nil)
        case .reconTomo:
            guard !frames.rotations.isEmpty else { throw .missing("RotationInformationSequence") }
            var total = 0.0, projections = 0
            for rotation in frames.rotations {
                let duration = try milliseconds(rotation.frameDuration)
                guard let count = rotation.frames else { throw .missing("NumberOfFramesInRotation") }
                guard count > 0 else { throw .invalid("NumberOfFramesInRotation", String(count)) }
                total += duration * Double(count)
                projections += count
            }
            // The duration of a projection, when every rotation gives the same.
            let durations = Set(frames.rotations.compactMap(\.frameDuration))
            return AcquisitionTime(seconds: total / 1000, frameDuration: durations.count == 1 ? durations.first! : total / Double(projections),
                                   projections: projections)
        case .gated, .gatedTomo, .reconGatedTomo:
            throw .gated(frames.kind)
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
