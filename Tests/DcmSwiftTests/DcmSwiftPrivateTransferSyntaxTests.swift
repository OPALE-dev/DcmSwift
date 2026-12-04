import Foundation
import XCTest
@testable import DcmSwift

/// The GE private syntax 1.2.840.113619.5.2 (Data Set in Implicit VR Little
/// Endian, Pixel Data in Big Endian) and a File Meta Information in Implicit
/// VR, as old GE systems wrote them. Synthetic files of the same structure.
final class DcmSwiftPrivateTransferSyntaxTests: XCTestCase {
    func testGEPrivateSyntaxIsReadButNeitherWrittenNorNegotiated() throws {
        let uid = TransferSyntax.privateGEImplicitVRBigEndianPixelData
        let syntax = try XCTUnwrap(TransferSyntax(uid))
        XCTAssertTrue(syntax.isPrivate)
        XCTAssertEqual(syntax.vrMethod, .Implicit)
        XCTAssertEqual(syntax.byteOrder, .LittleEndian)
        XCTAssertEqual(syntax.pixelDataByteOrder, .BigEndian)
        XCTAssertTrue(syntax.capability.canReadDataset)
        XCTAssertFalse(syntax.capability.canWriteDataset)
        XCTAssertFalse(syntax.capability.canNegotiateForDIMSE)
        XCTAssertFalse(try XCTUnwrap(TransferSyntax(TransferSyntax.explicitVRLittleEndian)).isPrivate)
    }

    func testSixteenBitPixelDataIsBigEndianAndTheFileMetaImplicit() throws {
        // 2 x 2, 16 bits: 0x0102, 0x0304, 0x0A0B, 0x0FFF, each written high byte first.
        let file = Self.file(bitsAllocated: 16, pixelData: Data([0x01, 0x02, 0x03, 0x04, 0x0A, 0x0B, 0x0F, 0xFF]), implicitMeta: true)
        let dataset = try XCTUnwrap(try DicomInputStream(data: file).readDataset())
        XCTAssertEqual(dataset.transferSyntax?.tsUID, TransferSyntax.privateGEImplicitVRBigEndianPixelData)
        XCTAssertTrue(dataset.fileMetaInformationIsImplicitVR)
        XCTAssertEqual(dataset.string(forTag: "Modality"), "CT")
        XCTAssertEqual(try DICOMNativePixelData(dataset: dataset).storedValues(frame: 0), [0x0102, 0x0304, 0x0A0B, 0x0FFF])

        // Both deviations are told.
        let findings = DicomSpec.shared.validateEncoding(of: dataset).map(\.message)
        XCTAssertTrue(findings.contains { $0.contains("Implicit VR") && $0.contains("PS3.10 7.1") }, "\(findings)")
        XCTAssertTrue(findings.contains { $0.contains("1.2.840.113619.5.2") && $0.contains("private") }, "\(findings)")

        // Written in a standard syntax, the cells are those of that syntax.
        let explicit = dataset.toData(transferSyntax: try XCTUnwrap(TransferSyntax(TransferSyntax.explicitVRLittleEndian)))
        XCTAssertEqual(explicit.suffix(8), Data([0x02, 0x01, 0x04, 0x03, 0x0B, 0x0A, 0xFF, 0x0F]))
    }

    func testEightBitPixelDataIsReadInItsStoredOrder() throws {
        // 8 bits: the samples follow each other; they are not 16-bit words to swap.
        let file = Self.file(bitsAllocated: 8, pixelData: Data([1, 2, 3, 4]), implicitMeta: true)
        let dataset = try XCTUnwrap(try DicomInputStream(data: file).readDataset())
        XCTAssertEqual(try DICOMNativePixelData(dataset: dataset).storedValues(frame: 0), [1, 2, 3, 4])
    }

    func testExplicitFileMetaWithTheGESyntaxIsReadTheSameWay() throws {
        let file = Self.file(bitsAllocated: 16, pixelData: Data([0x01, 0x02, 0x03, 0x04, 0x0A, 0x0B, 0x0F, 0xFF]), implicitMeta: false)
        let dataset = try XCTUnwrap(try DicomInputStream(data: file).readDataset())
        XCTAssertFalse(dataset.fileMetaInformationIsImplicitVR)
        XCTAssertEqual(try DICOMNativePixelData(dataset: dataset).storedValues(frame: 0), [0x0102, 0x0304, 0x0A0B, 0x0FFF])
        XCTAssertFalse(DicomSpec.shared.validateEncoding(of: dataset).map(\.message).contains { $0.contains("PS3.10 7.1") && $0.contains("Implicit VR") })
    }

    // MARK: - Synthetic files

    private static func tag(_ group: UInt16, _ element: UInt16) -> Data {
        Data([UInt8(group & 0xFF), UInt8(group >> 8), UInt8(element & 0xFF), UInt8(element >> 8)])
    }

    private static func u32(_ value: Int) -> Data {
        var little = UInt32(value).littleEndian
        return Data(bytes: &little, count: 4)
    }

    private static func u16(_ value: Int) -> Data { Data([UInt8(value & 0xFF), UInt8(value >> 8)]) }

    private static func implicit(_ group: UInt16, _ element: UInt16, _ value: Data) -> Data {
        tag(group, element) + u32(value.count) + value
    }

    private static func explicit(_ group: UInt16, _ element: UInt16, _ vr: String, _ value: Data) -> Data {
        tag(group, element) + Data(vr.utf8) + u16(value.count) + value
    }

    private static func text(_ value: String, pad: UInt8 = 0x20) -> Data {
        var data = Data(value.utf8)
        if !data.count.isMultiple(of: 2) { data.append(pad) }
        return data
    }

    private static func file(bitsAllocated: Int, pixelData: Data, implicitMeta: Bool) -> Data {
        func meta(_ element: UInt16, _ vr: String, _ value: Data) -> Data {
            implicitMeta ? implicit(0x0002, element, value) : explicit(0x0002, element, vr, value)
        }
        let group = meta(0x0002, "UI", text("1.2.840.10008.5.1.4.1.1.2", pad: 0))
            + meta(0x0003, "UI", text("1.2.826.0.1.3680043.10.1561.1", pad: 0))
            + meta(0x0010, "UI", text(TransferSyntax.privateGEImplicitVRBigEndianPixelData, pad: 0))
        var data = Data(repeating: 0, count: 128) + Data("DICM".utf8)
        data.append(meta(0x0000, "UL", u32(group.count)))
        data.append(group)
        data.append(implicit(0x0008, 0x0060, text("CT")))
        data.append(implicit(0x0028, 0x0002, u16(1)))
        data.append(implicit(0x0028, 0x0004, text("MONOCHROME2")))
        data.append(implicit(0x0028, 0x0010, u16(2)))
        data.append(implicit(0x0028, 0x0011, u16(2)))
        data.append(implicit(0x0028, 0x0100, u16(bitsAllocated)))
        data.append(implicit(0x0028, 0x0101, u16(bitsAllocated == 16 ? 12 : 8)))
        data.append(implicit(0x0028, 0x0102, u16(bitsAllocated == 16 ? 11 : 7)))
        data.append(implicit(0x0028, 0x0103, u16(0)))
        data.append(implicit(0x7FE0, 0x0010, pixelData))
        return data
    }
}
