//
//  DICOMVideoStream.swift
//  DcmSwift
//
//  The video stream of an encapsulated Pixel Data (PS3.5 8.2.5 to 8.2.7):
//  MPEG-2, MPEG-4 AVC/H.264 and HEVC/H.265. The Fragments concatenated are
//  one elementary stream; DcmSwift gives its bytes, its access units in
//  decoding order with their display order, its parameter sets and what
//  its sequence parameters say. Decoding H.264 and HEVC pictures is left
//  to a platform decoder; MPEG-2 pictures are decoded by DICOMMPEG2Decoder.
//

import Foundation

/// The elementary video stream of a Data Set and what is known of it.
public struct DICOMVideoStream: Sendable {
    /// The compression of a video Transfer Syntax.
    public enum Codec: String, Sendable, Equatable {
        /// ISO/IEC 13818-2, PS3.5 8.2.5.
        case mpeg2 = "MPEG-2"
        /// ITU-T H.264 | ISO/IEC 14496-10, PS3.5 8.2.6.
        case h264 = "H.264"
        /// ITU-T H.265 | ISO/IEC 23008-2, PS3.5 8.2.7.
        case hevc = "HEVC"
    }

    /// The video Transfer Syntaxes, by UID: their codec and whether their
    /// stream may be split in several Fragments.
    public static let transferSyntaxes: [String: (codec: Codec, isFragmentable: Bool)] = [
        "1.2.840.10008.1.2.4.100": (.mpeg2, false), "1.2.840.10008.1.2.4.100.1": (.mpeg2, true),
        "1.2.840.10008.1.2.4.101": (.mpeg2, false), "1.2.840.10008.1.2.4.101.1": (.mpeg2, true),
        "1.2.840.10008.1.2.4.102": (.h264, false), "1.2.840.10008.1.2.4.102.1": (.h264, true),
        "1.2.840.10008.1.2.4.103": (.h264, false), "1.2.840.10008.1.2.4.103.1": (.h264, true),
        "1.2.840.10008.1.2.4.104": (.h264, false), "1.2.840.10008.1.2.4.104.1": (.h264, true),
        "1.2.840.10008.1.2.4.105": (.h264, false), "1.2.840.10008.1.2.4.105.1": (.h264, true),
        "1.2.840.10008.1.2.4.106": (.h264, false), "1.2.840.10008.1.2.4.106.1": (.h264, true),
        "1.2.840.10008.1.2.4.107": (.hevc, false), "1.2.840.10008.1.2.4.108": (.hevc, false),
    ]

    /// The codec of a Transfer Syntax, nil when it is not a video one.
    public static func codec(ofTransferSyntax uid: String) -> Codec? {
        transferSyntaxes[uid.trimmingCharacters(in: CharacterSet(charactersIn: " \0"))]?.codec
    }

    /// How a picture of the stream is coded.
    public enum Structure: Sendable, Equatable {
        /// A frame: progressive, or interlaced with frame or MBAFF coding.
        case frame
        /// Two complementary field pictures (H.264 PAFF), shown as one frame, woven.
        case fieldPair
        /// A field picture without its complementary field.
        case field
    }

    /// A picture of the stream: its NAL units, in decoding order.
    public struct AccessUnit: Sendable, Equatable {
        /// The NAL units of the picture, without start code, as ranges of
        /// ``stream``; those of both fields of a field pair.
        public let nalUnits: [Range<Int>]
        /// Whether decoding can start at it and its picture order count is
        /// reset: an IDR picture (H.264 type 5, HEVC IDR or BLA), or the first picture.
        public let isRandomAccess: Bool
        /// Its picture order count, nil when it cannot be derived; the least
        /// of both fields for a field pair.
        public let pictureOrderCount: Int?
        /// Its place in display order, among all the pictures.
        public internal(set) var displayIndex: Int
        /// Whether decoding can start at it although its picture order count
        /// goes on: an H.264 recovery point SEI (D.2.8) with
        /// recovery_frame_cnt 0, or an HEVC CRA picture. The pictures shown
        /// before it are not decodable from it.
        public internal(set) var isRecoveryPoint = false
        /// A frame, a field pair or a lone field.
        public internal(set) var structure: Structure = .frame
    }

    /// What the sequence parameters of the stream say.
    public struct Parameters: Sendable, Equatable {
        /// The size of the pictures, cropping applied.
        public let width: Int
        public let height: Int
        /// profile_idc (H.264, HEVC general_profile_idc), or the MPEG-2 profile and level indication.
        public let profile: Int
        /// level_idc (H.264), general_level_idc (HEVC); nil for MPEG-2.
        public let level: Int?
        /// chroma_format_idc: 1 for 4:2:0.
        public let chromaFormat: Int
        /// Bits of a luma sample.
        public let bitDepth: Int
        /// Whether the pictures may be interlaced: H.264 frame_mbs_only_flag 0,
        /// MPEG-2 progressive_sequence 0.
        public var isInterlaced = false
        /// Whether frames may mix frame and field macroblock pairs (H.264 MBAFF).
        public var isMBAFF = false
        /// H.264 pic_order_cnt_type: 0, 1 or 2; nil for the other codecs.
        public var pictureOrderCountType: Int?
    }

    public let transferSyntaxUID: String
    public let codec: Codec
    /// Whether the Transfer Syntax allows the stream in several Fragments.
    public let isFragmentable: Bool
    /// The Image Pixel description of the Data Set (YBR_PARTIAL_420 expected).
    public let description: DICOMPixelDescription
    /// The Fragments of the Pixel Data, the Basic Offset Table excluded.
    public let fragmentCount: Int
    /// The Fragments concatenated: the elementary stream.
    public let stream: Data
    /// Frame Time (0018,1063) in milliseconds, else 1000 / Cine Rate (0018,0040).
    public let frameTime: Double?
    /// The pictures of the stream, in decoding order. Those of MPEG-2 hold
    /// the start codes of a picture and of the headers before it, each range
    /// from the byte of its code on.
    public let accessUnits: [AccessUnit]
    /// The first sequence parameters of the stream, when they can be read.
    public let parameters: Parameters?
    /// What does not hold together, said without refusing the stream.
    public let deviations: [Deviation]
    /// The view_id of the non-base views of an H.264 MVC stream (Stereo
    /// High, PS3.5 8.2.6): their NAL units stay in the access units and are
    /// not given to the decoder of the base view.
    public let secondaryViews: [Int]

