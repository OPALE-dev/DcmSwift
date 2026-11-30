//
//  DcmSwiftBinaryComparisonTests.swift
//  DcmSwiftTests
//
//  Two files' bytes aligned element by element (DICOMBinaryComparison).
//

import XCTest
import DcmSwift

final class DcmSwiftBinaryComparisonTests: XCTestCase {
    private enum Encoding { case explicit, implicit }

    /// An element of a data set in Little Endian; a Sequence and its Items of undefined length.
    private func element(_ group: UInt16, _ number: UInt16, _ vr: String, _ value: Data, _ encoding: Encoding) -> Data {
        var data = Data()
        func u16(_ v: UInt16) { data += withUnsafeBytes(of: v.littleEndian) { Data($0) } }
        func u32(_ v: UInt32) { data += withUnsafeBytes(of: v.littleEndian) { Data($0) } }
        u16(group); u16(number)
        let undefined = vr == "SQ"
        let length = undefined ? UInt32.max : UInt32(value.count)
        if encoding == .implicit {
            u32(length)
        } else {
            data += Data(vr.utf8)
            if ["OB", "OW", "SQ", "UN", "UT"].contains(vr) { u16(0); u32(length) } else { u16(UInt16(value.count)) }
        }
        data += value
        if undefined { data += Data([0xFE, 0xFF, 0xDD, 0xE0, 0, 0, 0, 0]) }
        return data
    }

    private func item(_ content: Data) -> Data {
        Data([0xFE, 0xFF, 0x00, 0xE0, 0xFF, 0xFF, 0xFF, 0xFF]) + content + Data([0xFE, 0xFF, 0x0D, 0xE0, 0, 0, 0, 0])
    }

    private func text(_ string: String) -> Data { Data(string.utf8) }

    /// Writes a file and compares it with another.
    private func compare(_ left: Data, _ right: Data, leftSyntax: String = TransferSyntax.explicitVRLittleEndian,
                         rightSyntax: String = TransferSyntax.explicitVRLittleEndian) throws -> DICOMBinaryComparison {
        func write(_ body: Data, _ syntax: String) throws -> String {
            let meta = DICOMPart10Header.encodeMetaInformation(sopClassUID: "1.2.840.10008.5.1.4.1.1.7", sopInstanceUID: "1.2.3",
                                                               transferSyntaxUID: syntax, sourceAETitle: nil)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("binary-\(UUID().uuidString).dcm")
            try (meta + body).write(to: url)
            addTeardownBlock { try? FileManager.default.removeItem(at: url) }
            return url.path
        }
        return try XCTUnwrap(DICOMBinaryComparison(leftPath: try write(left, leftSyntax), rightPath: try write(right, rightSyntax)))
    }

    private func body(name: String, id: String, birthDate: String? = nil, _ encoding: Encoding = .explicit) -> Data {
        var data = element(0x0008, 0x1030, "LO", text("HEAD"), encoding)
        data += element(0x0008, 0x1115, "SQ", item(element(0x0020, 0x000E, "UI", text("1.2\0"), encoding)), encoding)
        data += element(0x0010, 0x0010, "PN", text(name), encoding)
        data += element(0x0010, 0x0020, "LO", text(id), encoding)
        if let birthDate { data += element(0x0010, 0x0030, "DA", text(birthDate), encoding) }
        return data
    }

