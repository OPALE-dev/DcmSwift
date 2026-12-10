import XCTest
@testable import DcmSwift

/// The video stream of an encapsulated Pixel Data (PS3.5 8.2.5 to 8.2.7),
/// from synthetic streams written bit by bit.
final class DcmSwiftVideoStreamTests: XCTestCase {
    /// Writes the fields of an RBSP, Exp-Golomb codes included (H.264 9.1).
    private struct Bits {
        var bits: [Int] = []
        mutating func put(_ value: Int, _ count: Int) {
            for shift in stride(from: count - 1, through: 0, by: -1) { bits.append(value >> shift & 1) }
        }
        mutating func ue(_ value: Int) {
            let code = value + 1
            let length = Int.bitWidth - code.leadingZeroBitCount
            put(0, length - 1)
            put(code, length)
        }
        mutating func se(_ value: Int) { ue(value > 0 ? 2 * value - 1 : -2 * value) }
        /// rbsp_trailing_bits, then emulation prevention bytes inserted.
        func nal(_ header: [UInt8]) -> [UInt8] {
            var all = bits + [1]
            while all.count % 8 != 0 { all.append(0) }
            var rbsp: [UInt8] = []
            for start in stride(from: 0, to: all.count, by: 8) {
                rbsp.append(UInt8(all[start..<start + 8].reduce(0) { $0 << 1 | $1 }))
            }
            var out = header
            var zeros = 0
            for byte in rbsp {
                if zeros >= 2, byte <= 3 {
                    out.append(3)
                    zeros = 0
                }
                out.append(byte)
                zeros = byte == 0 ? zeros + 1 : 0
            }
            return out
        }
    }

    private static func annexB(_ units: [[UInt8]]) -> [UInt8] {
        units.flatMap { [0, 0, 0, 1] + $0 }
    }

    /// An H.264 SPS of 64 × 44 (48 cropped by 4 rows), 4 bits of picture order count, High profile at level 4.1 unless said.
    private static func avcSequence(profile: Int = 100, level: Int = 41) -> [UInt8] {
        var bits = Bits()
        bits.put(profile, 8); bits.put(0, 8); bits.put(level, 8)
        bits.ue(0)
        // chroma_format_idc and what follows, in the High profiles only (H.264 7.3.2.1.1).
        if [100, 110, 122, 244, 44, 83, 86, 118, 128, 138, 139, 134, 135].contains(profile) {
            bits.ue(1); bits.ue(0); bits.ue(0); bits.put(0, 1); bits.put(0, 1)
        }
        bits.ue(0)  // log2_max_frame_num_minus4
        bits.ue(0)  // pic_order_cnt_type
        bits.ue(0)  // log2_max_pic_order_cnt_lsb_minus4
        bits.ue(1); bits.put(0, 1)
        bits.ue(3); bits.ue(2)
        bits.put(1, 1); bits.put(1, 1)
        bits.put(1, 1); bits.ue(0); bits.ue(0); bits.ue(0); bits.ue(2)
        bits.put(0, 1)
        return bits.nal([0x67])
    }

    private static func avcPicture() -> [UInt8] {
        var bits = Bits()
        bits.ue(0); bits.ue(0); bits.put(0, 1); bits.put(0, 1); bits.ue(0)
        return bits.nal([0x68])
    }

    /// A slice: its header up to pic_order_cnt_lsb, then bytes that need emulation prevention.
    private static func avcSlice(idr: Bool, reference: Bool, frameNum: Int, lsb: Int) -> [UInt8] {
        var bits = Bits()
        bits.ue(0); bits.ue(idr ? 7 : 5); bits.ue(0)
        bits.put(frameNum, 4)
        if idr { bits.ue(0) }
        bits.put(lsb, 4)
        bits.put(0, 24)
        bits.put(1, 8)
        let type: UInt8 = idr ? 5 : 1
        return bits.nal([(reference ? 0x60 : 0) | type])
    }

