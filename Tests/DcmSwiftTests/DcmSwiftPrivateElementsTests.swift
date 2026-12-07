import Foundation
import XCTest
@testable import DcmSwift

/// Private Data Elements (PS3.5 7.8): the private dictionary and the vendor
/// blocks, on synthetic data only.
final class DcmSwiftPrivateElementsTests: XCTestCase {
    // MARK: - Dictionary

    func testPrivateDictionaryIsKeyedByCreatorGroupAndLowByte() throws {
        let dictionary = DICOMPrivateDictionary.shared
        XCTAssertGreaterThan(dictionary.count, 5_000)
        XCTAssertEqual(dictionary.sources.map(\.id), ["gdcm", "dcmtk"])

        // The block the creator reserves does not matter: 0x10 or 0x11.
        let first = try XCTUnwrap(dictionary.entry(creator: "SIEMENS MR HEADER", group: "0019", element: "100c"))
        XCTAssertEqual(first.name, "B_value")
        XCTAssertEqual(first.vr, .IS)
        XCTAssertEqual(first.vm, "1")
        XCTAssertEqual(first.source.id, "gdcm")
        XCTAssertEqual(dictionary.entry(creator: "SIEMENS MR HEADER", group: "0019", element: "110C"), first)

        // Padded, or in another case, as files write it.
        XCTAssertEqual(dictionary.entry(creator: "siemens mr header ", group: "0019", element: "0c"), first)
        XCTAssertTrue(dictionary.knows(creator: "Philips Imaging DD 001"))
        XCTAssertFalse(dictionary.knows(creator: "NOBODY 1.0"))
        XCTAssertNil(dictionary.entry(creator: "SIEMENS MR HEADER", group: "0021", element: "100c"))
        XCTAssertNil(dictionary.entry(creator: "NOBODY 1.0", group: "0019", element: "100c"))
    }

    func testImplicitVRPrivateElementsTakeTheVROfTheirCreator() throws {
        // Three creators, in two blocks of group 0019 and one of 2001, in Implicit VR Little Endian.
        var bytes = Data()
        bytes.append(Self.implicit("0008", "0060", Data("MR".utf8)))
        bytes.append(Self.implicit("0019", "0010", Self.padded("GEMS_ACQU_01")))
        bytes.append(Self.implicit("0019", "0011", Self.padded("SIEMENS MR HEADER")))
        bytes.append(Self.implicit("0019", "100f", Self.padded("12.5")))
        bytes.append(Self.implicit("0019", "110c", Self.padded("1000")))
        bytes.append(Self.implicit("0019", "11fe", Data([1, 2, 3, 4])))
        bytes.append(Self.implicit("0019", "1201", Data([1, 2])))
        bytes.append(Self.implicit("2001", "0010", Self.padded("Philips Imaging DD 001")))
        var factor = Float32(800).bitPattern.littleEndian
        bytes.append(Self.implicit("2001", "1003", Data(bytes: &factor, count: 4)))

        // Without File Meta Information, a data set whose first element has no VR code is Implicit VR.
        let dataset = try XCTUnwrap(try DicomInputStream(data: bytes).readDataset())
        XCTAssertEqual(dataset.vrMethod, .Implicit)
        func element(_ code: String) throws -> DataElement {
            try XCTUnwrap(dataset.allElements.first { $0.tagCode() == code }, code)
        }

        let frame = try element("0019100f")
        XCTAssertEqual(frame.privateCreator, "GEMS_ACQU_01")
        XCTAssertEqual(frame.vr, .DS)
        XCTAssertEqual(frame.privateDefinition?.name, "Horiz. Frame of ref.")

        let bValue = try element("0019110c")
        XCTAssertEqual(bValue.privateCreator, "SIEMENS MR HEADER")
        XCTAssertEqual(bValue.vr, .IS)
        XCTAssertEqual(bValue.privateDefinition?.name, "B_value")
        XCTAssertEqual(bValue.textValues, ["1000"])

        let diffusion = try element("20011003")
        XCTAssertEqual(diffusion.vr, .FL)
        XCTAssertEqual(diffusion.float32Values, [800])
        XCTAssertEqual(diffusion.privateDefinition?.source.id, "gdcm")

        // Unknown to the dictionary, or without its creator: UN, as before.
        XCTAssertEqual(try element("001911fe").vr, .UN)
        XCTAssertNil(try element("001911fe").privateDefinition)
        XCTAssertEqual(try element("00191201").vr, .UN)
        XCTAssertNil(try element("00191201").privateCreator)
    }

