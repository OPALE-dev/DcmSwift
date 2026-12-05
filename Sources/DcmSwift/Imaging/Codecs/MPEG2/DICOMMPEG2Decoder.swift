//
//  DICOMMPEG2Decoder.swift
//  DcmSwift
//
//  A software decoder of MPEG-2 video (ISO/IEC 13818-2, PS3.5 8.2.5),
//  written from the standard: Main Profile, 4:2:0, I, P and B frame
//  pictures, frame and field DCT, frame and field motion compensation at
//  half sample. Field pictures and dual-prime prediction are refused.
//

import Foundation

/// Decodes the pictures of an MPEG-2 video stream (ISO/IEC 13818-2 Main
/// Profile) in software, to RGB.
public enum DICOMMPEG2Decoder {
    /// The pictures of some access units of an MPEG-2 stream, by display
    /// index, RGB: those decodable when decoding starts at the first unit.
    ///
    /// - Parameters:
    ///   - video: An MPEG-2 video stream.
    ///   - units: The access units to decode, in decoding order; the first
    ///     should be an entry point (an I picture).
    /// - Returns: The pictures decoded, by their display index.
    public static func decode(_ video: DICOMVideoStream, units: Range<Int>) throws -> [Int: DICOMRenderedImage] {
        try decodePictures(video, units: units).mapValues { $0.rgb() }
    }

    /// The pictures decoded, in their YCbCr planes, by display index.
    static func decodePictures(_ video: DICOMVideoStream, units: Range<Int>) throws -> [Int: MPEG2Picture] {
        guard video.codec == .mpeg2 else { throw DICOMCodecError.unsupportedImage("\(video.codec.rawValue) is not MPEG-2") }
        guard !units.isEmpty else { return [:] }
        guard units.lowerBound >= 0, units.upperBound <= video.accessUnits.count else {
            throw DICOMCodecError.corruptedData("access units \(units) out of \(video.accessUnits.count)")
        }
        let decoder = MPEG2Decoder(stream: video.stream)
        // The sequence header in effect: the last one at or before the first unit.
        let headers = video.accessUnits[...units.lowerBound].lastIndex { unit in
            unit.nalUnits.contains { video.nalUnitType($0) == MPEG2Decoder.sequenceHeaderCode }
        }
        guard let headers else { throw DICOMCodecError.corruptedData("no MPEG-2 sequence header before the picture") }
        if headers < units.lowerBound { try decoder.readSequence(video.accessUnits[headers]) }
        var pictures: [Int: MPEG2Picture] = [:]
        for index in units {
            let unit = video.accessUnits[index]
            guard let picture = try decoder.decode(unit) else { continue }
            if video.isDecodable(displayIndex: unit.displayIndex, from: units.lowerBound) {
                pictures[unit.displayIndex] = picture
            }
        }
        return pictures
    }
}

/// A decoded picture: its planes, of whole macroblocks, and its size.
final class MPEG2Picture: @unchecked Sendable {
    let width: Int, height: Int
    /// The planes, of `stride` × `rows` luma samples and half as many chroma samples each way.
    let stride: Int, rows: Int
    let luma: UnsafeMutablePointer<UInt8>
    let blue: UnsafeMutablePointer<UInt8>
    let red: UnsafeMutablePointer<UInt8>
    /// matrix_coefficients (Table 6-9): 1 for ITU-R BT.709, else BT.601.
    let matrix: Int

    init(width: Int, height: Int, stride: Int, rows: Int, matrix: Int) {
        self.width = width
        self.height = height
        self.stride = stride
        self.rows = rows
        self.matrix = matrix
        luma = .allocate(capacity: stride * rows)
        blue = .allocate(capacity: stride * rows / 4)
        red = .allocate(capacity: stride * rows / 4)
        luma.initialize(repeating: 16, count: stride * rows)
        blue.initialize(repeating: 128, count: stride * rows / 4)
        red.initialize(repeating: 128, count: stride * rows / 4)
    }

    deinit {
        luma.deallocate()
        blue.deallocate()
        red.deallocate()
    }

    /// The luma sample at a place.
    func luma(x: Int, y: Int) -> UInt8 { luma[y * stride + x] }
    /// The chroma samples at a place of the luma.
    func chroma(x: Int, y: Int) -> (blue: UInt8, red: UInt8) {
        let index = (y / 2) * (stride / 2) + x / 2
        return (blue[index], red[index])
    }

