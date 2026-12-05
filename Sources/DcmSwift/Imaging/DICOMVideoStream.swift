//
//  DICOMVideoStream.swift
//  DcmSwift
//
//  The video stream of an encapsulated Pixel Data (PS3.5 8.2.5 to 8.2.7):
//  MPEG-2, MPEG-4 AVC/H.264 and HEVC/H.265. The Fragments concatenated are
//  one elementary stream; DcmSwift gives its bytes, its access units in
//  decoding order with their display order, its parameter sets and what
//  its sequence parameters say. Decoding the pictures is left to a
//  platform decoder.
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

    /// A picture of the stream: its NAL units, in decoding order.
    public struct AccessUnit: Sendable, Equatable {
        /// The NAL units of the picture, without start code, as ranges of ``stream``.
        public let nalUnits: [Range<Int>]
        /// Whether decoding can start at it: an IDR picture (H.264 type 5,
        /// HEVC IDR or BLA), or the first picture.
        public let isRandomAccess: Bool
        /// Its picture order count, nil when it cannot be derived.
        public let pictureOrderCount: Int?
        /// Its place in display order, among all the pictures.
        public internal(set) var displayIndex: Int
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
    /// The pictures of an H.264 or HEVC stream, in decoding order; empty for MPEG-2.
    public let accessUnits: [AccessUnit]
    /// The first sequence parameters of the stream, when they can be read.
    public let parameters: Parameters?
    /// What does not hold together, said without refusing the stream.
    public let deviations: [Deviation]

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
        switch syntax.codec {
        case .mpeg2:
            parameters = Self.mpeg2Parameters(bytes)
        case .h264, .hevc:
            let parsed = Self.accessUnits(bytes, codec: syntax.codec)
            units = parsed.units
            parameters = parsed.parameters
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
    }

    /// The type of a NAL unit of the stream.
    public func nalUnitType(_ unit: Range<Int>) -> Int {
        Self.nalUnitType(stream[stream.startIndex + unit.lowerBound], codec: codec)
    }

    /// Whether a NAL unit type is a parameter set: SPS and PPS, and VPS for HEVC.
    public func isParameterSet(_ type: Int) -> Bool {
        codec == .hevc ? (32...34).contains(type) : type == 7 || type == 8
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
    /// at a display index: from the random access point before it to the
    /// last picture whose display index can be at most `through`.
    public func decodingRange(forDisplayIndex index: Int, through last: Int? = nil) -> Range<Int>? {
        guard let position = accessUnits.firstIndex(where: { $0.displayIndex == index }) else { return nil }
        let start = accessUnits[...position].lastIndex { $0.isRandomAccess } ?? 0
        let next = accessUnits[(position + 1)...].firstIndex { $0.isRandomAccess } ?? accessUnits.count
        // A picture is decoded at most 16 pictures after it is shown (the largest DPB).
        let reach = max(position, (last ?? index) + 16 + 1)
        return start..<min(next, max(position + 1, reach))
    }

    // MARK: - NAL units

    static func nalUnitType(_ header: UInt8, codec: Codec) -> Int {
        codec == .hevc ? Int(header >> 1) & 0x3F : Int(header) & 0x1F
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
    /// 7.4.2.4.4) with their picture order count and display order.
    static func accessUnits(_ bytes: [UInt8], codec: Codec) -> (units: [AccessUnit], parameters: Parameters?) {
        let hevc = codec == .hevc
        var groups: [[Range<Int>]] = []
        var current: [Range<Int>] = []
        var hasPicture = false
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
        }
        if hasPicture { groups.append(current) }

        var order = PictureOrder(codec: codec)
        var units: [AccessUnit] = []
        for (index, group) in groups.enumerated() {
            for unit in group {
                order.read(Array(bytes[unit]))
            }
            let slice = group.first { unit in
                let type = nalUnitType(bytes[unit.lowerBound], codec: codec)
                return hevc ? type < 32 : (1...5).contains(type)
            }
            let picture = slice.map { order.picture(Array(bytes[$0])) } ?? (isIDR: false, count: nil)
            units.append(AccessUnit(nalUnits: group, isRandomAccess: index == 0 || picture.isIDR,
                                    pictureOrderCount: picture.count, displayIndex: index))
        }
        // Display order: by picture order count between random access points,
        // decoding order where a count is missing.
        var start = 0
        while start < units.count {
            let end = units[(start + 1)...].firstIndex { $0.isRandomAccess } ?? units.count
            if units[start..<end].allSatisfy({ $0.pictureOrderCount != nil }) {
                let ranked = (start..<end).sorted {
                    (units[$0].pictureOrderCount!, $0) < (units[$1].pictureOrderCount!, $1)
                }
                for (rank, index) in ranked.enumerated() { units[index].displayIndex = start + rank }
            }
            start = end
        }
        return (units, order.parameters)
    }

    /// The MPEG-2 sequence header (ISO/IEC 13818-2 6.2.2.1): size, and the
    /// profile and level of its sequence extension.
    static func mpeg2Parameters(_ bytes: [UInt8]) -> Parameters? {
        var index = 0
        while index + 7 < bytes.count {
            if bytes[index] == 0, bytes[index + 1] == 0, bytes[index + 2] == 1, bytes[index + 3] == 0xB3 {
                var width = Int(bytes[index + 4]) << 4 | Int(bytes[index + 5]) >> 4
                var height = (Int(bytes[index + 5]) & 0x0F) << 8 | Int(bytes[index + 6])
                var profile = 0, chroma = 1
                // The sequence extension: profile and level, chroma format, size extensions.
                var next = index + 8
                while next + 6 < bytes.count {
                    if bytes[next] == 0, bytes[next + 1] == 0, bytes[next + 2] == 1 {
                        if bytes[next + 3] == 0xB5, bytes[next + 4] >> 4 == 1 {
                            profile = (Int(bytes[next + 4]) & 0x0F) << 4 | Int(bytes[next + 5]) >> 4
                            chroma = Int(bytes[next + 5] >> 1) & 0x03
                            width |= (Int(bytes[next + 5]) & 0x01) << 13 | (Int(bytes[next + 6]) >> 7) << 12
                            height |= (Int(bytes[next + 6]) >> 5 & 0x03) << 12
                        }
                        break
                    }
                    next += 1
                }
                return Parameters(width: width, height: height, profile: profile, level: nil, chromaFormat: chroma, bitDepth: 8)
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
        var log2MaxFrameNum = 4
        var pocType = 0
        var log2MaxPocLsb = 4
        var frameMbsOnly = true
    }
    /// What a picture parameter set says that slice headers need (HEVC).
    struct Picture {
        var sequence: Int
        var dependentSlices = false
        var outputFlag = false
        var extraBits = 0
        var bottomFieldPocPresent = false
    }
    private var sequences: [Int: Sequence] = [:]
    private var pictures: [Int: Picture] = [:]
    private(set) var parameters: DICOMVideoStream.Parameters?
    private var previousMsb = 0
    private var previousLsb = 0

    init(codec: DICOMVideoStream.Codec) { self.codec = codec }

    /// Reads a parameter set; other NAL units are ignored.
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
            }
        }
    }

    /// Whether the first slice of a picture makes it an IDR picture, and its picture order count.
    mutating func picture(_ slice: [UInt8]) -> (isIDR: Bool, count: Int?) {
        let type = DICOMVideoStream.nalUnitType(slice[0], codec: codec)
        if codec == .hevc {
            // IDR_W_RADL, IDR_N_LP; BLA_W_LP, BLA_W_RADL, BLA_N_LP reset the count too.
            let isIDR = type == 19 || type == 20
            let resets = isIDR || (16...18).contains(type)
            guard let (lsb, maxLsb) = (try? hevcLsb(slice, type: type)) ?? nil else { return (isIDR, nil) }
            let msb = resets ? 0 : Self.msb(lsb: lsb, maxLsb: maxLsb, previousMsb: previousMsb, previousLsb: previousLsb)
            // prevTid0Pic: TemporalId 0, not RADL, RASL nor a sub-layer non-reference picture.
            let temporalId = Int(slice[1] & 0x07) - 1
            if temporalId == 0, !(6...9).contains(type), !(type <= 14 && type % 2 == 0) {
                previousMsb = msb
                previousLsb = lsb
            }
            return (isIDR || resets, msb + lsb)
        }
        let isIDR = type == 5
        let isReference = slice[0] & 0x60 != 0
        guard let (lsb, maxLsb, pocType) = (try? avcLsb(slice, isIDR: isIDR)) ?? nil else { return (isIDR, nil) }
        // Types 1 and 2: decoding order is display order for type 2; type 1 is not derived.
        guard pocType == 0 else { return (isIDR, nil) }
        if isIDR {
            previousMsb = 0
            previousLsb = 0
        }
        let msb = isIDR ? 0 : Self.msb(lsb: lsb, maxLsb: maxLsb, previousMsb: previousMsb, previousLsb: previousLsb)
        if isReference {
            previousMsb = msb
            previousLsb = lsb
        }
        return (isIDR, msb + lsb)
    }

    /// PicOrderCntMsb (H.264 8-3, H.265 8-1).
    static func msb(lsb: Int, maxLsb: Int, previousMsb: Int, previousLsb: Int) -> Int {
        if lsb < previousLsb, previousLsb - lsb >= maxLsb / 2 { return previousMsb + maxLsb }
        if lsb > previousLsb, lsb - previousLsb > maxLsb / 2 { return previousMsb - maxLsb }
        return previousMsb
    }

    // MARK: H.264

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
        sequence.log2MaxFrameNum = try bits.unsigned() + 4
        sequence.pocType = try bits.unsigned()
        if sequence.pocType == 0 {
            sequence.log2MaxPocLsb = try bits.unsigned() + 4
        } else if sequence.pocType == 1 {
            try bits.skip(1)
            _ = try bits.signed()
            _ = try bits.signed()
            for _ in 0..<(try bits.unsigned()) { _ = try bits.signed() }
        }
        _ = try bits.unsigned()
        try bits.skip(1)
        let widthInMbs = try bits.unsigned() + 1
        let heightInMapUnits = try bits.unsigned() + 1
        sequence.frameMbsOnly = try bits.bit() == 1
        if !sequence.frameMbsOnly { try bits.skip(1) }
        try bits.skip(1)
        var width = widthInMbs * 16
        var height = heightInMapUnits * 16 * (sequence.frameMbsOnly ? 1 : 2)
        if try bits.bit() == 1 {
            // Cropping in chroma units (7-19 to 7-22).
            let arrayType = separate ? 0 : chroma
            let cropX = arrayType == 0 ? 1 : (arrayType == 3 ? 1 : 2)
            let cropY = (arrayType == 0 ? 1 : (arrayType == 1 ? 2 : 1)) * (sequence.frameMbsOnly ? 1 : 2)
            let left = try bits.unsigned(), right = try bits.unsigned()
            let top = try bits.unsigned(), bottom = try bits.unsigned()
            width -= cropX * (left + right)
            height -= cropY * (top + bottom)
        }
        sequence.parameters = DICOMVideoStream.Parameters(width: width, height: height, profile: profile, level: level,
                                                          chromaFormat: chroma, bitDepth: depth)
        return (id, sequence)
    }

    /// pic_parameter_set_rbsp (H.264 7.3.2.2), as far as slice headers need.
    static func avcPicture(_ unit: [UInt8]) throws -> (Int, Picture) {
        var bits = DICOMVideoBits(nalUnit: unit, headerLength: 1)
        let id = try bits.unsigned()
        var picture = Picture(sequence: try bits.unsigned())
        try bits.skip(1)
        picture.bottomFieldPocPresent = try bits.bit() == 1
        return (id, picture)
    }

    /// pic_order_cnt_lsb of a slice header (H.264 7.3.3).
    func avcLsb(_ slice: [UInt8], isIDR: Bool) throws -> (Int, Int, Int)? {
        var bits = DICOMVideoBits(nalUnit: slice, headerLength: 1)
        _ = try bits.unsigned()
        _ = try bits.unsigned()
        guard let picture = pictures[try bits.unsigned()], let sequence = sequences[picture.sequence] else { return nil }
        if sequence.separateColourPlane { try bits.skip(2) }
        try bits.skip(sequence.log2MaxFrameNum)
        if !sequence.frameMbsOnly, try bits.bit() == 1 {
            // A field: its count is not that of a frame.
            return nil
        }
        if isIDR { _ = try bits.unsigned() }
        guard sequence.pocType == 0 else { return (0, 1, sequence.pocType) }
        return (try bits.bits(sequence.log2MaxPocLsb), 1 << sequence.log2MaxPocLsb, 0)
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
