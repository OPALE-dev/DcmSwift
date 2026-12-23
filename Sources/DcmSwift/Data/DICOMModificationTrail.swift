import Foundation

/// Why the values of attributes were modified, as Reason for the Attribute
/// Modification (0400,0565) records it (PS3.3 C.12.1.1.9.2).
public enum DICOMAttributeModificationReason: String, Sendable, CaseIterable {
    /// Values replaced to agree with another source, such as a master
    /// patient index, or on import from another institution.
    case coerce = "COERCE"
    /// Incorrect values replaced or removed, or correct values added.
    case correct = "CORRECT"
    /// Values replaced, added, or removed by a conversion, such as from a
    /// private SOP Class to a standard one.
    case convert = "CONVERT"
}

/// The purpose of a piece of equipment that contributed to a Composite
/// Instance: a code of CID 7005, Contributing Equipment Purposes of
/// Reference, in the DCM coding scheme.
public struct DICOMContributingEquipmentPurpose: Sendable, Hashable {
    /// The Code Value, such as "109103".
    public let codeValue: String
    /// The Code Meaning, such as "Modifying Equipment".
    public let codeMeaning: String

    /// A purpose of CID 7005.
    ///
    /// - Parameters:
    ///   - codeValue: The Code Value in the DCM coding scheme.
    ///   - codeMeaning: The Code Meaning of that code.
    public init(codeValue: String, codeMeaning: String) {
        self.codeValue = codeValue
        self.codeMeaning = codeMeaning
    }

    /// (109102, DCM, "Processing Equipment").
    public static let processing = Self(codeValue: "109102", codeMeaning: "Processing Equipment")
    /// (109103, DCM, "Modifying Equipment"): equipment that modified the
    /// attributes of an existing instance without making a new one.
    public static let modifying = Self(codeValue: "109103", codeMeaning: "Modifying Equipment")
    /// (109104, DCM, "De-identifying Equipment").
    public static let deidentifying = Self(codeValue: "109104", codeMeaning: "De-identifying Equipment")
}

/// A piece of equipment, as an Item of the Contributing Equipment Sequence
/// (0018,A001) describes it (PS3.3 C.12.1, Table C.12-1).
public struct DICOMContributingEquipment: Sendable, Hashable {
    /// Purpose of Reference Code Sequence (0040,A170).
    public var purpose: DICOMContributingEquipmentPurpose
    /// Manufacturer (0008,0070).
    public var manufacturer: String
    /// Manufacturer's Model Name (0008,1090); none leaves it out.
    public var modelName: String?
    /// Software Versions (0018,1020); none leaves it out.
    public var softwareVersions: [String]
    /// Contribution Description (0018,A003); none leaves it out.
    public var contributionDescription: String?
    /// Contribution DateTime (0018,A002).
    public var dateTime: Date

    /// A piece of contributing equipment.
    ///
    /// - Parameters:
    ///   - purpose: What the equipment did.
    ///   - manufacturer: Its manufacturer.
    ///   - modelName: Its model name, if any.
    ///   - softwareVersions: Its software versions, if any.
    ///   - contributionDescription: What it did, in words, if any.
    ///   - dateTime: When it contributed.
    public init(purpose: DICOMContributingEquipmentPurpose, manufacturer: String, modelName: String? = nil,
                softwareVersions: [String] = [], contributionDescription: String? = nil, dateTime: Date = Date()) {
        self.purpose = purpose
        self.manufacturer = manufacturer
        self.modelName = modelName
        self.softwareVersions = softwareVersions
        self.contributionDescription = contributionDescription
        self.dateTime = dateTime
    }
}

/// The trace of a modification written into the instance itself: the
/// values replaced, removed, or added in an Item of the Original Attributes
/// Sequence (0400,0561), and the equipment that did it in the Contributing
/// Equipment Sequence (0018,A001) (PS3.3 C.12.1, C.12.1.1.9).
///
/// Items already present are kept: each modification adds its own.
public enum DICOMModificationTrail {
    /// A copy of an element that shares nothing with it, Items and the
    /// elements they hold included: its bytes in Explicit VR Little Endian,
    /// read again. A value not yet loaded is loaded.
    ///
    /// - Parameter element: The element to copy, of any VR.
    /// - Returns: The copy, without a data set or a parent.
    /// - Throws: An error when the bytes of the element cannot be read again.
    public static func copy(_ element: DataElement) throws -> DataElement {
        let syntax = TransferSyntax.explicitVRLittleEndian
        let bytes = element.toData(vrMethod: .Explicit, byteOrder: .LittleEndian)
        let decoded = try DICOMDataSetCoding.decode(bytes, transferSyntax: syntax)
        guard decoded.datasetElements.count == 1, let copy = decoded.datasetElements.first else {
            throw DICOMCommandError("the element \(element.tag) cannot be copied")
        }
        _ = decoded.remove(dataElement: copy)
        copy.dataset = nil
        copy.parent = nil
        return copy
    }

