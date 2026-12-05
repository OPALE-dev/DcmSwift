//
//  MPEG2Tables.swift
//  DcmSwift
//
//  The variable length codes, scans and matrices of ISO/IEC 13818-2
//  (Annex B, 7.3, 6.3.11, 7.4.2.2), written from the standard, and the
//  lookup tables built from them.
//

import Foundation

/// The tables of ISO/IEC 13818-2 a decoder or an encoder of MPEG-2 video needs.
enum MPEG2Tables {
    /// Table B-1: macroblock_address_increment, escape (+33) as 34.
    static let addressIncrement: [(String, Int)] = [
        ("1", 1), ("011", 2), ("010", 3), ("0011", 4), ("0010", 5), ("00011", 6), ("00010", 7),
        ("0000111", 8), ("0000110", 9), ("00001011", 10), ("00001010", 11), ("00001001", 12), ("00001000", 13),
        ("00000111", 14), ("00000110", 15), ("0000010111", 16), ("0000010110", 17), ("0000010101", 18),
        ("0000010100", 19), ("0000010011", 20), ("0000010010", 21), ("00000100011", 22), ("00000100010", 23),
        ("00000100001", 24), ("00000100000", 25), ("00000011111", 26), ("00000011110", 27), ("00000011101", 28),
        ("00000011100", 29), ("00000011011", 30), ("00000011010", 31), ("00000011001", 32), ("00000011000", 33),
        ("00000001000", 34),
    ]

    /// The flags of macroblock_type (Table 6-?): quant, forward, backward, pattern, intra.
    static let quant = 16, forward = 8, backward = 4, pattern = 2, intra = 1

    /// Table B-2: macroblock_type in I pictures.
    static let typesI: [(String, Int)] = [("1", intra), ("01", quant | intra)]
    /// Table B-3: macroblock_type in P pictures.
    static let typesP: [(String, Int)] = [
        ("1", forward | pattern), ("01", pattern), ("001", forward), ("00011", intra),
        ("00010", quant | forward | pattern), ("00001", quant | pattern), ("000001", quant | intra),
    ]
    /// Table B-4: macroblock_type in B pictures.
    static let typesB: [(String, Int)] = [
        ("10", forward | backward), ("11", forward | backward | pattern), ("010", backward), ("011", backward | pattern),
        ("0010", forward), ("0011", forward | pattern), ("00011", intra), ("00010", quant | forward | backward | pattern),
        ("000011", quant | forward | pattern), ("000010", quant | backward | pattern), ("000001", quant | intra),
    ]

    /// Table B-9: coded_block_pattern of 4:2:0.
    static let codedBlockPattern: [(String, Int)] = [
        ("111", 60), ("1101", 4), ("1100", 8), ("1011", 16), ("1010", 32), ("10011", 12), ("10010", 48), ("10001", 20),
        ("10000", 40), ("01111", 28), ("01110", 44), ("01101", 52), ("01100", 56), ("01011", 1), ("01010", 61),
        ("01001", 2), ("01000", 62), ("001111", 24), ("001110", 36), ("001101", 3), ("001100", 63), ("0010111", 5),
        ("0010110", 9), ("0010101", 17), ("0010100", 33), ("0010011", 6), ("0010010", 10), ("0010001", 18),
        ("0010000", 34), ("00011111", 7), ("00011110", 11), ("00011101", 19), ("00011100", 35), ("00011011", 13),
        ("00011010", 49), ("00011001", 21), ("00011000", 41), ("00010111", 14), ("00010110", 50), ("00010101", 22),
        ("00010100", 42), ("00010011", 15), ("00010010", 51), ("00010001", 23), ("00010000", 43), ("00001111", 25),
        ("00001110", 37), ("00001101", 26), ("00001100", 38), ("00001011", 29), ("00001010", 45), ("00001001", 53),
        ("00001000", 57), ("00000111", 30), ("00000110", 46), ("00000101", 54), ("00000100", 58), ("000000111", 31),
        ("000000110", 47), ("000000101", 55), ("000000100", 59), ("000000011", 27), ("000000010", 39), ("000000001", 0),
    ]

    /// Table B-10: motion_code, its magnitude; a sign bit follows all but 0 (1 negative).
    static let motionCode: [(String, Int)] = [
        ("1", 0), ("01", 1), ("001", 2), ("0001", 3), ("000011", 4), ("0000101", 5), ("0000100", 6), ("0000011", 7),
        ("000001011", 8), ("000001010", 9), ("000001001", 10), ("0000010001", 11), ("0000010000", 12),
        ("0000001111", 13), ("0000001110", 14), ("0000001101", 15), ("0000001100", 16),
    ]