    private static func dataSet(_ transferSyntax: String, fragments: [[UInt8]], frames: Int,
                                photometric: String = "YBR_PARTIAL_420", rows: Int = 44) -> DataSet {
        let dataset = DataSet()
        dataset.transferSyntax = TransferSyntax(transferSyntax)
        _ = dataset.set(value: UInt16(rows), forTagName: "Rows")
        _ = dataset.set(value: UInt16(64), forTagName: "Columns")
        _ = dataset.set(value: UInt16(3), forTagName: "SamplesPerPixel")
        _ = dataset.set(value: photometric, forTagName: "PhotometricInterpretation")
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
        for value in [[]] + fragments {
            let item = DataItem(withTag: DataTag(withGroup: "fffe", element: "e000"), parent: sequence)
            var bytes = value
            if bytes.count % 2 == 1 { bytes.append(0) }
            item.data = Data(bytes)
            item.length = bytes.count
            sequence.items.append(item)
        }
        dataset.add(element: sequence)
        return dataset
    }

    func testTransferSyntaxesAndTheirCodecs() {
        XCTAssertEqual(DICOMVideoStream.codec(ofTransferSyntax: "1.2.840.10008.1.2.4.100"), .mpeg2)
        XCTAssertEqual(DICOMVideoStream.codec(ofTransferSyntax: "1.2.840.10008.1.2.4.101.1"), .mpeg2)
        for uid in ["102", "103", "104", "105", "106", "102.1", "106.1"] {
            XCTAssertEqual(DICOMVideoStream.codec(ofTransferSyntax: "1.2.840.10008.1.2.4.\(uid)"), .h264, uid)
        }
        XCTAssertEqual(DICOMVideoStream.codec(ofTransferSyntax: "1.2.840.10008.1.2.4.107"), .hevc)
        XCTAssertEqual(DICOMVideoStream.codec(ofTransferSyntax: "1.2.840.10008.1.2.4.108\0"), .hevc)
        XCTAssertNil(DICOMVideoStream.codec(ofTransferSyntax: "1.2.840.10008.1.2.4.50"))
        XCTAssertEqual(DICOMVideoStream.transferSyntaxes["1.2.840.10008.1.2.4.102.1"]?.isFragmentable, true)
        XCTAssertEqual(DICOMVideoStream.transferSyntaxes["1.2.840.10008.1.2.4.102"]?.isFragmentable, false)
    }

    func testNALUnitsWithoutStartCodesNorTrailingZeros() {
        let bytes: [UInt8] = [0, 0, 0, 1, 0x67, 1, 2, 0, 0, 1, 0x68, 3, 0, 0, 0, 0, 1, 0x65, 0, 0, 3, 1]
        let units = DICOMVideoStream.nalUnits(in: bytes)
        XCTAssertEqual(units, [4..<7, 10..<12, 17..<22])
    }

    func testH264AccessUnitsInDisplayOrderAcrossTwoIDRPictures() throws {
        // Decoding order I0 P6 B2 B4 | I0 P2, the pictures 0 3 1 2 | 4 5 in display order.
        let stream = Self.annexB([
            [0x09, 0xF0], Self.avcSequence(), Self.avcPicture(), Self.avcSlice(idr: true, reference: true, frameNum: 0, lsb: 0),
            Self.avcSlice(idr: false, reference: true, frameNum: 1, lsb: 6),
            Self.avcSlice(idr: false, reference: true, frameNum: 2, lsb: 2),
            Self.avcSlice(idr: false, reference: false, frameNum: 3, lsb: 4),
            Self.avcSequence(), Self.avcPicture(), Self.avcSlice(idr: true, reference: true, frameNum: 0, lsb: 0),
            Self.avcSlice(idr: false, reference: true, frameNum: 1, lsb: 2),
        ])
        // The stream across two Fragments, allowed by the fragmentable Transfer Syntax.
        let half = stream.count / 2
        let dataset = Self.dataSet("1.2.840.10008.1.2.4.102.1", fragments: [Array(stream[..<half]), Array(stream[half...])], frames: 6)
        let video = try DICOMVideoStream(dataset: dataset)
        XCTAssertEqual(video.codec, .h264)
        XCTAssertTrue(video.isFragmentable)
        XCTAssertEqual(video.fragmentCount, 2)
        XCTAssertEqual(video.frameTime, 40)
        XCTAssertEqual(video.framesPerSecond, 25)
        XCTAssertEqual(video.parameters, DICOMVideoStream.Parameters(width: 64, height: 44, profile: 100, level: 41,
                                                                     chromaFormat: 1, bitDepth: 8, pictureOrderCountType: 0))
        XCTAssertEqual(video.accessUnits.count, 6)
        XCTAssertEqual(video.accessUnits.map(\.isRandomAccess), [true, false, false, false, true, false])
        XCTAssertEqual(video.accessUnits.map(\.pictureOrderCount), [0, 6, 2, 4, 0, 2])
        XCTAssertEqual(video.accessUnits.map(\.displayIndex), [0, 3, 1, 2, 4, 5])
        // The access unit delimiter and the parameter sets go with the first picture.
        XCTAssertEqual(video.accessUnits[0].nalUnits.map(video.nalUnitType), [9, 7, 8, 5])
        XCTAssertEqual(video.parameterSets(at: 5).map(video.nalUnitType), [7, 8])
        XCTAssertTrue(video.deviations.isEmpty, "\(video.deviations)")
        // The picture shown second is decoded from the IDR picture, and the
        // second group starts at its own.
        XCTAssertEqual(video.decodingRange(forDisplayIndex: 1), 0..<4)
        XCTAssertEqual(video.decodingRange(forDisplayIndex: 5), 4..<6)
        XCTAssertNil(video.decodingRange(forDisplayIndex: 6))
        // The emulation prevention byte is part of the stream, not of the values read.
        let last = try XCTUnwrap(video.accessUnits.last?.nalUnits.last)
        XCTAssertTrue(video.stream[last].contains(3))
    }

