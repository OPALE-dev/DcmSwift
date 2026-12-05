import XCTest
@testable import DcmSwift

/// The software MPEG-2 decoder (ISO/IEC 13818-2 Main Profile), on streams of
/// the test encoder whose reconstruction it is compared with.
final class DcmSwiftMPEG2DecoderTests: XCTestCase {
    /// A textured picture moved by (dx, dy) samples: smooth, with detail in every block.
    static func picture(width: Int, height: Int, dx: Double, dy: Double) -> MPEG2TestEncoder.Planes {
        func luma(_ x: Int, _ y: Int) -> Int {
            let u = Double(x) - dx, v = Double(y) - dy
            let waves: Double = 50 * sin(u / 4.3 + v / 9.1) + 35 * cos(u / 7.7 - v / 3.9)
            let detail: Double = 10 * sin(u * v / 97)
            return Int(128 + waves + detail)
        }
        func blue(_ x: Int, _ y: Int) -> Int {
            let u = Double(x) - dx / 2, v = Double(y) - dy / 2
            return Int(128 + 40 * sin(u / 5.1 + v / 6.3))
        }
        func red(_ x: Int, _ y: Int) -> Int {
            let u = Double(x) - dx / 2, v = Double(y) - dy / 2
            return Int(128 + 40 * cos(u / 3.7 - v / 4.9))
        }
        return MPEG2TestEncoder.Planes(width: width, height: height, luma: luma, blue: blue, red: red)
    }

    /// A data set of an MPEG-2 stream.
    static func video(_ stream: [UInt8], width: Int, height: Int, frames: Int) throws -> DICOMVideoStream {
        let dataset = DataSet()
        dataset.transferSyntax = TransferSyntax("1.2.840.10008.1.2.4.100.1")
        _ = dataset.set(value: UInt16(height), forTagName: "Rows")
        _ = dataset.set(value: UInt16(width), forTagName: "Columns")
        _ = dataset.set(value: UInt16(3), forTagName: "SamplesPerPixel")
        _ = dataset.set(value: "YBR_PARTIAL_420", forTagName: "PhotometricInterpretation")
        _ = dataset.set(value: UInt16(8), forTagName: "BitsAllocated")
        _ = dataset.set(value: UInt16(8), forTagName: "BitsStored")
        _ = dataset.set(value: UInt16(7), forTagName: "HighBit")
        _ = dataset.set(value: UInt16(0), forTagName: "PixelRepresentation")
        _ = dataset.set(value: UInt16(0), forTagName: "PlanarConfiguration")
        _ = dataset.set(value: "\(frames)", forTagName: "NumberOfFrames")
        _ = dataset.set(value: "40", forTagName: "FrameTime")
        let sequence = PixelSequence(withTag: DataTag(withGroup: "7fe0", element: "0010"))
        sequence.vr = .OB
        sequence.length = -1
        for value in [[], stream] {
            let item = DataItem(withTag: DataTag(withGroup: "fffe", element: "e000"), parent: sequence)
            var bytes = value
            if bytes.count % 2 == 1 { bytes.append(0) }
            item.data = Data(bytes)
            item.length = bytes.count
            sequence.items.append(item)
        }
        dataset.add(element: sequence)
        return try DICOMVideoStream(dataset: dataset)
    }

    /// The decoded pictures against the reconstruction of the encoder: the
    /// largest difference, and the mean one, over the three planes.
    static func compare(_ picture: MPEG2Picture, _ expected: MPEG2TestEncoder.Planes) -> (maximum: Int, mean: Double) {
        var maximum = 0, total = 0, count = 0
        for y in 0..<expected.height {
            for x in 0..<expected.width {
                let difference = abs(Int(picture.luma(x: x, y: y)) - expected.luma[y * expected.width + x])
                maximum = max(maximum, difference)
                total += difference
                count += 1
                if x % 2 == 0, y % 2 == 0 {
                    let chroma = picture.chroma(x: x, y: y)
                    let index = (y / 2) * (expected.width / 2) + x / 2
                    for (decoded, value) in [(chroma.blue, expected.blue[index]), (chroma.red, expected.red[index])] {
                        maximum = max(maximum, abs(Int(decoded) - value))
                        total += abs(Int(decoded) - value)
                        count += 1
                    }
                }
            }
        }
        return (maximum, Double(total) / Double(count))
    }