    func testAPrivateSequenceOfDefinedLengthIsReadInImplicitVR() throws {
        // AGFA-AG_HPState (0071,xx18) is a Sequence: here of defined length, with one Item of defined length.
        func item(_ content: Data) -> Data {
            var length = UInt32(content.count).littleEndian
            return Data([0xFE, 0xFF, 0x00, 0xE0]) + Data(bytes: &length, count: 4) + content
        }
        let inner = Self.implicit("0008", "0060", Data("MR".utf8)) + Self.implicit("0008", "0070", Self.padded("SYNTHETIC"))
        var bytes = Data()
        bytes.append(Self.implicit("0008", "0060", Data("CR".utf8)))
        bytes.append(Self.implicit("0071", "0010", Self.padded("AGFA-AG_HPState")))
        bytes.append(Self.implicit("0071", "1018", item(inner)))
        // The same definition, but bytes that are no Item: left as they are.
        bytes.append(Self.implicit("0071", "1019", Data([1, 2, 3, 4, 5, 6, 7, 8])))
        // Items that stop short of the value: left as they are too.
        bytes.append(Self.implicit("0071", "101a", item(inner) + Data([0xFE, 0xFF, 0x00, 0xE0, 0x40, 0, 0, 0])))
        bytes.append(Self.implicit("0071", "101d", Self.padded("after")))

        let dataset = try XCTUnwrap(try DicomInputStream(data: bytes).readDataset())
        XCTAssertFalse(dataset.isCorrupted)
        func element(_ code: String) throws -> DataElement {
            try XCTUnwrap(dataset.datasetElements.first { $0.tagCode() == code }, code)
        }
        let sequence = try XCTUnwrap(try element("00711018") as? DataSequence)
        XCTAssertEqual(sequence.vr, .SQ)
        XCTAssertEqual(sequence.items.count, 1)
        let modality = try XCTUnwrap(sequence.items[0].elements.first { $0.tagCode() == "00080060" })
        XCTAssertEqual(modality.textValues, ["MR"])
        // Its elements lie at their offsets in the file: the value of the Modality within the Item.
        let start = try XCTUnwrap(bytes.range(of: Data("MR".utf8)))
        XCTAssertEqual(modality.dataOffset, start.lowerBound)
        XCTAssertEqual(sequence.items[0].elements.count, 2)

        XCTAssertEqual(try element("00711019").vr, .UN)
        XCTAssertNil(try element("00711019") as? DataSequence)
        XCTAssertEqual(try element("0071101a").vr, .UN)
        XCTAssertEqual(try element("0071101a").length, item(inner).count + 8)
        // What follows is read as before.
        XCTAssertEqual(try element("0071101d").privateCreator, "AGFA-AG_HPState")
    }

    func testExplicitVRPrivateElementsKeepTheirVRAndGetTheirDefinition() throws {
        // Explicit VR: the file says UN, the dictionary says IS; the element stays as written.
        var bytes = Data()
        bytes.append(Self.explicit("0019", "0010", "LO", Self.padded("SIEMENS MR HEADER")))
        bytes.append(Self.explicit("0019", "100c", "UN", Self.padded("1000")))
        let dataset = try XCTUnwrap(try DicomInputStream(data: bytes).readDataset(enforceVR: false))
        let bValue = try XCTUnwrap(dataset.allElements.first { $0.tagCode() == "0019100c" })
        XCTAssertEqual(bValue.vr, .UN)
        XCTAssertEqual(bValue.privateDefinition?.vr, .IS)
        XCTAssertEqual(bValue.privateDefinition?.name, "B_value")
    }

    // MARK: - Siemens CSA