    func testThePictureOrderCountWrapsAroundItsLeastSignificantBits() throws {
        // Four bits: 0 4 8 12 then 0 and 4 again, which are 16 and 20.
        var units = [Self.avcSequence(), Self.avcPicture(), Self.avcSlice(idr: true, reference: true, frameNum: 0, lsb: 0)]
        for (index, lsb) in [4, 8, 12, 0, 4].enumerated() {
            units.append(Self.avcSlice(idr: false, reference: true, frameNum: index + 1, lsb: lsb))
        }
        let video = try DICOMVideoStream(dataset: Self.dataSet("1.2.840.10008.1.2.4.102", fragments: [Self.annexB(units)], frames: 6))
        XCTAssertEqual(video.accessUnits.map(\.pictureOrderCount), [0, 4, 8, 12, 16, 20])
        XCTAssertEqual(video.accessUnits.map(\.displayIndex), Array(0..<6))
    }

    func testHEVCAccessUnitsAndSequenceParameters() throws {
        var vps = Bits()
        vps.put(0, 32)
        var sps = Bits()
        sps.put(0, 4); sps.put(0, 3); sps.put(1, 1)
        sps.put(0, 2); sps.put(0, 1); sps.put(1, 5); sps.put(0x6000_0000, 32); sps.put(0b1001, 4); sps.put(0, 43); sps.put(0, 1)
        sps.put(93, 8)
        sps.ue(0); sps.ue(1); sps.ue(64); sps.ue(48); sps.put(1, 1); sps.ue(0); sps.ue(0); sps.ue(0); sps.ue(2)
        sps.ue(0); sps.ue(0); sps.ue(4)
        var pps = Bits()
        pps.ue(0); pps.ue(0); pps.put(0, 1); pps.put(0, 1); pps.put(0, 3)
        func slice(type: UInt8, lsb: Int?) -> [UInt8] {
            var bits = Bits()
            bits.put(1, 1)
            if (16...23).contains(type) { bits.put(0, 1) }
            bits.ue(0)
            if let lsb {
                bits.ue(1)
                bits.put(lsb, 8)
            }
            bits.put(0, 8)
            return bits.nal([type << 1, 1])
        }
        let stream = Self.annexB([
            vps.nal([0x40, 0x01]), sps.nal([0x42, 0x01]), pps.nal([0x44, 0x01]), slice(type: 19, lsb: nil),
            slice(type: 1, lsb: 4), slice(type: 0, lsb: 2), slice(type: 0, lsb: 3), slice(type: 1, lsb: 250),
        ])
        let video = try DICOMVideoStream(dataset: Self.dataSet("1.2.840.10008.1.2.4.107", fragments: [stream], frames: 5))
        XCTAssertEqual(video.codec, .hevc)
        XCTAssertEqual(video.parameters, DICOMVideoStream.Parameters(width: 64, height: 44, profile: 1, level: 93,
                                                                     chromaFormat: 1, bitDepth: 8))
        // 250 after 4 wraps below it: -6, shown before the IDR picture.
        XCTAssertEqual(video.accessUnits.map(\.pictureOrderCount), [0, 4, 2, 3, -6])
        XCTAssertEqual(video.accessUnits.map(\.displayIndex), [1, 4, 2, 3, 0])
        XCTAssertEqual(video.parameterSets(at: 0).map(video.nalUnitType), [32, 33, 34])
        XCTAssertEqual(video.accessUnits.map(\.isRandomAccess), [true, false, false, false, false])
    }

