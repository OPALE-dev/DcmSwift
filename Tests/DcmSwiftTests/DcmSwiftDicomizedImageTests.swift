import Foundation
import XCTest
@testable import DcmSwift
#if canImport(ImageIO) && canImport(CoreGraphics)
import CoreGraphics
import ImageIO
#endif

/// Images from outside DICOM in Secondary Capture (PS3.3 A.8) and VL
/// Photographic (A.32.4) instances; JPEG kept as it is (PS3.5 8.2.1, A.4).
final class DcmSwiftDicomizedImageTests: XCTestCase {
    /// The headers of a JPEG file, up to its scan: no entropy-coded data,
    /// which the header and the instance never read.
    static func jpeg(marker: UInt8 = 0xC0, precision: UInt8 = 8, rows: Int = 3, columns: Int = 5,
                     sampling: [UInt8] = [0x22, 0x11, 0x11], adobe: UInt8? = nil) -> Data {
        var bytes: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10] + Array("JFIF".utf8) + [0, 1, 1, 0, 0, 1, 0, 1, 0, 0]
        if let adobe {
            bytes += [0xFF, 0xEE, 0x00, 0x0E] + Array("Adobe".utf8) + [0, 100, 0, 0, 0, 0, adobe]
        }
        let components = sampling.count
        bytes += [0xFF, marker, 0x00, UInt8(8 + 3 * components), precision,
                  UInt8(rows >> 8), UInt8(rows & 0xFF), UInt8(columns >> 8), UInt8(columns & 0xFF), UInt8(components)]
        for (index, factors) in sampling.enumerated() { bytes += [UInt8(index + 1), factors, 0] }
        bytes += [0xFF, 0xDA, 0x00, 0x08, 0x01, 0x01, 0x00, 0x00, 0x3F, 0x00, 0x12, 0x34, 0xFF, 0xD9]
        return Data(bytes)
    }

    private func assertConforms(_ dataSet: DataSet, file: StaticString = #filePath, line: UInt = #line) {
        let findings = DICOMIODValidator().validate(dataSet).findings
        XCTAssertTrue(findings.isEmpty, findings.map(\.description).joined(separator: "\n"), file: file, line: line)
    }

    func testJPEGHeader() throws {
        let subsampled = try DICOMJPEGHeader(Self.jpeg())
        XCTAssertEqual([subsampled.rows, subsampled.columns, subsampled.components, subsampled.precision], [3, 5, 3, 8])
        XCTAssertEqual(subsampled.transferSyntaxUID, "1.2.840.10008.1.2.4.50")
        XCTAssertEqual(subsampled.photometricInterpretation, "YBR_FULL_422")
        XCTAssertEqual(try DICOMJPEGHeader(Self.jpeg(sampling: [0x11, 0x11, 0x11])).photometricInterpretation, "YBR_FULL")
        XCTAssertEqual(try DICOMJPEGHeader(Self.jpeg(sampling: [0x11, 0x11, 0x11], adobe: 0)).photometricInterpretation, "RGB")
        XCTAssertEqual(try DICOMJPEGHeader(Self.jpeg(sampling: [0x11])).photometricInterpretation, "MONOCHROME2")
        let extended = try DICOMJPEGHeader(Self.jpeg(marker: 0xC1, precision: 12, sampling: [0x11]))
        XCTAssertEqual(extended.transferSyntaxUID, "1.2.840.10008.1.2.4.51")

        // No DICOM Transfer Syntax holds these as they are.
        for (marker, precision) in [(UInt8(0xC2), UInt8(8)), (0xC3, 8), (0xC9, 8), (0xC0, 12)] {
            XCTAssertThrowsError(try DICOMJPEGHeader(Self.jpeg(marker: marker, precision: precision)))
        }
        XCTAssertThrowsError(try DICOMJPEGHeader(Data("not a JPEG".utf8)))
        XCTAssertThrowsError(try DICOMJPEGHeader(Self.jpeg().prefix(30)))
    }

    func testJPEGKeptAsItIs() throws {
        let jpeg = Self.jpeg()
        let context = DcmSwiftIODValidationTests.secondaryCaptureImage()
        let image = DICOMDicomizedImage(kind: .secondaryCapture, pixels: .jpeg(jpeg), origin: "scan.jpg")
        let dataSet = try image.dataSet(context: context, date: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(dataSet.string(forTag: "SOPClassUID"), "1.2.840.10008.5.1.4.1.1.7")
        XCTAssertEqual(dataSet.transferSyntax?.tsUID, "1.2.840.10008.1.2.4.50")
        XCTAssertEqual(dataSet.string(forTag: "PhotometricInterpretation"), "YBR_FULL_422")
        XCTAssertEqual(dataSet.string(forTag: "LossyImageCompression"), "01")
        XCTAssertEqual(dataSet.string(forTag: "LossyImageCompressionMethod"), "ISO_10918_1")
        XCTAssertEqual(dataSet.string(forTag: "DerivationDescription"), "scan.jpg")
        XCTAssertEqual(dataSet.string(forTag: "StudyInstanceUID"), context.string(forTag: "StudyInstanceUID"))
        XCTAssertEqual(dataSet.element(forTagName: "PatientName")?.textValues, ["Doe^Jane"])
        assertConforms(dataSet)

        // Through a Part 10 file: an empty Basic Offset Table, then the file.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dcmswift-\(UUID().uuidString).dcm")
        defer { try? FileManager.default.removeItem(at: url) }
        try dataSet.writePart10(to: url, transferSyntaxUID: "1.2.840.10008.1.2.4.50")
        let read = try XCTUnwrap(DicomFile(forPath: url.path)?.dataset)
        let fragments = try XCTUnwrap(read.element(forTagName: "PixelData") as? PixelSequence).items
        XCTAssertEqual(fragments.count, 2)
        XCTAssertEqual(fragments[0].length, 0)
        // Padded to an even length after the End Of Image marker (PS3.5 A.4).
        XCTAssertEqual(jpeg.count % 2, 1)
        XCTAssertEqual(fragments[1].data, jpeg + Data([0]))

        // A photograph of the same file.
        let photograph = try DICOMDicomizedImage(kind: .photograph, pixels: .jpeg(jpeg)).dataSet()
        XCTAssertEqual(photograph.string(forTag: "SOPClassUID"), "1.2.840.10008.5.1.4.1.1.77.1.4")
        XCTAssertEqual(photograph.string(forTag: "Modality"), "XC")
        assertConforms(photograph)
    }

    func testSamples() throws {
        // Single-frame, 16-bit grayscale: the bytes as given.
        let gray16 = Data((0..<12).flatMap { [UInt8($0), 0x80] })
        let samples = DICOMDicomizedImage.Samples(rows: 3, columns: 4, samplesPerPixel: 1, bitsAllocated: 16, frames: [gray16])
        let single = try DICOMDicomizedImage(kind: .secondaryCapture, pixels: .samples(samples)).dataSet()
        XCTAssertEqual(single.string(forTag: "SOPClassUID"), "1.2.840.10008.5.1.4.1.1.7")
        XCTAssertEqual(single.transferSyntax?.tsUID, TransferSyntax.explicitVRLittleEndian)
        XCTAssertEqual(single.element(forTagName: "PixelData")?.data, gray16)
        XCTAssertNil(single.element(forTagName: "LossyImageCompression"))
        assertConforms(single)

        // Several frames: the multi-frame Secondary Capture of their kind, frames as pages.
        let cases: [(Int, Int, String)] = [(1, 8, "1.2.840.10008.5.1.4.1.1.7.2"), (1, 16, "1.2.840.10008.5.1.4.1.1.7.3"),
                                           (3, 8, "1.2.840.10008.5.1.4.1.1.7.4")]
        for (channels, bits, sopClass) in cases {
            let frame = Data(count: 2 * 3 * channels * bits / 8)
            let pages = DICOMDicomizedImage.Samples(rows: 2, columns: 3, samplesPerPixel: channels, bitsAllocated: bits,
                                                    frames: [frame, frame, frame])
            let dataSet = try DICOMDicomizedImage(kind: .secondaryCapture, pixels: .samples(pages)).dataSet()
            XCTAssertEqual(dataSet.string(forTag: "SOPClassUID"), sopClass)
            XCTAssertEqual(dataSet.string(forTag: "NumberOfFrames"), "3")
            XCTAssertEqual(dataSet.element(forTagName: "PageNumberVector")?.textValues, ["1", "2", "3"])
            assertConforms(dataSet)
        }

        // What no IOD here holds.
        let rgb16 = DICOMDicomizedImage.Samples(rows: 1, columns: 1, samplesPerPixel: 3, bitsAllocated: 16,
                                                frames: [Data(count: 6), Data(count: 6)])
        XCTAssertThrowsError(try DICOMDicomizedImage(kind: .secondaryCapture, pixels: .samples(rgb16)).dataSet())
        XCTAssertThrowsError(try DICOMDicomizedImage(kind: .photograph, pixels: .samples(samples)).dataSet())
        let short = DICOMDicomizedImage.Samples(rows: 2, columns: 2, samplesPerPixel: 1, bitsAllocated: 8, frames: [Data(count: 3)])
        XCTAssertThrowsError(try DICOMDicomizedImage(kind: .secondaryCapture, pixels: .samples(short)).dataSet())
    }

    func testSeriesAndLossyHistory() throws {
        let frame = DICOMDicomizedImage.Samples(rows: 1, columns: 2, samplesPerPixel: 1, bitsAllocated: 8, frames: [Data([1, 2])])
        let first = try DICOMDicomizedImage(kind: .secondaryCapture, pixels: .samples(frame)).dataSet()
        let series = try XCTUnwrap(first.string(forTag: "SeriesInstanceUID"))
        let second = try DICOMDicomizedImage(kind: .secondaryCapture, pixels: .samples(frame), lossyMethod: "ISO_23008_2")
            .dataSet(seriesInstanceUID: series, instanceNumber: 2)
        XCTAssertEqual(second.string(forTag: "SeriesInstanceUID"), series)
        XCTAssertNotEqual(second.string(forTag: "StudyInstanceUID"), first.string(forTag: "StudyInstanceUID"))
        XCTAssertEqual(second.string(forTag: "InstanceNumber"), "2")
        XCTAssertEqual(second.string(forTag: "LossyImageCompression"), "01")
        XCTAssertEqual(second.string(forTag: "LossyImageCompressionMethod"), "ISO_23008_2")
        XCTAssertTrue(series.hasPrefix("2.25."))
    }

    #if canImport(ImageIO) && canImport(CoreGraphics)
    /// Writes images with ImageIO, one per page, and returns the file.
    private func write(_ images: [CGImage], type: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dcmswift-\(UUID().uuidString)")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type as CFString, images.count, nil))
        images.forEach { CGImageDestinationAddImage(destination, $0, nil) }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    private func grayImage(_ samples: [UInt16], width: Int, height: Int) throws -> CGImage {
        let bytes = Data(samples.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })
        let provider = try XCTUnwrap(CGDataProvider(data: bytes as CFData))
        return try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: 16, bitsPerPixel: 16, bytesPerRow: width * 2,
                                     space: CGColorSpaceCreateDeviceGray(),
                                     bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder16Little.rawValue),
                                     provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    func testImageFiles() throws {
        // A 16-bit grayscale PNG: its samples, unchanged.
        let values: [UInt16] = (0..<20).map { UInt16($0 * 3000) }
        let png = try write([try grayImage(values, width: 5, height: 4)], type: "public.png")
        defer { try? FileManager.default.removeItem(at: png) }
        let images = try DICOMDicomizedImage.images(contentsOf: png, kind: .secondaryCapture)
        XCTAssertEqual(images.count, 1)
        guard case .samples(let samples) = images[0].pixels else { return XCTFail("decoded samples expected") }
        XCTAssertEqual([samples.rows, samples.columns, samples.samplesPerPixel, samples.bitsAllocated], [4, 5, 1, 16])
        XCTAssertEqual(samples.frames, [Data(values.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })])
        XCTAssertNil(images[0].lossyMethod)

        // A TIFF of three pages: one multi-frame instance, or three apart.
        let page = try grayImage(values, width: 5, height: 4)
        let tiff = try write([page, page, page], type: "public.tiff")
        defer { try? FileManager.default.removeItem(at: tiff) }
        let together = try DICOMDicomizedImage.images(contentsOf: tiff, kind: .secondaryCapture)
        XCTAssertEqual(together.count, 1)
        XCTAssertEqual(try together[0].dataSet().string(forTag: "NumberOfFrames"), "3")
        XCTAssertEqual(try DICOMDicomizedImage.images(contentsOf: tiff, kind: .secondaryCapture, pagesAsFrames: false).count, 3)

        // A JPEG written by ImageIO is a baseline one: kept as it is.
        let jpeg = try write([page], type: "public.jpeg")
        defer { try? FileManager.default.removeItem(at: jpeg) }
        let kept = try DICOMDicomizedImage.images(contentsOf: jpeg, kind: .photograph)
        guard case .jpeg(let bytes) = kept[0].pixels else { return XCTFail("the JPEG file expected") }
        XCTAssertEqual(bytes, try Data(contentsOf: jpeg))
    }
    #endif
}
