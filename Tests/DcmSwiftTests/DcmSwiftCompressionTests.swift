import Foundation
import XCTest
@testable import DcmSwift

/// Compressing instances: the counterpart of `DICOMDecompression` (PS3.5 8.2,
/// A.4; PS3.3 C.7.6.1.1.5, C.7.6.3). Lossless targets give back every stored
/// value; lossy ones stay within their bound and mark the image as lossy.
final class DcmSwiftCompressionTests: XCTestCase {
    private typealias Target = DICOMCompression.Target

    private func corpus(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Corpus/\(name)")
    }

    override func setUp() {
        super.setUp()
        DICOMCapabilities.isHTJ2KEnabled = true
    }

    override func tearDown() {
        DICOMCapabilities.isHTJ2KEnabled = DICOMCapabilities.isHTJ2KEnabledByDefault
        super.tearDown()
    }

    /// An image of the synthetic CT of the corpus, its pixels replaced: a gradient with some texture, so that each
    /// codec has something to do.
    private func image(rows: Int = 32, columns: Int = 40, frames: Int = 1, samples: Int = 1, photometric: String = "MONOCHROME2",
                       allocated: Int = 16, stored: Int = 12, signed: Bool = false, planar: Int = 0) throws -> DicomFile {
        let file = try XCTUnwrap(DicomFile(forPath: corpus("CT_ExplicitVRLittleEndian_SINGLE_MONOCHROME2_16.dcm").path))
        let dataSet = file.dataset!
        _ = dataSet.set(value: UInt16(rows), forTagName: "Rows")
        _ = dataSet.set(value: UInt16(columns), forTagName: "Columns")
        _ = dataSet.set(value: UInt16(samples), forTagName: "SamplesPerPixel")
        _ = dataSet.set(value: photometric, forTagName: "PhotometricInterpretation")
        _ = dataSet.set(value: UInt16(allocated), forTagName: "BitsAllocated")
        _ = dataSet.set(value: UInt16(stored), forTagName: "BitsStored")
        _ = dataSet.set(value: UInt16(stored - 1), forTagName: "HighBit")
        _ = dataSet.set(value: UInt16(signed ? 1 : 0), forTagName: "PixelRepresentation")
        if samples > 1 {
            _ = dataSet.set(value: UInt16(planar), forTagName: "PlanarConfiguration")
            // RGB images are no CT: secondary capture.
            _ = dataSet.set(value: "1.2.840.10008.5.1.4.1.1.7", forTagName: "SOPClassUID")
        }
        if frames > 1 { _ = dataSet.set(value: String(frames), forTagName: "NumberOfFrames") }
        let low: Int64 = signed ? -(1 << (stored - 1)) : 0
        let high: Int64 = signed ? (1 << (stored - 1)) - 1 : (1 << stored) - 1
        var bytes = [UInt8]()
        var seed: UInt64 = 0x9E37_79B9
        for frame in 0..<frames {
            var planes = [[Int64]](repeating: [], count: samples)
            for row in 0..<rows {
                for column in 0..<columns {
                    for sample in 0..<samples {
                        seed = seed &* 6364136223846793005 &+ 1442695040888963407
                        let noise = Int64(seed >> 60) - 8
                        let ramp = (Int64(row * columns + column) * (high - low)) / Int64(rows * columns)
                        let value = min(high, max(low, low + ramp + noise * Int64(1 + sample) + Int64(frame * 3)))
                        planes[sample].append(value)
                    }
                }
            }
            let order: [(Int, Int)] = planar == 1
                ? (0..<samples).flatMap { s in (0..<(rows * columns)).map { (s, $0) } }
                : (0..<(rows * columns)).flatMap { p in (0..<samples).map { ($0, p) } }
            for (sample, pixel) in order {
                let cell = UInt64(bitPattern: planes[sample][pixel]) & ((1 << UInt64(stored)) - 1)
                bytes.append(UInt8(cell & 0xFF))
                if allocated == 16 { bytes.append(UInt8(cell >> 8)) }
            }
        }
        if bytes.count % 2 == 1 { bytes.append(0) }
        let element = try XCTUnwrap(dataSet.set(value: Data(bytes), forTagName: "PixelData"))
        element.vr = allocated > 8 ? .OW : .OB
        return file
    }