    func testSignedCSAHeaderIsDecodedElementByElement() throws {
        let block = Self.csa(signed: true, elements: [
            ("NumberOfImagesInMosaic", 1, "US", 3, ["64"]),
            ("SliceNormalVector", 3, "FD", 4, ["0.0", "0.0", "1.0", "", "", ""]),
            ("MrPhoenixProtocol", 1, "UN", 0, [Self.phoenix]),
        ])
        let header = try XCTUnwrap(SiemensCSAHeader(data: block))
        XCTAssertEqual(header.format, .sv10)
        XCTAssertNil(header.issue)
        XCTAssertEqual(header.declaredElements, 3)
        XCTAssertEqual(header.elements.map(\.name), ["NumberOfImagesInMosaic", "SliceNormalVector", "MrPhoenixProtocol"])
        XCTAssertEqual(header.endOffset, block.count)

        let mosaic = try XCTUnwrap(header["NumberOfImagesInMosaic"])
        XCTAssertEqual(mosaic.vr, "US")
        XCTAssertEqual(mosaic.vm, 1)
        XCTAssertEqual(mosaic.syngoDT, 3)
        XCTAssertEqual(mosaic.values, ["64"])
        // Each value is where the block holds it.
        let item = try XCTUnwrap(mosaic.items.first)
        XCTAssertEqual(String(decoding: block[item.offset..<item.offset + 2], as: UTF8.self), "64")
        XCTAssertEqual(mosaic.offset, 16)

        let normal = try XCTUnwrap(header["SliceNormalVector"])
        XCTAssertEqual(normal.values, ["0.0", "0.0", "1.0"])
        XCTAssertEqual(normal.declaredItems, 6)

        let parameters = header.protocolParameters
        XCTAssertEqual(parameters.first { $0.key == "tSequenceFileName" }?.value, "%SiemensSeq%\\ep2d_diff")
        XCTAssertEqual(parameters.first { $0.key == "sSliceArray.asSlice[0].dThickness" }?.value, "2.5")
        XCTAssertEqual(parameters.first { $0.key == "sKSpace.lBaseResolution" }?.value, "128")
        XCTAssertEqual(parameters.count, 3)
    }

    func testLegacyCSAHeaderIsDecoded() throws {
        let block = Self.csa(signed: false, elements: [
            ("EchoLinePosition", 1, "IS", 6, ["64"]),
            ("ImaCoilString", 1, "LO", 19, ["HE1-4"]),
        ])
        let header = try XCTUnwrap(SiemensCSAHeader(data: block))
        XCTAssertEqual(header.format, .legacy)
        XCTAssertNil(header.issue)
        XCTAssertEqual(header["EchoLinePosition"]?.values, ["64"])
        XCTAssertEqual(header["ImaCoilString"]?.values, ["HE1-4"])
    }

    func testTruncatedCSAHeaderKeepsWhatItReadAndSaysWhereItStopped() throws {
        let block = Self.csa(signed: true, elements: [
            ("NumberOfImagesInMosaic", 1, "US", 3, ["64"]),
            ("SliceNormalVector", 3, "FD", 4, ["0.0", "0.0", "1.0"]),
        ])
        let header = try XCTUnwrap(SiemensCSAHeader(data: block.prefix(block.count - 30)))
        XCTAssertEqual(header.elements.first?.values, ["64"])
        XCTAssertNotNil(header.issue)
        XCTAssertLessThanOrEqual(header.endOffset, block.count - 30)

        // Not a CSA header at all.
        XCTAssertNil(SiemensCSAHeader(data: Data(repeating: 0xFF, count: 64)))
        XCTAssertNil(SiemensCSAHeader(data: Data()))
    }

    // MARK: - GE protocol data block

    func testGEProtocolDataBlockIsDecompressed() throws {
        let text = "<?xml version=\"1.0\"?>\nSLTHICK \"3.0\"\nPHASEDIR \"1\"\nPSDNAME \"epi2\"\n"
        let block = try Self.geBlock(text)
        let decoded = try XCTUnwrap(GEProtocolDataBlock(data: block))
        XCTAssertEqual(decoded.compressedOffset, 4)
        XCTAssertEqual(decoded.text, text)
        XCTAssertEqual(decoded.parameters.map(\.name), ["SLTHICK", "PHASEDIR", "PSDNAME"])
        XCTAssertEqual(decoded.parameters.first?.value, "3.0")
        XCTAssertNil(GEProtocolDataBlock(data: Data([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19])))
    }