    /// Kraft's sum of a table: 1 for a complete prefix code; and whether no code is the prefix of another.
    private static func kraft(_ codes: [String]) -> (sum: Double, isPrefixFree: Bool) {
        let sum = codes.reduce(0.0) { $0 + pow(2, -Double($1.count)) }
        let sorted = codes.sorted()
        let prefixFree = zip(sorted, sorted.dropFirst()).allSatisfy { !$1.hasPrefix($0) }
        return (sum, prefixFree)
    }

    func testTheTablesAreCompletePrefixCodes() {
        // Codes followed by a sign bit count once: its two values share the code.
        // Unused: B-1 0000000 and 00000001001 to 00000001110; B-10 0000000 and 00000010; B-3, B-4 000000.
        let tables: [(String, [(String, Int)], Double)] = [
            ("B-1", MPEG2Tables.addressIncrement + [("00000001111", 0)], 1 - 11.0 / 1024),
            ("B-2", MPEG2Tables.typesI, 0.75), ("B-3", MPEG2Tables.typesP, 1 - pow(2, -6)),
            ("B-4", MPEG2Tables.typesB, 1 - pow(2, -6)), ("B-9", MPEG2Tables.codedBlockPattern, 1 - pow(2, -9)),
            ("B-10", MPEG2Tables.motionCode, 1 - 3.0 / 256), ("B-11", MPEG2Tables.dmVector, 1),
            ("B-12", MPEG2Tables.dcSizeLuma, 1), ("B-13", MPEG2Tables.dcSizeChroma, 1),
        ]
        for (name, table, expected) in tables {
            let (sum, prefixFree) = Self.kraft(table.map(\.0))
            XCTAssertTrue(prefixFree, name)
            XCTAssertEqual(sum, expected, accuracy: 1e-9, name)
        }
        // DCT tables: each run and level code takes a sign bit, end of block and escape do not.
        for (name, table) in [("B-14", MPEG2Tables.coefficientsZero), ("B-15", MPEG2Tables.coefficientsOne)] {
            let (_, prefixFree) = Self.kraft(table.map(\.0))
            XCTAssertTrue(prefixFree, name)
            XCTAssertEqual(Set(table.map(\.1)).count, table.count, name)
            // All of the code space but 0000 0000 0000 is used; in B-15, the codes of B-14 whose run and
            // level it codes shorter are not (0 8 to 0 15, 1 5, 2 4: six of 12 bits, four of 13).
            let sum = table.reduce(0.0) { $0 + pow(2, -Double($1.0.count)) }
            let unused: Double = name == "B-14" ? 1.0 / 4096 : 7.0 / 4096 + 4.0 / 8192
            XCTAssertEqual(sum, 1 - unused, accuracy: 1e-12, name)
            // Every run and level of one table is in the other, from 0 1 to 31 1.
            XCTAssertEqual(Set(table.map(\.1)), Set(MPEG2Tables.coefficientsZero.map(\.1)), name)
        }
        XCTAssertEqual(Set(MPEG2Tables.scans[0]).count, 64)
        XCTAssertEqual(Set(MPEG2Tables.scans[1]).count, 64)
        XCTAssertEqual(Array(MPEG2Tables.scans[0].prefix(6)), [0, 1, 8, 16, 9, 2])
        XCTAssertEqual(Array(MPEG2Tables.scans[1].prefix(6)), [0, 8, 16, 24, 1, 9])
    }

    /// Encodes the pictures and decodes them all, from the first unit.
    private func roundTrip(width: Int = 96, height: Int = 64, options: MPEG2TestEncoder.Options, order: [(Int, Character)],
                           motion: @escaping (Int) -> (x: Int, y: Int) = { (3 * $0, -$0) },
                           file: StaticString = #filePath, line: UInt = #line) throws -> (DICOMVideoStream, MPEG2TestEncoder, [Int: MPEG2Picture]) {
        let count = order.count
        let pictures = (0..<count).map { index -> MPEG2TestEncoder.Planes in
            let shift = motion(index)
            return Self.picture(width: width, height: height, dx: Double(shift.x) / 2, dy: Double(shift.y) / 2)
        }
        var encoder = MPEG2TestEncoder(width: width, height: height, options: options)
        let stream = encoder.encode(pictures, order: order.map { (display: $0.0, type: $0.1) }, motion: motion)
        let video = try Self.video(stream, width: width, height: height, frames: count)
        XCTAssertTrue(video.deviations.isEmpty, "\(video.deviations)", file: file, line: line)
        XCTAssertEqual(video.accessUnits.map(\.displayIndex), order.map(\.0), file: file, line: line)
        let decoded = try DICOMMPEG2Decoder.decodePictures(video, units: 0..<video.accessUnits.count)
        XCTAssertEqual(decoded.count, count, file: file, line: line)
        for display in 0..<count {
            guard let picture = decoded[display], let expected = encoder.reconstructed[display] else {
                XCTFail("picture \(display) missing", file: file, line: line)
                continue
            }
            let difference = Self.compare(picture, expected)
            // The inverse DCT of the decoder (single precision) may round a sample otherwise than the encoder's.
            XCTAssertLessThanOrEqual(difference.maximum, 2, "picture \(display)", file: file, line: line)
            XCTAssertLessThan(difference.mean, 0.05, "picture \(display)", file: file, line: line)
            // And the reconstruction is near its source: the stream holds the pictures. Not coded
            // macroblocks are predicted with vectors away from the motion, on purpose: farther.
            let source = pictures[display]
            let error = zip(source.luma, expected.luma).map { abs($0 - $1) }.reduce(0, +) / source.luma.count
            let isIntra = order.first { $0.0 == display }?.1 == "I"
            XCTAssertLessThan(error, isIntra ? 4 : 24, "picture \(display)", file: file, line: line)
        }
        return (video, encoder, decoded)
    }