    func testMPEG2SequenceHeaderAndDeviationsReported() throws {
        // 720 × 576, Main Profile at Main Level, 4:2:0, then a picture.
        let stream: [UInt8] = [0, 0, 1, 0xB3, 0x2D, 0x02, 0x40, 0x33, 0xFF, 0xFF, 0xE0, 0x18,
                               0, 0, 1, 0xB5, 0x14, 0x8A, 0x00, 0x01, 0x00, 0x00, 0, 0, 1, 0x00, 0x00, 0x0F]
        let dataset = Self.dataSet("1.2.840.10008.1.2.4.100", fragments: [Array(stream[..<12]), Array(stream[12...])], frames: 1,
                                   photometric: "RGB")
        let video = try DICOMVideoStream(dataset: dataset)
        XCTAssertEqual(video.codec, .mpeg2)
        XCTAssertEqual(video.parameters, DICOMVideoStream.Parameters(width: 720, height: 576, profile: 0x48, level: nil,
                                                                     chromaFormat: 1, bitDepth: 8))
        XCTAssertEqual(video.accessUnits.count, 1)
        XCTAssertEqual(video.accessUnits[0].nalUnits.map(video.nalUnitType), [0xB3, 0xB5, 0x00])
        // Two Fragments without the fragmentable Transfer Syntax, RGB, and a size other than Rows and Columns.
        XCTAssertEqual(video.deviations, [.fragments(2), .photometricInterpretation("RGB"),
                                          .size(width: 720, height: 576, columns: 64, rows: 44)])
        XCTAssertEqual(video.deviations[0].description,
                       "2 Fragments under a Transfer Syntax that requires the stream in one (PS3.5 8.2)")

        // Main Profile at High Level (0x44) under Main Level: beyond it; within Main Profile @ High Level.
        var high = stream
        high[17] = 0x4A
        let beyond = try DICOMVideoStream(dataset: Self.dataSet("1.2.840.10008.1.2.4.100", fragments: [high], frames: 1))
        XCTAssertEqual(beyond.parameters?.profile, 0x44)
        XCTAssertTrue(beyond.deviations.contains(.profileOrLevel(stream: "profile_and_level_indication 0x44",
                                                                 required: "Main Profile @ Main Level")), "\(beyond.deviations)")
        let within = try DICOMVideoStream(dataset: Self.dataSet("1.2.840.10008.1.2.4.101", fragments: [high], frames: 1))
        XCTAssertFalse(within.deviations.contains { if case .profileOrLevel = $0 { true } else { false } }, "\(within.deviations)")
    }

