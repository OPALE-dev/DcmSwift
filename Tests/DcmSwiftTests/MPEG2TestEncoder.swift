import Foundation
@testable import DcmSwift

/// A minimal MPEG-2 video encoder (ISO/IEC 13818-2 Main Profile, frame
/// pictures, 4:2:0) for the tests of the decoder: it writes I, P and B
/// pictures whose macroblock modes follow a fixed pattern, so that every
/// kind of macroblock appears, and keeps its own reconstruction, made by a
/// direct inverse DCT in double precision and its own motion compensation,
/// for the decoder's pictures to be compared with.
struct MPEG2TestEncoder {
    /// A picture: its three planes, luma of `width` × `height`.
    struct Planes: Equatable {
        var luma: [Int], blue: [Int], red: [Int]
        let width: Int, height: Int

        init(width: Int, height: Int, luma: (Int, Int) -> Int, blue: (Int, Int) -> Int, red: (Int, Int) -> Int) {
            self.width = width
            self.height = height
            self.luma = (0..<(width * height)).map { luma($0 % width, $0 / width) }
            self.blue = (0..<(width * height / 4)).map { blue($0 % (width / 2), $0 / (width / 2)) }
            self.red = (0..<(width * height / 4)).map { red($0 % (width / 2), $0 / (width / 2)) }
        }

        func plane(_ component: Int) -> [Int] { component == 0 ? luma : component == 1 ? blue : red }
        mutating func set(_ component: Int, _ index: Int, _ value: Int) {
            switch component {
            case 0: luma[index] = value
            case 1: blue[index] = value
            default: red[index] = value
            }
        }
    }

    struct Options {
        var intraVLCFormat = 0
        var alternateScan = 0
        var qScaleType = 0
        var quantiserCode = 4
        var intraDCPrecision = 0
        var customIntraMatrix = false
        var customNonIntraMatrix = false
        /// progressive_sequence 0 and frame_pred_frame_dct 0: field DCT and field prediction in some macroblocks.
        var interlaced = false
        var matrixCoefficients: Int?
    }

    let width: Int, height: Int
    let options: Options
    private var out = BitWriter()
    private var intraMatrix = MPEG2Tables.defaultIntraMatrix
    private var nonIntraMatrix = [Int](repeating: 16, count: 64)
    /// The reconstruction of the pictures, by display index.
    private(set) var reconstructed: [Int: Planes] = [:]
    private(set) var macroblockKinds = Set<String>()

    init(width: Int, height: Int, options: Options = Options()) {
        self.width = width
        self.height = height
        self.options = options
        if options.customIntraMatrix { intraMatrix = (0..<64).map { 8 + ($0 % 8) * 3 + ($0 / 8) * 2 } }
        if options.customNonIntraMatrix { nonIntraMatrix = (0..<64).map { 16 + ($0 % 8) + ($0 / 8) } }
    }

    // MARK: Bits

    struct BitWriter {
        var bytes: [UInt8] = []
        var count = 0
        mutating func put(_ value: Int, _ bits: Int) {
            for shift in stride(from: bits - 1, through: 0, by: -1) {
                if count % 8 == 0 { bytes.append(0) }
                if value >> shift & 1 == 1 { bytes[bytes.count - 1] |= UInt8(0x80 >> (count % 8)) }
                count += 1
            }
        }
        mutating func put(_ code: String) { for bit in code { put(bit == "1" ? 1 : 0, 1) } }
        mutating func align() { while count % 8 != 0 { put(0, 1) } }
        mutating func startCode(_ value: Int) {
            align()
            put(0x0000_01, 24)
            put(value, 8)
        }
    }

    private static func codes(_ table: [(String, Int)]) -> [Int: String] {
        Dictionary(table.map { ($0.1, $0.0) }, uniquingKeysWith: { first, _ in first })
    }
    private static let addressCodes = codes(MPEG2Tables.addressIncrement)
    private static let typeCodes = [codes(MPEG2Tables.typesI), codes(MPEG2Tables.typesP), codes(MPEG2Tables.typesB)]
    private static let patternCodes = codes(MPEG2Tables.codedBlockPattern)
    private static let motionCodes = codes(MPEG2Tables.motionCode)
    private static let dcCodes = [codes(MPEG2Tables.dcSizeLuma), codes(MPEG2Tables.dcSizeChroma)]
    private static let coefficientCodes = [codes(MPEG2Tables.coefficientsZero), codes(MPEG2Tables.coefficientsOne)]