    /// The top-level attributes of `original` that `modified` no longer
    /// holds as they were, with their values in `original`: those replaced
    /// or removed, as copies; those added, with an empty value (PS3.3
    /// C.12.1.1.9.1). A change within a Sequence gives the whole Sequence.
    ///
    /// The File Meta Information, Group Lengths, Data Set Trailing Padding,
    /// and the Original Attributes and Contributing Equipment Sequences
    /// themselves are not compared.
    ///
    /// - Parameters:
    ///   - original: The data set before the modification.
    ///   - modified: The data set after it.
    /// - Returns: The elements, in ascending tag order; none when nothing
    ///   changed.
    /// - Throws: An error when an element cannot be copied.
    public static func modifiedAttributes(of original: DataSet, in modified: DataSet) throws -> [DataElement] {
        func compared(_ dataSet: DataSet) -> [String: DataElement] {
            var elements: [String: DataElement] = [:]
            for element in dataSet.datasetElements where isCompared(element) {
                elements[element.tagCode().uppercased()] = element
            }
            return elements
        }
        let before = compared(original), after = compared(modified)
        var recorded: [DataElement] = []
        for tag in Set(before.keys).union(after.keys).sorted() {
            switch (before[tag], after[tag]) {
            case let (old?, new?):
                if encoded(old) != encoded(new) { recorded.append(try copy(old)) }
            case let (old?, nil):
                recorded.append(try copy(old))
            case let (nil, new?):
                recorded.append(empty(like: new))
            case (nil, nil):
                break
            }
        }
        return recorded
    }

    /// Adds an Item to the Original Attributes Sequence (0400,0561) of
    /// `modified` with the attributes of `original` it no longer holds as
    /// they were (``modifiedAttributes(of:in:)``) in its Modified Attributes
    /// Sequence (0400,0550), the date, the system, and the reason of the
    /// modification. Nothing is added when nothing changed.
    ///
    /// A previous value that does not conform to its Value Representation or
    /// Value Multiplicity is recorded as its bytes in the Nonconforming
    /// Modified Attributes Sequence (0400,0551), and empty in the other (PS3.3
    /// C.12.1.1.9.2). One within a Sequence stays in the Sequence. A private
    /// attribute is recorded with its Private Creator.
    ///
    /// - Parameters:
    ///   - original: The data set before the modification.
    ///   - modified: The data set after it, which receives the Item.
    ///   - reason: Reason for the Attribute Modification (0400,0565).
    ///   - modifyingSystem: Modifying System (0400,0563), at most 64
    ///     characters.
    ///   - sourceOfPreviousValues: Source of Previous Values (0400,0564);
    ///     empty when the source is unknown or is the original instance.
    ///   - dateTime: Attribute Modification DateTime (0400,0562).
    /// - Returns: The attributes recorded; empty when nothing changed.
    /// - Throws: An error when an element cannot be copied.
    @discardableResult
    public static func recordOriginalAttributes(of original: DataSet, in modified: DataSet,
                                                reason: DICOMAttributeModificationReason, modifyingSystem: String,
                                                sourceOfPreviousValues: String = "", dateTime: Date = Date()) throws -> [DataElement] {
        let recorded = try modifiedAttributes(of: original, in: modified)
        guard !recorded.isEmpty else { return [] }
        let sequence = sequence("0400", "0561", in: modified)
        let item = newItem(in: sequence)
        let modifiedAttributes = DataSequence(withTag: DataTag(withGroup: "0400", element: "0550"), parent: item)
        modifiedAttributes.vr = .SQ
        modifiedAttributes.length = -1
        modifiedAttributes.dataset = modified
        let values = newItem(in: modifiedAttributes)
        func byTag(_ elements: [DataElement]) -> [String: DataElement] {
            elements.reduce(into: [:]) { $0[$1.tagCode().lowercased()] = $1 }
        }
        let before = byTag(original.datasetElements), after = byTag(modified.datasetElements)
        var nonconforming: [(element: DataElement, value: Data)] = []
        var kept: [DataElement] = []
        var creators: [String: DataElement] = [:]
        // The blocks with an element replaced or removed: a single creator for each, whatever the order of the tags.
        let previousBlocks = Set(recorded.filter { before[$0.tagCode().lowercased()] != nil }.compactMap(creatorTag))
        for element in recorded {
            let old = before[element.tagCode().lowercased()]
            // A private Attribute goes with its Private Creator, changed or not.
            if let tag = creatorTag(of: element) {
                if previousBlocks.contains(tag) {
                    // The block as it was. An element added under another creator would be taken for one of it.
                    if old == nil, before[tag]?.textValues != after[tag]?.textValues { continue }
                    creators[tag] = before[tag]
                } else {
                    if before[tag] != nil, before[tag]?.textValues != after[tag]?.textValues { continue }
                    creators[tag] = after[tag]
                }
            }
            // What does not conform is recorded as bytes, and empty as an Attribute (PS3.3 C.12.1.1.9.1).
            if let old, !(old is DataSequence), isNonconforming(old), old.data?.isEmpty == false {
                nonconforming.append((old, old.encodedValueData(byteOrder: .LittleEndian)))
                kept.append(empty(like: element))
            } else {
                kept.append(element)
            }
        }
        let accompanied = try kept.filter { creators[$0.tagCode().lowercased()] == nil } + creators.values.map { try copy($0) }
        for element in accompanied.sorted(by: { $0.tagCode().lowercased() < $1.tagCode().lowercased() }) {
            element.parent = values
            element.dataset = modified
            values.elements.append(element)
        }
        var sequences: [DataElement] = [modifiedAttributes]
        if !nonconforming.isEmpty {
            sequences.append(nonconformingAttributes(nonconforming, creators: before, in: item, modified))
        }
        item.elements = sequences + [
            text("0400", "0562", .DT, dicomDateTime(dateTime), in: item, modified),
            text("0400", "0563", .LO, String(modifyingSystem.prefix(64)), in: item, modified),
            text("0400", "0564", .LO, String(sourceOfPreviousValues.prefix(64)), in: item, modified),
            text("0400", "0565", .CS, reason.rawValue, in: item, modified),
        ].compactMap { $0 }
        return kept
    }