    func testIntraPicturesWithEveryCodingOption() throws {
        let variants: [MPEG2TestEncoder.Options] = [
            .init(),
            .init(intraVLCFormat: 1, alternateScan: 1),
            .init(intraVLCFormat: 1, qScaleType: 1, quantiserCode: 9, intraDCPrecision: 2, customIntraMatrix: true),
            .init(alternateScan: 1, quantiserCode: 1, intraDCPrecision: 3),
        ]
        for options in variants {
            let (video, _, _) = try roundTrip(options: options, order: [(0, "I"), (1, "I")])
            XCTAssertEqual(video.parameters?.width, 96)
            XCTAssertEqual(video.accessUnits.map(\.isRecoveryPoint), [false, true])
        }
    }

    func testPAndBPicturesWithEveryKindOfMacroblock() throws {
        // Decoding order I0 P3 B1 B2 P6 B4 B5, then I9 B7 B8 of an open GOP.
        let order: [(Int, Character)] = [(0, "I"), (3, "P"), (1, "B"), (2, "B"), (6, "P"), (4, "B"), (5, "B"), (9, "I"), (7, "B"), (8, "B")]
        let (video, encoder, _) = try roundTrip(options: .init(customNonIntraMatrix: true), order: order)
        for kind in ["2-mc", "2-skip", "2-nomc", "2-intra", "2-mc-notcoded", "2-mc-q", "3-interpolated", "3-forward", "3-backward",
                     "3-skip", "3-interpolated-notcoded", "3-intra", "3-backward-notcoded"] {
            XCTAssertTrue(encoder.macroblockKinds.contains(kind), "\(kind) in \(encoder.macroblockKinds.sorted())")
        }
        XCTAssertEqual(video.entryPoints, [0, 7])
        // From the I picture of the open GOP: the B pictures shown before it are left out.
        let range = try XCTUnwrap(video.decodingRange(forDisplayIndex: 9))
        XCTAssertEqual(range.lowerBound, 7)
        let decoded = try DICOMMPEG2Decoder.decodePictures(video, units: range)
        XCTAssertEqual(Set(decoded.keys), [9])
        XCTAssertEqual(video.decodingRange(forDisplayIndex: 8)?.lowerBound, 0)
    }

    func testInterlacedFramePicturesWithFieldDCTAndFieldPrediction() throws {
        let order: [(Int, Character)] = [(0, "I"), (2, "P"), (1, "B"), (4, "P"), (3, "B")]
        let (video, encoder, _) = try roundTrip(height: 64, options: .init(alternateScan: 1, interlaced: true), order: order,
                                                motion: { (2 * $0 + 1, $0 * 2) })
        XCTAssertEqual(video.parameters?.isInterlaced, true)
        let kinds = encoder.macroblockKinds
        XCTAssertTrue(kinds.contains { $0.hasSuffix("-field") || $0.contains("-field-") }, "\(kinds.sorted())")
        XCTAssertTrue(kinds.contains { $0.hasSuffix("-fielddct") }, "\(kinds.sorted())")
        XCTAssertTrue(kinds.contains { $0.hasPrefix("3-interpolated") && $0.contains("-field") }, "\(kinds.sorted())")
    }

