//
//  GEProtocolDataBlock.swift
//  DcmSwift
//
//  The protocol data block of GE MR images: (0025,xx1B) under the Private
//  Creator `GEMS_SERS_01`, a gzip member that holds the protocol of the
//  series as text, one `NAME "value"` per line, after a short binary
//  prefix. The format is not published by the vendor; this reader follows
//  its description in dcm2niix and tolerates what it does not expect.
//

import Foundation

/// A GE protocol data block, decompressed.
public struct GEProtocolDataBlock: Sendable, Equatable {
    /// A parameter of the protocol.
    public struct Parameter: Sendable, Equatable {
        /// Its name (`SLTHICK`, `PHASEDIR`…).
        public let name: String
        /// Its value, without its quotes.
        public let value: String
    }

    /// The offset of the gzip member in the block.
    public let compressedOffset: Int
    /// The length of the block.
    public let length: Int
    /// The text decompressed.
    public let text: String
    /// The parameters read from the text, in order.
    public let parameters: [Parameter]

    /// The largest text accepted once decompressed.
    private static let maximumLength = 16 * 1024 * 1024

    /// Decompresses a GE protocol data block.
    /// - Parameter data: the value of (0025,xx1B).
    /// - Returns: nil when no gzip member starts in its first bytes or it does not decompress.
    public init?(data: Data) {
        let bytes = [UInt8](data)
        length = bytes.count
        // The member follows a prefix of a few bytes (four, usually).
        guard let start = (0..<min(16, max(bytes.count - 18, 0))).first(where: {
            bytes[$0] == 0x1F && bytes[$0 + 1] == 0x8B && bytes[$0 + 2] == 8
        }) else { return nil }
        compressedOffset = start

        // The gzip header (RFC 1952): ten bytes, then the optional fields its flags announce.
        let flags = bytes[start + 3]
        var position = start + 10
        if flags & 0x04 != 0 {
            guard position + 2 <= bytes.count else { return nil }
            position += 2 + Int(bytes[position]) + Int(bytes[position + 1]) << 8
        }
        for flag in [UInt8(0x08), 0x10] where flags & flag != 0 {
            while position < bytes.count, bytes[position] != 0 { position += 1 }
            position += 1
        }
        if flags & 0x02 != 0 { position += 2 }
        guard position < bytes.count,
              let inflated = try? DICOMDeflate.decompress(Data(bytes[position...]), maximumOutputLength: Self.maximumLength),
              !inflated.isEmpty else { return nil }
        text = String(data: inflated, encoding: .utf8) ?? String(decoding: inflated, as: Unicode.ASCII.self)
        parameters = Self.parameters(of: text)
    }

    /// Reads the `NAME "value"` lines of a protocol text.
    /// - Parameter text: the text decompressed.
    public static func parameters(of text: String) -> [Parameter] {
        var parameters: [Parameter] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let space = trimmed.firstIndex(where: { $0 == " " || $0 == "\t" }) else { continue }
            let name = String(trimmed[..<space])
            let value = trimmed[space...].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !name.hasPrefix("<"), value.hasPrefix("\"") else { continue }
            parameters.append(Parameter(name: name, value: value.trimmingCharacters(in: CharacterSet(charactersIn: "\""))))
        }
        return parameters
    }
}


/// A private binary block DcmSwift knows how to decode.
public enum DICOMPrivateBlock: Sendable, Equatable {
    /// A Siemens CSA header: (0029,xx10) or (0029,xx20) of `SIEMENS CSA HEADER`.
    case siemensCSA(SiemensCSAHeader)
    /// A GE protocol data block: (0025,xx1B) of `GEMS_SERS_01`.
    case geProtocol(GEProtocolDataBlock)

    /// Decodes the value of a Private Data Element, when it is a block known for its Private Creator.
    /// - Parameter element: a Private Data Element read with its Private Creator and its value in memory.
    /// - Returns: nil for any other element, or a block that does not have the layout expected.
    public init?(element: DataElement) {
        guard element.tag.isPrivateDataElement, let creator = element.privateCreator?.uppercased(),
              let data = element.data, !data.isEmpty else { return nil }
        let low = element.element.suffix(2).lowercased()
        if element.group == "0029", low == "10" || low == "20",
           creator.hasPrefix("SIEMENS CSA") || SiemensCSAHeader.isSigned(data) {
            guard let header = SiemensCSAHeader(data: data) else { return nil }
            self = .siemensCSA(header)
        } else if element.group == "0025", low == "1b", creator == "GEMS_SERS_01" {
            guard let block = GEProtocolDataBlock(data: data) else { return nil }
            self = .geProtocol(block)
        } else {
            return nil
        }
    }
}