    /// Adds an Item for `equipment` to the Contributing Equipment Sequence
    /// (0018,A001) of `dataSet`, after those it holds.
    ///
    /// - Parameters:
    ///   - equipment: The equipment that contributed.
    ///   - dataSet: The data set that receives the Item.
    public static func addContributingEquipment(_ equipment: DICOMContributingEquipment, to dataSet: DataSet) {
        let sequence = sequence("0018", "A001", in: dataSet)
        let item = newItem(in: sequence)
        let purpose = DataSequence(withTag: DataTag(withGroup: "0040", element: "a170"), parent: item)
        purpose.vr = .SQ
        purpose.length = -1
        purpose.dataset = dataSet
        let code = newItem(in: purpose)
        code.elements = [
            text("0008", "0100", .SH, equipment.purpose.codeValue, in: code, dataSet),
            text("0008", "0102", .SH, "DCM", in: code, dataSet),
            text("0008", "0104", .LO, equipment.purpose.codeMeaning, in: code, dataSet),
        ].compactMap { $0 }
        var elements: [DataElement?] = [text("0008", "0070", .LO, String(equipment.manufacturer.prefix(64)), in: item, dataSet)]
        if let model = equipment.modelName { elements.append(text("0008", "1090", .LO, String(model.prefix(64)), in: item, dataSet)) }
        if !equipment.softwareVersions.isEmpty {
            elements.append(text("0018", "1020", .LO, equipment.softwareVersions.map { String($0.prefix(64)) }.joined(separator: "\\"),
                                 in: item, dataSet))
        }
        elements.append(text("0018", "a002", .DT, dicomDateTime(equipment.dateTime), in: item, dataSet))
        if let description = equipment.contributionDescription {
            elements.append(text("0018", "a003", .ST, String(description.prefix(1024)), in: item, dataSet))
        }
        elements.append(purpose)
        item.elements = elements.compactMap { $0 }.sorted { $0.tagCode() < $1.tagCode() }
    }

    // MARK: Nonconforming values

    /// Whether a value of an element breaks the rules of its Value Representation, as read, or its Value Multiplicity,
    /// which bytes read as UN do not tell.
    static func isNonconforming(_ element: DataElement) -> Bool {
        DicomSpec.shared.validate(dataElement: element).contains {
            switch $0.diagnostic.template {
            case .invalidValue, .undecodableText, .fixedWidthLength: true
            case .vmMismatch: element.vr != .UN
            default: false
            }
        }
    }

    /// The Private Creator element of a private Attribute; nil for any other element, a Private Creator included.
    private static func creatorTag(of element: DataElement) -> String? {
        guard let group = Int(element.group, radix: 16), group % 2 == 1,
              let number = Int(element.element, radix: 16), number >= 0x1000 else { return nil }
        return String(format: "%04x00%02x", group, number >> 8)
    }