    func testH264ProfileAndLevelAgainstTheTransferSyntax() throws {
        func video(_ syntax: String, profile: Int, level: Int, frames: Int = 1) throws -> DICOMVideoStream {
            let stream = Self.annexB([Self.avcSequence(profile: profile, level: level), Self.avcPicture(),
                                      Self.avcSlice(idr: true, reference: true, frameNum: 0, lsb: 0)])
            return try DICOMVideoStream(dataset: Self.dataSet(syntax, fragments: [stream], frames: frames))
        }
        // Main profile is decoded by a High profile decoder; level 4.2 is beyond 4.1, within 4.2.
        XCTAssertEqual(try video("1.2.840.10008.1.2.4.102", profile: 77, level: 40).deviations, [])
        XCTAssertEqual(try video("1.2.840.10008.1.2.4.102", profile: 100, level: 42).deviations,
                       [.profileOrLevel(stream: "profile_idc 100, level_idc 42", required: "High Profile at Level 4.1")])
        XCTAssertEqual(try video("1.2.840.10008.1.2.4.104", profile: 100, level: 42).deviations, [])
        // High 4:4:4 Predictive is beyond High; Stereo High only under its own Transfer Syntax.
        XCTAssertEqual(try video("1.2.840.10008.1.2.4.104.1", profile: 244, level: 40).deviations,
                       [.profileOrLevel(stream: "profile_idc 244, level_idc 40", required: "High Profile at Level 4.2")])
        XCTAssertEqual(try video("1.2.840.10008.1.2.4.106", profile: 128, level: 42).deviations, [])
        // And a picture count other than Number of Frames, said with it.
        XCTAssertEqual(try video("1.2.840.10008.1.2.4.102", profile: 100, level: 41, frames: 3).deviations,
                       [.frameCount(pictures: 1, numberOfFrames: 3)])
    }

    /// PS3.5 8.2.5 to 8.2.8: the Fragments hold one stream of every frame,
    /// fragmented or not; none is a frame, and the stream is not refused
    /// for want of an offset table.
    func testTheFramesOfAVideoAreLocatedInItsStreamNotInItsFragments() throws {
        let syntaxes = ["1.2.840.10008.1.2.4.100", "1.2.840.10008.1.2.4.101.1", "1.2.840.10008.1.2.4.102",
                        "1.2.840.10008.1.2.4.102.1", "1.2.840.10008.1.2.4.106.1", "1.2.840.10008.1.2.4.107"]
        for uid in syntaxes {
            for fragments in [[[0, 0, 1, 0xB3]], [[0, 0, 1, 0xB3], [1, 2], [3, 4], [5, 6]]] as [[[UInt8]]] {
                let dataset = Self.dataSet(uid, fragments: fragments, frames: 60)
                let pixels = try DICOMEncapsulatedPixelData(dataset: dataset)
                XCTAssertEqual(pixels.streamFragments, 0..<fragments.count, uid)
                XCTAssertEqual(pixels.frameFragments, [], uid)
                XCTAssertNil(pixels.collectionFragments, uid)
                XCTAssertNil(pixels.frame(ofFragment: 0), uid)
                XCTAssertThrowsError(try pixels.encodedFrame(0), uid)
            }
        }
        // A single frame is the whole stream, as for any encapsulated image.
        let single = try DICOMEncapsulatedPixelData(
            dataset: Self.dataSet("1.2.840.10008.1.2.4.102.1", fragments: [[1, 2], [3, 4]], frames: 1))
        XCTAssertNil(single.streamFragments)
        XCTAssertEqual(try single.encodedFrame(0), Data([1, 2, 3, 4]))
        // Another Transfer Syntax still wants a frame it can locate.
        XCTAssertThrowsError(try DICOMEncapsulatedPixelData(
            dataset: Self.dataSet("1.2.840.10008.1.2.4.50", fragments: [[0xFF, 0xD8]], frames: 60)))
    }

    func testANonVideoTransferSyntaxIsRefused() {
        let dataset = Self.dataSet("1.2.840.10008.1.2.4.50", fragments: [[0xFF, 0xD8]], frames: 1)
        XCTAssertThrowsError(try DICOMVideoStream(dataset: dataset))
    }

    // MARK: - Picture order count types 1 and 2, fields, MMCO 5, recovery points, MVC (#365)

    private struct AVCStream {
        var pocType = 0
        var fields = false
        var cycle: [Int] = [4]
        var offsetForNonRef = -2
        var bottomPresent = false

        /// A Main profile SPS of 64 × 48 (64 × 64 with fields), 4 bits of frame_num and of pic_order_cnt_lsb.
        func sequence() -> [UInt8] {
            var bits = Bits()
            bits.put(77, 8); bits.put(0, 8); bits.put(30, 8)
            bits.ue(0)
            bits.ue(0)  // log2_max_frame_num_minus4
            bits.ue(pocType)
            if pocType == 0 {
                bits.ue(0)
            } else if pocType == 1 {
                bits.put(0, 1); bits.se(offsetForNonRef); bits.se(1); bits.ue(cycle.count)
                for offset in cycle { bits.se(offset) }
            }
            bits.ue(2); bits.put(0, 1)
            bits.ue(3); bits.ue(fields ? 1 : 2)
            bits.put(fields ? 0 : 1, 1)
            if fields { bits.put(0, 1) }
            bits.put(1, 1); bits.put(0, 1); bits.put(0, 1)
            return bits.nal([0x67])
        }