    /// RGB of YCbCr of partial range (PS3.3 C.7.6.3.1.2), chroma repeated over its four luma samples.
    func rgb() -> DICOMRenderedImage {
        // ITU-R BT.601 or BT.709, in 1/65536.
        let (rv, gu, gv, bu) = matrix == 1 ? (117_504, 13_954, 34_903, 138_453) : (104_597, 25_675, 53_279, 132_201)
        let scale = 76_309
        var pixels = [UInt8](repeating: 0, count: width * height * 3)
        let chromaStride = stride / 2
        pixels.withUnsafeMutableBufferPointer { output in
            var out = output.baseAddress!
            for y in 0..<height {
                let row = luma + y * stride
                let cbRow = blue + (y / 2) * chromaStride, crRow = red + (y / 2) * chromaStride
                for x in 0..<width {
                    let l = (Int(row[x]) - 16) * scale + 32_768
                    let u = Int(cbRow[x >> 1]) - 128, v = Int(crRow[x >> 1]) - 128
                    out[0] = UInt8(clamping: (l + rv * v) >> 16)
                    out[1] = UInt8(clamping: (l - gu * u - gv * v) >> 16)
                    out[2] = UInt8(clamping: (l + bu * u) >> 16)
                    out += 3
                }
            }
        }
        return DICOMRenderedImage(width: width, height: height, format: .rgb8, pixels: pixels)
    }
}

/// Reads the bits of a buffer padded with zero bytes.
struct MPEG2Bits {
    let bytes: UnsafePointer<UInt8>
    /// The bytes of data, the padding excluded.
    let count: Int
    var position = 0

    /// The next `count` bits (1 to 32), not read.
    @inline(__always) func peek(_ count: Int) -> Int {
        let word = UnsafeRawPointer(bytes + (position >> 3)).loadUnaligned(as: UInt64.self).bigEndian
        return Int(truncatingIfNeeded: (word << UInt64(position & 7)) >> UInt64(64 - count))
    }

    @inline(__always) mutating func read(_ count: Int) -> Int {
        let value = peek(count)
        position += count
        return value
    }

    @inline(__always) mutating func skip(_ count: Int) { position += count }

    /// Whether more bits were read than the data holds: the zero bytes
    /// before the next start code are not in the data, a few are allowed.
    var isOverrun: Bool { position > (count + 4) * 8 }

    /// A code of a lookup table.
    @inline(__always) mutating func code(_ table: UnsafePointer<UInt32>, bits: Int) throws -> Int {
        let entry = table[peek(bits)]
        guard entry != 0 else { throw DICOMCodecError.corruptedData("MPEG-2 variable length code not in its table") }
        position += Int(entry & 31)
        return Int(entry >> 5) - 1024
    }
}

/// The state of the decoding of a stream: sequence, references, tables.
final class MPEG2Decoder {
    static let sequenceHeaderCode = 0xB3, extensionCode = 0xB5, pictureCode = 0x00

    private let stream: Data
    /// A copy of the bytes of a start code, padded.
    private var buffer: UnsafeMutablePointer<UInt8>
    private var capacity = 0
    private static let padding = 64

    // Sequence.
    private var width = 0, height = 0
    private var progressiveSequence = true
    private var chromaFormat = 1
    private var matrixCoefficients = 5
    private var hasSequenceExtension = false
    /// The quantiser matrices, in the order of the samples.
    private var intraMatrix = MPEG2Tables.defaultIntraMatrix
    private var nonIntraMatrix = [Int](repeating: 16, count: 64)

    // Picture.
    private var pictureType = 0
    private var fCodes = [15, 15, 15, 15]
    private var intraDCPrecision = 0
    private var pictureStructure = 3
    private var framePredFrameDCT = true
    private var concealmentMotionVectors = false
    private var qScaleType = 0
    private var intraVLCFormat = 0
    private var alternateScan = 0
    private var hasPictureExtension = false
    private var current: MPEG2Picture?
    /// The last two I or P pictures decoded, the latest second.
    private var olderAnchor: MPEG2Picture?
    private var latestAnchor: MPEG2Picture?
    /// The picture of the unit cannot be decoded: a reference is missing.
    private var skipsPicture = false

    // Tables, as pointers for the inner loops.
    private let tables: [UnsafeMutablePointer<UInt32>]
    private let tableBits: [Int]
    private let block: UnsafeMutablePointer<Int32>
    private let rows: UnsafeMutablePointer<SIMD8<Float>>
    private let basis: UnsafeMutablePointer<SIMD8<Float>>
    private let basisScalars: UnsafeMutablePointer<Float>
    private var matrices: UnsafeMutablePointer<Int32>