    /// What does not hold together in a video, said without refusing it.
    public enum Deviation: Sendable, Equatable, CustomStringConvertible {
        /// Several Fragments under a Transfer Syntax that requires the stream in one (PS3.5 8.2).
        case fragments(Int)
        /// A Photometric Interpretation other than YBR_PARTIAL_420 (PS3.5 8.2.5 to 8.2.7).
        case photometricInterpretation(String)
        /// No picture found in an H.264 or HEVC stream.
        case noPicture
        /// A picture count other than Number of Frames.
        case frameCount(pictures: Int, numberOfFrames: Int)
        /// Pictures of another size than Columns and Rows.
        case size(width: Int, height: Int, columns: Int, rows: Int)
        /// A profile or level beyond those of the Transfer Syntax (PS3.5 8.2.5 to 8.2.7):
        /// what the stream says, as its syntax elements, and what the Transfer Syntax requires.
        case profileOrLevel(stream: String, required: String)

        public var description: String {
            switch self {
            case .fragments(let count):
                return "\(count) Fragments under a Transfer Syntax that requires the stream in one (PS3.5 8.2)"
            case .photometricInterpretation(let value):
                return "Photometric Interpretation \(value), YBR_PARTIAL_420 expected"
            case .noPicture:
                return "no picture found in the stream"
            case .frameCount(let pictures, let frames):
                return "\(pictures) pictures in the stream, Number of Frames \(frames)"
            case .size(let width, let height, let columns, let rows):
                return "pictures of \(width) × \(height), Columns \(columns) and Rows \(rows)"
            case .profileOrLevel(let stream, let required):
                return "\(stream) in the stream, the Transfer Syntax requires \(required) (PS3.5 8.2)"
            }
        }
    }

    /// What a video Transfer Syntax requires of its stream (PS3.5 8.2.5 to
    /// 8.2.7): the profiles it accepts, and its level. A decoder of a profile
    /// decodes those it contains: Constrained Baseline and Main under High,
    /// Main under Main 10, Simple under Main for MPEG-2.
    struct Requirement {
        /// profile_idc (H.264), general_profile_idc (HEVC), the profile of the MPEG-2 indication.
        let profiles: Set<Int>
        /// The highest level_idc or general_level_idc; for MPEG-2, the lowest level code (4 High, 8 Main).
        let level: Int
        let name: String
    }

    static let requirements: [String: Requirement] = {
        let mpeg2Main = Requirement(profiles: [4, 5], level: 8, name: "Main Profile @ Main Level")
        let mpeg2High = Requirement(profiles: [4, 5], level: 4, name: "Main Profile @ High Level")
        let high41 = Requirement(profiles: [66, 77, 100], level: 41, name: "High Profile at Level 4.1")
        let high42 = Requirement(profiles: [66, 77, 100], level: 42, name: "High Profile at Level 4.2")
        let stereo = Requirement(profiles: [66, 77, 100, 128], level: 42, name: "Stereo High Profile at Level 4.2")
        var table: [String: Requirement] = [
            "1.2.840.10008.1.2.4.107": Requirement(profiles: [1], level: 153, name: "Main Profile at Level 5.1"),
            "1.2.840.10008.1.2.4.108": Requirement(profiles: [1, 2], level: 153, name: "Main 10 Profile at Level 5.1"),
        ]
        for (uid, requirement) in [("100", mpeg2Main), ("101", mpeg2High), ("102", high41), ("103", high41),
                                   ("104", high42), ("105", high42), ("106", stereo)] {
            table["1.2.840.10008.1.2.4.\(uid)"] = requirement
            table["1.2.840.10008.1.2.4.\(uid).1"] = requirement
        }
        return table
    }()

    /// The profile or level of the stream beyond what its Transfer Syntax requires, nil within it or unknown.
    static func profileDeviation(_ parameters: Parameters, codec: Codec, transferSyntax uid: String) -> Deviation? {
        guard let requirement = requirements[uid] else { return nil }
        switch codec {
        case .mpeg2:
            // No sequence extension: an MPEG-1 like stream, nothing said.
            guard parameters.profile != 0 else { return nil }
            let profile = (parameters.profile >> 4) & 0x07, level = parameters.profile & 0x0F
            guard parameters.profile & 0x80 != 0 || !requirement.profiles.contains(profile) || level < requirement.level else { return nil }
            return .profileOrLevel(stream: String(format: "profile_and_level_indication 0x%02X", parameters.profile),
                                   required: requirement.name)
        case .h264, .hevc:
            guard let level = parameters.level else { return nil }
            guard !requirement.profiles.contains(parameters.profile) || level > requirement.level else { return nil }
            let prefix = codec == .hevc ? "general_" : ""
            return .profileOrLevel(stream: "\(prefix)profile_idc \(parameters.profile), \(prefix)level_idc \(level)",
                                   required: requirement.name)
        }
    }

    /// The frames a second, from ``frameTime``.
    public var framesPerSecond: Double? { frameTime.map { 1000 / $0 } }

    /// The access units where decoding can start, in decoding order: random
    /// access points and recovery points.
    public var entryPoints: [Int] {
        accessUnits.indices.filter { accessUnits[$0].isRandomAccess || accessUnits[$0].isRecoveryPoint }
    }

    /// Whether some pictures are coded as fields.
    public var hasFieldPictures: Bool { accessUnits.contains { $0.structure != .frame } }

    /// Reads the video stream of a Data Set whose Transfer Syntax is a video one.
    public init(dataset: DataSet) throws {
        let uid = (dataset.transferSyntax?.tsUID ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " \0"))
        guard let syntax = Self.transferSyntaxes[uid] else {
            throw DICOMPixelDataError.invalidAttribute("TransferSyntaxUID", "\(uid) is not a video Transfer Syntax")
        }
        let description = try DICOMPixelDescription(dataset: dataset)
        let scope = DICOMAttributeScope(dataset: dataset)
        guard let sequence = scope.element("PixelData") as? DataSequence else {
            throw DICOMPixelDataError.missingPixelData
        }
        let fragments = Array(sequence.items.dropFirst())
        guard !fragments.isEmpty else {
            throw DICOMPixelDataError.invalidAttribute("PixelData", "no Fragment")
        }
        var stream = Data()
        for fragment in fragments {
            if !fragment.isDataLoaded, let reference = fragment.bulkDataReference {
                stream.append(try reference.load())
            } else {
                stream.append(try fragment.loadData())
            }
        }
        var deviations: [Deviation] = []
        if !syntax.isFragmentable, fragments.count > 1 {
            deviations.append(.fragments(fragments.count))
        }
        if description.photometricInterpretation != .ybrPartial420 {
            deviations.append(.photometricInterpretation(description.photometricInterpretation.rawValue))
        }