        /// A complete PPS: one slice group, one reference by default, no weighted prediction.
        func picture() -> [UInt8] {
            var bits = Bits()
            bits.ue(0); bits.ue(0); bits.put(0, 1); bits.put(bottomPresent ? 1 : 0, 1); bits.ue(0)
            bits.ue(0); bits.ue(0); bits.put(0, 1); bits.put(0, 2); bits.se(0); bits.se(0); bits.se(0)
            bits.put(1, 1); bits.put(0, 1); bits.put(0, 1)
            return bits.nal([0x68])
        }

        /// A slice header (7.3.3) up to dec_ref_pic_marking, then bytes standing for the slice data.
        func slice(idr: Bool = false, reference: Bool = true, p: Bool = false, frameNum: Int, lsb: Int = 0, delta: Int = 0,
                   bottom: Bool? = nil, resetsOrder: Bool = false) -> [UInt8] {
            var bits = Bits()
            bits.ue(0); bits.ue(p ? 5 : 7); bits.ue(0)
            bits.put(frameNum, 4)
            if fields {
                bits.put(bottom == nil ? 0 : 1, 1)
                if let bottom { bits.put(bottom ? 1 : 0, 1) }
            }
            if idr { bits.ue(0) }
            if pocType == 0 {
                bits.put(lsb, 4)
                if bottomPresent, bottom == nil { bits.se(delta) }
            } else if pocType == 1 {
                bits.se(delta)
                if bottomPresent, bottom == nil { bits.se(0) }
            }
            if p { bits.put(0, 1); bits.put(0, 1) }
            if reference {
                if idr {
                    bits.put(0, 2)
                } else if resetsOrder {
                    bits.put(1, 1); bits.ue(5); bits.ue(0)
                } else {
                    bits.put(0, 1)
                }
            }
            bits.se(0)
            bits.put(0xAB, 8)
            return bits.nal([(reference ? 0x60 : 0) | (idr ? 5 : 1)])
        }
    }

    private static func video(_ units: [[UInt8]], frames: Int, rows: Int = 48) throws -> DICOMVideoStream {
        try DICOMVideoStream(dataset: dataSet("1.2.840.10008.1.2.4.102", fragments: [annexB(units)], frames: frames, rows: rows))
    }

    func testPictureOrderCountType2FollowsDecodingOrderAcrossTheWrapOfFrameNum() throws {
        let avc = AVCStream(pocType: 2)
        // Reference pictures up to frame_num 15, then 0 again; a non-reference picture between.
        var units = [avc.sequence(), avc.picture(), avc.slice(idr: true, frameNum: 0)]
        for index in 1..<20 { units.append(avc.slice(reference: index != 5, frameNum: index % 16)) }
        let video = try Self.video(units, frames: 20)
        XCTAssertEqual(video.parameters?.pictureOrderCountType, 2)
        XCTAssertEqual(video.parameters?.height, 48)
        // 2 × (FrameNumOffset + frame_num), less 1 for the non-reference picture (8-12).
        var expected = (0..<20).map { 2 * $0 }
        expected[5] = 9
        XCTAssertEqual(video.accessUnits.map(\.pictureOrderCount), expected)
        XCTAssertEqual(video.accessUnits.map(\.displayIndex), Array(0..<20))
        XCTAssertTrue(video.deviations.isEmpty, "\(video.deviations)")
    }