    /// The Nonconforming Modified Attributes Sequence (0400,0551): an Item an Attribute, which the Selector Attribute
    /// Macro points to (PS3.3 10.17), with its original bytes.
    private static func nonconformingAttributes(_ attributes: [(element: DataElement, value: Data)], creators: [String: DataElement],
                                                in parent: DataItem, _ dataSet: DataSet) -> DataSequence {
        let sequence = DataSequence(withTag: DataTag(withGroup: "0400", element: "0551"), parent: parent)
        sequence.vr = .SQ
        sequence.length = -1
        sequence.dataset = dataSet
        for (element, value) in attributes {
            let item = newItem(in: sequence)
            func made(_ group: String, _ number: String, _ vr: VR.VR, _ value: Any) -> DataElement? {
                let made = DataElement(withTag: DataTag(withGroup: group, element: number), dataset: dataSet, parent: item)
                made.vr = vr
                return made.setValue(value) ? made : nil
            }
            // 1 for an Attribute of a single Value, 0 for every Value of the others.
            let isSingle = DicomSpec.shared.vmForTag(withCode: element.tagCode()).map { $0 == "1" } ?? (element.valueMultiplicity <= 1)
            let creator = creatorTag(of: element).flatMap { creators[$0]?.textValues?.first }
            item.elements = [
                made("0072", "0026", .AT, DataTag(withGroup: element.group, element: element.element)),
                made("0072", "0028", .US, isSingle ? "1" : "0"),
                creator.flatMap { text("0072", "0056", .LO, $0, in: item, dataSet) },
                made("0400", "0552", .OB, value.count.isMultiple(of: 2) ? value : value + [0]),
            ].compactMap { $0 }
        }
        return sequence
    }

    // MARK: Elements

    private static let notCompared: Set<String> = ["04000561", "0018A001", "FFFCFFFC"]

    private static func isCompared(_ element: DataElement) -> Bool {
        let tag = element.tagCode().uppercased()
        return element.group != DicomConstants.metaInformationGroup && !tag.hasSuffix("0000") && !notCompared.contains(tag)
    }

    private static func encoded(_ element: DataElement) -> Data {
        element.toData(vrMethod: .Explicit, byteOrder: .LittleEndian)
    }

    /// An element of the tag and VR of `element`, empty: a Sequence without Items.
    private static func empty(like element: DataElement) -> DataElement {
        let tag = DataTag(withGroup: element.group, element: element.element)
        let made: DataElement = element is DataSequence ? DataSequence(withTag: tag) : DataElement(withTag: tag)
        made.vr = element.vr
        made.length = 0
        if !(made is DataSequence) { made.data = Data() }
        return made
    }

    /// The Sequence of a tag at the top level of a data set, made when it is not there.
    private static func sequence(_ group: String, _ element: String, in dataSet: DataSet) -> DataSequence {
        let code = (group + element).lowercased()
        if let found = dataSet.datasetElements.first(where: { $0.tagCode().lowercased() == code }) as? DataSequence {
            return found
        }
        if let found = dataSet.datasetElements.first(where: { $0.tagCode().lowercased() == code }) {
            // Not read as a Sequence: replaced, as its Items cannot be added to.
            _ = dataSet.remove(dataElement: found)
        }
        let sequence = DataSequence(withTag: DataTag(withGroup: group.lowercased(), element: element.lowercased()))
        sequence.vr = .SQ
        sequence.length = -1
        dataSet.add(element: sequence)
        dataSet.sortElements()
        return sequence
    }

    private static func newItem(in sequence: DataSequence) -> DataItem {
        let item = DataItem(withTag: DataTag(withGroup: "fffe", element: "e000"), parent: sequence)
        item.length = -1
        item.dataset = sequence.dataset
        sequence.items.append(item)
        // Its length is that of the Items now: undefined.
        sequence.length = -1
        return item
    }

    private static func text(_ group: String, _ element: String, _ vr: VR.VR, _ value: String?,
                             in parent: DataElement, _ dataSet: DataSet) -> DataElement? {
        guard let value else { return nil }
        let made = DataElement(withTag: DataTag(withGroup: group.lowercased(), element: element.lowercased()), dataset: dataSet, parent: parent)
        made.vr = vr
        if value.isEmpty {
            // Type 2: present, without a Value.
            made.data = Data()
            made.length = 0
            return made
        }
        guard made.setValue(value) else { return nil }
        return made
    }

    /// A DICOM DateTime with its offset from UTC (PS3.5 6.2, DT).
    static func dicomDateTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyyMMddHHmmss.SSSSSSxx"
        return formatter.string(from: date)
    }
}
