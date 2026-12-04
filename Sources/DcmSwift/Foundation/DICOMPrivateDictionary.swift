//
//  DICOMPrivateDictionary.swift
//  DcmSwift
//
//  Private Data Elements (PS3.5 7.8) have no official dictionary: a Private
//  Creator `(gggg,00xx)` reserves the block `xx` of its group, and the block
//  it gets varies from one Data Set to the next. An element is therefore
//  known by (Private Creator, group, low byte of the element), never by its
//  tag alone. The definitions here come from community dictionaries (GDCM
//  through pydicom, DCMTK); each one names its source and none is normative.
//

import Foundation

/// The definitions of Private Data Elements known for their Private Creator.
public final class DICOMPrivateDictionary: Sendable {
    /// Where a definition comes from.
    public struct Source: Sendable, Equatable {
        /// A short identifier: `gdcm`, `dcmtk`.
        public let id: String
        /// The dictionary and its version.
        public let name: String
        /// The SPDX identifiers of its license.
        public let license: String
    }

    /// What a dictionary says of a Private Data Element.
    public struct Entry: Sendable, Equatable {
        /// The Private Creator the definition belongs to, as the dictionary writes it.
        public let creator: String
        /// The group of the element, four hexadecimal digits in lower case.
        public let group: String
        /// The low byte of the element number, two hexadecimal digits in lower case: the block varies.
        public let element: String
        /// The name the dictionary gives the element; `Unknown` when it only knows its VR.
        public let name: String
        /// The Value Representation the dictionary gives, as two letters; `UN` when it does not know.
        public let vrName: String
        /// The Value Representation the dictionary gives, `UN` when it does not know.
        public var vr: VR.VR { DicomSpec.vr(for: vrName) ?? .UN }
        /// The Value Multiplicity, as the dictionary writes it (`1`, `1-n`, `3`…).
        public let vm: String
        /// The dictionary the definition comes from.
        public let source: Source

        /// Whether the dictionary names the element.
        public var isNamed: Bool { name != "Unknown" && !name.isEmpty && name != "?" }
    }

    /// The dictionary bundled with DcmSwift.
    public static let shared = DICOMPrivateDictionary()

    /// The dictionaries merged in this one.
    public let sources: [Source]
    /// The number of definitions.
    public let count: Int
    private let creators: [String: [String: [String: Entry]]]
    /// The creators by their name in upper case, for identifiers written in another case.
    private let foldedCreators: [String: String]

    private struct Resource: Decodable {
        struct SourceResource: Decodable { let id: String; let name: String; let license: String }
        enum Field: Decodable {
            case text(String), number(Int)
            init(from decoder: Decoder) throws {
                let container = try decoder.singleValueContainer()
                if let number = try? container.decode(Int.self) { self = .number(number) } else { self = .text(try container.decode(String.self)) }
            }
            var text: String { if case .text(let text) = self { return text }; return "" }
            var number: Int { if case .number(let number) = self { return number }; return 0 }
        }
        let sources: [SourceResource]
        let creators: [String: [String: [String: [Field]]]]
    }

    /// Reads the bundled dictionary; an unreadable resource gives an empty dictionary.
    public convenience init() {
        guard let url = Bundle.module.url(forResource: "dicom-private-dictionary", withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            self.init(json: Data("{\"sources\":[],\"creators\":{}}".utf8))
            return
        }
        self.init(json: data)
    }

    /// Reads a dictionary in the format of the bundled resource.
    /// - Parameter json: `{"sources":[{id,name,license}],"creators":{creator:{group:{low byte:[vr,vm,name,source index]}}}}`.
    public init(json: Data) {
        guard let resource = try? JSONDecoder().decode(Resource.self, from: json) else {
            sources = []
            creators = [:]
            foldedCreators = [:]
            count = 0
            return
        }
        let sources = resource.sources.map { Source(id: $0.id, name: $0.name, license: $0.license) }
        let unknown = Source(id: "", name: "", license: "")
        var creators: [String: [String: [String: Entry]]] = [:]
        var folded: [String: String] = [:]
        var count = 0
        for (creator, groups) in resource.creators {
            var entries: [String: [String: Entry]] = [:]
            for (group, elements) in groups {
                var block: [String: Entry] = [:]
                for (low, fields) in elements where fields.count >= 4 {
                    let index = fields[3].number
                    block[low] = Entry(creator: creator, group: group, element: low, name: fields[2].text,
                                       vrName: fields[0].text, vm: fields[1].text,
                                       source: sources.indices.contains(index) ? sources[index] : unknown)
                    count += 1
                }
                entries[group] = block
            }
            creators[creator] = entries
            folded[creator.uppercased()] = creator
        }
        self.sources = sources
        self.creators = creators
        self.foldedCreators = folded
        self.count = count
    }

    /// The Private Creators the dictionary knows.
    public var knownCreators: [String] { creators.keys.sorted() }

    /// Whether the dictionary has definitions for a Private Creator.
    /// - Parameter creator: the identifier, as the Private Creator Data Element holds it.
    public func knows(creator: String) -> Bool { resolve(creator) != nil }

    /// The definition of a Private Data Element.
    /// - Parameters:
    ///   - creator: the Private Creator that reserves the block of the element.
    ///   - group: the group of the element, four hexadecimal digits.
    ///   - element: the element number, four hexadecimal digits (its block is ignored), or its low byte alone.
    /// - Returns: the definition, or nil when the dictionary has none.
    public func entry(creator: String, group: String, element: String) -> Entry? {
        guard let name = resolve(creator) else { return nil }
        return creators[name]?[group.lowercased()]?[String(element.suffix(2)).lowercased()]
    }

    /// The definition of a Private Data Element read with its Private Creator.
    /// - Parameter element: an element whose `privateCreator` was found.
    /// - Returns: the definition, or nil for a public element, one without creator, or one the dictionary lacks.
    public func entry(for element: DataElement) -> Entry? {
        guard element.tag.isPrivateDataElement, let creator = element.privateCreator else { return nil }
        return entry(creator: creator, group: element.group, element: element.element)
    }

    private func resolve(_ creator: String) -> String? {
        let trimmed = creator.trimmingCharacters(in: CharacterSet(charactersIn: " \0"))
        if creators[trimmed] != nil { return trimmed }
        return foldedCreators[trimmed.uppercased()]
    }
}


extension DataElement {
    /// What the private dictionary says of this element: nil for a public element, one whose
    /// Private Creator is missing, or one the dictionary does not have (PS3.5 7.8).
    public var privateDefinition: DICOMPrivateDictionary.Entry? { DICOMPrivateDictionary.shared.entry(for: self) }
}