    func testPrivateBlocksAreRecognizedByTheirCreator() throws {
        let csa = Self.csa(signed: true, elements: [("NumberOfImagesInMosaic", 1, "US", 3, ["64"])])
        var bytes = Data()
        bytes.append(Self.explicit("0025", "0010", "LO", Self.padded("GEMS_SERS_01")))
        bytes.append(Self.explicit("0025", "101b", "OB", try Self.geBlock("SLTHICK \"3.0\"\n")))
        bytes.append(Self.explicit("0029", "0011", "LO", Self.padded("SIEMENS CSA HEADER")))
        bytes.append(Self.explicit("0029", "1110", "OB", csa))
        bytes.append(Self.explicit("0029", "1108", "CS", Self.padded("IMAGE NUM 4")))
        let dataset = try XCTUnwrap(try DicomInputStream(data: bytes).readDataset(enforceVR: false))
        func element(_ code: String) throws -> DataElement {
            try XCTUnwrap(dataset.allElements.first { $0.tagCode() == code }, code)
        }
        guard case .geProtocol(let protocolBlock)? = DICOMPrivateBlock(element: try element("0025101b")) else {
            return XCTFail("GE protocol data block not recognized")
        }
        XCTAssertEqual(protocolBlock.parameters.first?.name, "SLTHICK")
        guard case .siemensCSA(let header)? = DICOMPrivateBlock(element: try element("00291110")) else {
            return XCTFail("CSA header not recognized")
        }
        XCTAssertEqual(header["NumberOfImagesInMosaic"]?.values, ["64"])
        XCTAssertNil(DICOMPrivateBlock(element: try element("00291108")))
        XCTAssertEqual(try element("00291110").privateDefinition?.name, "CSA Image Header Info")
    }

    // MARK: - Diffusion b-value

    private func bValue(_ elements: [Data]) throws -> DICOMDiffusionBValue? {
        let dataset = try XCTUnwrap(try DicomInputStream(data: elements.reduce(Data(), +)).readDataset(enforceVR: false))
        return DICOMDiffusionBValue(dataSet: dataset)
    }

    func testDiffusionBValueOfTheStandardComesFirst() throws {
        var value = Float64(1000).bitPattern.littleEndian
        let found = try bValue([Self.explicit("0018", "0024", "SH", Self.padded("*ep_b50t")),
                                Self.explicit("0018", "9087", "FD", Data(bytes: &value, count: 8)),
                                Self.explicit("0019", "0010", "LO", Self.padded("SIEMENS MR HEADER")),
                                Self.explicit("0019", "100c", "IS", Self.padded("50"))])
        XCTAssertEqual(found, DICOMDiffusionBValue(value: 1000, source: .standard))
    }

    func testSiemensBValueIsReadFromItsHeaderWrittenAsOB() throws {
        // As a Siemens MR exports it: B_value written OB, its text padded, in the second block of the group.
        let found = try bValue([Self.explicit("0018", "0024", "SH", Self.padded("*ep_b50t")),
                                Self.explicit("0019", "0010", "LO", Self.padded("OTHER VENDOR")),
                                Self.explicit("0019", "0011", "LO", Self.padded("SIEMENS MR HEADER")),
                                Self.explicit("0019", "100c", "OB", Self.padded("50")),
                                Self.explicit("0019", "110c", "OB", Self.padded("400"))])
        XCTAssertEqual(found, DICOMDiffusionBValue(value: 400, source: .siemens))
    }

    func testGEBValueDropsItsMultipleOfOneBillion() throws {
        let found = try bValue([Self.explicit("0043", "0010", "LO", Self.padded("GEMS_PARM_01")),
                                Self.explicit("0043", "1039", "IS", Self.padded("1000000800\\8\\0\\0"))])
        XCTAssertEqual(found, DICOMDiffusionBValue(value: 800, source: .ge))
        let plain = try bValue([Self.explicit("0043", "0010", "LO", Self.padded("GEMS_PARM_01")),
                                Self.explicit("0043", "1039", "IS", Self.padded("1000\\8\\0\\0"))])
        XCTAssertEqual(plain?.value, 1000)
    }

    func testPhilipsBValueIsReadAsAFloatEvenWrittenUN() throws {
        var factor = Float32(800).bitPattern.littleEndian
        let found = try bValue([Self.explicit("2001", "0010", "LO", Self.padded("Philips Imaging DD 001")),
                                Self.explicit("2001", "1003", "UN", Data(bytes: &factor, count: 4))])
        XCTAssertEqual(found, DICOMDiffusionBValue(value: 800, source: .philips))
    }

