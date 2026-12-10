import XCTest
@testable import DcmSwift

/// The Pixel Data of an image against its own attributes (PS3.5 8.1.1,
/// PS3.3 C.7.6.3, C.7.5.1.1.2, C.9.2): one synthetic image for each
/// deviation, found with its reference; a conforming image has none.
final class DcmSwiftPixelDataCheckTests: XCTestCase {
    typealias Writer = DcmSwiftFuzzTests.Writer

    /// An image in Explicit VR Little Endian, its elements in tag order.
    private struct Image {
        var rows: UInt16 = 4, columns: UInt16 = 4
        var samples: UInt16 = 1
        var photometric = "MONOCHROME2"
        var frames: Int? = nil
        var allocated: UInt16 = 16, stored: UInt16 = 12, highBit: UInt16 = 11
        var signed = false
        var smallest: Int? = nil, largest: Int? = nil
        var paddingValue: Int? = nil, paddingLimit: Int? = nil
        /// Pixel Padding Value written as US whatever Pixel Representation.
        var paddingUnsigned = false
        /// Elements of group 6000, written between group 0028 and Pixel Data.
        var overlay: ((inout Writer) -> Void)? = nil
        /// The sample cells, each of Bits Allocated bits; or the bytes as they are.
        var cells: [UInt16] = [UInt16](repeating: 100, count: 16)
        var bytes: [UInt8]? = nil
        var vr = "OW"