    // MARK: Stream

    /// The stream of pictures given in display order, coded in the order
    /// and with the types given ("I", "P", "B"), a GOP header before each I.
    mutating func encode(_ pictures: [Planes], order: [(display: Int, type: Character)], motion: (Int) -> (x: Int, y: Int)) -> [UInt8] {
        sequenceHeader()
        var olderAnchor: Int?, latestAnchor: Int?
        for (display, type) in order {
            if type == "I" {
                out.startCode(0xB8)
                out.put(0, 1); out.put(0, 5); out.put(0, 6); out.put(1, 1); out.put(0, 6); out.put(display % 64, 6)
                out.put(display == 0 ? 1 : 0, 1); out.put(0, 1)
            }
            let pictureType = type == "I" ? 1 : type == "P" ? 2 : 3
            let forward = pictureType == 2 ? latestAnchor : pictureType == 3 ? olderAnchor : nil
            let backward = pictureType == 3 ? latestAnchor : nil
            picture(pictures[display], display: display, type: pictureType,
                    forward: forward.map { (reconstructed[$0]!, motion(display - $0)) },
                    backward: backward.map { (reconstructed[$0]!, motion(display - $0)) })
            if pictureType != 3 {
                olderAnchor = latestAnchor
                latestAnchor = display
            }
        }
        out.startCode(0xB7)
        return out.bytes
    }

    private mutating func sequenceHeader() {
        out.startCode(0xB3)
        out.put(width, 12); out.put(height, 12); out.put(1, 4); out.put(3, 4)
        out.put(0x3FFFF, 18); out.put(1, 1); out.put(112, 10); out.put(0, 1)
        out.put(options.customIntraMatrix ? 1 : 0, 1)
        if options.customIntraMatrix { for index in 0..<64 { out.put(intraMatrix[MPEG2Tables.scans[0][index]], 8) } }
        out.put(options.customNonIntraMatrix ? 1 : 0, 1)
        if options.customNonIntraMatrix { for index in 0..<64 { out.put(nonIntraMatrix[MPEG2Tables.scans[0][index]], 8) } }
        out.startCode(0xB5)
        out.put(1, 4); out.put(0x48, 8); out.put(options.interlaced ? 0 : 1, 1); out.put(1, 2); out.put(0, 2); out.put(0, 2)
        out.put(0, 12); out.put(1, 1); out.put(0, 8); out.put(0, 1); out.put(0, 2); out.put(0, 5)
        if let matrix = options.matrixCoefficients {
            out.startCode(0xB5)
            out.put(2, 4); out.put(5, 3); out.put(1, 1); out.put(1, 8); out.put(1, 8); out.put(matrix, 8)
            out.put(width, 14); out.put(1, 1); out.put(height, 14)
        }
    }

    static let fCode = 3

    // MARK: Pictures

    private struct Motion: Equatable {
        var forward = false, backward = false
        var field = false
        /// [s]: frame vector, or [s][r] field vectors (vertical in field lines) with their field select.
        var vectors: [[(x: Int, y: Int, select: Int)]] = [[], []]
        static func == (a: Motion, b: Motion) -> Bool {
            a.forward == b.forward && a.backward == b.backward && a.field == b.field
                && a.vectors.map { $0.map { [$0.x, $0.y, $0.select] } } == b.vectors.map { $0.map { [$0.x, $0.y, $0.select] } }
        }
    }