    private enum Table: Int {
        case address, typeI, typeP, typeB, pattern, motion, dmVector, dcLuma, dcChroma, coefficientsZero, coefficientsOne
    }

    init(stream: Data) {
        self.stream = stream
        buffer = .allocate(capacity: Self.padding)
        let lookups = [MPEG2Tables.addressIncrementLookup] + MPEG2Tables.typeLookups
            + [MPEG2Tables.codedBlockPatternLookup, MPEG2Tables.motionCodeLookup, MPEG2Tables.dmVectorLookup]
            + MPEG2Tables.dcSizeLookups + MPEG2Tables.coefficientLookups
        tables = lookups.map { lookup in
            let table = UnsafeMutablePointer<UInt32>.allocate(capacity: lookup.entries.count)
            table.initialize(from: lookup.entries, count: lookup.entries.count)
            return table
        }
        tableBits = lookups.map(\.bits)
        block = .allocate(capacity: 64)
        block.initialize(repeating: 0, count: 64)
        rows = .allocate(capacity: 8)
        rows.initialize(repeating: .zero, count: 8)
        // The basis of the inverse DCT (A.1): C(u) / 2 × cos((2x + 1)uπ / 16), for each u along x.
        basis = .allocate(capacity: 8)
        basisScalars = .allocate(capacity: 64)
        for u in 0..<8 {
            var vector = SIMD8<Float>()
            for x in 0..<8 {
                let c = u == 0 ? 1 / 2.0.squareRoot() : 1.0
                let value = Float(c / 2 * cos(Double((2 * x + 1) * u) * .pi / 16))
                vector[x] = value
                basisScalars[u * 8 + x] = value
            }
            basis[u] = vector
        }
        matrices = .allocate(capacity: 128)
        matrices.initialize(repeating: 16, count: 128)
        updateMatrices()
    }

    deinit {
        buffer.deallocate()
        tables.forEach { $0.deallocate() }
        block.deallocate()
        rows.deallocate()
        basis.deallocate()
        basisScalars.deallocate()
        matrices.deallocate()
    }

    private func updateMatrices() {
        for index in 0..<64 {
            matrices[index] = Int32(intraMatrix[index])
            matrices[64 + index] = Int32(nonIntraMatrix[index])
        }
    }

    /// The bits of a start code's data, the byte of the code excluded.
    private func bits(_ range: Range<Int>) -> MPEG2Bits {
        let count = max(0, range.count - 1)
        if count + Self.padding > capacity {
            buffer.deallocate()
            capacity = count + Self.padding
            buffer = .allocate(capacity: capacity)
        }
        let start = stream.startIndex + range.lowerBound + 1
        stream.copyBytes(to: buffer, from: start..<(start + count))
        (buffer + count).initialize(repeating: 0, count: Self.padding)
        return MPEG2Bits(bytes: buffer, count: count)
    }

    private func type(_ range: Range<Int>) -> Int { Int(stream[stream.startIndex + range.lowerBound]) }

    /// Reads the sequence header and its extensions of a unit, its picture left.
    func readSequence(_ unit: DICOMVideoStream.AccessUnit) throws {
        var inSequence = false
        for range in unit.nalUnits {
            switch type(range) {
            case Self.sequenceHeaderCode:
                inSequence = true
                try sequenceHeader(range)
            case Self.extensionCode where inSequence:
                try sequenceExtension(range)
            case 0xB2:
                break
            default:
                inSequence = false
            }
        }
    }

    /// Decodes the picture of an access unit; nil when a reference it needs is missing.
    func decode(_ unit: DICOMVideoStream.AccessUnit) throws -> MPEG2Picture? {
        var afterSequence = false
        current = nil
        skipsPicture = false
        hasPictureExtension = false
        for range in unit.nalUnits {
            let code = type(range)
            switch code {
            case Self.sequenceHeaderCode:
                afterSequence = true
                try sequenceHeader(range)
            case Self.extensionCode:
                if afterSequence { try sequenceExtension(range) } else { try pictureExtension(range) }
            case 0xB8:
                afterSequence = false
            case Self.pictureCode:
                afterSequence = false
                pictureHeader(range)
            case 0x01...0xAF:
                guard pictureType != 0, !skipsPicture else { continue }
                let picture = try startPicture()
                guard let picture else { continue }
                var bits = bits(range)
                try slice(&bits, code: code, picture: picture)
            default:
                break
            }
        }
        guard let picture = current else { return nil }
        if pictureType != 3 {
            olderAnchor = latestAnchor
            latestAnchor = picture
        }
        current = nil
        return picture
    }