        func number(_ name: String) -> Double? {
            dataset.string(forTag: name).flatMap { Double($0.trimmingCharacters(in: CharacterSet(charactersIn: " \0"))) }
        }
        let frameTime = number("FrameTime").flatMap { $0 > 0 && $0.isFinite ? $0 : nil }
            ?? number("CineRate").flatMap { $0 > 0 && $0.isFinite ? 1000 / $0 : nil }

        let bytes = [UInt8](stream)
        var parameters: Parameters?
        var units: [AccessUnit] = []
        var views: [Int] = []
        switch syntax.codec {
        case .mpeg2:
            parameters = Self.mpeg2Parameters(bytes)
            units = Self.mpeg2AccessUnits(bytes)
            if units.isEmpty { deviations.append(.noPicture) }
        case .h264, .hevc:
            let parsed = Self.accessUnits(bytes, codec: syntax.codec)
            units = parsed.units
            parameters = parsed.parameters
            views = parsed.views
            if units.isEmpty { deviations.append(.noPicture) }
        }
        if !units.isEmpty, units.count != description.numberOfFrames {
            deviations.append(.frameCount(pictures: units.count, numberOfFrames: description.numberOfFrames))
        }
        if let parameters, parameters.width != description.columns || parameters.height != description.rows {
            deviations.append(.size(width: parameters.width, height: parameters.height, columns: description.columns, rows: description.rows))
        }
        if let parameters, let deviation = Self.profileDeviation(parameters, codec: syntax.codec, transferSyntax: uid) {
            deviations.append(deviation)
        }