    private mutating func picture(_ source: Planes, display: Int, type: Int, forward: (Planes, (x: Int, y: Int))?,
                                  backward: (Planes, (x: Int, y: Int))?) {
        out.startCode(0x00)
        out.put(display % 1024, 10); out.put(type, 3); out.put(0xFFFF, 16)
        if type >= 2 { out.put(0, 1); out.put(7, 3) }
        if type == 3 { out.put(0, 1); out.put(7, 3) }
        out.put(0, 1)
        out.startCode(0xB5)
        out.put(8, 4)
        for s in 0..<2 {
            let used = (s == 0 && type >= 2) || (s == 1 && type == 3)
            out.put(used ? Self.fCode : 15, 4); out.put(used ? Self.fCode : 15, 4)
        }
        out.put(options.intraDCPrecision, 2); out.put(3, 2); out.put(1, 1); out.put(options.interlaced ? 0 : 1, 1); out.put(0, 1)
        out.put(options.qScaleType, 1); out.put(options.intraVLCFormat, 1); out.put(options.alternateScan, 1); out.put(0, 1)
        out.put(options.interlaced ? 0 : 1, 1); out.put(options.interlaced ? 0 : 1, 1); out.put(0, 1)

        var picture = source
        let columns = width / 16, rows = height / 16
        let dcReset = 1 << (7 + options.intraDCPrecision)
        for row in 0..<rows {
            out.startCode(row + 1)
            var scaleCode = options.quantiserCode
            out.put(scaleCode, 5); out.put(0, 1)
            var dcPredictors = [dcReset, dcReset, dcReset]
            var predictors = [[0, 0], [0, 0], [0, 0], [0, 0]]  // [r * 2 + s][t]
            var previous: Motion?
            var previousIntra = true
            var pendingSkips = 0
            for column in 0..<columns {
                let index = row * columns + column
                let x = column * 16, y = row * 16
                let kind = Self.kind(type: type, index: index, column: column, columns: columns, previousIntra: previousIntra)
                // The motion of the macroblock.
                var motion = Motion()
                let fieldMotion = options.interlaced && index % 3 == 1
                for (s, reference) in [(0, forward), (1, backward)] {
                    guard let (planes, global) = reference, kind.directions.contains(s) else { continue }
                    if s == 0 { motion.forward = true } else { motion.backward = true }
                    _ = planes
                    let jitter = (index % 5) - 2
                    if fieldMotion {
                        motion.field = true
                        motion.vectors[s] = (0..<2).map { r in
                            let select = (index + r + s) % 2
                            var vector = (x: global.x + jitter, y: global.y / 2 + r - select + (index % 3) - 1, select: select)
                            if !Self.inside(x: x, y: y / 2, width: 16, height: 8, vector: (vector.x, vector.y), planeWidth: width,
                                            planeHeight: height / 2) {
                                vector = (0, 0, r)
                            }
                            return vector
                        }
                    } else {
                        var vector = (x: global.x + jitter, y: global.y - jitter, select: 0)
                        if !Self.inside(x: x, y: y, width: 16, height: 16, vector: (vector.x, vector.y), planeWidth: width, planeHeight: height) {
                            vector = (0, 0, 0)
                        }
                        motion.vectors[s] = [vector]
                    }
                }
                if kind.name == "skip" {
                    // Skipped: P unmoved from its reference, B as the macroblock before.
                    if type == 2 {
                        motion = Motion(forward: true, field: false, vectors: [[(0, 0, 0)], []])
                        predictors = [[0, 0], [0, 0], [0, 0], [0, 0]]
                    } else {
                        motion = previous!
                    }
                    dcPredictors = [dcReset, dcReset, dcReset]
                    let prediction = Self.predict(motion, x: x, y: y, forward: forward?.0, backward: backward?.0)
                    for component in 0..<3 { Self.place(prediction[component], in: &picture, component: component, x: x, y: y) }
                    pendingSkips += 1
                    macroblockKinds.insert("\(type)-skip")
                    previous = motion
                    continue
                }
                macroblockAddressIncrement(pendingSkips + 1)
                pendingSkips = 0
                let quant = kind.quant
                if quant { scaleCode = scaleCode == options.quantiserCode ? options.quantiserCode + 3 : options.quantiserCode }
                let scale = MPEG2Tables.quantiserScales[options.qScaleType][scaleCode]
                let intra = kind.name == "intra"
                let fieldDCT = options.interlaced && index % 2 == 1
                var flags = intra ? MPEG2Tables.intra : 0
                if motion.forward { flags |= MPEG2Tables.forward }
                if motion.backward { flags |= MPEG2Tables.backward }
                if quant { flags |= MPEG2Tables.quant }
                macroblockKinds.insert("\(type)-\(kind.name)\(quant ? "-q" : "")\(motion.field ? "-field" : "")\(fieldDCT ? "-fielddct" : "")")

                if intra {
                    out.put(Self.typeCodes[type - 1][flags]!)
                    if options.interlaced { out.put(fieldDCT ? 1 : 0, 1) }
                    if quant { out.put(scaleCode, 5) }
                    predictors = [[0, 0], [0, 0], [0, 0], [0, 0]]
                    for block in 0..<6 {
                        let samples = Self.blockSamples(source, block: block, x: x, y: y, fieldDCT: fieldDCT)
                        let coefficients = Self.forwardDCT(samples)
                        let component = block < 4 ? 0 : block - 3
                        let quantised = intraQuantise(coefficients, scale: scale)
                        // DC.
                        let differential = quantised[0] - dcPredictors[component]
                        dcPredictors[component] = quantised[0]
                        let size = differential == 0 ? 0 : Int.bitWidth - abs(differential).leadingZeroBitCount
                        out.put(Self.dcCodes[component == 0 ? 0 : 1][size]!)
                        if size > 0 { out.put(differential > 0 ? differential : differential + (1 << size) - 1, size) }
                        writeCoefficients(quantised, from: 1, table: options.intraVLCFormat)
                        let reconstructedBlock = Self.inverseDCT(intraDequantise(quantised, scale: scale)).map { min(255, max(0, $0)) }
                        Self.putBlock(reconstructedBlock, in: &picture, block: block, x: x, y: y, fieldDCT: fieldDCT)
                    }
                    previousIntra = true
                    previous = nil
                    continue
                }
                previousIntra = false
                dcPredictors = [dcReset, dcReset, dcReset]
                let noMotion = type == 2 && kind.name == "nomc"
                if noMotion { motion = Motion(forward: true, field: false, vectors: [[(0, 0, 0)], []]) }
                let prediction = Self.predict(motion, x: x, y: y, forward: forward?.0, backward: backward?.0)
                // Residuals of the blocks that are coded.
                var blocks: [[Int]] = []
                var pattern = 0
                for block in 0..<6 {
                    let component = block < 4 ? 0 : block - 3
                    let original = Self.blockSamples(source, block: block, x: x, y: y, fieldDCT: fieldDCT)
                    let predicted = Self.blockOf(prediction[component], block: block, fieldDCT: fieldDCT)
                    let quantised = nonIntraQuantise(Self.forwardDCT(zip(original, predicted).map { $0 - $1 }), scale: scale)
                    blocks.append(quantised)
                    if kind.coded, quantised.contains(where: { $0 != 0 }) { pattern |= 32 >> block }
                }
                if !kind.coded { pattern = 0 }
                let hasPattern = pattern != 0
                if hasPattern { flags |= MPEG2Tables.pattern }
                if !hasPattern, quant {
                    // A quantiser change needs a coded pattern: the scale is kept.
                    flags &= ~MPEG2Tables.quant
                    scaleCode = scaleCode == options.quantiserCode ? options.quantiserCode + 3 : options.quantiserCode
                }
                if noMotion, !hasPattern {
                    // No motion compensation without a pattern does not exist: coded as forward with a zero vector.
                    flags |= MPEG2Tables.forward
                }
                let isForwardCoded = flags & MPEG2Tables.forward != 0 && !(noMotion && hasPattern)
                if noMotion, hasPattern { flags &= ~MPEG2Tables.forward }
                out.put(Self.typeCodes[type - 1][flags]!)
                if options.interlaced, isForwardCoded || motion.backward { out.put(motion.field ? 1 : 2, 2) }
                if options.interlaced, hasPattern { out.put(fieldDCT ? 1 : 0, 1) }
                if flags & MPEG2Tables.quant != 0 { out.put(scaleCode, 5) }
                if noMotion, hasPattern { predictors = [[0, 0], [0, 0], [0, 0], [0, 0]] }
                for s in 0..<2 where (s == 0 && isForwardCoded) || (s == 1 && motion.backward) {
                    writeMotionVectors(motion, direction: s, predictors: &predictors)
                }
                if hasPattern { out.put(Self.patternCodes[pattern]!) }
                for block in 0..<6 {
                    let component = block < 4 ? 0 : block - 3
                    var samples = Self.blockOf(prediction[component], block: block, fieldDCT: fieldDCT)
                    if pattern & (32 >> block) != 0 {
                        writeCoefficients(blocks[block], from: 0, table: 0)
                        let residual = Self.inverseDCT(nonIntraDequantise(blocks[block], scale: scale)).map { min(255, max(-256, $0)) }
                        samples = zip(samples, residual).map { min(255, max(0, $0 + $1)) }
                    }
                    Self.putBlock(samples, in: &picture, block: block, x: x, y: y, fieldDCT: fieldDCT)
                }
                previous = noMotion ? Motion(forward: true, field: false, vectors: [[(0, 0, 0)], []]) : motion
            }
            precondition(pendingSkips == 0, "the last macroblock of a slice is not skipped")
        }
        reconstructed[display] = picture
    }