    // MARK: Headers

    /// sequence_header (6.2.2.1): the size and the quantiser matrices.
    private func sequenceHeader(_ range: Range<Int>) throws {
        var bits = bits(range)
        width = bits.read(12)
        height = bits.read(12)
        bits.skip(4 + 4 + 18 + 1 + 10 + 1)
        if bits.read(1) == 1 {
            for index in 0..<64 { intraMatrix[MPEG2Tables.scans[0][index]] = bits.read(8) }
        } else {
            intraMatrix = MPEG2Tables.defaultIntraMatrix
        }
        if bits.read(1) == 1 {
            for index in 0..<64 { nonIntraMatrix[MPEG2Tables.scans[0][index]] = bits.read(8) }
        } else {
            nonIntraMatrix = [Int](repeating: 16, count: 64)
        }
        guard !bits.isOverrun, width > 0, height > 0 else { throw DICOMCodecError.corruptedData("MPEG-2 sequence header cut short") }
        updateMatrices()
    }

    /// The extensions after a sequence header (6.2.2.3, 6.2.2.4).
    private func sequenceExtension(_ range: Range<Int>) throws {
        var bits = bits(range)
        switch bits.read(4) {
        case 1:
            hasSequenceExtension = true
            bits.skip(8)
            progressiveSequence = bits.read(1) == 1
            chromaFormat = bits.read(2)
            width |= bits.read(2) << 12
            height |= bits.read(2) << 12
            guard chromaFormat == 1 else {
                throw DICOMCodecError.unsupportedImage("MPEG-2 chroma_format \(chromaFormat): only 4:2:0 (Main Profile) is decoded")
            }
        case 2:
            bits.skip(3)
            if bits.read(1) == 1 {
                bits.skip(16)
                matrixCoefficients = bits.read(8)
            }
        case 3:
            try quantMatrixExtension(&bits)
        default:
            break
        }
    }

    /// quant_matrix_extension (6.2.3.2): the matrices until the next sequence header.
    private func quantMatrixExtension(_ bits: inout MPEG2Bits) throws {
        if bits.read(1) == 1 {
            for index in 0..<64 { intraMatrix[MPEG2Tables.scans[0][index]] = bits.read(8) }
        }
        if bits.read(1) == 1 {
            for index in 0..<64 { nonIntraMatrix[MPEG2Tables.scans[0][index]] = bits.read(8) }
        }
        guard !bits.isOverrun else { throw DICOMCodecError.corruptedData("MPEG-2 quant matrix extension cut short") }
        updateMatrices()
    }

    /// picture_header (6.2.3).
    private func pictureHeader(_ range: Range<Int>) {
        var bits = bits(range)
        bits.skip(10)
        pictureType = bits.read(3)
        if !(1...3).contains(pictureType) { pictureType = 0 }
        fCodes = [15, 15, 15, 15]
    }

    /// The extensions after a picture header: picture_coding_extension (6.2.3.1), quant_matrix_extension.
    private func pictureExtension(_ range: Range<Int>) throws {
        var bits = bits(range)
        switch bits.read(4) {
        case 8:
            hasPictureExtension = true
            for index in 0..<4 { fCodes[index] = bits.read(4) }
            intraDCPrecision = bits.read(2)
            pictureStructure = bits.read(2)
            bits.skip(1)
            framePredFrameDCT = bits.read(1) == 1
            concealmentMotionVectors = bits.read(1) == 1
            qScaleType = bits.read(1)
            intraVLCFormat = bits.read(1)
            alternateScan = bits.read(1)
        case 3:
            try quantMatrixExtension(&bits)
        default:
            break
        }
    }

    /// The picture its slices are decoded in; nil when its references are missing.
    private func startPicture() throws -> MPEG2Picture? {
        if let current { return current }
        guard hasSequenceExtension, hasPictureExtension else {
            throw DICOMCodecError.unsupportedImage("MPEG-1 video (no sequence or picture coding extension) is not decoded")
        }
        guard pictureStructure == 3 else {
            throw DICOMCodecError.unsupportedImage("MPEG-2 field pictures (picture_structure \(pictureStructure)) are not decoded")
        }
        if (pictureType == 2 && latestAnchor == nil) || (pictureType == 3 && olderAnchor == nil) {
            skipsPicture = true
            return nil
        }
        let columns = (width + 15) / 16
        let macroblockRows = progressiveSequence ? (height + 15) / 16 : 2 * ((height + 31) / 32)
        let picture = MPEG2Picture(width: width, height: height, stride: columns * 16, rows: macroblockRows * 16,
                                   matrix: matrixCoefficients)
        current = picture
        return picture
    }