    func testPictureOrderCountType1FromTheCycleOfReferenceFrames() throws {
        let avc = AVCStream(pocType: 1, cycle: [4], offsetForNonRef: -2)
        // I0 P B P B: the non-reference pictures between the reference ones they follow.
        let units = [avc.sequence(), avc.picture(), avc.slice(idr: true, frameNum: 0),
                     avc.slice(frameNum: 1), avc.slice(reference: false, frameNum: 2),
                     avc.slice(frameNum: 2), avc.slice(reference: false, frameNum: 3),
                     avc.slice(frameNum: 3, delta: 1)]
        let video = try Self.video(units, frames: 6)
        XCTAssertEqual(video.parameters?.pictureOrderCountType, 1)
        XCTAssertEqual(video.accessUnits.map(\.pictureOrderCount), [0, 4, 2, 8, 6, 13])
        XCTAssertEqual(video.accessUnits.map(\.displayIndex), [0, 2, 1, 4, 3, 5])
    }

    func testFieldPairsAreOneFrameShownByTheLeastOfTheirCounts() throws {
        let avc = AVCStream(pocType: 0, fields: true)
        // An IDR pair, a reference pair shown last, a non-reference pair between, then a lone field.
        let units = [avc.sequence(), avc.picture(),
                     avc.slice(idr: true, frameNum: 0, lsb: 0, bottom: false), avc.slice(frameNum: 0, lsb: 1, bottom: true),
                     avc.slice(frameNum: 1, lsb: 8, bottom: false), avc.slice(frameNum: 1, lsb: 9, bottom: true),
                     avc.slice(reference: false, frameNum: 2, lsb: 5, bottom: true), avc.slice(reference: false, frameNum: 2, lsb: 4, bottom: false),
                     avc.slice(frameNum: 2, lsb: 12, bottom: false)]
        let video = try Self.video(units, frames: 4, rows: 64)
        XCTAssertEqual(video.parameters?.isInterlaced, true)
        XCTAssertEqual(video.parameters?.isMBAFF, false)
        XCTAssertEqual(video.parameters?.height, 64)
        XCTAssertTrue(video.hasFieldPictures)
        XCTAssertEqual(video.accessUnits.map(\.structure), [.fieldPair, .fieldPair, .fieldPair, .field])
        XCTAssertEqual(video.accessUnits.map(\.nalUnits.count), [4, 2, 2, 1])
        XCTAssertEqual(video.accessUnits.map(\.pictureOrderCount), [0, 8, 4, 12])
        XCTAssertEqual(video.accessUnits.map(\.displayIndex), [0, 2, 1, 3])
        XCTAssertEqual(video.accessUnits.map(\.isRandomAccess), [true, false, false, false])
        XCTAssertTrue(video.deviations.isEmpty, "\(video.deviations)")

        // A frame of an interlaced sequence: its bottom field counted from delta_pic_order_cnt_bottom.
        let frames = AVCStream(pocType: 0, fields: true, bottomPresent: true)
        let coded = try Self.video([frames.sequence(), frames.picture(), frames.slice(idr: true, frameNum: 0, lsb: 2, delta: -2),
                                    frames.slice(frameNum: 1, lsb: 6, delta: 1)], frames: 2, rows: 64)
        XCTAssertEqual(coded.accessUnits.map(\.structure), [.frame, .frame])
        XCTAssertEqual(coded.accessUnits.map(\.pictureOrderCount), [0, 6])
    }

    func testMemoryManagementOperation5StartsTheOrderAgain() throws {
        let avc = AVCStream(pocType: 0)
        // I0, then P with operation 5: counted 0, shown after the pictures before it, though its lsb is 8.
        let units = [avc.sequence(), avc.picture(), avc.slice(idr: true, frameNum: 0, lsb: 0),
                     avc.slice(p: true, frameNum: 1, lsb: 6),
                     avc.slice(p: true, frameNum: 2, lsb: 8, resetsOrder: true),
                     avc.slice(p: true, frameNum: 1, lsb: 4), avc.slice(reference: false, p: true, frameNum: 2, lsb: 2)]
        let video = try Self.video(units, frames: 5)
        XCTAssertEqual(video.accessUnits.map(\.pictureOrderCount), [0, 6, 0, 4, 2])
        XCTAssertEqual(video.accessUnits.map(\.displayIndex), [0, 1, 2, 4, 3])

        // Type 2: frame_num starts again from 0 after it, FrameNumOffset too.
        let type2 = AVCStream(pocType: 2)
        let again = try Self.video([type2.sequence(), type2.picture(), type2.slice(idr: true, frameNum: 0),
                                    type2.slice(p: true, frameNum: 1), type2.slice(p: true, frameNum: 2, resetsOrder: true),
                                    type2.slice(p: true, frameNum: 1)], frames: 4)
        XCTAssertEqual(again.accessUnits.map(\.pictureOrderCount), [0, 2, 0, 2])
        XCTAssertEqual(again.accessUnits.map(\.displayIndex), [0, 1, 2, 3])
    }