    /// The mode of a macroblock by its place: every kind appears; the first and last of a slice are never skipped.
    private static func kind(type: Int, index: Int, column: Int, columns: Int, previousIntra: Bool)
        -> (name: String, directions: [Int], coded: Bool, quant: Bool) {
        let quant = index % 7 == 3
        if type == 1 { return ("intra", [], true, quant) }
        let canSkip = column > 0 && column < columns - 1 && !(type == 3 && previousIntra)
        if type == 2 {
            switch index % 6 {
            case 0: return ("mc", [0], true, quant)
            case 1: return canSkip ? ("skip", [0], false, false) : ("mc", [0], true, false)
            case 2: return ("nomc", [0], true, quant)
            case 3: return ("intra", [], true, quant)
            case 4: return ("mc-notcoded", [0], false, false)
            default: return ("mc", [0], true, quant)
            }
        }
        switch index % 7 {
        case 0: return ("interpolated", [0, 1], true, quant)
        case 1: return ("forward", [0], true, quant)
        case 2: return canSkip ? ("skip", [0], false, false) : ("backward", [1], true, quant)
        case 3: return ("backward", [1], true, quant)
        case 4: return ("interpolated-notcoded", [0, 1], false, false)
        case 5: return ("intra", [], true, quant)
        default: return ("backward-notcoded", [1], false, false)
        }
    }