    func testValueLengthAndInsertion() throws {
        let comparison = try compare(body(name: "DOE^JOHN", id: "123456"), body(name: "DOE^JANE", id: "1234567 ", birthDate: "20000101"))
        XCTAssertEqual(comparison.leftTransferSyntax, TransferSyntax.explicitVRLittleEndian)
        // Preamble, DICM, the meta elements, the elements: nothing moved or removed.
        XCTAssertEqual(comparison.blocks.first?.role, .preamble)
        XCTAssertEqual(comparison.blocks[1].role, .magic)
        XCTAssertFalse(comparison.blocks.contains { $0.kind == .moved || $0.kind == .removed || $0.role == .unparsed })
        let differing = comparison.differences.map { comparison.blocks[$0] }
        XCTAssertEqual(differing.map(\.kind), [.changed, .changed, .inserted])
        XCTAssertEqual(differing.map(\.path), [[.init(tag: "00100010")], [.init(tag: "00100020")], [.init(tag: "00100030")]])

        // A value of the same length: three bytes, the header unchanged.
        let name = differing[0]
        XCTAssertEqual(name.differingBytes, 3)
        XCTAssertFalse(name.headerChanged)
        XCTAssertTrue(name.valueChanged)
        XCTAssertEqual(name.left?.vr, "PN")
        XCTAssertEqual(name.left?.length, 8)
        XCTAssertEqual(name.right?.range.lowerBound, name.left?.range.lowerBound)
        // A longer value: its length changes too, and the bytes after it shift.
        let id = differing[1]
        XCTAssertTrue(id.headerChanged && id.valueChanged)
        XCTAssertEqual([id.left?.length, id.right?.length], [6, 8])
        XCTAssertEqual(differing[2].right?.range.count, 16)
        XCTAssertNil(differing[2].left)

        // The Sequence: its header, its Item, the element in it, and both delimiters, equal.
        let sequence = comparison.blocks.filter { $0.path.first?.tag == "00081115" }
        XCTAssertEqual(sequence.map(\.role), [.sequenceHeader, .itemHeader, .element, .delimiter, .delimiter])
        XCTAssertEqual(sequence.map(\.depth), [0, 1, 1, 1, 0])
        XCTAssertEqual(sequence[2].path, [.init(tag: "00081115", item: 0), .init(tag: "0020000E")])
        XCTAssertTrue(sequence.allSatisfy { $0.kind == .equal })

        XCTAssertEqual(comparison.blockIndex(of: [.init(tag: "00100010")]), comparison.differences.first)
        XCTAssertEqual(comparison.blockIndex(of: [.init(tag: "00081115", item: 0)]).map { comparison.blocks[$0].role }, .itemHeader)
        let offset = try XCTUnwrap(name.right?.range.lowerBound)
        XCTAssertEqual(comparison.blockIndex(atRight: offset + 3), comparison.differences.first)

        let summary = comparison.summary
        // The name's three letters, the low byte of the ID's length.
        XCTAssertEqual(summary.modified, 3 + 1)
        XCTAssertEqual(summary.inserted, 2 + 16)
        XCTAssertEqual(summary.removed, 0)
        XCTAssertEqual(summary.equal + summary.modified + summary.removed, comparison.leftSize)
        XCTAssertEqual(summary.equal + summary.modified + summary.inserted, comparison.rightSize)
    }

    func testTransferSyntax() throws {
        let comparison = try compare(body(name: "DOE^JOHN", id: "123456"), body(name: "DOE^JOHN", id: "123456", .implicit),
                                     rightSyntax: TransferSyntax.implicitVRLittleEndian)
        XCTAssertEqual(comparison.rightTransferSyntax, TransferSyntax.implicitVRLittleEndian)
        // Every element of the data set differs by its header alone; the meta element of the syntax by its value.
        let data = comparison.blocks.filter { $0.path.first.map { !$0.tag.hasPrefix("0002") } ?? false && $0.role == .element }
        XCTAssertEqual(data.count, 4)
        XCTAssertTrue(data.allSatisfy { $0.kind == .changed && $0.headerChanged && !$0.valueChanged })
        let syntax = try XCTUnwrap(comparison.blocks.first { $0.path == [.init(tag: "00020010")] })
        XCTAssertTrue(syntax.valueChanged)
    }

    func testMovedElement() throws {
        let study = element(0x0008, 0x1030, "LO", text("HEAD"), .explicit)
        let modality = element(0x0008, 0x0060, "CS", text("CT"), .explicit)
        let name = element(0x0010, 0x0010, "PN", text("DOE^JOHN"), .explicit)
        // Out of order on the right, as a non-conforming writer may leave it.
        let comparison = try compare(modality + study + name, name + modality + study)
        let moved = comparison.blocks.filter { $0.kind == .moved }
        XCTAssertEqual(moved.map(\.path), [[.init(tag: "00100010")]])
        XCTAssertEqual(moved.first?.differingBytes, 0)
        XCTAssertEqual(comparison.summary.modified, 0)
        XCTAssertEqual(comparison.summary.equal, comparison.leftSize)
    }
}