        self.transferSyntaxUID = uid
        self.codec = syntax.codec
        self.isFragmentable = syntax.isFragmentable
        self.description = description
        self.fragmentCount = fragments.count
        self.stream = stream
        self.frameTime = frameTime
        self.accessUnits = units
        self.parameters = parameters
        self.deviations = deviations
        self.secondaryViews = views
    }

    /// The type of a NAL unit of the stream.
    public func nalUnitType(_ unit: Range<Int>) -> Int {
        Self.nalUnitType(stream[stream.startIndex + unit.lowerBound], codec: codec)
    }

    /// Whether a NAL unit type is a parameter set: SPS and PPS, and VPS for
    /// HEVC; the sequence header for MPEG-2.
    public func isParameterSet(_ type: Int) -> Bool {
        switch codec {
        case .hevc: (32...34).contains(type)
        case .h264: type == 7 || type == 8
        case .mpeg2: type == 0xB3
        }
    }

    /// The parameter sets in effect from an access unit on: the last of each
    /// type at or before it, VPS then SPS then PPS.
    public func parameterSets(at accessUnit: Int) -> [Range<Int>] {
        var last: [Int: Range<Int>] = [:]
        for unit in accessUnits.prefix(accessUnit + 1) {
            for nal in unit.nalUnits {
                let type = nalUnitType(nal)
                if isParameterSet(type) { last[type] = nal }
            }
        }
        return last.keys.sorted().compactMap { last[$0] }
    }

    /// The access units to decode, in decoding order, for the picture shown
    /// at a display index: from the nearest entry point before it from which
    /// it can be decoded (a random access point, or a recovery point shown
    /// at or before it) to the last picture whose display index can be at
    /// most `through`.
    public func decodingRange(forDisplayIndex index: Int, through last: Int? = nil) -> Range<Int>? {
        guard let position = accessUnits.firstIndex(where: { $0.displayIndex == index }) else { return nil }
        let start = accessUnits[...position].indices.last { entry in
            let unit = accessUnits[entry]
            return unit.isRandomAccess || (unit.isRecoveryPoint && unit.displayIndex <= index)
        } ?? 0
        let next = accessUnits[(position + 1)...].firstIndex { $0.isRandomAccess } ?? accessUnits.count
        // A picture is decoded at most 16 pictures after it is shown (the largest DPB).
        let reach = max(position, (last ?? index) + 16 + 1)
        return start..<min(next, max(position + 1, reach))
    }

    /// Whether the picture shown at a display index is decodable when
    /// decoding starts at an access unit: after a recovery point, the
    /// pictures shown before it may refer to pictures not decoded.
    public func isDecodable(displayIndex index: Int, from start: Int) -> Bool {
        guard accessUnits.indices.contains(start) else { return false }
        let unit = accessUnits[start]
        return unit.isRandomAccess || index >= unit.displayIndex
    }

    // MARK: - NAL units

    /// The type of a NAL unit by its first byte; the start code value for MPEG-2.
    static func nalUnitType(_ header: UInt8, codec: Codec) -> Int {
        switch codec {
        case .hevc: Int(header >> 1) & 0x3F
        case .h264: Int(header) & 0x1F
        case .mpeg2: Int(header)
        }
    }

    /// The NAL units of an Annex B byte stream, start codes and trailing zero bytes excluded.
    public static func nalUnits(in bytes: [UInt8]) -> [Range<Int>] {
        var starts: [Int] = []
        var index = 0
        while index + 2 < bytes.count {
            if bytes[index + 2] > 1 {
                index += 3
            } else if bytes[index] == 0, bytes[index + 1] == 0, bytes[index + 2] == 1 {
                starts.append(index + 3)
                index += 3
            } else {
                index += 1
            }
        }
        return starts.enumerated().compactMap { position, start in
            var end = position + 1 < starts.count ? starts[position + 1] - 3 : bytes.count
            while end > start, bytes[end - 1] == 0 { end -= 1 }
            return end > start ? start..<end : nil
        }
    }

    /// The access units of an H.264 or HEVC stream (H.264 7.4.1.2.3, H.265
    /// 7.4.2.4.4) with their picture order count and display order; the two
    /// fields of an H.264 field pair in one; the view_id of the MVC non-base views.
    static func accessUnits(_ bytes: [UInt8], codec: Codec) -> (units: [AccessUnit], parameters: Parameters?, views: [Int]) {
        let hevc = codec == .hevc
        var groups: [[Range<Int>]] = []
        var current: [Range<Int>] = []
        var hasPicture = false
        var views = Set<Int>()
        for unit in nalUnits(in: bytes) where unit.count >= (hevc ? 3 : 2) {
            let type = nalUnitType(bytes[unit.lowerBound], codec: codec)
            let isVCL = hevc ? type < 32 : (1...5).contains(type)
            // first_mb_in_slice == 0, first_slice_segment_in_pic_flag: the first bit after the header.
            let isFirstSlice = bytes[unit.lowerBound + (hevc ? 2 : 1)] & 0x80 != 0
            let startsUnit = hevc
                ? [32, 33, 34, 35, 39].contains(type) || (41...44).contains(type) || (48...55).contains(type)
                : [6, 7, 8, 9].contains(type) || (14...18).contains(type)
            if hasPicture, startsUnit || (isVCL && isFirstSlice) {
                groups.append(current)
                current = []
                hasPicture = false
            }
            current.append(unit)
            if isVCL { hasPicture = true }
            // A slice of a non-base MVC view (H.7.3.1.1): its view_id after svc_extension_flag 0, non_idr_flag and priority_id.
            if !hevc, type == 20, unit.count >= 4, bytes[unit.lowerBound + 1] & 0x80 == 0 {
                views.insert(Int(bytes[unit.lowerBound + 2]) << 2 | Int(bytes[unit.lowerBound + 3]) >> 6)
            }
        }
        if hasPicture { groups.append(current) }

        var order = PictureOrder(codec: codec)
        var pictures: [(group: [Range<Int>], info: PictureOrder.Info)] = []
        for group in groups {
            for unit in group where order.reads(nalUnitType(bytes[unit.lowerBound], codec: codec)) {
                order.read(Array(bytes[unit]))
            }
            let slice = group.first { unit in
                let type = nalUnitType(bytes[unit.lowerBound], codec: codec)
                return hevc ? type < 32 : (1...5).contains(type)
            }
            pictures.append((group, slice.map { order.picture(Array(bytes[$0])) } ?? PictureOrder.Info()))
        }
        // A field followed by the field of the other parity with the same
        // frame_num, not an IDR picture: a pair, shown as one frame (H.264 3.30).
        var units: [AccessUnit] = []
        var resets: [Bool] = []
        var index = 0
        while index < pictures.count {
            var (group, info) = pictures[index]
            var structure = info.bottomField == nil ? Structure.frame : .field
            var count = info.count
            if let parity = info.bottomField, index + 1 < pictures.count {
                let second = pictures[index + 1].info
                if let other = second.bottomField, other != parity, !second.isIDR, second.frameNum == info.frameNum {
                    group += pictures[index + 1].group
                    structure = .fieldPair
                    count = count.flatMap { first in second.count.map { min(first, $0) } }
                    index += 1
                }
            }
            var unit = AccessUnit(nalUnits: group, isRandomAccess: units.isEmpty || info.isIDR, pictureOrderCount: count,
                                  displayIndex: units.count)
            unit.isRecoveryPoint = !unit.isRandomAccess && info.isRecoveryPoint
            unit.structure = structure
            units.append(unit)
            resets.append(unit.isRandomAccess || info.resetsOrder)
            index += 1
        }
        // Display order: by picture order count between the pictures that
        // reset it (IDR, memory_management_control_operation 5), decoding
        // order where a count is missing.
        var start = 0
        while start < units.count {
            let end = resets[(start + 1)...].firstIndex { $0 } ?? units.count
            if units[start..<end].allSatisfy({ $0.pictureOrderCount != nil }) {
                let ranked = (start..<end).sorted {
                    (units[$0].pictureOrderCount!, $0) < (units[$1].pictureOrderCount!, $1)
                }
                for (rank, index) in ranked.enumerated() { units[index].displayIndex = start + rank }
            }
            start = end
        }
        return (units, order.parameters, views.sorted())
    }

    /// The pictures of an MPEG-2 stream (ISO/IEC 13818-2 6.2): each picture
    /// with the sequence and group of pictures headers before it. An I or P
    /// picture is shown after the B pictures that follow it (6.1.1.11); the
    /// first picture is the random access point, the other I pictures recovery points.
    static func mpeg2AccessUnits(_ bytes: [UInt8]) -> [AccessUnit] {
        var groups: [[Range<Int>]] = []
        var types: [Int] = []
        var current: [Range<Int>] = []
        var hasPicture = false
        for unit in nalUnits(in: bytes) {
            let code = bytes[unit.lowerBound]
            if hasPicture, code == 0xB3 || code == 0xB8 || code == 0x00 {
                groups.append(current)
                current = []
                hasPicture = false
            }
            current.append(unit)
            if code == 0x00 {
                hasPicture = true
                // temporal_reference (10 bits), picture_coding_type (3 bits).
                types.append(unit.count > 2 ? Int(bytes[unit.lowerBound + 2] >> 3) & 0x07 : 0)
            }
        }
        if hasPicture { groups.append(current) }
        var display = [Int](repeating: 0, count: groups.count)
        var next = 0
        var anchor: Int?
        for (index, type) in types.enumerated() {
            if type == 3 {
                display[index] = next
                next += 1
            } else {
                if let anchor { display[anchor] = next; next += 1 }
                anchor = index
            }
        }
        if let anchor { display[anchor] = next }
        return groups.enumerated().map { index, group in
            var unit = AccessUnit(nalUnits: group, isRandomAccess: index == 0, pictureOrderCount: nil, displayIndex: display[index])
            unit.isRecoveryPoint = index > 0 && types[index] == 1
            return unit
        }
    }

    /// The MPEG-2 sequence header (ISO/IEC 13818-2 6.2.2.1): size, and the
    /// profile and level of its sequence extension.
    static func mpeg2Parameters(_ bytes: [UInt8]) -> Parameters? {
        var index = 0
        while index + 7 < bytes.count {
            if bytes[index] == 0, bytes[index + 1] == 0, bytes[index + 2] == 1, bytes[index + 3] == 0xB3 {
                var width = Int(bytes[index + 4]) << 4 | Int(bytes[index + 5]) >> 4
                var height = (Int(bytes[index + 5]) & 0x0F) << 8 | Int(bytes[index + 6])
                var profile = 0, chroma = 1, interlaced = false
                // The sequence extension: profile and level, chroma format, size extensions.
                var next = index + 8
                while next + 6 < bytes.count {
                    if bytes[next] == 0, bytes[next + 1] == 0, bytes[next + 2] == 1 {
                        if bytes[next + 3] == 0xB5, bytes[next + 4] >> 4 == 1 {
                            profile = (Int(bytes[next + 4]) & 0x0F) << 4 | Int(bytes[next + 5]) >> 4
                            chroma = Int(bytes[next + 5] >> 1) & 0x03
                            interlaced = bytes[next + 5] & 0x08 == 0
                            width |= (Int(bytes[next + 5]) & 0x01) << 13 | (Int(bytes[next + 6]) >> 7) << 12
                            height |= (Int(bytes[next + 6]) >> 5 & 0x03) << 12
                        }
                        break
                    }
                    next += 1
                }
                return Parameters(width: width, height: height, profile: profile, level: nil, chromaFormat: chroma, bitDepth: 8,
                                  isInterlaced: interlaced)
            }
            index += 1
        }
        return nil
    }
}