    /// Table B-11: dmvector.
    static let dmVector: [(String, Int)] = [("0", 0), ("10", 1), ("11", -1)]

    /// Table B-12: dct_dc_size_luminance.
    static let dcSizeLuma: [(String, Int)] = [
        ("100", 0), ("00", 1), ("01", 2), ("101", 3), ("110", 4), ("1110", 5), ("11110", 6), ("111110", 7),
        ("1111110", 8), ("11111110", 9), ("111111110", 10), ("111111111", 11),
    ]
    /// Table B-13: dct_dc_size_chrominance.
    static let dcSizeChroma: [(String, Int)] = [
        ("00", 0), ("01", 1), ("10", 2), ("110", 3), ("1110", 4), ("11110", 5), ("111110", 6), ("1111110", 7),
        ("11111110", 8), ("111111110", 9), ("1111111110", 10), ("1111111111", 11),
    ]

    /// A DCT code: run and level, or end of block, or escape.
    static let endOfBlock = -1, escape = -2
    static func coefficient(_ run: Int, _ level: Int) -> Int { run << 8 | level }

    /// The codes of Table B-14 and B-15 from 14 bits on, the same in both, sign bit excluded.
    private static let longCoefficients: [(String, Int)] = [
        ("00000000011111", coefficient(0, 16)), ("00000000011110", coefficient(0, 17)), ("00000000011101", coefficient(0, 18)),
        ("00000000011100", coefficient(0, 19)), ("00000000011011", coefficient(0, 20)), ("00000000011010", coefficient(0, 21)),
        ("00000000011001", coefficient(0, 22)), ("00000000011000", coefficient(0, 23)), ("00000000010111", coefficient(0, 24)),
        ("00000000010110", coefficient(0, 25)), ("00000000010101", coefficient(0, 26)), ("00000000010100", coefficient(0, 27)),
        ("00000000010011", coefficient(0, 28)), ("00000000010010", coefficient(0, 29)), ("00000000010001", coefficient(0, 30)),
        ("00000000010000", coefficient(0, 31)),
        ("000000000011000", coefficient(0, 32)), ("000000000010111", coefficient(0, 33)), ("000000000010110", coefficient(0, 34)),
        ("000000000010101", coefficient(0, 35)), ("000000000010100", coefficient(0, 36)), ("000000000010011", coefficient(0, 37)),
        ("000000000010010", coefficient(0, 38)), ("000000000010001", coefficient(0, 39)), ("000000000010000", coefficient(0, 40)),
        ("000000000011111", coefficient(1, 8)), ("000000000011110", coefficient(1, 9)), ("000000000011101", coefficient(1, 10)),
        ("000000000011100", coefficient(1, 11)), ("000000000011011", coefficient(1, 12)), ("000000000011010", coefficient(1, 13)),
        ("000000000011001", coefficient(1, 14)),
        ("0000000000010011", coefficient(1, 15)), ("0000000000010010", coefficient(1, 16)), ("0000000000010001", coefficient(1, 17)),
        ("0000000000010000", coefficient(1, 18)), ("0000000000010100", coefficient(6, 3)), ("0000000000011010", coefficient(11, 2)),
        ("0000000000011001", coefficient(12, 2)), ("0000000000011000", coefficient(13, 2)), ("0000000000010111", coefficient(14, 2)),
        ("0000000000010110", coefficient(15, 2)), ("0000000000010101", coefficient(16, 2)), ("0000000000011111", coefficient(27, 1)),
        ("0000000000011110", coefficient(28, 1)), ("0000000000011101", coefficient(29, 1)), ("0000000000011100", coefficient(30, 1)),
        ("0000000000011011", coefficient(31, 1)),
    ]