    private static func inside(x: Int, y: Int, width: Int, height: Int, vector: (Int, Int), planeWidth: Int, planeHeight: Int) -> Bool {
        let left = x + (vector.0 >> 1), top = y + (vector.1 >> 1)
        return left >= 0 && top >= 0 && left + width + (vector.0 & 1) <= planeWidth && top + height + (vector.1 & 1) <= planeHeight
    }

    // MARK: Syntax

    private mutating func macroblockAddressIncrement(_ increment: Int) {
        var left = increment
        while left > 33 {
            out.put("00000001000")
            left -= 33
        }
        out.put(Self.addressCodes[left]!)
    }

    private mutating func writeMotionVectors(_ motion: Motion, direction s: Int, predictors: inout [[Int]]) {
        if !motion.field {
            let vector = motion.vectors[s][0]
            for (t, value) in [vector.x, vector.y].enumerated() {
                writeMotionComponent(value - predictors[s][t])
                predictors[s][t] = value
                predictors[2 + s][t] = value
            }
        } else {
            for r in 0..<2 {
                let vector = motion.vectors[s][r]
                out.put(vector.select, 1)
                writeMotionComponent(vector.x - predictors[r * 2 + s][0])
                predictors[r * 2 + s][0] = vector.x
                writeMotionComponent(vector.y - (predictors[r * 2 + s][1] >> 1))
                predictors[r * 2 + s][1] = vector.y * 2
            }
        }
    }

    /// motion_code and motion_residual of a difference (7.6.3.1 inverted).
    private mutating func writeMotionComponent(_ difference: Int) {
        let size = Self.fCode - 1, f = 1 << size
        var delta = difference
        if delta < -16 * f { delta += 32 * f } else if delta > 16 * f - 1 { delta -= 32 * f }
        if delta == 0 {
            out.put("1")
            return
        }
        let magnitude = abs(delta)
        let code = ((magnitude - 1) >> size) + 1
        out.put(Self.motionCodes[code]!)
        out.put(delta < 0 ? 1 : 0, 1)
        out.put((magnitude - 1) & (f - 1), size)
    }

    private mutating func writeCoefficients(_ quantised: [Int], from start: Int, table: Int) {
        let scan = MPEG2Tables.scans[options.alternateScan]
        var run = 0
        var first = start == 0
        for position in start..<64 {
            let level = quantised[scan[position]]
            if level == 0 {
                run += 1
                continue
            }
            if first, run == 0, abs(level) == 1 {
                out.put(1, 1)
                out.put(level < 0 ? 1 : 0, 1)
            } else if let code = Self.coefficientCodes[table][MPEG2Tables.coefficient(run, abs(level))] {
                out.put(code)
                out.put(level < 0 ? 1 : 0, 1)
            } else {
                out.put("000001")
                out.put(run, 6)
                out.put(level & 0xFFF, 12)
            }
            first = false
            run = 0
        }
        out.put(Self.coefficientCodes[table][MPEG2Tables.endOfBlock]!)
    }