    /// The stored values of every frame of a data set, decoded when encapsulated; with the description that applies.
    private func storedValues(_ dataSet: DataSet) throws -> ([[Int64]], DICOMPixelDescription) {
        if dataSet.element(forTagName: "PixelData") is DataSequence {
            let encapsulated = try DICOMEncapsulatedPixelData(dataset: dataSet)
            var frames: [[Int64]] = []
            var description: DICOMPixelDescription?
            for frame in 0..<encapsulated.description.numberOfFrames {
                let decoded = try encapsulated.decodedFrame(frame)
                description = decoded.description
                frames.append(try DICOMNativePixelData(description: decoded.description, decodedFrames: decoded.data).storedValues(frame: 0))
            }
            return (frames, try XCTUnwrap(description))
        }
        let native = try DICOMNativePixelData(dataset: dataSet)
        let description = native.description
        // Color by pixel, whatever the Planar Configuration.
        let frames = try (0..<description.numberOfFrames).map { try native.storedValues(frame: $0) }
        return (frames, description)
    }

    /// A data set written in its syntax, and read back as a receiver would.
    private func reread(_ dataSet: DataSet) throws -> DataSet {
        let syntax = try XCTUnwrap(dataSet.transferSyntax?.tsUID)
        let read = try DICOMDataSetCoding.decode(try DICOMDataSetCoding.encode(dataSet, transferSyntax: syntax), transferSyntax: syntax)
        read.transferSyntax = TransferSyntax(syntax)
        return read
    }

    /// Where the compressed files go for DCMTK, when asked (`DCMSWIFT_COMPRESSION_OUT`).
    private func keep(_ file: DicomFile, _ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["DCMSWIFT_COMPRESSION_OUT"] else { return }
        XCTAssertTrue(file.write(atPath: URL(fileURLWithPath: folder).appendingPathComponent(name + ".dcm").path), name)
    }

    private struct Case {
        let name: String
        let make: () throws -> DicomFile
    }

    private var cases: [Case] {
        [Case(name: "mono8") { try self.image(allocated: 8, stored: 8) },
         Case(name: "mono12") { try self.image() },
         Case(name: "mono16") { try self.image(stored: 16) },
         Case(name: "signed16") { try self.image(stored: 16, signed: true) },
         Case(name: "signed12") { try self.image(signed: true) },
         Case(name: "rgb8") { try self.image(samples: 3, photometric: "RGB", allocated: 8, stored: 8) },
         Case(name: "rgb8planar") { try self.image(samples: 3, photometric: "RGB", allocated: 8, stored: 8, planar: 1) },
         Case(name: "multi12") { try self.image(frames: 3) },
         Case(name: "rgb8multi") { try self.image(frames: 2, samples: 3, photometric: "RGB", allocated: 8, stored: 8) }]
    }

    func testEveryLosslessTargetGivesBackEveryStoredValue() throws {
        var compressed = 0, refused: [String] = []
        for target in Target.lossless {
            for item in cases {
                let file = try item.make()
                let dataSet = try XCTUnwrap(file.dataset)
                let (before, description) = try storedValues(dataSet)
                let label = "\(target.name) \(item.name)"
                if let reason = DICOMCompression.refusal(target, for: description) {
                    refused.append("\(label): \(reason)")
                    XCTAssertThrowsError(try DICOMCompression.compress(dataSet, from: TransferSyntax.explicitVRLittleEndian, to: target), label)
                    XCTAssertNil(dataSet.element(forTagName: "PixelData") as? DataSequence, "\(label): left as it was")
                    continue
                }
                let uid = dataSet.string(forTag: "SOPInstanceUID")
                keep(file, "lossless-\(target.transferSyntaxUID)-\(item.name)-native")
                let result = try DICOMCompression.compress(dataSet, from: TransferSyntax.explicitVRLittleEndian, to: target)
                compressed += 1
                XCTAssertEqual(result.frames, description.numberOfFrames, label)
                XCTAssertEqual(dataSet.string(forTag: "SOPInstanceUID"), uid, "\(label): the same instance")
                XCTAssertEqual(dataSet.string(forTag: "TransferSyntaxUID"), target.transferSyntaxUID, label)
                XCTAssertNil(dataSet.string(forTag: "LossyImageCompression"), label)
                if description.samplesPerPixel > 1 { XCTAssertEqual(dataSet.integer16(forTag: "PlanarConfiguration"), 0, label) }
                let read = try reread(dataSet)
                let (after, decoded) = try storedValues(read)
                XCTAssertEqual(after, before, "\(label): every stored value")
                XCTAssertEqual(decoded.isSigned, description.isSigned, label)
                keep(file, "lossless-\(target.transferSyntaxUID)-\(item.name)")
            }
        }
        // What each encoder cannot write is said, not attempted.
        XCTAssertEqual(compressed, 61, refused.joined(separator: "\n"))
        XCTAssertTrue(refused.contains { $0.hasPrefix("JPEG XL Lossless signed16") && $0.contains("unsigned") }, refused.joined(separator: "\n"))
    }