    // MARK: Slices and macroblocks

    /// What predicts a macroblock: its directions, motion type, vectors and fields.
    private struct Motion {
        var forward = false, backward = false
        /// frame_motion_type: 1 field, 2 frame.
        var type = 2
        /// vector[r][s][t] at 4r + 2s + t, in half samples (vertical of a field vector in field lines).
        var vectors = SIMD8<Int32>()
        /// motion_vertical_field_select[r][s] at 2r + s.
        var fields = SIMD4<Int32>()
    }

    /// A slice (6.2.4) and its macroblocks (6.2.5).
    private func slice(_ bits: inout MPEG2Bits, code: Int, picture: MPEG2Picture) throws {
        let columns = picture.stride / 16
        let macroblocks = columns * (picture.rows / 16)
        var row = code - 1
        if height > 2800 { row += bits.read(3) << 7 }
        var quantiserScale = MPEG2Tables.quantiserScales[qScaleType][bits.read(5)]
        if bits.peek(1) == 1 {
            // intra_slice_flag, intra_slice, reserved_bits, then extra_information_slice.
            bits.skip(9)
            while bits.read(1) == 1 { bits.skip(8) }
        } else {
            bits.skip(1)
        }
        let dcReset = Int32(1 << (7 + intraDCPrecision))
        var dcPredictors = SIMD4<Int32>(repeating: dcReset)
        var predictors = SIMD8<Int32>()
        var motion = Motion()
        var address = row * columns - 1
        var first = true
        let typeTable = tables[pictureType], typeBits = tableBits[pictureType]
        let forwardReference = pictureType == 2 ? latestAnchor : olderAnchor
        let backwardReference = latestAnchor
        repeat {
            var increment = 0
            while bits.peek(11) == 0b0000_0001_000 {
                bits.skip(11)
                increment += 33
            }
            while bits.peek(11) == 0b0000_0001_111 { bits.skip(11) }
            increment += try bits.code(tables[Table.address.rawValue], bits: tableBits[Table.address.rawValue])
            guard increment <= macroblocks else { throw DICOMCodecError.corruptedData("MPEG-2 macroblock address increment escape") }
            if !first, increment > 1 {
                // Skipped macroblocks (7.6.6): P from the reference unmoved, B as the macroblock before.
                guard pictureType != 1 else { throw DICOMCodecError.corruptedData("skipped macroblock in an I picture") }
                dcPredictors = SIMD4(repeating: dcReset)
                if pictureType == 2 {
                    predictors = .zero
                    motion = Motion(forward: true)
                }
                for skipped in (address + 1)..<min(macroblocks, address + increment) {
                    predict(picture, macroblock: skipped, columns: columns, motion: motion, forward: forwardReference,
                            backward: backwardReference)
                }
            }
            first = false
            address += increment
            guard address < macroblocks else { throw DICOMCodecError.corruptedData("MPEG-2 macroblock beyond the picture") }

            let flags = try bits.code(typeTable, bits: typeBits)
            let intra = flags & MPEG2Tables.intra != 0, pattern = flags & MPEG2Tables.pattern != 0
            let forward = flags & MPEG2Tables.forward != 0, backward = flags & MPEG2Tables.backward != 0
            var motionType = 2
            if forward || backward, !framePredFrameDCT {
                motionType = bits.read(2)
                guard motionType != 0 else { throw DICOMCodecError.corruptedData("MPEG-2 frame_motion_type 0") }
                guard motionType != 3 else { throw DICOMCodecError.unsupportedImage("MPEG-2 dual-prime prediction is not decoded") }
            }
            var fieldDCT = false
            if !framePredFrameDCT, intra || pattern { fieldDCT = bits.read(1) == 1 }
            if flags & MPEG2Tables.quant != 0 { quantiserScale = MPEG2Tables.quantiserScales[qScaleType][bits.read(5)] }
            if intra, !concealmentMotionVectors { predictors = .zero }
            var vectors = motion.vectors, fields = motion.fields
            if forward || (intra && concealmentMotionVectors) {
                try motionVectors(&bits, direction: 0, type: intra ? 2 : motionType, predictors: &predictors, vectors: &vectors, fields: &fields)
            }
            if backward {
                try motionVectors(&bits, direction: 1, type: motionType, predictors: &predictors, vectors: &vectors, fields: &fields)
            }
            if intra, concealmentMotionVectors { bits.skip(1) }

            let x = (address % columns) * 16, y = (address / columns) * 16
            if intra {
                for index in 0..<6 {
                    try intraBlock(&bits, index: index, scale: quantiserScale, predictors: &dcPredictors)
                    put(picture, block: index, x: x, y: y, fieldDCT: fieldDCT, add: false)
                }
                motion = Motion()
            } else {
                dcPredictors = SIMD4(repeating: dcReset)
                if pictureType == 2, !forward {
                    // No motion compensation (7.6.3.5): the reference unmoved.
                    predictors = .zero
                    motion = Motion(forward: true)
                } else {
                    motion = Motion(forward: forward, backward: backward, type: motionType, vectors: vectors, fields: fields)
                }
                predict(picture, macroblock: address, columns: columns, motion: motion, forward: forwardReference,
                        backward: backwardReference)
                let blocks = pattern ? try bits.code(tables[Table.pattern.rawValue], bits: tableBits[Table.pattern.rawValue]) : 0
                for index in 0..<6 where blocks & (32 >> index) != 0 {
                    try nonIntraBlock(&bits, scale: quantiserScale)
                    put(picture, block: index, x: x, y: y, fieldDCT: fieldDCT, add: true)
                }
            }
            guard !bits.isOverrun else { throw DICOMCodecError.corruptedData("MPEG-2 slice cut short") }
        } while bits.peek(23) != 0
    }