// MARK: - Bits

/// Reads the bits of an RBSP, emulation prevention bytes removed.
struct DICOMVideoBits {
    private let bytes: [UInt8]
    private var position = 0

    /// The RBSP of a NAL unit, from the byte after its header.
    init(nalUnit: [UInt8], headerLength: Int) {
        var rbsp: [UInt8] = []
        rbsp.reserveCapacity(nalUnit.count)
        var zeros = 0
        for byte in nalUnit.dropFirst(headerLength) {
            if zeros >= 2, byte == 3 {
                zeros = 0
                continue
            }
            zeros = byte == 0 ? zeros + 1 : 0
            rbsp.append(byte)
        }
        bytes = rbsp
    }

    var isAtEnd: Bool { position >= bytes.count * 8 }

    /// The bits not read yet.
    var bitsLeft: Int { bytes.count * 8 - position }

    mutating func bit() throws -> Int {
        guard position < bytes.count * 8 else { throw DICOMCodecError.corruptedData("parameter set shorter than its fields") }
        let value = Int(bytes[position / 8] >> (7 - UInt8(position % 8))) & 1
        position += 1
        return value
    }

    mutating func bits(_ count: Int) throws -> Int {
        var value = 0
        for _ in 0..<count { value = value << 1 | (try bit()) }
        return value
    }

    mutating func skip(_ count: Int) throws {
        guard position + count <= bytes.count * 8 else { throw DICOMCodecError.corruptedData("parameter set shorter than its fields") }
        position += count
    }

    /// ue(v), 9.1.
    mutating func unsigned() throws -> Int {
        var zeros = 0
        while try bit() == 0 {
            zeros += 1
            guard zeros < 32 else { throw DICOMCodecError.corruptedData("Exp-Golomb code too long") }
        }
        return (1 << zeros) - 1 + (try bits(zeros))
    }

    /// se(v), 9.1.1.
    mutating func signed() throws -> Int {
        let code = try unsigned()
        return code % 2 == 1 ? (code + 1) / 2 : -(code / 2)
    }
}

// MARK: - Picture order

/// Derives the picture order count of each picture (H.264 8.2.1, H.265
/// 8.3.1) from the parameter sets read so far.
struct PictureOrder {
    let codec: DICOMVideoStream.Codec

    /// What a sequence parameter set says that slice headers need.
    struct Sequence {
        var parameters: DICOMVideoStream.Parameters
        var separateColourPlane = false
        var chromaArrayType = 1
        var log2MaxFrameNum = 4
        var pocType = 0
        var log2MaxPocLsb = 4
        var deltaPicOrderAlwaysZero = false
        var offsetForNonRefPic = 0
        var offsetForTopToBottomField = 0
        var offsetsForRefFrame: [Int] = []
        var frameMbsOnly = true
    }
    /// What a picture parameter set says that slice headers need.
    struct Picture {
        var sequence: Int
        var dependentSlices = false
        var outputFlag = false
        var extraBits = 0
        var bottomFieldPocPresent = false
        var redundantPicCountPresent = false
        var referencesL0 = 0
        var referencesL1 = 0
        var weightedPrediction = false
        var weightedBipredictionIdc = 0
    }
    /// What is known of a picture: whether it is an IDR picture, its picture order count…
    struct Info {
        var isIDR = false
        var isReference = false
        /// Decoding can start at it: a recovery point SEI before it, an HEVC CRA picture.
        var isRecoveryPoint = false
        /// memory_management_control_operation 5, or an HEVC BLA picture: the count starts again.
        var resetsOrder = false
        var count: Int?
        var frameNum = 0
        /// nil for a frame, else whether the field is the bottom one.
        var bottomField: Bool?
    }
    private var sequences: [Int: Sequence] = [:]
    private var pictures: [Int: Picture] = [:]
    private(set) var parameters: DICOMVideoStream.Parameters?
    private var previousMsb = 0
    private var previousLsb = 0
    private var previousFrameNumOffset = 0
    private var previousFrameNum = 0
    private var previousHadMMCO5 = false
    /// A recovery point SEI read, for the next picture.
    private var recoveryPoint = false

    init(codec: DICOMVideoStream.Codec) { self.codec = codec }

    /// Whether a NAL unit type is read by ``read(_:)``: parameter sets and SEI.
    func reads(_ type: Int) -> Bool {
        codec == .hevc ? type == 33 || type == 34 : (6...8).contains(type)
    }

    /// Reads a parameter set or an SEI; other NAL units are ignored.
    mutating func read(_ unit: [UInt8]) {
        let type = DICOMVideoStream.nalUnitType(unit[0], codec: codec)
        if codec == .hevc {
            if type == 33, let (id, sequence) = try? Self.hevcSequence(unit) {
                sequences[id] = sequence
                parameters = parameters ?? sequence.parameters
            } else if type == 34, let (id, picture) = try? Self.hevcPicture(unit) {
                pictures[id] = picture
            }
        } else {
            if type == 7, let (id, sequence) = try? Self.avcSequence(unit) {
                sequences[id] = sequence
                parameters = parameters ?? sequence.parameters
            } else if type == 8, let (id, picture) = try? Self.avcPicture(unit) {
                pictures[id] = picture
            } else if type == 6, (try? Self.recoversAtOnce(unit)) == true {
                recoveryPoint = true
            }
        }
    }

    /// What the first slice of a picture says of it.
    mutating func picture(_ slice: [UInt8]) -> Info {
        let type = DICOMVideoStream.nalUnitType(slice[0], codec: codec)
        if codec == .hevc {
            // IDR_W_RADL, IDR_N_LP; BLA_W_LP, BLA_W_RADL, BLA_N_LP reset the count too.
            let isIDR = type == 19 || type == 20
            let resets = isIDR || (16...18).contains(type)
            var info = Info(isIDR: isIDR || resets, isReference: true, isRecoveryPoint: type == 21, resetsOrder: resets)
            guard let (lsb, maxLsb) = (try? hevcLsb(slice, type: type)) ?? nil else { return info }
            let msb = resets ? 0 : Self.msb(lsb: lsb, maxLsb: maxLsb, previousMsb: previousMsb, previousLsb: previousLsb)
            // prevTid0Pic: TemporalId 0, not RADL, RASL nor a sub-layer non-reference picture.
            let temporalId = Int(slice[1] & 0x07) - 1
            if temporalId == 0, !(6...9).contains(type), !(type <= 14 && type % 2 == 0) {
                previousMsb = msb
                previousLsb = lsb
            }
            info.count = msb + lsb
            return info
        }
        return avcPicture(slice, type: type)
    }

