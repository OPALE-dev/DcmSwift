//
//  DcmSwiftOverlayPlaneTests.swift
//  DcmSwiftTests
//
//  The Overlay Planes of an image (PS3.3 C.9.2, C.9.3): packed in Overlay
//  Data, several frames, in the unused bits of the Pixel Data, and planes
//  that do not hold together.
//

import XCTest
@testable import DcmSwift

final class DcmSwiftOverlayPlaneTests: XCTestCase {
    private func add(_ dataSet: DataSet, group: String, _ element: String, vr: VR.VR, _ data: Data) {
        let made = DataElement(withTag: DataTag(withGroup: group, element: element), dataset: dataSet)
        made.vr = vr
        made.data = data
        made.length = data.count
        dataSet.add(element: made)
    }

    private func words(_ values: [Int]) -> Data {
        Data(values.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8(truncatingIfNeeded: $0 >> 8)] })
    }

    private func text(_ value: String) -> Data {
        Data((value.utf8.count % 2 == 0 ? value : value + " ").utf8)
    }

    /// An image of 4 × 4, 16 bits allocated, 12 stored, with bit 12 of some samples set.
    private func image(frames: Int = 1, marked: Set<Int> = []) -> DataSet {
        let builder = DICOMDataSetBuilder()
        builder.set("SamplesPerPixel", UInt16(1))
        builder.set("PhotometricInterpretation", ["MONOCHROME2"])
        builder.set("Rows", UInt16(4))
        builder.set("Columns", UInt16(4))
        builder.set("BitsAllocated", UInt16(16))
        builder.set("BitsStored", UInt16(12))
        builder.set("HighBit", UInt16(11))
        builder.set("PixelRepresentation", UInt16(0))
        if frames > 1 { builder.set("NumberOfFrames", ["\(frames)"]) }
        builder.set("PixelData", words((0..<16 * frames).map { 100 + $0 | (marked.contains($0) ? 1 << 12 : 0) }), vr: .OW)
        return builder.finish()
    }

    func testPlanePackedInOverlayData() throws {
        let dataSet = image()
        // 2 rows of 3: 1 0 1 / 0 1 1, from the lowest bit of the first byte.
        add(dataSet, group: "6000", "0010", vr: .US, words([2]))
        add(dataSet, group: "6000", "0011", vr: .US, words([3]))
        add(dataSet, group: "6000", "0040", vr: .CS, text("G"))
        add(dataSet, group: "6000", "0050", vr: .SS, words([2, 2]))
        add(dataSet, group: "6000", "0100", vr: .US, words([1]))
        add(dataSet, group: "6000", "0102", vr: .US, words([0]))
        add(dataSet, group: "6000", "1500", vr: .LO, text("Marks"))
        add(dataSet, group: "6000", "3000", vr: .OW, Data([0b0011_0101, 0]))
        let planes = DICOMOverlayPlane.planes(in: dataSet)
        let plane = try XCTUnwrap(planes.first)
        XCTAssertEqual(planes.count, 1)
        XCTAssertEqual(plane.group, 0x6000)
        XCTAssertEqual(plane.index, 0)
        XCTAssertEqual([plane.rows, plane.columns, plane.originRow, plane.originColumn], [2, 3, 2, 2])
        XCTAssertEqual(plane.kind, .graphics)
        XCTAssertEqual(plane.label, "Marks")
        XCTAssertEqual(plane.source, .overlayData)
        XCTAssertEqual(plane.issues, [])
        XCTAssertEqual(plane.mask(frame: 0), [1, 0, 1, 0, 1, 1])
        XCTAssertEqual(plane.setCount(frame: 0), 4)
        // On the image, from its origin at row 2, column 2.
        XCTAssertTrue(plane.covers(imageFrame: 0, row: 1, column: 1))
        XCTAssertFalse(plane.covers(imageFrame: 0, row: 1, column: 2))
        XCTAssertTrue(plane.covers(imageFrame: 0, row: 2, column: 3))
        XCTAssertFalse(plane.covers(imageFrame: 0, row: 0, column: 0))
        XCTAssertFalse(plane.covers(imageFrame: 1, row: 1, column: 1))
        XCTAssertEqual(plane.bitIndex(frame: 0, row: 1, column: 2), 5)
    }

    func testSeveralFramesFromTheirImageFrameOrigin() throws {
        let dataSet = image(frames: 4)
        add(dataSet, group: "6002", "0010", vr: .US, words([2]))
        add(dataSet, group: "6002", "0011", vr: .US, words([2]))
        add(dataSet, group: "6002", "0015", vr: .IS, text("2"))
        add(dataSet, group: "6002", "0040", vr: .CS, text("R"))
        add(dataSet, group: "6002", "0050", vr: .SS, words([1, 1]))
        add(dataSet, group: "6002", "0051", vr: .US, words([3]))
        // Frame 1: 1 0 / 0 0; frame 2: 0 0 / 0 1.
        add(dataSet, group: "6002", "3000", vr: .OB, Data([0b1000_0001, 0]))
        let plane = try XCTUnwrap(DICOMOverlayPlane.planes(in: dataSet).first)
        XCTAssertEqual(plane.index, 1)
        XCTAssertEqual(plane.kind, .regionOfInterest)
        XCTAssertEqual(plane.frameCount, 2)
        XCTAssertNil(plane.frame(forImageFrame: 0))
        XCTAssertNil(plane.frame(forImageFrame: 1))
        XCTAssertEqual(plane.frame(forImageFrame: 2), 0)
        XCTAssertEqual(plane.frame(forImageFrame: 3), 1)
        XCTAssertEqual(plane.mask(frame: 0), [1, 0, 0, 0])
        XCTAssertEqual(plane.mask(frame: 1), [0, 0, 0, 1])
        XCTAssertTrue(plane.covers(imageFrame: 3, row: 1, column: 1))
        XCTAssertFalse(plane.covers(imageFrame: 2, row: 1, column: 1))
        XCTAssertEqual(plane.bitIndex(frame: 1, row: 1, column: 1), 7)
    }

    func testPlaneInTheUnusedBitsOfThePixelData() throws {
        let dataSet = image(marked: [0, 5, 15])
        add(dataSet, group: "6004", "0010", vr: .US, words([4]))
        add(dataSet, group: "6004", "0011", vr: .US, words([4]))
        add(dataSet, group: "6004", "0040", vr: .CS, text("G"))
        add(dataSet, group: "6004", "0050", vr: .SS, words([1, 1]))
        add(dataSet, group: "6004", "0100", vr: .US, words([16]))
        add(dataSet, group: "6004", "0102", vr: .US, words([12]))
        let plane = try XCTUnwrap(DICOMOverlayPlane.planes(in: dataSet).first)
        XCTAssertEqual(plane.source, .pixelData(bit: 12))
        XCTAssertEqual(plane.issues, [.embeddedInPixelData(bit: 12)])
        XCTAssertEqual(plane.setCount(frame: 0), 3)
        XCTAssertTrue(plane.covers(imageFrame: 0, row: 0, column: 0))
        XCTAssertTrue(plane.covers(imageFrame: 0, row: 1, column: 1))
        XCTAssertTrue(plane.covers(imageFrame: 0, row: 3, column: 3))
        XCTAssertFalse(plane.covers(imageFrame: 0, row: 2, column: 2))
        XCTAssertNil(plane.bitIndex(frame: 0, row: 0, column: 0))
        // The values of the pixels do not hold the bit.
        XCTAssertEqual(try DICOMNativePixelData(dataset: dataSet).storedValues(frame: 0).first, 100)
    }

    func testPlaneThatDoesNotHoldTogetherIsReadAsFarAsItGoes() throws {
        let dataSet = image()
        // 4 × 4 announced, one byte of data: the first row and a half.
        add(dataSet, group: "6000", "0010", vr: .US, words([4]))
        add(dataSet, group: "6000", "0011", vr: .US, words([4]))
        add(dataSet, group: "6000", "0040", vr: .CS, text("X"))
        add(dataSet, group: "6000", "3000", vr: .OB, Data([0b1111_1111]))
        // A group with a size and nothing else.
        add(dataSet, group: "6006", "0010", vr: .US, words([2]))
        add(dataSet, group: "6006", "0011", vr: .US, words([2]))
        add(dataSet, group: "6006", "0040", vr: .CS, text("G"))
        add(dataSet, group: "6006", "0050", vr: .SS, words([1, 1]))
        let planes = DICOMOverlayPlane.planes(in: dataSet)
        XCTAssertEqual(planes.map(\.group), [0x6000, 0x6006])
        XCTAssertEqual(planes[0].issues, [.missingOrigin, .unknownType("X"), .dataTooShort(expectedBits: 16, bits: 8)])
        XCTAssertEqual(planes[0].mask(frame: 0), [1, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0])
        XCTAssertNil(planes[0].kind)
        XCTAssertEqual(planes[1].issues, [.missingData])
        XCTAssertEqual(planes[1].setCount(frame: 0), 0)
        // An image without a plane has none.
        XCTAssertTrue(DICOMOverlayPlane.planes(in: image()).isEmpty)
    }
}