    /// motion_vectors(s) (6.2.5.2) and the vectors they make (7.6.3.1).
    private func motionVectors(_ bits: inout MPEG2Bits, direction s: Int, type: Int, predictors: inout SIMD8<Int32>,
                               vectors: inout SIMD8<Int32>, fields: inout SIMD4<Int32>) throws {
        if type == 2 {
            for t in 0..<2 {
                let vector = try motionComponent(&bits, fCode: fCodes[2 * s + t], predictor: Int(predictors[2 * s + t]))
                vectors[2 * s + t] = Int32(vector)
                predictors[2 * s + t] = Int32(vector)
                predictors[4 + 2 * s + t] = Int32(vector)
            }
        } else {
            for r in 0..<2 {
                fields[2 * r + s] = Int32(bits.read(1))
                for t in 0..<2 {
                    let index = 4 * r + 2 * s + t
                    // A field vector of a frame picture: its vertical predictor and predictor in frame lines.
                    let predictor = t == 1 ? Int(predictors[index]) >> 1 : Int(predictors[index])
                    let vector = try motionComponent(&bits, fCode: fCodes[2 * s + t], predictor: predictor)
                    vectors[index] = Int32(vector)
                    predictors[index] = Int32(t == 1 ? vector * 2 : vector)
                }
            }
        }
    }

    /// motion_code, motion_residual and the vector of a component (7.6.3.1).
    private func motionComponent(_ bits: inout MPEG2Bits, fCode: Int, predictor: Int) throws -> Int {
        guard (1...9).contains(fCode) else { throw DICOMCodecError.corruptedData("MPEG-2 f_code \(fCode)") }
        var code = try bits.code(tables[Table.motion.rawValue], bits: tableBits[Table.motion.rawValue])
        if code != 0, bits.read(1) == 1 { code = -code }
        let size = fCode - 1
        var delta = code
        if size > 0, code != 0 {
            let residual = bits.read(size)
            delta = ((abs(code) - 1) << size) + residual + 1
            if code < 0 { delta = -delta }
        }
        let f = 1 << size
        var vector = predictor + delta
        if vector < -16 * f { vector += 32 * f } else if vector > 16 * f - 1 { vector -= 32 * f }
        return vector
    }

    // MARK: Blocks

    /// An intra block (7.2.1, 7.4): DC differential, then AC coefficients, dequantised in natural order.
    private func intraBlock(_ bits: inout MPEG2Bits, index: Int, scale: Int, predictors: inout SIMD4<Int32>) throws {
        let component = index < 4 ? 0 : index - 3
        let table = component == 0 ? Table.dcLuma : Table.dcChroma
        let size = try bits.code(tables[table.rawValue], bits: tableBits[table.rawValue])
        var differential = 0
        if size > 0 {
            differential = bits.read(size)
            if differential < 1 << (size - 1) { differential += 1 - (1 << size) }
        }
        predictors[component] &+= Int32(differential)
        let dc = Int(predictors[component]) << (3 - intraDCPrecision)
        var sum = dc
        block[0] = Int32(dc)
        let coefficients = intraVLCFormat == 1 ? Table.coefficientsOne : Table.coefficientsZero
        sum += try coefficientsAC(&bits, table: coefficients, start: 1, scale: scale, matrix: matrices, intra: true)
        mismatch(sum)
    }