    /// PicOrderCntMsb (H.264 8-3, H.265 8-1).
    static func msb(lsb: Int, maxLsb: Int, previousMsb: Int, previousLsb: Int) -> Int {
        if lsb < previousLsb, previousLsb - lsb >= maxLsb / 2 { return previousMsb + maxLsb }
        if lsb > previousLsb, lsb - previousLsb > maxLsb / 2 { return previousMsb - maxLsb }
        return previousMsb
    }

    // MARK: H.264

    /// The picture order count of an H.264 picture (8.2.1): TopFieldOrderCnt
    /// and BottomFieldOrderCnt by type 0 (8.2.1.1), 1 (8.2.1.2) or 2
    /// (8.2.1.3), the least of those of a frame.
    private mutating func avcPicture(_ slice: [UInt8], type: Int) -> Info {
        let isIDR = type == 5
        var info = Info(isIDR: isIDR, isReference: slice[0] & 0x60 != 0, isRecoveryPoint: recoveryPoint && !isIDR)
        recoveryPoint = false
        guard let header = (try? avcSliceHeader(slice, isIDR: isIDR, isReference: info.isReference)) ?? nil else { return info }
        let sequence = header.sequence
        info.frameNum = header.frameNum
        info.bottomField = header.bottomField
        var top: Int?, bottom: Int?
        var msb = 0
        switch sequence.pocType {
        case 0:
            if isIDR {
                previousMsb = 0
                previousLsb = 0
            }
            msb = isIDR ? 0 : Self.msb(lsb: header.lsb, maxLsb: 1 << sequence.log2MaxPocLsb, previousMsb: previousMsb,
                                       previousLsb: previousLsb)
            switch header.bottomField {
            case nil:
                top = msb + header.lsb
                bottom = msb + header.lsb + header.deltaBottom
            case false?: top = msb + header.lsb
            case true?: bottom = msb + header.lsb
            }
        case 1, 2:
            // FrameNumOffset: frame_num wraps around MaxFrameNum (8-6, 8-11).
            let previousOffset = previousHadMMCO5 ? 0 : previousFrameNumOffset
            let offset = isIDR ? 0 : previousFrameNum > header.frameNum ? previousOffset + (1 << sequence.log2MaxFrameNum) : previousOffset
            previousFrameNumOffset = offset
            if sequence.pocType == 1 {
                // expectedPicOrderCnt from the cycle of reference frames (8-7 to 8-10).
                let cycle = sequence.offsetsForRefFrame
                var absolute = cycle.isEmpty ? 0 : offset + header.frameNum
                if !info.isReference, absolute > 0 { absolute -= 1 }
                var expected = 0
                if absolute > 0 {
                    let cycles = (absolute - 1) / cycle.count, inCycle = (absolute - 1) % cycle.count
                    expected = cycles * cycle.reduce(0, +) + cycle[...inCycle].reduce(0, +)
                }
                if !info.isReference { expected += sequence.offsetForNonRefPic }
                switch header.bottomField {
                case nil:
                    top = expected + header.delta.0
                    bottom = expected + header.delta.0 + sequence.offsetForTopToBottomField + header.delta.1
                case false?: top = expected + header.delta.0
                case true?: bottom = expected + sequence.offsetForTopToBottomField + header.delta.0
                }
            } else {
                // Output order is decoding order (8-12).
                let count = isIDR ? 0 : 2 * (offset + header.frameNum) - (info.isReference ? 0 : 1)
                if header.bottomField != true { top = count }
                if header.bottomField != false { bottom = count }
            }
        default:
            return info
        }
        let count = [top, bottom].compactMap { $0 }.min()
        info.count = count
        if header.resetsOrder {
            // After memory_management_control_operation 5, the counts are
            // taken from that of the picture (8.2.1): it is 0, and the
            // pictures before it are shown before it.
            info.resetsOrder = true
            info.count = 0
        }
        if sequence.pocType == 0, info.isReference {
            if header.resetsOrder {
                previousMsb = 0
                previousLsb = header.bottomField == true ? 0 : (top ?? 0) - (count ?? 0)
            } else {
                previousMsb = msb
                previousLsb = header.lsb
            }
        }
        previousHadMMCO5 = header.resetsOrder
        previousFrameNum = header.resetsOrder ? 0 : header.frameNum
        return info
    }

    /// seq_parameter_set_data (H.264 7.3.2.1.1).
    static func avcSequence(_ unit: [UInt8]) throws -> (Int, Sequence) {
        var bits = DICOMVideoBits(nalUnit: unit, headerLength: 1)
        let profile = try bits.bits(8)
        try bits.skip(8)
        let level = try bits.bits(8)
        let id = try bits.unsigned()
        var chroma = 1, separate = false, depth = 8
        if [100, 110, 122, 244, 44, 83, 86, 118, 128, 138, 139, 134, 135].contains(profile) {
            chroma = try bits.unsigned()
            if chroma == 3 { separate = try bits.bit() == 1 }
            depth = try bits.unsigned() + 8
            _ = try bits.unsigned()
            try bits.skip(1)
            if try bits.bit() == 1 {
                for list in 0..<(chroma != 3 ? 8 : 12) {
                    guard try bits.bit() == 1 else { continue }
                    // scaling_list: delta_scale until the next scale is 0.
                    var last = 8, next = 8
                    for _ in 0..<(list < 6 ? 16 : 64) where next != 0 {
                        next = (last + (try bits.signed()) + 256) % 256
                        last = next == 0 ? last : next
                    }
                }
            }
        }
        var sequence = Sequence(parameters: DICOMVideoStream.Parameters(width: 0, height: 0, profile: profile, level: level,
                                                                        chromaFormat: chroma, bitDepth: depth))
        sequence.separateColourPlane = separate
        sequence.chromaArrayType = separate ? 0 : chroma
        sequence.log2MaxFrameNum = try bits.unsigned() + 4
        sequence.pocType = try bits.unsigned()
        if sequence.pocType == 0 {
            sequence.log2MaxPocLsb = try bits.unsigned() + 4
        } else if sequence.pocType == 1 {
            sequence.deltaPicOrderAlwaysZero = try bits.bit() == 1
            sequence.offsetForNonRefPic = try bits.signed()
            sequence.offsetForTopToBottomField = try bits.signed()
            let cycle = try bits.unsigned()
            guard cycle <= 255 else { throw DICOMCodecError.corruptedData("num_ref_frames_in_pic_order_cnt_cycle \(cycle)") }
            for _ in 0..<cycle { sequence.offsetsForRefFrame.append(try bits.signed()) }
        }
        _ = try bits.unsigned()
        try bits.skip(1)
        let widthInMbs = try bits.unsigned() + 1
        let heightInMapUnits = try bits.unsigned() + 1
        sequence.frameMbsOnly = try bits.bit() == 1
        var mbaff = false
        if !sequence.frameMbsOnly { mbaff = try bits.bit() == 1 }
        try bits.skip(1)
        var width = widthInMbs * 16
        var height = heightInMapUnits * 16 * (sequence.frameMbsOnly ? 1 : 2)
        if try bits.bit() == 1 {
            // Cropping in chroma units (7-19 to 7-22).
            let arrayType = sequence.chromaArrayType
            let cropX = arrayType == 0 ? 1 : (arrayType == 3 ? 1 : 2)
            let cropY = (arrayType == 0 ? 1 : (arrayType == 1 ? 2 : 1)) * (sequence.frameMbsOnly ? 1 : 2)
            let left = try bits.unsigned(), right = try bits.unsigned()
            let top = try bits.unsigned(), bottom = try bits.unsigned()
            width -= cropX * (left + right)
            height -= cropY * (top + bottom)
        }
        sequence.parameters = DICOMVideoStream.Parameters(width: width, height: height, profile: profile, level: level,
                                                          chromaFormat: chroma, bitDepth: depth, isInterlaced: !sequence.frameMbsOnly,
                                                          isMBAFF: mbaff, pictureOrderCountType: sequence.pocType)
        return (id, sequence)
    }