    /// Table B-14: DCT coefficients table zero, the code "1s" of a first
    /// coefficient of a non-intra block excepted (11s here), sign bit excluded.
    static let coefficientsZero: [(String, Int)] = [
        ("10", endOfBlock), ("11", coefficient(0, 1)), ("011", coefficient(1, 1)), ("0100", coefficient(0, 2)),
        ("0101", coefficient(2, 1)), ("00101", coefficient(0, 3)), ("00111", coefficient(3, 1)), ("00110", coefficient(4, 1)),
        ("000110", coefficient(1, 2)), ("000111", coefficient(5, 1)), ("000101", coefficient(6, 1)), ("000100", coefficient(7, 1)),
        ("0000110", coefficient(0, 4)), ("0000100", coefficient(2, 2)), ("0000111", coefficient(8, 1)), ("0000101", coefficient(9, 1)),
        ("000001", escape),
        ("00100110", coefficient(0, 5)), ("00100001", coefficient(0, 6)), ("00100101", coefficient(1, 3)), ("00100100", coefficient(3, 2)),
        ("00100111", coefficient(10, 1)), ("00100011", coefficient(11, 1)), ("00100010", coefficient(12, 1)), ("00100000", coefficient(13, 1)),
        ("0000001010", coefficient(0, 7)), ("0000001100", coefficient(1, 4)), ("0000001011", coefficient(2, 3)),
        ("0000001111", coefficient(4, 2)), ("0000001001", coefficient(5, 2)), ("0000001110", coefficient(14, 1)),
        ("0000001101", coefficient(15, 1)), ("0000001000", coefficient(16, 1)),
        ("000000011101", coefficient(0, 8)), ("000000011000", coefficient(0, 9)), ("000000010011", coefficient(0, 10)),
        ("000000010000", coefficient(0, 11)), ("000000011011", coefficient(1, 5)), ("000000010100", coefficient(2, 4)),
        ("000000011100", coefficient(3, 3)), ("000000010010", coefficient(4, 3)), ("000000011110", coefficient(6, 2)),
        ("000000010101", coefficient(7, 2)), ("000000010001", coefficient(8, 2)), ("000000011111", coefficient(17, 1)),
        ("000000011010", coefficient(18, 1)), ("000000011001", coefficient(19, 1)), ("000000010111", coefficient(20, 1)),
        ("000000010110", coefficient(21, 1)),
        ("0000000011010", coefficient(0, 12)), ("0000000011001", coefficient(0, 13)), ("0000000011000", coefficient(0, 14)),
        ("0000000010111", coefficient(0, 15)), ("0000000010110", coefficient(1, 6)), ("0000000010101", coefficient(1, 7)),
        ("0000000010100", coefficient(2, 5)), ("0000000010011", coefficient(3, 4)), ("0000000010010", coefficient(5, 3)),
        ("0000000010001", coefficient(9, 2)), ("0000000010000", coefficient(10, 2)), ("0000000011111", coefficient(22, 1)),
        ("0000000011110", coefficient(23, 1)), ("0000000011101", coefficient(24, 1)), ("0000000011100", coefficient(25, 1)),
        ("0000000011011", coefficient(26, 1)),
    ] + longCoefficients

    /// Table B-15: DCT coefficients table one, of intra blocks when intra_vlc_format is 1, sign bit excluded.
    static let coefficientsOne: [(String, Int)] = [
        ("0110", endOfBlock), ("10", coefficient(0, 1)), ("010", coefficient(1, 1)), ("110", coefficient(0, 2)),
        ("00101", coefficient(2, 1)), ("0111", coefficient(0, 3)), ("00111", coefficient(3, 1)), ("000110", coefficient(4, 1)),
        ("00110", coefficient(1, 2)), ("000111", coefficient(5, 1)), ("0000110", coefficient(6, 1)), ("0000100", coefficient(7, 1)),
        ("11100", coefficient(0, 4)), ("0000111", coefficient(2, 2)), ("0000101", coefficient(8, 1)), ("1111000", coefficient(9, 1)),
        ("000001", escape),
        ("11101", coefficient(0, 5)), ("000101", coefficient(0, 6)), ("1111001", coefficient(1, 3)), ("00100110", coefficient(3, 2)),
        ("1111010", coefficient(10, 1)), ("00100001", coefficient(11, 1)), ("00100101", coefficient(12, 1)),
        ("00100100", coefficient(13, 1)), ("000100", coefficient(0, 7)), ("00100111", coefficient(1, 4)),
        ("11111100", coefficient(2, 3)), ("11111101", coefficient(4, 2)), ("000000100", coefficient(5, 2)),
        ("000000101", coefficient(14, 1)), ("000000111", coefficient(15, 1)), ("0000001101", coefficient(16, 1)),
        ("1111011", coefficient(0, 8)), ("1111100", coefficient(0, 9)), ("00100011", coefficient(0, 10)),
        ("00100010", coefficient(0, 11)), ("00100000", coefficient(1, 5)), ("0000001100", coefficient(2, 4)),
        ("000000011100", coefficient(3, 3)), ("000000010010", coefficient(4, 3)), ("000000011110", coefficient(6, 2)),
        ("000000010101", coefficient(7, 2)), ("000000010001", coefficient(8, 2)), ("000000011111", coefficient(17, 1)),
        ("000000011010", coefficient(18, 1)), ("000000011001", coefficient(19, 1)), ("000000010111", coefficient(20, 1)),
        ("000000010110", coefficient(21, 1)),
        ("11111010", coefficient(0, 12)), ("11111011", coefficient(0, 13)), ("11111110", coefficient(0, 14)),
        ("11111111", coefficient(0, 15)), ("0000000010110", coefficient(1, 6)), ("0000000010101", coefficient(1, 7)),
        ("0000000010100", coefficient(2, 5)), ("0000000010011", coefficient(3, 4)), ("0000000010010", coefficient(5, 3)),
        ("0000000010001", coefficient(9, 2)), ("0000000010000", coefficient(10, 2)), ("0000000011111", coefficient(22, 1)),
        ("0000000011110", coefficient(23, 1)), ("0000000011101", coefficient(24, 1)), ("0000000011100", coefficient(25, 1)),
        ("0000000011011", coefficient(26, 1)),
    ] + longCoefficients