        func dataSet() throws -> DataSet {
            var writer = Writer()
            writer.text(0x0008, 0x0016, "UI", "1.2.840.10008.5.1.4.1.1.7")
            writer.us(0x0028, 0x0002, [samples])
            writer.text(0x0028, 0x0004, "CS", photometric)
            if samples > 1 { writer.us(0x0028, 0x0006, [0]) }
            if let frames { writer.text(0x0028, 0x0008, "IS", "\(frames)") }
            writer.us(0x0028, 0x0010, [rows])
            writer.us(0x0028, 0x0011, [columns])
            writer.us(0x0028, 0x0100, [allocated])
            writer.us(0x0028, 0x0101, [stored])
            writer.us(0x0028, 0x0102, [highBit])
            writer.us(0x0028, 0x0103, [signed ? 1 : 0])
            func word(_ element: UInt16, _ value: Int?) {
                guard let value else { return }
                writer.header(0x0028, element, signed ? "SS" : "US", 2)
                writer.u16(UInt16(truncatingIfNeeded: value))
            }
            word(0x0106, smallest)
            word(0x0107, largest)
            if paddingUnsigned, let paddingValue {
                writer.us(0x0028, 0x0120, [UInt16(truncatingIfNeeded: paddingValue)])
            } else {
                word(0x0120, paddingValue)
            }
            word(0x0121, paddingLimit)
            overlay?(&writer)
            let value = bytes ?? cells.flatMap { allocated == 8 ? [UInt8($0 & 0xFF)] : [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
            writer.header(0x7FE0, 0x0010, vr, UInt32(value.count))
            writer.bytes += value
            let bytes = DcmSwiftFuzzTests.part10(transferSyntax: TransferSyntax.explicitVRLittleEndian, dataSet: writer.bytes)
            let (dataSet, failure) = DicomInputStream(data: Data(bytes)).readPartialDataset()
            XCTAssertNil(failure)
            return dataSet
        }
    }

    private func checks(_ image: Image, maximumScannedBytes: Int = DICOMPixelDataCheck.defaultMaximumScannedBytes) throws -> [DICOMPixelDataCheck] {
        try XCTUnwrap(DICOMPixelDataCheck.checks(of: try image.dataSet(), maximumScannedBytes: maximumScannedBytes))
    }

    private func templates(_ checks: [DICOMPixelDataCheck]) -> [DICOMDiagnosticTemplate] { checks.map(\.diagnostic.template) }

    // MARK: Conforming images

    func testAConformingImageHasNoFinding() throws {
        XCTAssertEqual(try checks(Image(smallest: 100, largest: 100, paddingValue: 0)), [])
        // Signed values extended through the unused bits, or not: both are values of Bits Stored.
        XCTAssertEqual(try checks(Image(signed: true, smallest: -3, largest: 100,
                                        cells: [0xFFFD, 0x0FFD] + [UInt16](repeating: 100, count: 14))), [])
        // 8 bits, an odd count of bytes padded with 00H.
        XCTAssertEqual(try checks(Image(rows: 3, columns: 3, allocated: 8, stored: 8, highBit: 7,
                                        bytes: [UInt8](repeating: 7, count: 9) + [0], vr: "OB")), [])
        // Several frames.
        XCTAssertEqual(try checks(Image(frames: 3, cells: [UInt16](repeating: 100, count: 48))), [])
    }

    func testADataSetWithoutPixelDataIsNotAnImage() throws {
        var writer = Writer()
        writer.text(0x0008, 0x0016, "UI", "1.2.840.10008.5.1.4.1.1.88.11")
        let bytes = DcmSwiftFuzzTests.part10(transferSyntax: TransferSyntax.explicitVRLittleEndian, dataSet: writer.bytes)
        let dataSet = DicomInputStream(data: Data(bytes)).readPartialDataset().dataSet
        XCTAssertNil(DICOMPixelDataCheck.checks(of: dataSet))
    }

    // MARK: Length

    func testPixelDataShorterThanItsFrames() throws {
        let found = try checks(Image(frames: 2, cells: [UInt16](repeating: 100, count: 24)))
        XCTAssertEqual(found.count, 1)
        let check = try XCTUnwrap(found.first)
        XCTAssertEqual(check.severity, .error)
        XCTAssertEqual(check.tag, "(7FE0,0010)")
        XCTAssertEqual(check.reference, "PS3.5 8.1.1")
        XCTAssertEqual(check.message, "Pixel Data holds 48 bytes; Rows 4, Columns 4, Samples per Pixel 1, Bits Allocated 16 "
                       + "and Number of Frames 2 require 64: 16 bytes are missing")
    }

    func testPixelDataLongerThanItsFrames() throws {
        let found = try checks(Image(cells: [UInt16](repeating: 100, count: 20)))
        XCTAssertEqual(templates(found), [.pixelDataTooLong])
        XCTAssertEqual(found.first?.severity, .warning)
        XCTAssertTrue(found.first?.message.hasSuffix("require 32: 8 bytes follow the last frame") == true, found.first?.message ?? "")
    }

    func testThePaddingByteIsZero() throws {
        let found = try checks(Image(rows: 3, columns: 3, allocated: 8, stored: 8, highBit: 7,
                                     bytes: [UInt8](repeating: 7, count: 9) + [0x20], vr: "OB"))
        XCTAssertEqual(templates(found), [.pixelDataPaddingByte])
        XCTAssertEqual(found.first?.message, "the byte that pads Pixel Data to an even length is 20H, not 00H")
        XCTAssertEqual(found.first?.reference, "PS3.5 6.2, 8.1.1")
    }

    // MARK: Bits

    func testValuesOutsideBitsStored() throws {
        // Two samples with bits above High Bit 11: bits 15 and 12.
        let found = try checks(Image(cells: [0x8064, 0x1064] + [UInt16](repeating: 100, count: 14)))
        XCTAssertEqual(templates(found), [.pixelUnusedBitsSet])
        XCTAssertEqual(found.first?.severity, .warning)
        XCTAssertEqual(found.first?.reference, "PS3.5 8.1.1")
        XCTAssertEqual(found.first?.message,
                       "2 of 16 samples have a value outside the 12 Bits Stored (High Bit 11): bit 15, 12 set outside the stored bits")
    }

    func testASignedValueNotExtendedAsItsSignIsOutside() throws {
        // Positive (bit 11 clear) with bit 13 set: neither zero nor the sign.
        let found = try checks(Image(signed: true, cells: [0x2064] + [UInt16](repeating: 100, count: 15)))
        XCTAssertEqual(templates(found), [.pixelUnusedBitsSet])
        XCTAssertTrue(found.first?.message.contains("1 of 16 samples") == true)
    }

    func testTheSampleValuesOfLargePixelDataAreNotRead() throws {
        let found = try checks(Image(cells: [0x8064] + [UInt16](repeating: 100, count: 15)), maximumScannedBytes: 16)
        XCTAssertEqual(templates(found), [.pixelValuesNotScanned])
        XCTAssertEqual(found.first?.severity, .notice)
    }

    // MARK: Smallest and Largest Image Pixel Value

    func testSmallestAndLargestImagePixelValue() throws {
        var cells = [UInt16](repeating: 100, count: 16)
        cells[3] = 7
        cells[9] = 900
        XCTAssertEqual(try checks(Image(smallest: 7, largest: 900, cells: cells)), [])

        let found = try checks(Image(smallest: 0, largest: 4095, cells: cells))
        XCTAssertEqual(templates(found), [.smallestPixelValueMismatch, .largestPixelValueMismatch])
        XCTAssertEqual(found.map(\.tag), ["(0028,0106)", "(0028,0107)"])
        XCTAssertEqual(found.map(\.severity), [.warning, .warning])
        XCTAssertEqual(found.first?.message, "Smallest Image Pixel Value is 0; the smallest stored value is 7")
        XCTAssertEqual(found.last?.message, "Largest Image Pixel Value is 4095; the largest stored value is 900")
        XCTAssertEqual(found.first?.reference, "PS3.3 C.7.6.3")

        let inverted = try checks(Image(smallest: 900, largest: 7, cells: cells))
        XCTAssertEqual(templates(inverted), [.smallestAboveLargest, .smallestPixelValueMismatch, .largestPixelValueMismatch])
        XCTAssertEqual(inverted.first?.severity, .error)

        // Signed: the values are read with their sign.
        let signed = try checks(Image(signed: true, smallest: -5, largest: 100, cells: [0x0FFB] + [UInt16](repeating: 100, count: 15)))
        XCTAssertEqual(signed, [])
    }

    // MARK: Pixel Padding Value

    func testPixelPaddingValue() throws {
        let outside = try checks(Image(paddingValue: 5000))
        XCTAssertEqual(templates(outside), [.pixelPaddingOutOfRange])
        XCTAssertEqual(outside.first?.message,
                       "Pixel Padding Value 5000 is outside the values Bits Stored and Pixel Representation allow (0 to 4095)")
        XCTAssertEqual(outside.first?.reference, "PS3.3 C.7.5.1.1.2")
        XCTAssertEqual(outside.first?.tag, "(0028,0120)")

        // -2000 written as US 63536 beside signed pixels: the bits of a value of the image, said as a warning.
        let unsigned = try checks(Image(stored: 16, highBit: 15, signed: true, paddingValue: 63536, paddingUnsigned: true))
        XCTAssertEqual(templates(unsigned), [.pixelPaddingOutOfRange])
        XCTAssertEqual(unsigned.first?.severity, .warning)
        XCTAssertEqual(outside.first?.severity, .error)

        let alone = try checks(Image(paddingLimit: 10))
        XCTAssertEqual(templates(alone), [.pixelPaddingLimitAlone])
        XCTAssertEqual(alone.first?.severity, .error)

        let color = try checks(Image(samples: 3, photometric: "RGB", allocated: 8, stored: 8, highBit: 7, paddingValue: 0,
                                     bytes: [UInt8](repeating: 9, count: 48), vr: "OB"))
        XCTAssertEqual(templates(color), [.pixelPaddingNotMonochrome])
        XCTAssertEqual(color.first?.severity, .warning)
    }

    // MARK: Photometric Interpretation

    func testAPhotometricInterpretationOfCompressedImagesOnNativePixelData() throws {
        let found = try checks(Image(samples: 3, photometric: "YBR_RCT", allocated: 8, stored: 8, highBit: 7,
                                     bytes: [UInt8](repeating: 9, count: 48), vr: "OB"))
        XCTAssertEqual(templates(found), [.photometricOfCompressedPixelData])
        XCTAssertEqual(found.first?.tag, "(0028,0004)")
        XCTAssertEqual(found.first?.reference, "PS3.3 C.7.6.3.1.2")
    }

    // MARK: Attributes

    func testAnImagePixelDescriptionThatCannotBeUsed() throws {
        let found = try checks(Image(stored: 20))
        XCTAssertEqual(templates(found), [.pixelAttributeInvalid])
        XCTAssertEqual(found.first?.severity, .error)
        XCTAssertTrue(found.first?.message.hasPrefix("BitsStored is not valid") == true, found.first?.message ?? "")
    }

    // MARK: Overlay Planes

    private func overlay(rows: UInt16 = 4, columns: UInt16 = 4, type: String = "G", origin: Bool = true,
                         allocated: UInt16 = 1, position: UInt16 = 0, data: [UInt8]?) -> (inout Writer) -> Void {
        { writer in
            writer.us(0x6000, 0x0010, [rows])
            writer.us(0x6000, 0x0011, [columns])
            writer.text(0x6000, 0x0040, "CS", type)
            if origin {
                writer.header(0x6000, 0x0050, "SS", 4)
                writer.u16(1)
                writer.u16(1)
            }
            writer.us(0x6000, 0x0100, [allocated])
            writer.us(0x6000, 0x0102, [position])
            if let data {
                writer.header(0x6000, 0x3000, "OW", UInt32(data.count))
                writer.bytes += data
            }
        }
    }

    func testOverlayPlanesBesideThePixelData() throws {
        XCTAssertEqual(try checks(Image(overlay: overlay(data: [0xFF, 0x00]))), [])

        let short = try checks(Image(overlay: overlay(rows: 8, columns: 8, data: [0xFF, 0x00])))
        XCTAssertEqual(templates(short), [.overlayDataTooShort])
        XCTAssertEqual(short.first?.message, "Overlay 6000: Overlay Data holds 16 bits, fewer than the 64 of its rows, columns and frames")
        XCTAssertEqual(short.first?.tag, "(6000,3000)")
        XCTAssertEqual(short.first?.reference, "PS3.3 C.9.2")
        XCTAssertEqual(short.first?.severity, .error)

        let long = try checks(Image(overlay: overlay(data: [0xFF, 0, 0, 0, 0, 0])))
        XCTAssertEqual(templates(long), [.overlayDataTooLong])
        XCTAssertEqual(long.first?.message, "Overlay 6000: Overlay Data holds 6 bytes; its rows, columns and frames require 2")
        XCTAssertEqual(long.first?.severity, .warning)

        let attributes = try checks(Image(overlay: overlay(type: "X", origin: false, allocated: 8, position: 3, data: [0xFF, 0])))
        XCTAssertEqual(Set(templates(attributes)), [.overlayUnknownType, .overlayMissingOrigin, .overlayBitsAllocated, .overlayBitPosition])

        let missing = try checks(Image(overlay: overlay(data: nil)))
        XCTAssertEqual(templates(missing), [.overlayMissingData])
    }

    func testAnOverlayPlaneInThePixelData() throws {
        // Bit 12, above High Bit 11: the retired form, said as such, and its bit is not an unused one.
        let embedded = try checks(Image(overlay: overlay(allocated: 16, position: 12, data: nil),
                                        cells: [0x1064, 0x1064] + [UInt16](repeating: 100, count: 14)))
        XCTAssertEqual(templates(embedded), [.overlayEmbedded])
        XCTAssertEqual(embedded.first?.severity, .notice)
        XCTAssertEqual(embedded.first?.message, "Overlay 6000 is stored in bit 12 of the Pixel Data, a form retired from the Standard")

        // Bit 5 is one of the stored bits.
        let within = try checks(Image(overlay: overlay(allocated: 16, position: 5, data: nil)))
        XCTAssertEqual(templates(within), [.overlayBitWithinStored, .overlayEmbedded])
        XCTAssertEqual(within.first?.severity, .error)
    }

    // MARK: Lossless compression

    /// An 8×8 image of two frames, each encoded by `encode` with the layout the data set declares
    /// (or `encodedStored` bits), one Fragment a frame.
    private func compressed(
        _ transferSyntax: String, stored: Int = 12, encodedStored: Int? = nil,
        encode: (Data, DICOMPixelDescription) throws -> Data
    ) throws -> DataSet {
        let dataSet = DataSet()
        dataSet.transferSyntax = TransferSyntax(transferSyntax)
        _ = dataSet.set(value: UInt16(8), forTagName: "Rows")
        _ = dataSet.set(value: UInt16(8), forTagName: "Columns")
        _ = dataSet.set(value: UInt16(1), forTagName: "SamplesPerPixel")
        _ = dataSet.set(value: "MONOCHROME2", forTagName: "PhotometricInterpretation")
        _ = dataSet.set(value: UInt16(16), forTagName: "BitsAllocated")
        _ = dataSet.set(value: UInt16(stored), forTagName: "BitsStored")
        _ = dataSet.set(value: UInt16(stored - 1), forTagName: "HighBit")
        _ = dataSet.set(value: UInt16(0), forTagName: "PixelRepresentation")
        _ = dataSet.set(value: "2", forTagName: "NumberOfFrames")
        let bits = encodedStored ?? stored
        let layout = DICOMPixelDescription(
            rows: 8, columns: 8, samplesPerPixel: 1, photometricInterpretation: .monochrome2, bitsAllocated: 16,
            bitsStored: bits, highBit: bits - 1, isSigned: false, planarConfiguration: 0, numberOfFrames: 1)
        let sequence = PixelSequence(withTag: DataTag(withGroup: "7fe0", element: "0010"))
        sequence.vr = .OB
        sequence.length = -1
        var values = [Data()]
        for frame in 0..<2 {
            var native = Data()
            for pixel in 0..<64 {
                let value = UInt16((pixel * 61 + frame * 977) % (1 << bits))
                native.append(contentsOf: [UInt8(value & 0xFF), UInt8(value >> 8)])
            }
            values.append(try encode(native, layout))
        }
        for value in values {
            let item = DataItem(withTag: DataTag(withGroup: "fffe", element: "e000"), parent: sequence)
            item.data = value
            item.length = value.count
            sequence.items.append(item)
        }
        dataSet.add(element: sequence)
        return dataSet
    }

    func testLosslessCompressionIsVerifiedByEncodingAgain() throws {
        var syntaxes: [(String, (Data, DICOMPixelDescription) throws -> Data)] = [
            (DICOMRLECodec.transferSyntaxUID, { try DICOMRLECodec().encode($0, description: $1) }),
            (DICOMDeflatedFrameCodec.transferSyntaxUID, { frame, _ in try DICOMDeflatedFrameCodec().encode(frame) }),
            (DICOMJPEGLosslessCodec.firstOrderPrediction, { try DICOMJPEGLosslessCodec().encode($0, description: $1) }),
            // Another predictor than the one the verification encodes with.
            (DICOMJPEGLosslessCodec.processFourteen, { try DICOMJPEGLosslessCodec().encode($0, description: $1, predictor: 4) }),
            (DICOMJPEGLSCodec.lossless, { try DICOMJPEGLSCodec().encode($0, description: $1) }),
            (DICOMJPEG2000Codec.lossless, { try DICOMJPEG2000Codec().encode($0, description: $1).data }),
            (DICOMJPEGXLCodec.lossless, { try DICOMJPEGXLCodec().encode($0, description: $1).data }),
        ]
        if DICOMCapabilities.isHTJ2KEnabled {
            syntaxes.append((DICOMJPEG2000Codec.htj2kLossless, { try DICOMJPEG2000Codec().encodeHTJ2K($0, description: $1).data }))
        }
        for (uid, encode) in syntaxes {
            XCTAssertTrue(DICOMPixelDataCheck.canVerifyLossless(uid), uid)
            let dataSet = try compressed(uid, encode: encode)
            let before = try DICOMEncapsulatedPixelData(dataset: dataSet).encodedFrame(0)
            let found = try XCTUnwrap(DICOMPixelDataCheck.losslessRoundTrip(of: dataSet), uid)
            XCTAssertEqual(found.map(\.diagnostic.template), [.losslessFramesIdentical], "\(uid): \(found)")
            XCTAssertEqual(found.first?.severity, .notice)
            XCTAssertEqual(found.first?.reference, "PS3.5 8.2, A.4")
            XCTAssertTrue(found.first?.message.hasPrefix("2 frames decoded, encoded again as ") == true, found.first?.message ?? "")
            // One frame only, and the data set as it was.
            let one = try XCTUnwrap(DICOMPixelDataCheck.losslessRoundTrip(of: dataSet, frames: 1..<2))
            XCTAssertTrue(one.first?.message.hasPrefix("1 frames decoded") == true)
            XCTAssertEqual(try DICOMEncapsulatedPixelData(dataset: dataSet).encodedFrame(0), before)
            XCTAssertEqual(dataSet.transferSyntax?.tsUID, uid)
        }
    }

    func testWhatCannotBeVerifiedIsSaid() throws {
        // Native Pixel Data: nothing to verify.
        XCTAssertNil(DICOMPixelDataCheck.losslessRoundTrip(of: try Image().dataSet()))
        // A lossy Transfer Syntax: named, not verified.
        XCTAssertFalse(DICOMPixelDataCheck.canVerifyLossless(DICOMJPEGLSCodec.nearLossless))
        let lossy = try compressed(DICOMJPEGLSCodec.nearLossless) { try DICOMJPEGLSCodec().encode($0, description: $1, near: 2) }
        let found = try XCTUnwrap(DICOMPixelDataCheck.losslessRoundTrip(of: lossy))
        XCTAssertEqual(found.map(\.diagnostic.template), [.losslessNotVerifiable])
        XCTAssertEqual(found.first?.severity, .notice)
        // A frame that cannot be decoded: said with the reason, as a notice.
        let broken = try compressed(DICOMRLECodec.transferSyntaxUID) { _, _ in Data([1, 2, 3, 4]) }
        let unread = try XCTUnwrap(DICOMPixelDataCheck.losslessRoundTrip(of: broken))
        XCTAssertEqual(unread.map(\.diagnostic.template), [.losslessNotVerified])
    }

    func testAStreamOfMoreBitsThanBitsStoredDoesNotSurviveTheRoundTrip() throws {
        // The stream holds 16-bit values; the data set says 12 Bits Stored.
        let dataSet = try compressed(DICOMJPEGLosslessCodec.firstOrderPrediction, stored: 12, encodedStored: 16) {
            try DICOMJPEGLosslessCodec().encode($0, description: $1)
        }
        let found = try XCTUnwrap(DICOMPixelDataCheck.losslessRoundTrip(of: dataSet))
        // The first frame holds values of 12 bits only; the second does not come back the same.
        XCTAssertEqual(found.map(\.diagnostic.template), [.losslessFrameDiffers, .losslessFramesIdentical])
        XCTAssertEqual(found.first?.severity, .error)
        XCTAssertEqual(found.first?.tag, "(7FE0,0010)")
        XCTAssertTrue(found.first?.message.hasPrefix("frame 2 is not the same once decoded, encoded again as ") == true)
        XCTAssertTrue(found.first?.message.contains(" of 128 bytes differ, the first at byte ") == true)
    }

    // MARK: Messages

    func testEveryFindingIsATemplate() throws {
        let images = [
            Image(frames: 2, cells: [UInt16](repeating: 100, count: 24)),
            Image(smallest: 0, largest: 4095, paddingValue: 5000, cells: [0x8064] + [UInt16](repeating: 100, count: 15)),
            Image(overlay: overlay(rows: 8, columns: 8, type: "X", data: [0xFF, 0x00])),
        ]
        for image in images {
            for check in try checks(image) {
                XCTAssertNotEqual(check.diagnostic.template, .verbatim)
                XCTAssertFalse(check.reference.isEmpty)
                XCTAssertTrue(check.description.contains(check.tag))
            }
        }
    }
}