    /// pic_parameter_set_rbsp (H.264 7.3.2.2), as far as slice headers need.
    static func avcPicture(_ unit: [UInt8]) throws -> (Int, Picture) {
        var bits = DICOMVideoBits(nalUnit: unit, headerLength: 1)
        let id = try bits.unsigned()
        var picture = Picture(sequence: try bits.unsigned())
        try bits.skip(1)
        picture.bottomFieldPocPresent = try bits.bit() == 1
        // What follows is needed for memory_management_control_operation 5 only: a set cut short keeps its defaults.
        try? avcPictureReferences(&bits, into: &picture)
        return (id, picture)
    }

    /// The fields of pic_parameter_set_rbsp after bottom_field_pic_order_in_frame_present_flag.
    private static func avcPictureReferences(_ bits: inout DICOMVideoBits, into picture: inout Picture) throws {
        let groups = try bits.unsigned() + 1
        if groups > 1 {
            // The slice group map (FMO).
            switch try bits.unsigned() {
            case 0: for _ in 0..<groups { _ = try bits.unsigned() }
            case 2: for _ in 0..<(groups - 1) { _ = try bits.unsigned(); _ = try bits.unsigned() }
            case 3, 4, 5:
                try bits.skip(1)
                _ = try bits.unsigned()
            case 6:
                let units = try bits.unsigned() + 1
                let width = Int.bitWidth - (groups - 1).leadingZeroBitCount
                try bits.skip(units * width)
            default: break
            }
        }
        picture.referencesL0 = try bits.unsigned()
        picture.referencesL1 = try bits.unsigned()
        picture.weightedPrediction = try bits.bit() == 1
        picture.weightedBipredictionIdc = try bits.bits(2)
        _ = try bits.signed()
        _ = try bits.signed()
        _ = try bits.signed()
        try bits.skip(2)
        picture.redundantPicCountPresent = try bits.bit() == 1
    }

    /// What a slice header (H.264 7.3.3) says of the picture order count.
    struct SliceHeader {
        let sequence: Sequence
        var frameNum = 0
        var bottomField: Bool?
        var lsb = 0
        var deltaBottom = 0
        var delta = (0, 0)
        /// memory_management_control_operation 5 in dec_ref_pic_marking.
        var resetsOrder = false
    }

    /// The slice header of the first slice of a picture (H.264 7.3.3), up
    /// to its dec_ref_pic_marking.
    func avcSliceHeader(_ slice: [UInt8], isIDR: Bool, isReference: Bool) throws -> SliceHeader? {
        var bits = DICOMVideoBits(nalUnit: slice, headerLength: 1)
        _ = try bits.unsigned()
        let sliceType = try bits.unsigned() % 5
        guard let picture = pictures[try bits.unsigned()], let sequence = sequences[picture.sequence] else { return nil }
        var header = SliceHeader(sequence: sequence)
        if sequence.separateColourPlane { try bits.skip(2) }
        header.frameNum = try bits.bits(sequence.log2MaxFrameNum)
        if !sequence.frameMbsOnly, try bits.bit() == 1 { header.bottomField = try bits.bit() == 1 }
        if isIDR { _ = try bits.unsigned() }
        if sequence.pocType == 0 {
            header.lsb = try bits.bits(sequence.log2MaxPocLsb)
            if picture.bottomFieldPocPresent, header.bottomField == nil { header.deltaBottom = try bits.signed() }
        } else if sequence.pocType == 1, !sequence.deltaPicOrderAlwaysZero {
            header.delta.0 = try bits.signed()
            if picture.bottomFieldPocPresent, header.bottomField == nil { header.delta.1 = try bits.signed() }
        }
        // The rest is read for memory_management_control_operation 5 only: a header cut short is taken without it.
        if isReference, !isIDR {
            header.resetsOrder = (try? Self.avcResetsOrder(&bits, sliceType: sliceType, picture: picture, sequence: sequence)) ?? false
        }
        return header
    }