    func testTheBasicOffsetTableOrTheExtendedOneLocatesEachFrame() throws {
        for table in [DICOMCompression.OffsetTable.basic, .extended] {
            let file = try image(frames: 4)
            let dataSet = try XCTUnwrap(file.dataset)
            let (before, _) = try storedValues(dataSet)
            let result = try DICOMCompression.compress(dataSet, from: TransferSyntax.explicitVRLittleEndian, to: .jpegLSLossless, offsetTable: table)
            XCTAssertEqual(result.usesExtendedOffsetTable, table == .extended)
            let read = try reread(dataSet)
            let sequence = try XCTUnwrap(read.element(forTagName: "PixelData") as? DataSequence)
            XCTAssertEqual(sequence.items.count, 5, "an offset table, then one Fragment a frame")
            let basic = sequence.items[0].data ?? Data()
            if table == .extended {
                XCTAssertTrue(basic.isEmpty, "the Basic Offset Table is empty beside the Extended one (PS3.5 A.4)")
                let offsets = try XCTUnwrap(read.element(forTagName: "ExtendedOffsetTable")?.data)
                let lengths = try XCTUnwrap(read.element(forTagName: "ExtendedOffsetTableLengths")?.data)
                XCTAssertEqual(offsets.count, 32)
                XCTAssertEqual(lengths.count, 32)
                let second = offsets.subdata(in: 8..<16).withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) }
                XCTAssertEqual(second, UInt64(8 + (sequence.items[1].data?.count ?? 0)))
            } else {
                XCTAssertEqual(basic.count, 16)
                XCTAssertNil(read.element(forTagName: "ExtendedOffsetTable"))
            }
            XCTAssertEqual(try storedValues(read).0, before)
        }
    }

    func testCompressedSourcesAreDecodedFirst() throws {
        // RLE PALETTE COLOR, several frames, to JPEG-LS: the same values.
        let rle = try XCTUnwrap(DicomFile(forPath: corpus("US_RLELossless_MULTI_PALETTE_COLOR_8.dcm").path)?.dataset)
        let (before, _) = try storedValues(rle)
        try DICOMCompression.compress(rle, from: DICOMRLECodec.transferSyntaxUID, to: .jpegLSLossless)
        XCTAssertEqual(try storedValues(try reread(rle)).0, before)
        XCTAssertEqual(rle.string(forTag: "PhotometricInterpretation"), "PALETTE COLOR")

        // A JPEG Baseline image recompressed losslessly stays marked lossy (PS3.3 C.7.6.1.1.5).
        let jpeg = try XCTUnwrap(DicomFile(forPath: corpus("US_JPEGBaseline_SINGLE_YBR_FULL_422_8.dcm").path)?.dataset)
        try DICOMCompression.compress(jpeg, from: DICOMJPEGBaselineCodec.baseline, to: .jpeg2000Lossless)
        XCTAssertEqual(jpeg.string(forTag: "LossyImageCompression"), "01")
        XCTAssertEqual(jpeg.string(forTag: "PhotometricInterpretation"), "YBR_RCT")

        // A refusal leaves a compressed data set as it was.
        let signed = try XCTUnwrap(DicomFile(forPath: corpus("CT_JPEGLosslessSV1_SINGLE_MONOCHROME2_16.dcm").path)?.dataset)
        let description = try DICOMPixelDescription(dataset: signed)
        XCTAssertThrowsError(try DICOMCompression.compress(signed, from: DICOMJPEGLosslessCodec.firstOrderPrediction,
                                                           to: .jpegBaseline(quality: 90), newSOPInstanceUID: "2.25.1"))
        XCTAssertTrue(signed.element(forTagName: "PixelData") is DataSequence)
        XCTAssertEqual(try DICOMPixelDescription(dataset: signed), description)
    }

    func testDataOutsideTheStoredBitsIsNotLostInSilence() throws {
        let file = try image(allocated: 16, stored: 12)
        let dataSet = try XCTUnwrap(file.dataset)
        var pixels = try XCTUnwrap(dataSet.element(forTagName: "PixelData")?.data)
        pixels[1] |= 0x80
        _ = dataSet.set(value: pixels, forTagName: "PixelData")
        XCTAssertThrowsError(try DICOMCompression.compress(dataSet, from: TransferSyntax.explicitVRLittleEndian, to: .rle)) { error in
            XCTAssertTrue("\(error)".contains("outside"), "\(error)")
        }
    }

    func testLossyTargetsStayWithinTheirBoundAndMarkTheImage() throws {
        let bounds: [(Target, String, () throws -> DicomFile, (Double, Int64) -> Bool)] = [
            (.jpegBaseline(quality: 90), "mono8", { try self.image(allocated: 8, stored: 8) }, { mean, _ in mean < 4 }),
            (.jpegBaseline(quality: 90), "rgb8", { try self.image(samples: 3, photometric: "RGB", allocated: 8, stored: 8) }, { mean, _ in mean < 10 }),
            (.jpegExtended(quality: 90), "mono12", { try self.image() }, { mean, _ in mean < 40 }),
            (.jpegLSNearLossless(near: 3), "mono16", { try self.image(stored: 16) }, { _, max in max <= 3 }),
            (.jpegLSNearLossless(near: 2), "rgb8", { try self.image(samples: 3, photometric: "RGB", allocated: 8, stored: 8) }, { _, max in max <= 2 }),
            (.jpeg2000(ratio: 10), "signed16", { try self.image(stored: 16, signed: true) }, { mean, _ in mean < 2000 }),
            (.jpeg2000(ratio: 10), "rgb8", { try self.image(samples: 3, photometric: "RGB", allocated: 8, stored: 8) }, { mean, _ in mean < 8 }),
            (.htj2k(quantizationStep: 0.005), "mono12", { try self.image(frames: 2) }, { mean, _ in mean < 40 }),
            (.jpegXL(distance: 1), "mono12", { try self.image() }, { mean, _ in mean < 40 }),
            (.jpegXL(distance: 1), "rgb8", { try self.image(samples: 3, photometric: "RGB", allocated: 8, stored: 8) }, { mean, _ in mean < 8 }),
        ]
        for (target, name, make, withinBound) in bounds {
            let label = "\(target.name) \(name)"
            let file = try make()
            let dataSet = try XCTUnwrap(file.dataset)
            let (before, _) = try storedValues(dataSet)
            XCTAssertThrowsError(try DICOMCompression.compress(dataSet, from: TransferSyntax.explicitVRLittleEndian, to: target), label) { error in
                XCTAssertEqual(error as? DICOMCompression.Failure, .newSOPInstanceUIDRequired)
            }
            _ = dataSet.set(value: "ORIGINAL\\PRIMARY\\AXIAL", forTagName: "ImageType")
            keep(file, "lossy-\(target.transferSyntaxUID)-\(name)-native")
            let result = try DICOMCompression.compress(dataSet, from: TransferSyntax.explicitVRLittleEndian, to: target, newSOPInstanceUID: "2.25.4840001")
            XCTAssertGreaterThan(result.ratio, 1, label)
            XCTAssertEqual(dataSet.string(forTag: "SOPInstanceUID"), "2.25.4840001", label)
            XCTAssertEqual(dataSet.string(forTag: "MediaStorageSOPInstanceUID"), "2.25.4840001", label)
            XCTAssertEqual(dataSet.string(forTag: "LossyImageCompression"), "01", label)
            XCTAssertEqual(dataSet.string(forTag: "LossyImageCompressionMethod"), target.lossyMethod, label)
            XCTAssertEqual(Double(dataSet.string(forTag: "LossyImageCompressionRatio") ?? "") ?? 0, result.ratio, accuracy: 0.01, label)
            XCTAssertEqual(dataSet.string(forTag: "ImageType")?.split(separator: "\\").first, "DERIVED", label)
            XCTAssertTrue(dataSet.string(forTag: "DerivationDescription")?.contains("Lossy compression") == true, label)
            let (after, _) = try storedValues(try reread(dataSet))
            let differences = zip(before.joined(), after.joined()).map { abs($0 - $1) }
            XCTAssertEqual(differences.count, before.joined().count, label)
            let mean = Double(differences.reduce(0, +)) / Double(max(1, differences.count))
            XCTAssertTrue(withinBound(mean, differences.max() ?? 0), "\(label): mean \(mean), max \(differences.max() ?? 0)")
            keep(file, "lossy-\(target.transferSyntaxUID)-\(name)")
        }

        // A second lossy compression adds its method and ratio after the first.
        let file = try image(allocated: 8, stored: 8)
        let dataSet = try XCTUnwrap(file.dataset)
        try DICOMCompression.compress(dataSet, from: TransferSyntax.explicitVRLittleEndian, to: .jpegBaseline(quality: 80), newSOPInstanceUID: "2.25.11")
        try DICOMCompression.compress(dataSet, from: DICOMJPEGBaselineCodec.baseline, to: .jpeg2000(ratio: 5), newSOPInstanceUID: "2.25.12")
        XCTAssertEqual(dataSet.string(forTag: "LossyImageCompressionMethod"), "ISO_10918_1\\ISO_15444_1")
        XCTAssertEqual(dataSet.string(forTag: "LossyImageCompressionRatio")?.split(separator: "\\").count, 2)
    }

    func testWhatAnEncoderCannotWriteIsRefusedWithItsReason() throws {
        func description(_ file: DicomFile) throws -> DICOMPixelDescription { try DICOMPixelDescription(dataset: XCTUnwrap(file.dataset)) }
        let signed = try description(image(stored: 16, signed: true))
        let mono16 = try description(image(stored: 16))
        let rgb = try description(image(samples: 3, photometric: "RGB", allocated: 8, stored: 8))
        let palette = try description(image(photometric: "PALETTE COLOR", allocated: 8, stored: 8))
        XCTAssertNotNil(DICOMCompression.refusal(.jpegBaseline(quality: 90), for: signed))
        XCTAssertNotNil(DICOMCompression.refusal(.jpegBaseline(quality: 90), for: mono16), "16 bits stored")
        XCTAssertNotNil(DICOMCompression.refusal(.jpegExtended(quality: 90), for: mono16), "16 bits stored")
        XCTAssertNotNil(DICOMCompression.refusal(.jpegXLLossless, for: signed))
        XCTAssertNotNil(DICOMCompression.refusal(.jpegLSNearLossless(near: 2), for: signed), "the error would not stay within NEAR")
        XCTAssertNil(DICOMCompression.refusal(.jpegLSLossless, for: signed))
        XCTAssertNotNil(DICOMCompression.refusal(.jpeg2000(ratio: 10), for: palette))
        XCTAssertNotNil(DICOMCompression.refusal(.jpegLSNearLossless(near: 2), for: palette))
        XCTAssertNil(DICOMCompression.refusal(.jpegLSLossless, for: palette))
        XCTAssertNil(DICOMCompression.refusal(.jpegBaseline(quality: 90), for: rgb))
        DICOMCapabilities.isHTJ2KEnabled = false
        XCTAssertEqual(DICOMCompression.refusal(.htj2kLossless, for: mono16), "The HTJ2K codec is turned off")
        DICOMCapabilities.isHTJ2KEnabled = true
        XCTAssertEqual(Target(transferSyntaxUID: "1.2.840.10008.1.2.4.80"), .jpegLSLossless)
        XCTAssertNil(Target(transferSyntaxUID: TransferSyntax.explicitVRLittleEndian))
        XCTAssertNil(Target(transferSyntaxUID: TransferSyntax.deflatedExplicitVRLittleEndian))
    }

    func testTheRateOfALossyTargetIsBoundedAsItsEncoderIsAndReachesTheFile() throws {
        func description(_ file: DicomFile) throws -> DICOMPixelDescription { try DICOMPixelDescription(dataset: XCTUnwrap(file.dataset)) }
        let mono8 = try description(image(allocated: 8, stored: 8))
        let mono12 = try description(image())
        // The bounds of each encoder, said before anything is encoded.
        XCTAssertNil(DICOMCompression.refusal(.jpegBaseline(quality: 1), for: mono8))
        XCTAssertNil(DICOMCompression.refusal(.jpegBaseline(quality: 100), for: mono8))
        XCTAssertNotNil(DICOMCompression.refusal(.jpegBaseline(quality: 0), for: mono8))
        XCTAssertNotNil(DICOMCompression.refusal(.jpegExtended(quality: 101), for: mono12))
        XCTAssertNil(DICOMCompression.refusal(.jpegLSNearLossless(near: 127), for: mono8))
        XCTAssertEqual(DICOMCompression.refusal(.jpegLSNearLossless(near: 128), for: mono8), "NEAR 128 is not from 1 to 127 for 8 bits stored",
                       "T.87 C.2.1: at most half the largest value")
        XCTAssertNil(DICOMCompression.refusal(.jpegLSNearLossless(near: 255), for: mono12))
        XCTAssertNotNil(DICOMCompression.refusal(.jpegLSNearLossless(near: 256), for: mono12))
        XCTAssertNotNil(DICOMCompression.refusal(.jpegLSNearLossless(near: 0), for: mono12))
        XCTAssertNotNil(DICOMCompression.refusal(.jpeg2000(ratio: 1), for: mono12))
        XCTAssertNotNil(DICOMCompression.refusal(.jpeg2000(ratio: .infinity), for: mono12))
        XCTAssertNil(DICOMCompression.refusal(.jpeg2000(ratio: 1.5), for: mono12))
        XCTAssertNil(DICOMCompression.refusal(.jpegXL(distance: 0.01), for: mono12))
        XCTAssertNil(DICOMCompression.refusal(.jpegXL(distance: 25), for: mono12))
        XCTAssertNotNil(DICOMCompression.refusal(.jpegXL(distance: 0.005), for: mono12))
        XCTAssertNotNil(DICOMCompression.refusal(.jpegXL(distance: 26), for: mono12))
        let near = try image(allocated: 8, stored: 8)
        XCTAssertThrowsError(try DICOMCompression.compress(XCTUnwrap(near.dataset), from: TransferSyntax.explicitVRLittleEndian,
                                                           to: .jpegLSNearLossless(near: 200), newSOPInstanceUID: "2.25.13")) { error in
            XCTAssertEqual(error as? DICOMCompression.Failure, .refused("NEAR 200 is not from 1 to 127 for 8 bits stored"))
        }

        // A rate set is the one encoded: told in Derivation Description, and a stronger one compresses more.
        let pairs: [(Target, Target, String, Bool)] = [
            (.jpegBaseline(quality: 95), .jpegBaseline(quality: 30), "quality 30", true),
            (.jpegExtended(quality: 95), .jpegExtended(quality: 30), "quality 30", false),
            (.jpegLSNearLossless(near: 1), .jpegLSNearLossless(near: 12), "NEAR 12", false),
            (.jpeg2000(ratio: 4), .jpeg2000(ratio: 25), "target ratio 25:1", false),
            (.jpegXL(distance: 0.5), .jpegXL(distance: 6), "distance 6.0", false),
        ]
        for (gentle, strong, told, eightBits) in pairs {
            var ratios: [Double] = []
            var errors: [Int64] = []
            for target in [gentle, strong] {
                let file = try eightBits ? image(rows: 64, columns: 64, allocated: 8, stored: 8) : image(rows: 64, columns: 64)
                let dataSet = try XCTUnwrap(file.dataset)
                let (before, _) = try storedValues(dataSet)
                let result = try DICOMCompression.compress(dataSet, from: TransferSyntax.explicitVRLittleEndian, to: target,
                                                           newSOPInstanceUID: "2.25.14")
                ratios.append(result.ratio)
                XCTAssertEqual(Double(dataSet.string(forTag: "LossyImageCompressionRatio") ?? "") ?? 0, result.ratio, accuracy: 0.01, target.name)
                XCTAssertTrue(dataSet.string(forTag: "DerivationDescription")?.contains(target.name) == true, target.name)
                let (after, _) = try storedValues(try reread(dataSet))
                errors.append(zip(before.joined(), after.joined()).map { abs($0 - $1) }.max() ?? 0)
                if case .jpegLSNearLossless(let near) = target { XCTAssertLessThanOrEqual(errors.last ?? 0, Int64(near), target.name) }
            }
            XCTAssertTrue(strong.name.hasSuffix(told), strong.name)
            XCTAssertGreaterThan(ratios[1], ratios[0], "\(strong.name) compresses more than \(gentle.name)")
            XCTAssertGreaterThanOrEqual(errors[1], errors[0], "\(strong.name) loses more than \(gentle.name)")
        }
    }
}