    func testSequenceNameIsTheLastResort() throws {
        // A Siemens B_value under another creator is not one.
        let found = try bValue([Self.explicit("0018", "0024", "SH", Self.padded("*ep_b800t")),
                                Self.explicit("0019", "0010", "LO", Self.padded("NOBODY 1.0")),
                                Self.explicit("0019", "100c", "IS", Self.padded("50"))])
        XCTAssertEqual(found, DICOMDiffusionBValue(value: 800, source: .sequenceName))
        XCTAssertEqual(DICOMDiffusionBValue.sequenceNameValue("ep_b0"), 0)
        XCTAssertEqual(DICOMDiffusionBValue.sequenceNameValue("*ep_b1000#1"), 1000)
        XCTAssertNil(DICOMDiffusionBValue.sequenceNameValue("*tse2d1_15"))
        XCTAssertNil(DICOMDiffusionBValue.sequenceNameValue("*ep_bt"))
        XCTAssertNil(try bValue([Self.explicit("0018", "0024", "SH", Self.padded("*tse2d1_15"))]))
    }

    // MARK: - Synthetic data

    private static let phoenix = """
    <XProtocol> { } ### ASCCONV BEGIN object=MrProtFromBinary version=41310001 ###
    tSequenceFileName\t = \t""%SiemensSeq%\\ep2d_diff""
    sSliceArray.asSlice[0].dThickness\t = \t2.5
    sKSpace.lBaseResolution\t = \t128 # comment
    ### ASCCONV END ###
    """

    private static func padded(_ text: String) -> Data {
        var data = Data(text.utf8)
        if !data.count.isMultiple(of: 2) { data.append(0x20) }
        return data
    }

    private static func tag(_ group: String, _ element: String) -> Data {
        let g = UInt16(group, radix: 16)!, e = UInt16(element, radix: 16)!
        return Data([UInt8(g & 0xFF), UInt8(g >> 8), UInt8(e & 0xFF), UInt8(e >> 8)])
    }

    private static func u32(_ value: Int) -> Data {
        var little = UInt32(value).littleEndian
        return Data(bytes: &little, count: 4)
    }

    private static func implicit(_ group: String, _ element: String, _ value: Data) -> Data {
        tag(group, element) + u32(value.count) + value
    }

    private static func explicit(_ group: String, _ element: String, _ vr: String, _ value: Data) -> Data {
        var data = tag(group, element) + Data(vr.utf8)
        if ["OB", "UN", "SQ", "OW", "UT"].contains(vr) {
            data.append(contentsOf: [0, 0])
            data.append(u32(value.count))
        } else {
            data.append(contentsOf: [UInt8(value.count & 0xFF), UInt8(value.count >> 8)])
        }
        return data + value
    }

    /// A CSA header made as its format describes: name on 64 bytes, VM, VR, SyngoDT, item count, then the items,
    /// each with four lengths and its value aligned on four bytes.
    private static func csa(signed: Bool, elements: [(String, Int, String, Int, [String])]) -> Data {
        var data = Data()
        if signed { data.append(Data("SV10".utf8) + Data([4, 3, 2, 1])) }
        data.append(u32(elements.count))
        data.append(u32(77))
        let firstItems = elements.first?.4.count ?? 0
        for (name, vm, vr, syngoDT, values) in elements {
            var field = Data(name.utf8)
            field.append(Data(repeating: 0, count: 64 - field.count))
            data.append(field)
            data.append(u32(vm))
            var vrField = Data(vr.utf8)
            vrField.append(Data(repeating: 0, count: 4 - vrField.count))
            data.append(vrField)
            data.append(u32(syngoDT))
            data.append(u32(values.count))
            data.append(u32(signed ? 77 : 205))
            for value in values {
                let bytes = Data(value.utf8)
                let length = bytes.isEmpty ? 0 : bytes.count + 1
                if signed {
                    data.append(u32(length) + u32(length) + u32(77) + u32(length))
                } else {
                    data.append(u32(length + firstItems) + u32(length + firstItems) + u32(77) + u32(length + firstItems))
                }
                guard length > 0 else { continue }
                data.append(bytes)
                data.append(Data(repeating: 0, count: (length + 3) / 4 * 4 - bytes.count))
            }
        }
        return data
    }

    /// A GE protocol data block: four bytes, then a gzip member.
    private static func geBlock(_ text: String) throws -> Data {
        // The raw stream, padded to an even length as DcmSwift writes it.
        let deflated = try DICOMDeflate.compress(Data(text.utf8))
        var block = u32(text.utf8.count)
        block.append(contentsOf: [0x1F, 0x8B, 8, 0, 0, 0, 0, 0, 0, 3])
        block.append(deflated)
        return block
    }
}
