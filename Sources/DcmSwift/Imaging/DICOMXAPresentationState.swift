//
//  DICOMXAPresentationState.swift
//  DcmSwift
//
//  An XA/XRF Grayscale Softcopy Presentation State (PS3.3 A.33.6) that
//  keeps how the frames of an angiography are subtracted: its masks and
//  their shifts (XA/XRF Presentation State Mask, C.11.19), and whether the
//  frames are to be seen subtracted (XA/XRF Presentation State
//  Presentation, C.11.21). A new instance of the image's study; the image
//  is not changed.
//

import Foundation

extension DICOMMaskSubtraction {
    /// XA/XRF Grayscale Softcopy Presentation State Storage.
    public static let presentationStateSOPClassUID = "1.2.840.10008.5.1.4.1.1.11.5"

    /// A presentation state that keeps the subtraction of an image: each item that applies to its frames, the
    /// shift of the mask frame by frame (`shift` in place of every other when given), and the viewing mode.
    ///
    /// - Parameters:
    ///   - image: the multi-frame image, which gives the patient, the study, the size and the frames.
    ///   - subtracted: Recommended Viewing Mode SUB, else NAT.
    ///   - shift: the shift of every mask, to the right and down; nil for that of each frame.
    ///   - visibility: Mask Visibility Percentage, 0 to 100, when subtracted.
    ///   - frameRate: Recommended Display Frame Rate in Float, frames a second.
    ///   - label: Content Label (0070,0080), made a Code String: capitals, digits, underscores, 16 at most.
    ///   - contentDescription: Content Description (0070,0081).
    ///   - creator: Content Creator's Name (0070,0084).
    ///   - equipment: the equipment written in the General Equipment and Enhanced General Equipment Modules.
    ///   - date: the Presentation Creation Date and Time.
    /// - Returns: the Data Set; nil when the image has no frame, or nothing of the module applies to its frames.
    public func presentationState(of image: DataSet, subtracted: Bool, shift: (column: Double, row: Double)? = nil,
                                  visibility: Double = 0, frameRate: Double, label: String = "SUBTRACTION",
                                  contentDescription: String? = nil, creator: String? = nil,
                                  equipment: DICOMStructuredReport.Equipment? = nil, date: Date = Date()) -> DataSet? {
        let scope = DICOMAttributeScope(dataset: image)
        let frameCount = max(1, scope.doubles("NumberOfFrames")?.first.map { Int($0) } ?? 1)
        guard let columns = scope.integer("Columns"), let rows = scope.integer("Rows"), columns > 0, rows > 0,
              let sopInstanceUID = scope.strings("SOPInstanceUID").first, !sopInstanceUID.isEmpty else { return nil }
        let mask = restricted(to: sopInstanceUID)

        // Each item, its frames from 1, and its shifts by runs of frames that share one.
        var written: [(item: Item, frames: [Int], shifts: [RangeShift])] = []
        for item in mask.items where item.operation != .none {
            let frames = (0..<frameCount).filter { mask.item(for: $0) == item }
            guard !frames.isEmpty else { continue }
            var shifts: [RangeShift] = []
            var run: (first: Int, last: Int, shift: Shift)?
            for frame in frames {
                let current = Shift(shift ?? mask.shift(for: frame) ?? item.shift)
                if let open = run, open.shift == current, open.last == frame {
                    run = (open.first, frame + 1, current)
                } else {
                    if let open = run { shifts.append(RangeShift(frameRanges: [open.first...open.last], shift: open.shift)) }
                    run = (frame + 1, frame + 1, current)
                }
            }
            if let open = run { shifts.append(RangeShift(frameRanges: [open.first...open.last], shift: open.shift)) }
            written.append((item, frames.map { $0 + 1 }, shifts))
        }
        guard !written.isEmpty else { return nil }

        let builder = DICOMDataSetBuilder()
        let (day, time) = DICOMDataSetBuilder.dateAndTime(date)
        builder.set("SOPClassUID", Self.presentationStateSOPClassUID)
        builder.set("SOPInstanceUID", DICOMDataSetBuilder.newUID())
        // Patient, General Study.
        builder.copy(["PatientName", "PatientID", "PatientBirthDate", "PatientSex", "StudyDate", "StudyTime",
                      "ReferringPhysicianName", "StudyID", "AccessionNumber"], from: image)
        builder.copy(["SpecificCharacterSet", "StudyDescription"], from: image, empty: false)
        builder.set("StudyInstanceUID", scope.strings("StudyInstanceUID").first ?? DICOMDataSetBuilder.newUID())
        let texts = [contentDescription, creator].compactMap { $0 }
        if scope.strings("SpecificCharacterSet").first?.isEmpty ?? true,
           texts.contains(where: { $0.unicodeScalars.contains { $0.value > 0x7F } }) {
            builder.set("SpecificCharacterSet", "ISO_IR 192")
        }
        // General Series, Presentation Series.
        builder.set("Modality", "PR")
        builder.set("SeriesInstanceUID", DICOMDataSetBuilder.newUID())
        builder.set("SeriesNumber", "1")
        // General and Enhanced General Equipment.
        let equipment = equipment ?? .init(manufacturer: "DcmSwift", modelName: "DcmSwift", serialNumber: "0", softwareVersions: "0")
        builder.set("Manufacturer", equipment.manufacturer)
        builder.set("ManufacturerModelName", equipment.modelName)
        builder.set("DeviceSerialNumber", equipment.serialNumber)
        builder.set("SoftwareVersions", equipment.softwareVersions)
        // Presentation State Identification.
        builder.set("InstanceNumber", "1")
        builder.set("ContentLabel", Self.codeString(label))
        builder.set("ContentDescription", contentDescription ?? "")
        builder.set("ContentCreatorName", creator ?? "")
        builder.set("PresentationCreationDate", day)
        builder.set("PresentationCreationTime", time)
        // Presentation State Relationship: the image.
        builder.sequence("ReferencedSeriesSequence", items: [{ series in
            builder.set("SeriesInstanceUID", scope.strings("SeriesInstanceUID").first ?? "", in: series)
            builder.sequence("ReferencedImageSequence", in: series, items: [{ reference in
                builder.set("ReferencedSOPClassUID", scope.strings("SOPClassUID").first ?? "", in: reference)
                builder.set("ReferencedSOPInstanceUID", sopInstanceUID, in: reference)
            }])
        }])
        // Displayed Area: the whole image, fitted.
        builder.sequence("DisplayedAreaSelectionSequence", items: [{ area in
            builder.set("DisplayedAreaTopLeftHandCorner", Self.signedLongs([1, 1]), vr: .SL, in: area)
            builder.set("DisplayedAreaBottomRightHandCorner", Self.signedLongs([columns, rows]), vr: .SL, in: area)
            builder.set("PresentationSizeMode", "SCALE TO FIT", in: area)
            builder.set("PresentationPixelAspectRatio", ["1", "1"], in: area)
        }])
        // XA/XRF Presentation State Mask.
        builder.sequence("MaskSubtractionSequence", items: written.map { entry in
            { item in
                let operation = entry.item.operation
                builder.set("MaskOperation", operation.rawValue, in: item)
                if !entry.item.frameRanges.isEmpty || operation == .reversedTimeIntervalDifferencing {
                    let ranges = entry.item.frameRanges.isEmpty ? [1...frameCount] : entry.item.frameRanges
                    builder.set("ApplicableFrameRange", Self.words(ranges.flatMap { [$0.lowerBound, $0.upperBound] }), vr: .US, in: item)
                }
                if operation == .averageSubtraction {
                    builder.set("MaskFrameNumbers", Self.words(entry.item.maskFrames), vr: .US, in: item)
                }
                if entry.item.contrastAveraging > 1 {
                    builder.set("ContrastFrameAveraging", Self.words([entry.item.contrastAveraging]), vr: .US, in: item)
                }
                if operation == .timeIntervalDifferencing || operation == .reversedTimeIntervalDifferencing {
                    builder.set("TIDOffset", Self.words([entry.item.tidOffset]), vr: .SS, in: item)
                }
                builder.sequence("PixelShiftSequence", in: item, items: entry.shifts.map { range in
                    { pixelShift in
                        builder.set("PixelShiftFrameRange",
                                    Self.words(range.frameRanges.flatMap { [$0.lowerBound, $0.upperBound] }), vr: .US, in: pixelShift)
                        builder.sequence("RegionPixelShiftSequence", in: pixelShift, items: [{ region in
                            builder.set("MaskSubPixelShift", Self.floats(range.shift.maskSubPixelShift), vr: .FL, in: region)
                        }])
                    }
                })
            }
        })
        // XA/XRF Presentation State Presentation: how the frames are to be seen.
        builder.sequence("MultiFramePresentationSequence", items: [{ presentation in
            builder.sequence("FrameDisplaySequence", in: presentation, items: [{ display in
                builder.set("StartTrim", "1", in: display)
                builder.set("StopTrim", String(frameCount), in: display)
                builder.set("SkipFrameRangeFlag", "DISPLAY", in: display)
                builder.set("RecommendedDisplayFrameRateInFloat", Self.floats([max(frameRate, 0.001)]), vr: .FL, in: display)
                builder.set("RecommendedViewingMode", subtracted ? "SUB" : "NAT", in: display)
                builder.set("DisplayFilterPercentage", Data(), vr: .FL, in: display)
                if subtracted {
                    builder.set("MaskVisibilityPercentage", Self.floats([min(max(visibility, 0), 100)]), vr: .FL, in: display)
                }
            }])
        }])
        // Softcopy Presentation LUT: a MONOCHROME1 image keeps its look, its values inverted.
        let inverted = scope.strings("PhotometricInterpretation").first == "MONOCHROME1"
        builder.set("PresentationLUTShape", inverted ? "INVERSE" : "IDENTITY")
        return builder.finish()
    }

    /// A Code String of a label: capitals, digits, spaces and underscores, 16 at most.
    static func codeString(_ text: String) -> String {
        let kept = text.uppercased().unicodeScalars.map { scalar -> Character in
            (scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == " " || scalar == "_")) ? Character(scalar) : "_"
        }
        let value = String(String(kept).prefix(16)).trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? "SUBTRACTION" : value
    }

    static func words(_ values: [Int]) -> Data {
        Data(values.flatMap { value -> [UInt8] in
            let word = UInt16(truncatingIfNeeded: value)
            return [UInt8(word & 0xFF), UInt8(word >> 8)]
        })
    }

    static func signedLongs(_ values: [Int]) -> Data {
        Data(values.flatMap { value -> [UInt8] in
            let bits = UInt32(bitPattern: Int32(truncatingIfNeeded: value))
            return (0..<4).map { UInt8(truncatingIfNeeded: bits >> UInt32($0 * 8)) }
        })
    }

    static func floats(_ values: [Double]) -> Data {
        Data(values.flatMap { value -> [UInt8] in
            let bits = Float(value).bitPattern
            return (0..<4).map { UInt8(truncatingIfNeeded: bits >> UInt32($0 * 8)) }
        })
    }
}