    func testRecoveryPointsAreEntryPointsForThePicturesShownFromThem() throws {
        let avc = AVCStream(pocType: 0)
        // SEI: recovery_point (payloadType 6, 1 byte), recovery_frame_cnt 0, exact_match 1, broken_link 0, changing_slice_group_idc 0.
        var recovery = Bits()
        recovery.put(6, 8); recovery.put(1, 8); recovery.ue(0); recovery.put(1, 1); recovery.put(0, 1); recovery.put(0, 2); recovery.put(1, 1)
        recovery.put(0, 2)
        // A count of 2: not an entry point.
        var gradual = Bits()
        gradual.put(6, 8); gradual.put(1, 8); gradual.ue(2); gradual.put(0, 5)
        // Open GOPs: I0 P4 B2 | SEI I8 B6 P12 B10 | SEI(2) P14
        let units = [avc.sequence(), avc.picture(), avc.slice(idr: true, frameNum: 0, lsb: 0),
                     avc.slice(p: true, frameNum: 1, lsb: 4), avc.slice(reference: false, p: true, frameNum: 2, lsb: 2),
                     recovery.nal([0x06]), avc.slice(frameNum: 2, lsb: 8), avc.slice(reference: false, p: true, frameNum: 3, lsb: 6),
                     avc.slice(p: true, frameNum: 3, lsb: 12), avc.slice(reference: false, p: true, frameNum: 4, lsb: 10),
                     gradual.nal([0x06]), avc.slice(p: true, frameNum: 4, lsb: 14)]
        let video = try Self.video(units, frames: 8)
        XCTAssertEqual(video.accessUnits.map(\.displayIndex), [0, 2, 1, 4, 3, 6, 5, 7])
        XCTAssertEqual(video.accessUnits.map(\.isRecoveryPoint), [false, false, false, true, false, false, false, false])
        XCTAssertEqual(video.entryPoints, [0, 3])
        XCTAssertEqual(video.accessUnits[3].nalUnits.map(video.nalUnitType), [6, 1])
        // The last picture is decoded from the recovery point, not from the start.
        XCTAssertEqual(video.decodingRange(forDisplayIndex: 7)?.lowerBound, 3)
        XCTAssertEqual(video.decodingRange(forDisplayIndex: 4)?.lowerBound, 3)
        // B6, shown before I8, refers to P4: from the IDR picture.
        XCTAssertEqual(video.decodingRange(forDisplayIndex: 3)?.lowerBound, 0)
        XCTAssertTrue(video.isDecodable(displayIndex: 5, from: 3))
        XCTAssertFalse(video.isDecodable(displayIndex: 3, from: 3))
        XCTAssertTrue(video.isDecodable(displayIndex: 1, from: 0))
    }

    func testTheNonBaseViewsOfMVCAreReported() throws {
        let avc = AVCStream(pocType: 2)
        // A coded slice extension (type 20): svc_extension_flag 0, non_idr_flag, priority_id, view_id 1, …
        let view: [UInt8] = [0x74, 0x40, 0x00, 0x40, 0x07, 0x88, 0x80]
        // The prefix NAL unit of the base view (type 14) goes with its picture.
        let prefix: [UInt8] = [0x6E, 0x40, 0x00, 0x00, 0x07]
        let units = [avc.sequence(), avc.picture(), prefix, avc.slice(idr: true, frameNum: 0), view,
                     prefix, avc.slice(frameNum: 1), view]
        let video = try Self.video(units, frames: 2)
        XCTAssertEqual(video.secondaryViews, [1])
        XCTAssertEqual(video.accessUnits.count, 2)
        XCTAssertEqual(video.accessUnits[1].nalUnits.map(video.nalUnitType), [14, 1, 20])
    }
}