    // MARK: Quantisation

    private func intraQuantise(_ coefficients: [Double], scale: Int) -> [Int] {
        let multiplier = 8 >> options.intraDCPrecision
        var quantised = [Int](repeating: 0, count: 64)
        quantised[0] = min((1 << (8 + options.intraDCPrecision)) - 1, max(0, Int((coefficients[0] / Double(multiplier)).rounded())))
        for index in 1..<64 {
            let value = Int((coefficients[index] * 16 / Double(intraMatrix[index] * scale)).rounded())
            quantised[index] = min(2047, max(-2047, value))
        }
        return quantised
    }

    private func intraDequantise(_ quantised: [Int], scale: Int) -> [Int] {
        var values = [Int](repeating: 0, count: 64)
        values[0] = quantised[0] * (8 >> options.intraDCPrecision)
        for index in 1..<64 { values[index] = min(2047, max(-2048, (2 * quantised[index] * intraMatrix[index] * scale) / 32)) }
        return Self.mismatch(values)
    }

    private func nonIntraQuantise(_ coefficients: [Double], scale: Int) -> [Int] {
        (0..<64).map { index in
            min(2047, max(-2047, Int(coefficients[index] * 16 / Double(nonIntraMatrix[index] * scale))))
        }
    }

    private func nonIntraDequantise(_ quantised: [Int], scale: Int) -> [Int] {
        Self.mismatch((0..<64).map { index in
            let level = quantised[index]
            guard level != 0 else { return 0 }
            return min(2047, max(-2048, ((2 * level + (level > 0 ? 1 : -1)) * nonIntraMatrix[index] * scale) / 32))
        })
    }

    private static func mismatch(_ values: [Int]) -> [Int] {
        var values = values
        if values.reduce(0, +) & 1 == 0 { values[63] += values[63] & 1 == 1 ? -1 : 1 }
        return values
    }

    // MARK: Transforms

    private static func c(_ u: Int) -> Double { u == 0 ? 1 / 2.0.squareRoot() : 1 }
    /// cos((2x + 1)uπ / 16) at 8x + u.
    private static let cosines: [Double] = (0..<64).map { index -> Double in
        let x = index / 8, u = index % 8
        let angle = Double((2 * x + 1) * u) * Double.pi / 16
        return cos(angle)
    }

    static func forwardDCT(_ samples: [Int]) -> [Double] {
        var coefficients = [Double](repeating: 0, count: 64)
        for v in 0..<8 {
            for u in 0..<8 {
                var sum = 0.0
                for y in 0..<8 {
                    for x in 0..<8 { sum += Double(samples[y * 8 + x]) * cosines[x * 8 + u] * cosines[y * 8 + v] }
                }
                coefficients[v * 8 + u] = c(u) * c(v) / 4 * sum
            }
        }
        return coefficients
    }

    /// The inverse DCT of A.1, in double precision, rounded to nearest.
    static func inverseDCT(_ coefficients: [Int]) -> [Int] {
        var samples = [Int](repeating: 0, count: 64)
        for y in 0..<8 {
            for x in 0..<8 {
                var sum = 0.0
                for v in 0..<8 {
                    for u in 0..<8 where coefficients[v * 8 + u] != 0 {
                        sum += c(u) * c(v) * Double(coefficients[v * 8 + u]) * cosines[x * 8 + u] * cosines[y * 8 + v]
                    }
                }
                samples[y * 8 + x] = Int((sum / 4).rounded())
            }
        }
        return samples
    }

    // MARK: Blocks and prediction

    /// The 8 × 8 samples of a block of a macroblock, frame or field organised for luma.
    private static func blockSamples(_ planes: Planes, block: Int, x: Int, y: Int, fieldDCT: Bool) -> [Int] {
        let component = block < 4 ? 0 : block - 3
        let plane = planes.plane(component)
        let width = component == 0 ? planes.width : planes.width / 2
        return (0..<64).map { index in
            let (column, line) = position(index: index, block: block, x: x, y: y, fieldDCT: fieldDCT)
            return plane[line * width + column]
        }
    }