    /// A non-intra block: its coefficients from the first, by Table B-14.
    private func nonIntraBlock(_ bits: inout MPEG2Bits, scale: Int) throws {
        let sum = try coefficientsAC(&bits, table: .coefficientsZero, start: 0, scale: scale, matrix: matrices + 64, intra: false)
        mismatch(sum)
    }

    /// The coefficients of a block until its end of block, dequantised and saturated (7.4.2); their sum.
    @inline(__always)
    private func coefficientsAC(_ bits: inout MPEG2Bits, table: Table, start: Int, scale: Int, matrix: UnsafeMutablePointer<Int32>,
                                intra: Bool) throws -> Int {
        let lookup = tables[table.rawValue], lookupBits = tableBits[table.rawValue]
        let scan = alternateScan == 1 ? Self.alternate : Self.zigzag
        var position = start
        var sum = 0
        while true {
            var run: Int, level: Int
            if position == 0, bits.peek(1) == 1 {
                // The first coefficient of a non-intra block: "1s" is run 0, level 1.
                bits.skip(1)
                run = 0
                level = bits.read(1) == 1 ? -1 : 1
            } else {
                let code = try bits.code(lookup, bits: lookupBits)
                if code == MPEG2Tables.endOfBlock { break }
                if code == MPEG2Tables.escape {
                    run = bits.read(6)
                    level = bits.read(12)
                    if level >= 2048 { level -= 4096 }
                } else {
                    run = code >> 8
                    level = code & 0xFF
                    if bits.read(1) == 1 { level = -level }
                }
            }
            position += run
            guard position < 64, !bits.isOverrun else { throw DICOMCodecError.corruptedData("MPEG-2 block beyond 64 coefficients") }
            let place = scan[position]
            let weight = Int(matrix[place])
            var value = intra ? (2 * level * weight * scale) / 32 : ((2 * level + (level > 0 ? 1 : -1)) * weight * scale) / 32
            value = min(2047, max(-2048, value))
            block[place] = Int32(value)
            sum += value
            position += 1
        }
        return sum
    }

    private static let zigzag: UnsafeMutablePointer<Int> = {
        let scan = UnsafeMutablePointer<Int>.allocate(capacity: 64)
        scan.initialize(from: MPEG2Tables.scans[0], count: 64)
        return scan
    }()
    private static let alternate: UnsafeMutablePointer<Int> = {
        let scan = UnsafeMutablePointer<Int>.allocate(capacity: 64)
        scan.initialize(from: MPEG2Tables.scans[1], count: 64)
        return scan
    }()

    /// Mismatch control (7.4.4): an even sum makes the last coefficient odd.
    @inline(__always) private func mismatch(_ sum: Int) {
        if sum & 1 == 0 { block[63] ^= 1 }
    }

    /// The inverse DCT of the block (7.5), separable, then the samples
    /// written or added to the prediction; the block cleared.
    private func put(_ picture: MPEG2Picture, block index: Int, x: Int, y: Int, fieldDCT: Bool, add: Bool) {
        // Rows: T[v] = Σu F[v][u] × basis[u].
        for v in 0..<8 {
            var row = SIMD8<Float>()
            let coefficients = block + v * 8
            for u in 0..<8 where coefficients[u] != 0 {
                row += Float(coefficients[u]) * basis[u]
            }
            rows[v] = row
        }
        block.update(repeating: 0, count: 64)
        let destination: UnsafeMutablePointer<UInt8>, stride: Int
        if index < 4 {
            let left = x + (index & 1) * 8
            if fieldDCT {
                destination = picture.luma + (y + (index >> 1)) * picture.stride + left
                stride = picture.stride * 2
            } else {
                destination = picture.luma + (y + (index >> 1) * 8) * picture.stride + left
                stride = picture.stride
            }
        } else {
            stride = picture.stride / 2
            destination = (index == 4 ? picture.blue : picture.red) + (y / 2) * stride + x / 2
        }
        // Columns: f[y] = Σv basis[v][y] × T[v].
        for line in 0..<8 {
            var samples = SIMD8<Float>()
            for v in 0..<8 { samples += basisScalars[v * 8 + line] * rows[v] }
            let values = SIMD8<Int32>(samples.rounded(.toNearestOrAwayFromZero))
            let out = destination + line * stride
            if add {
                let residual = values.clamped(lowerBound: SIMD8(repeating: -256), upperBound: SIMD8(repeating: 255))
                for column in 0..<8 { out[column] = UInt8(clamping: Int32(out[column]) + residual[column]) }
            } else {
                for column in 0..<8 { out[column] = UInt8(clamping: values[column]) }
            }
        }
    }