    func testRGBOfTheMatrixOfTheStream() throws {
        for matrix in [nil, 1] {
            var encoder = MPEG2TestEncoder(width: 32, height: 32, options: .init(quantiserCode: 1, matrixCoefficients: matrix))
            let flat = MPEG2TestEncoder.Planes(width: 32, height: 32, luma: { _, _ in 120 }, blue: { _, _ in 90 }, red: { _, _ in 170 })
            let stream = encoder.encode([flat], order: [(0, "I")], motion: { _ in (0, 0) })
            let video = try Self.video(stream, width: 32, height: 32, frames: 1)
            let image = try XCTUnwrap(DICOMMPEG2Decoder.decode(video, units: 0..<1)[0])
            XCTAssertEqual(image.format, .rgb8)
            XCTAssertEqual(image.width, 32)
            // BT.601: R = 1.164 (Y - 16) + 1.596 (Cr - 128); BT.709: 1.793.
            let (y, cb, cr) = (104.0 * 1.164, 90.0 - 128, 170.0 - 128)
            let expected = matrix == 1
                ? [y + 1.793 * cr, y - 0.213 * cb - 0.533 * cr, y + 2.112 * cb]
                : [y + 1.596 * cr, y - 0.392 * cb - 0.813 * cr, y + 2.017 * cb]
            for (value, wanted) in zip(image.pixels.prefix(3), expected) {
                XCTAssertEqual(Double(value), min(255, max(0, wanted)), accuracy: 1.5, "matrix \(String(describing: matrix))")
            }
        }
    }

    func testFieldPicturesAndMPEG1AreRefused() throws {
        var encoder = MPEG2TestEncoder(width: 32, height: 32)
        let flat = MPEG2TestEncoder.Planes(width: 32, height: 32, luma: { _, _ in 100 }, blue: { _, _ in 128 }, red: { _, _ in 128 })
        var stream = encoder.encode([flat], order: [(0, "I")], motion: { _ in (0, 0) })
        // picture_structure 1 (top field) in the picture coding extension: after the extension code, its id and the four f_codes.
        let pictureExtension = try XCTUnwrap((0..<(stream.count - 6)).first { stream[$0..<($0 + 5)] == [0, 0, 1, 0xB5, 0x8F] })
        stream[pictureExtension + 6] = (stream[pictureExtension + 6] & 0b1111_1100) | 0b01
        let video = try Self.video(stream, width: 32, height: 32, frames: 1)
        XCTAssertThrowsError(try DICOMMPEG2Decoder.decode(video, units: 0..<1)) { error in
            XCTAssertTrue("\(error)".contains("field pictures"), "\(error)")
        }
        // Without the sequence extension: MPEG-1.
        var mpeg1 = encoder.encode([flat], order: [(0, "I")], motion: { _ in (0, 0) })
        let sequenceExtension = try XCTUnwrap((0..<(mpeg1.count - 5)).first { mpeg1[$0..<($0 + 5)] == [0, 0, 1, 0xB5, 0x14] })
        mpeg1[sequenceExtension + 3] = 0xB2
        let old = try Self.video(mpeg1, width: 32, height: 32, frames: 1)
        XCTAssertThrowsError(try DICOMMPEG2Decoder.decode(old, units: 0..<1))
    }

    /// 720 × 576 (MP@ML), I P B: the pictures decoded a second, in a release build.
    func testDecodingSpeedOfMainProfileAtMainLevel() throws {
        #if DEBUG
        throw XCTSkip("measured in a release build: swift test -c release --filter testDecodingSpeed")
        #else
        let width = 720, height = 576
        var order: [(Int, Character)] = [(0, "I")]
        for anchor in stride(from: 3, to: 24, by: 3) {
            order.append((anchor, anchor % 12 == 0 ? "I" : "P"))
            order.append((anchor - 2, "B"))
            order.append((anchor - 1, "B"))
        }
        let pictures = (0..<order.count).map { Self.picture(width: width, height: height, dx: Double($0) * 1.5, dy: -Double($0) / 2) }
        var encoder = MPEG2TestEncoder(width: width, height: height, options: .init(quantiserCode: 3))
        let stream = encoder.encode(pictures, order: order.map { (display: $0.0, type: $0.1) }, motion: { (3 * $0, -$0) })
        let video = try Self.video(stream, width: width, height: height, frames: order.count)
        var best = Double.infinity
        for _ in 0..<3 {
            let start = Date()
            let images = try DICOMMPEG2Decoder.decode(video, units: 0..<video.accessUnits.count)
            best = min(best, Date().timeIntervalSince(start))
            XCTAssertEqual(images.count, order.count)
        }
        let rate = Double(order.count) / best
        print("MPEG-2 720 × 576: \(String(format: "%.1f", rate)) pictures a second (\(order.count) pictures, \(stream.count) bytes)")
        XCTAssertGreaterThan(rate, 25)
        #endif
    }
}