    /// Figure 7-2 and 7-3: the zigzag and the alternate scans, the position (8 × v + u) of each coefficient in order.
    static let scans: [[Int]] = {
        let zigzag = [
            0, 1, 5, 6, 14, 15, 27, 28,
            2, 4, 7, 13, 16, 26, 29, 42,
            3, 8, 12, 17, 25, 30, 41, 43,
            9, 11, 18, 24, 31, 40, 44, 53,
            10, 19, 23, 32, 39, 45, 52, 54,
            20, 22, 33, 38, 46, 51, 55, 60,
            21, 34, 37, 47, 50, 56, 59, 61,
            35, 36, 48, 49, 57, 58, 62, 63,
        ]
        let alternate = [
            0, 4, 6, 20, 22, 36, 38, 52,
            1, 5, 7, 21, 23, 37, 39, 53,
            2, 8, 19, 24, 34, 40, 50, 54,
            3, 9, 18, 25, 35, 41, 51, 55,
            10, 17, 26, 30, 42, 46, 56, 60,
            11, 16, 27, 31, 43, 47, 57, 61,
            12, 15, 28, 32, 44, 48, 58, 62,
            13, 14, 29, 33, 45, 49, 59, 63,
        ]
        // The figures give the order at each position: inverted.
        return [zigzag, alternate].map { figure in
            var scan = [Int](repeating: 0, count: 64)
            for (position, order) in figure.enumerated() { scan[order] = position }
            return scan
        }
    }()

    /// 6.3.11: the default intra quantiser matrix, in the order of the samples.
    static let defaultIntraMatrix = [
        8, 16, 19, 22, 26, 27, 29, 34,
        16, 16, 22, 24, 27, 29, 34, 37,
        19, 22, 26, 27, 29, 34, 34, 38,
        22, 22, 26, 27, 29, 34, 37, 40,
        22, 26, 27, 29, 32, 35, 40, 48,
        26, 27, 29, 32, 35, 40, 48, 58,
        26, 27, 29, 34, 38, 46, 56, 69,
        27, 29, 35, 38, 46, 56, 69, 83,
    ]

    /// Table 7-6: quantiser_scale for q_scale_type 0 and 1, by quantiser_scale_code.
    static let quantiserScales: [[Int]] = [
        (0..<32).map { $0 * 2 },
        [0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 12, 14, 16, 18, 20, 22, 24, 28, 32, 36, 40, 44, 48, 52, 56, 64, 72, 80, 88, 96, 104, 112],
    ]

    // MARK: Lookup

    /// A lookup table of codes up to `bits` long: indexed by the next
    /// `bits` bits, an entry holds the value plus 1024 shifted by 5, and the
    /// length of the code; 0 where no code starts.
    struct Lookup: Sendable {
        let bits: Int
        let entries: [UInt32]

        init(_ codes: [(String, Int)]) {
            let bits = codes.map(\.0.count).max() ?? 1
            var entries = [UInt32](repeating: 0, count: 1 << bits)
            for (code, value) in codes {
                let prefix = Int(code, radix: 2)!
                let free = bits - code.count
                for suffix in 0..<(1 << free) {
                    entries[prefix << free | suffix] = UInt32(value + 1024) << 5 | UInt32(code.count)
                }
            }
            self.bits = bits
            self.entries = entries
        }
    }

    static let addressIncrementLookup = Lookup(addressIncrement)
    static let typeLookups = [Lookup(typesI), Lookup(typesP), Lookup(typesB)]
    static let codedBlockPatternLookup = Lookup(codedBlockPattern)
    static let motionCodeLookup = Lookup(motionCode)
    static let dmVectorLookup = Lookup(dmVector)
    static let dcSizeLookups = [Lookup(dcSizeLuma), Lookup(dcSizeChroma)]
    static let coefficientLookups = [Lookup(coefficientsZero), Lookup(coefficientsOne)]
}