    // MARK: Prediction

    /// The prediction of a macroblock of a frame picture (7.6): forward,
    /// backward or both averaged, by frame or by field.
    private func predict(_ picture: MPEG2Picture, macroblock: Int, columns: Int, motion: Motion, forward: MPEG2Picture?,
                         backward: MPEG2Picture?) {
        let x = (macroblock % columns) * 16, y = (macroblock / columns) * 16
        var averages = false
        for (s, reference) in [(0, forward), (1, backward)] {
            guard s == 0 ? motion.forward : motion.backward, let reference else { continue }
            if motion.type == 2 {
                Self.compensate(reference, into: picture, x: x, y: y, field: nil, vector: (Int(motion.vectors[2 * s]), Int(motion.vectors[2 * s + 1])),
                                average: averages)
            } else {
                for r in 0..<2 {
                    let index = 4 * r + 2 * s
                    Self.compensate(reference, into: picture, x: x, y: y, field: (r, Int(motion.fields[2 * r + s])),
                                    vector: (Int(motion.vectors[index]), Int(motion.vectors[index + 1])), average: averages)
                }
            }
            averages = true
        }
    }

    /// The prediction of the luma and chroma of a macroblock from a
    /// reference, or of the lines of one parity from a field of it.
    private static func compensate(_ reference: MPEG2Picture, into picture: MPEG2Picture, x: Int, y: Int, field: (parity: Int, select: Int)?,
                                   vector: (x: Int, y: Int), average: Bool) {
        let stride = picture.stride, chromaStride = stride / 2
        let lines = field == nil ? 1 : 2
        let parity = field?.parity ?? 0, select = field?.select ?? 0
        let height = picture.rows / lines
        let top = field == nil ? y : y / 2
        let size = field == nil ? 16 : 8
        // Luma.
        mc(reference.luma + select * stride, stride: stride * lines, width: stride, height: height,
           x: x + (vector.x >> 1), y: top + (vector.y >> 1), halfX: vector.x & 1, halfY: vector.y & 1, width: 16, height: size,
           into: picture.luma + (y + parity) * stride + x, stride: stride * lines, average: average)
        // Chroma (7.6.3.7): the vector halved toward zero.
        let chroma = (x: vector.x / 2, y: vector.y / 2)
        for (source, destination) in [(reference.blue, picture.blue), (reference.red, picture.red)] {
            mc(source + select * chromaStride, stride: chromaStride * lines, width: chromaStride, height: height / 2,
               x: x / 2 + (chroma.x >> 1), y: top / 2 + (chroma.y >> 1), halfX: chroma.x & 1, halfY: chroma.y & 1, width: 8,
               height: size / 2, into: destination + (y / 2 + parity) * chromaStride + x / 2, stride: chromaStride * lines,
               average: average)
        }
    }

    /// A block predicted at half sample (7.6.4), averaged with what is there when `average`.
    @inline(__always)
    private static func mc(_ source: UnsafeMutablePointer<UInt8>, stride: Int, width: Int, height: Int, x: Int, y: Int, halfX: Int, halfY: Int,
                           width w: Int, height h: Int, into destination: UnsafeMutablePointer<UInt8>, stride outStride: Int,
                           average: Bool) {
        let inside = x >= 0 && y >= 0 && x + w + halfX <= width && y + h + halfY <= height
        @inline(__always) func sample(_ column: Int, _ line: Int) -> Int {
            if inside { return Int(source[line * stride + column]) }
            return Int(source[min(height - 1, max(0, line)) * stride + min(width - 1, max(0, column))])
        }
        for line in 0..<h {
            let out = destination + line * outStride
            for column in 0..<w {
                let sx = x + column, sy = y + line
                let value: Int
                switch (halfX, halfY) {
                case (0, 0): value = sample(sx, sy)
                case (1, 0): value = (sample(sx, sy) + sample(sx + 1, sy) + 1) >> 1
                case (0, 1): value = (sample(sx, sy) + sample(sx, sy + 1) + 1) >> 1
                default: value = (sample(sx, sy) + sample(sx + 1, sy) + sample(sx, sy + 1) + sample(sx + 1, sy + 1) + 2) >> 2
                }
                out[column] = UInt8(truncatingIfNeeded: average ? (Int(out[column]) + value + 1) >> 1 : value)
            }
        }
    }
}
