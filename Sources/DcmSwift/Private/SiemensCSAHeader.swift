//
//  SiemensCSAHeader.swift
//  DcmSwift
//
//  The CSA header of Siemens MR images: a private binary block held by
//  (0029,xx10) for the image and (0029,xx20) for the series, under the
//  Private Creator `SIEMENS CSA HEADER`. It is a list of named elements,
//  each with a VM, a VR and values written as text. Two layouts exist: the
//  one signed `SV10`, and an older one without signature. The format is not
//  published by the vendor; this reader follows its description in nibabel
//  (`nibabel.nicom.csareader`) and GDCM, and tolerates what it does not
//  expect: it keeps what it could read and says where it stopped.
//

import Foundation

/// A Siemens CSA header, decoded element by element.
public struct SiemensCSAHeader: Sendable, Equatable {
    /// The layout of the block.
    public enum Format: String, Sendable {
        /// Signed `SV10` (CSA2).
        case sv10 = "SV10"
        /// The older layout, without signature (CSA1).
        case legacy = "CSA1"
    }

    /// A value of an element, with its place in the block.
    public struct Item: Sendable, Equatable {
        /// The value, as text, without its padding.
        public let value: String
        /// The offset of the value in the block.
        public let offset: Int
        /// The length of the value in the block, without its alignment.
        public let length: Int
    }

    /// A named element of the header.
    public struct Element: Sendable, Equatable {
        /// Its name, at most 64 bytes in the block.
        public let name: String
        /// Its Value Multiplicity as declared; 0 for a variable one.
        public let vm: Int
        /// Its Value Representation as declared, a DICOM VR.
        public let vr: String
        /// The Siemens data type number (SyngoDT).
        public let syngoDT: Int
        /// The values present, the empty ones left out.
        public let items: [Item]
        /// The number of items the element declares, empty ones included.
        public let declaredItems: Int
        /// The offset of the element in the block.
        public let offset: Int
        /// The length of the element in the block, its items included.
        public let length: Int

        /// The values as text.
        public var values: [String] { items.map(\.value) }
    }

    /// The layout found.
    public let format: Format
    /// The elements, in the order of the block.
    public let elements: [Element]
    /// The number of elements the block declares.
    public let declaredElements: Int
    /// The offset after the last byte understood.
    public let endOffset: Int
    /// The length of the block.
    public let length: Int
    /// Why the reading stopped before the end of the declared elements, with the offset; nil when all were read.
    public let issue: String?

    /// The largest number of elements and of items of an element accepted: beyond, the block is not a CSA header.
    private static let maximumElements = 4_096
    private static let maximumItems = 100_000

    /// Whether data starts as a CSA header signed `SV10`.
    /// - Parameter data: the value of the private element.
    public static func isSigned(_ data: Data) -> Bool {
        data.count >= 4 && data.prefix(4).elementsEqual([0x53, 0x56, 0x31, 0x30])
    }