    private static func position(index: Int, block: Int, x: Int, y: Int, fieldDCT: Bool) -> (Int, Int) {
        let row = index / 8, column = index % 8
        if block >= 4 { return (x / 2 + column, y / 2 + row) }
        let left = x + (block & 1) * 8
        return fieldDCT ? (left + column, y + (block >> 1) + 2 * row) : (left + column, y + (block >> 1) * 8 + row)
    }

    private static func putBlock(_ samples: [Int], in planes: inout Planes, block: Int, x: Int, y: Int, fieldDCT: Bool) {
        let component = block < 4 ? 0 : block - 3
        let width = component == 0 ? planes.width : planes.width / 2
        for index in 0..<64 {
            let (column, line) = position(index: index, block: block, x: x, y: y, fieldDCT: fieldDCT)
            planes.set(component, line * width + column, samples[index])
        }
    }

    /// The block of a macroblock prediction (16 × 16 luma, 8 × 8 chroma, macroblock coordinates).
    private static func blockOf(_ prediction: [Int], block: Int, fieldDCT: Bool) -> [Int] {
        let size = block < 4 ? 16 : 8
        return (0..<64).map { index in
            let (column, line) = position(index: index, block: block, x: 0, y: 0, fieldDCT: fieldDCT)
            return prediction[line * size + column]
        }
    }

    /// The prediction of a macroblock: [luma 16 × 16, blue 8 × 8, red 8 × 8].
    private static func predict(_ motion: Motion, x: Int, y: Int, forward: Planes?, backward: Planes?) -> [[Int]] {
        var predictions: [[[Int]]] = []
        for (s, reference) in [(0, forward), (1, backward)] {
            guard s == 0 ? motion.forward : motion.backward, let reference else { continue }
            var prediction = [[Int]](repeating: [], count: 3)
            for component in 0..<3 {
                let size = component == 0 ? 16 : 8
                let width = component == 0 ? reference.width : reference.width / 2
                let height = component == 0 ? reference.height : reference.height / 2
                let plane = reference.plane(component)
                let left = component == 0 ? x : x / 2, top = component == 0 ? y : y / 2
                prediction[component] = (0..<(size * size)).map { index in
                    let column = index % size, line = index / size
                    if !motion.field {
                        var vector = (motion.vectors[s][0].x, motion.vectors[s][0].y)
                        if component > 0 { vector = (vector.0 / 2, vector.1 / 2) }
                        return halfSample(plane, width: width, lines: height, x: left + column, y: top + line, vector: vector, field: nil)
                    }
                    let parity = line % 2
                    let field = motion.vectors[s][parity]
                    var vector = (field.x, field.y)
                    if component > 0 { vector = (vector.0 / 2, vector.1 / 2) }
                    return halfSample(plane, width: width, lines: height, x: left + column, y: top / 2 + line / 2, vector: vector,
                                      field: field.select)
                }
            }
            predictions.append(prediction)
        }
        if predictions.count == 2 {
            return (0..<3).map { component in zip(predictions[0][component], predictions[1][component]).map { ($0 + $1 + 1) >> 1 } }
        }
        return predictions[0]
    }

    /// The sample of a plane, or of one of its fields, at a place moved by a vector in half samples.
    private static func halfSample(_ plane: [Int], width: Int, lines: Int, x: Int, y: Int, vector: (Int, Int), field: Int?) -> Int {
        func at(_ column: Int, _ line: Int) -> Int {
            let frameLine = field.map { line * 2 + $0 } ?? line
            precondition(column >= 0 && column < width && frameLine >= 0 && frameLine < lines, "vector out of the reference")
            return plane[frameLine * width + column]
        }
        let column = x + (vector.0 >> 1), line = y + (vector.1 >> 1)
        let a = at(column, line)
        switch (vector.0 & 1, vector.1 & 1) {
        case (0, 0): return a
        case (1, 0): return (a + at(column + 1, line) + 1) >> 1
        case (0, 1): return (a + at(column, line + 1) + 1) >> 1
        default: return (a + at(column + 1, line) + at(column, line + 1) + at(column + 1, line + 1) + 2) >> 2
        }
    }

    private static func place(_ prediction: [Int], in planes: inout Planes, component: Int, x: Int, y: Int) {
        let size = component == 0 ? 16 : 8
        let width = component == 0 ? planes.width : planes.width / 2
        let left = component == 0 ? x : x / 2, top = component == 0 ? y : y / 2
        for index in 0..<(size * size) {
            planes.set(component, (top + index / size) * width + left + index % size, prediction[index])
        }
    }
}