    /// Whether the dec_ref_pic_marking of a non-IDR reference picture holds
    /// memory_management_control_operation 5, from after the picture order
    /// count fields of its slice header (7.3.3, 7.3.3.1, 7.3.3.2, 7.3.3.3).
    static func avcResetsOrder(_ bits: inout DICOMVideoBits, sliceType: Int, picture: Picture, sequence: Sequence) throws -> Bool {
        let isB = sliceType == 1, isP = sliceType == 0 || sliceType == 3
        if picture.redundantPicCountPresent { _ = try bits.unsigned() }
        if isB { try bits.skip(1) }
        var active = [picture.referencesL0, picture.referencesL1]
        if isP || isB, try bits.bit() == 1 {
            active[0] = try bits.unsigned()
            if isB { active[1] = try bits.unsigned() }
        }
        guard active.allSatisfy({ $0 < 32 }) else { throw DICOMCodecError.corruptedData("num_ref_idx_active_minus1 above 31") }
        let lists = isB ? 2 : (isP ? 1 : 0)
        // ref_pic_list_modification.
        for _ in 0..<lists {
            guard try bits.bit() == 1 else { continue }
            var operation = 0
            repeat {
                operation = try bits.unsigned()
                guard operation <= 3 else { throw DICOMCodecError.corruptedData("modification_of_pic_nums_idc \(operation)") }
                if operation != 3 { _ = try bits.unsigned() }
            } while operation != 3
        }
        // pred_weight_table.
        if (picture.weightedPrediction && isP) || (picture.weightedBipredictionIdc == 1 && isB) {
            _ = try bits.unsigned()
            let chroma = sequence.chromaArrayType != 0
            if chroma { _ = try bits.unsigned() }
            for list in 0..<lists {
                for _ in 0...active[list] {
                    if try bits.bit() == 1 {
                        _ = try bits.signed()
                        _ = try bits.signed()
                    }
                    if chroma, try bits.bit() == 1 {
                        for _ in 0..<4 { _ = try bits.signed() }
                    }
                }
            }
        }
        // dec_ref_pic_marking: adaptive_ref_pic_marking_mode_flag, then the operations until 0.
        guard try bits.bit() == 1 else { return false }
        while true {
            switch try bits.unsigned() {
            case 0: return false
            case 5: return true
            case 1, 2, 4, 6: _ = try bits.unsigned()
            case 3:
                _ = try bits.unsigned()
                _ = try bits.unsigned()
            default: throw DICOMCodecError.corruptedData("memory_management_control_operation above 6")
            }
        }
    }

    /// Whether an SEI NAL unit holds a recovery point (D.1.8) with
    /// recovery_frame_cnt 0: the pictures shown from it on are exact.
    static func recoversAtOnce(_ unit: [UInt8]) throws -> Bool {
        var bits = DICOMVideoBits(nalUnit: unit, headerLength: 1)
        // sei_message (7.3.2.3.1): payloadType and payloadSize as runs of 0xFF.
        while bits.bitsLeft >= 16 {
            var type = 0, size = 0, byte = 0xFF
            while byte == 0xFF {
                byte = try bits.bits(8)
                type += byte
            }
            byte = 0xFF
            while byte == 0xFF {
                byte = try bits.bits(8)
                size += byte
            }
            if type == 6 { return try bits.unsigned() == 0 }
            try bits.skip(size * 8)
        }
        return false
    }

    // MARK: HEVC

    /// profile_tier_level (H.265 7.3.3) skipped, its general profile and level kept.
    static func hevcProfile(_ bits: inout DICOMVideoBits, maxSubLayers: Int) throws -> (profile: Int, level: Int) {
        try bits.skip(3)
        let profile = try bits.bits(5)
        try bits.skip(32 + 4 + 43 + 1)
        let level = try bits.bits(8)
        var present: [(profile: Bool, level: Bool)] = []
        for _ in 0..<maxSubLayers { present.append((try bits.bit() == 1, try bits.bit() == 1)) }
        if maxSubLayers > 0 { try bits.skip(2 * (8 - maxSubLayers)) }
        for layer in present {
            if layer.profile { try bits.skip(88) }
            if layer.level { try bits.skip(8) }
        }
        return (profile, level)
    }

    /// seq_parameter_set_rbsp (H.265 7.3.2.2), as far as slice headers need.
    static func hevcSequence(_ unit: [UInt8]) throws -> (Int, Sequence) {
        var bits = DICOMVideoBits(nalUnit: unit, headerLength: 2)
        try bits.skip(4)
        let maxSubLayers = try bits.bits(3)
        try bits.skip(1)
        let (profile, level) = try hevcProfile(&bits, maxSubLayers: maxSubLayers)
        let id = try bits.unsigned()
        let chroma = try bits.unsigned()
        var separate = false
        if chroma == 3 { separate = try bits.bit() == 1 }
        var width = try bits.unsigned()
        var height = try bits.unsigned()
        if try bits.bit() == 1 {
            // Conformance window in chroma units (7-...): SubWidthC, SubHeightC.
            let arrayType = separate ? 0 : chroma
            let subWidth = arrayType == 1 || arrayType == 2 ? 2 : 1
            let subHeight = arrayType == 1 ? 2 : 1
            let left = try bits.unsigned(), right = try bits.unsigned()
            let top = try bits.unsigned(), bottom = try bits.unsigned()
            width -= subWidth * (left + right)
            height -= subHeight * (top + bottom)
        }
        let depth = try bits.unsigned() + 8
        _ = try bits.unsigned()
        var sequence = Sequence(parameters: DICOMVideoStream.Parameters(width: width, height: height, profile: profile, level: level,
                                                                        chromaFormat: chroma, bitDepth: depth))
        sequence.separateColourPlane = separate
        sequence.log2MaxPocLsb = try bits.unsigned() + 4
        return (id, sequence)
    }

    /// pic_parameter_set_rbsp (H.265 7.3.2.3), as far as slice headers need.
    static func hevcPicture(_ unit: [UInt8]) throws -> (Int, Picture) {
        var bits = DICOMVideoBits(nalUnit: unit, headerLength: 2)
        let id = try bits.unsigned()
        var picture = Picture(sequence: try bits.unsigned())
        picture.dependentSlices = try bits.bit() == 1
        picture.outputFlag = try bits.bit() == 1
        picture.extraBits = try bits.bits(3)
        return (id, picture)
    }

    /// slice_pic_order_cnt_lsb of the first slice segment (H.265 7.3.6.1),
    /// 0 for an IDR picture, and MaxPicOrderCntLsb.
    func hevcLsb(_ slice: [UInt8], type: Int) throws -> (Int, Int)? {
        var bits = DICOMVideoBits(nalUnit: slice, headerLength: 2)
        guard try bits.bit() == 1 else { return nil }
        if (16...23).contains(type) { try bits.skip(1) }
        guard let picture = pictures[try bits.unsigned()], let sequence = sequences[picture.sequence] else { return nil }
        if type == 19 || type == 20 { return (0, 1 << sequence.log2MaxPocLsb) }
        try bits.skip(picture.extraBits)
        _ = try bits.unsigned()
        if picture.outputFlag { try bits.skip(1) }
        if sequence.separateColourPlane { try bits.skip(2) }
        return (try bits.bits(sequence.log2MaxPocLsb), 1 << sequence.log2MaxPocLsb)
    }
}