    /// Decodes a CSA header.
    /// - Parameter data: the value of (0029,xx10) or (0029,xx20).
    /// - Returns: nil when the block has neither layout; otherwise what could be read.
    public init?(data: Data) {
        let bytes = [UInt8](data)
        length = bytes.count
        func u32(_ at: Int) -> Int? {
            guard at >= 0, at + 4 <= bytes.count else { return nil }
            return Int(UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24)
        }
        func text(_ range: Range<Int>) -> String {
            let slice = bytes[range].prefix { $0 != 0 }
            return (String(bytes: slice, encoding: .utf8) ?? String(decoding: slice, as: Unicode.ASCII.self))
                .trimmingCharacters(in: .whitespaces)
        }

        var position: Int
        if Self.isSigned(data) {
            format = .sv10
            position = 8
        } else {
            format = .legacy
            position = 0
        }
        guard let count = u32(position), count > 0, count <= Self.maximumElements, u32(position + 4) != nil else { return nil }
        declaredElements = count
        position += 8

        var elements: [Element] = []
        var issue: String?
        var firstDeclaredItems: Int?
        reading: for _ in 0..<count {
            let start = position
            guard start + 84 <= bytes.count,
                  let vm = u32(start + 64), let syngoDT = u32(start + 72), let itemCount = u32(start + 76) else {
                issue = "Element header truncated at offset \(start)"
                break
            }
            guard itemCount <= Self.maximumItems else {
                issue = "Element at offset \(start) declares \(itemCount) items"
                break
            }
            let name = text(start..<start + 64)
            let vr = text(start + 68..<start + 72)
            position = start + 84
            if firstDeclaredItems == nil { firstDeclaredItems = itemCount }
            var items: [Item] = []
            for _ in 0..<itemCount {
                guard let x0 = u32(position), let x1 = u32(position + 4), position + 16 <= bytes.count else {
                    issue = "Item header truncated at offset \(position), in \(name)"
                    elements.append(Element(name: name, vm: vm, vr: vr, syngoDT: syngoDT, items: items,
                                            declaredItems: itemCount, offset: start, length: position - start))
                    break reading
                }
                position += 16
                // The older layout writes the length of an item as an offset from the items of the first element.
                let itemLength = format == .sv10 ? x1 : x0 - (firstDeclaredItems ?? 0)
                guard itemLength >= 0, position + itemLength <= bytes.count else {
                    if format == .legacy { break }
                    issue = "Item of \(itemLength) bytes overflows the block at offset \(position), in \(name)"
                    elements.append(Element(name: name, vm: vm, vr: vr, syngoDT: syngoDT, items: items,
                                            declaredItems: itemCount, offset: start, length: position - start))
                    break reading
                }
                if itemLength > 0 {
                    let value = text(position..<position + itemLength)
                    if !value.isEmpty { items.append(Item(value: value, offset: position, length: itemLength)) }
                }
                position += (itemLength + 3) / 4 * 4
            }
            position = min(position, bytes.count)
            elements.append(Element(name: name, vm: vm, vr: vr, syngoDT: syngoDT, items: items,
                                    declaredItems: itemCount, offset: start, length: position - start))
        }
        guard !elements.isEmpty else { return nil }
        self.elements = elements
        self.endOffset = min(position, bytes.count)
        self.issue = issue
    }

    /// The first element of a name.
    /// - Parameter name: the name of the element, as the block writes it (`NumberOfImagesInMosaic`…).
    public subscript(name: String) -> Element? { elements.first { $0.name == name } }

    /// The text of the protocol of the series (`MrPhoenixProtocol`, or `MrProtocol` in older headers), if present.
    public var protocolText: String? {
        (self["MrPhoenixProtocol"] ?? self["MrProtocol"])?.values.first
    }

    /// The parameters of the protocol: the `key = value` lines between `### ASCCONV BEGIN` and `### ASCCONV END ###`.
    public var protocolParameters: [Parameter] {
        guard let text = protocolText else { return [] }
        return Self.parameters(ofProtocol: text)
    }

    /// A parameter of the protocol.
    public struct Parameter: Sendable, Equatable {
        /// Its path (`sSliceArray.asSlice[0].dThickness`).
        public let key: String
        /// Its value, without its quotes.
        public let value: String
    }

    /// Reads the ASCCONV section of a protocol text.
    /// - Parameter text: the value of `MrPhoenixProtocol`.
    /// - Returns: its parameters in order; empty when the text has no ASCCONV section.
    public static func parameters(ofProtocol text: String) -> [Parameter] {
        guard let begin = text.range(of: "### ASCCONV BEGIN") else { return [] }
        // The rest of the line of BEGIN holds attributes of the section (`object=… version=…`), not parameters.
        var afterBegin = text[begin.upperBound...]
        afterBegin = afterBegin.firstIndex(where: \.isNewline).map { afterBegin[$0...] } ?? afterBegin[afterBegin.endIndex...]
        let body = afterBegin.range(of: "### ASCCONV END").map { afterBegin[..<$0.lowerBound] } ?? afterBegin
        var parameters: [Parameter] = []
        for line in body.split(whereSeparator: \.isNewline) {
            guard let equal = line.firstIndex(of: "=") else { continue }
            let key = line[..<equal].trimmingCharacters(in: .whitespaces)
            var value = line[line.index(after: equal)...].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty, !key.hasPrefix("#") else { continue }
            if value.hasPrefix("\"") {
                value = value.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            } else if let comment = value.range(of: "#") {
                value = value[..<comment.lowerBound].trimmingCharacters(in: .whitespaces)
            }
            parameters.append(Parameter(key: key, value: value))
        }
        return parameters
    }
}
