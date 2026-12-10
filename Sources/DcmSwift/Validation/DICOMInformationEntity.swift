import Foundation

/// An Information Entity of the DICOM model of the real world (PS3.3 A.1.2):
/// the level an attribute describes, as the IE column of the IOD Module
/// Tables of PS3.3 Annex A names it.
///
/// Patient, Study, Series, Equipment and Frame of Reference are shared by
/// the instances of a patient, a study, a series; the others are the entity
/// of the instance itself: Image, SR Document, Structure Set, Waveform…
public struct DICOMInformationEntity: RawRepresentable, Hashable, Sendable, CustomStringConvertible {
    /// The name of the IE column, such as "Frame of Reference".
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }

    public var description: String { rawValue }

    public static let patient = DICOMInformationEntity(rawValue: "Patient")
    public static let study = DICOMInformationEntity(rawValue: "Study")
    public static let series = DICOMInformationEntity(rawValue: "Series")
    public static let equipment = DICOMInformationEntity(rawValue: "Equipment")
    public static let frameOfReference = DICOMInformationEntity(rawValue: "Frame of Reference")
    public static let image = DICOMInformationEntity(rawValue: "Image")
}

/// How widely the instances of a patient share an Information Entity (PS3.3
/// A.1.2): the narrowest group of instances in which an attribute of the
/// entity has one value.
///
/// The levels are ordered from the narrowest, the instance, to the widest,
/// the patient.
public enum DICOMInformationEntityLevel: Int, Sendable, Comparable, CaseIterable {
    /// The entity of the instance itself: Image, SR Document, Waveform,
    /// Acquisition…
    case instance
    /// Shared by the instances of a series: Series, Equipment and Frame of
    /// Reference.
    case series
    /// Shared by the instances of a study.
    case study
    /// Shared by the instances of a patient.
    case patient

    public static func < (left: DICOMInformationEntityLevel, right: DICOMInformationEntityLevel) -> Bool {
        left.rawValue < right.rawValue
    }
}

extension DICOMInformationEntity {
    /// The level at which the instances share this entity (PS3.3 A.1.2).
    ///
    /// The Equipment that made a series and the Frame of Reference of its
    /// instances are those of every instance of the series (PS3.3
    /// A.1.2.3): both have the level of the series. Any entity other than
    /// Patient, Study, Series, Equipment and Frame of Reference is the
    /// instance itself, or a part of the series such as the Acquisition,
    /// and has the level of the instance.
    public var level: DICOMInformationEntityLevel {
        switch self {
        case .patient: .patient
        case .study: .study
        case .series, .equipment, .frameOfReference: .series
        default: .instance
        }
    }
}

extension DICOMIODSpecification {
    /// The level at which the instances share an attribute in the IOD of a
    /// SOP Class: the narrowest level of its Information Entities, so that
    /// an attribute of several entities is never taken for more widely
    /// shared than one of its modules says.
    ///
    /// - Parameters:
    ///   - path: the tags from the top-level attribute to the attribute,
    ///     each as 8 hexadecimal digits.
    ///   - sopClassUID: the SOP Class of the instance.
    /// - Returns: the level; nil when the SOP Class has no IOD here, or
    ///   when no module of the IOD holds the attribute there.
    public func level(ofAttributeAt path: [String], sopClassUID: String) -> DICOMInformationEntityLevel? {
        informationEntities(ofAttributeAt: path, sopClassUID: sopClassUID)?.map(\.level).min()
    }

    /// The Information Entities of an attribute in the IOD of a SOP Class:
    /// those of the modules of the IOD that hold it, through the macros
    /// they include and the Sequences that nest it.
    ///
    /// An attribute that modules of several Information Entities hold has
    /// all of them, in the order of the IOD Module Table: none is chosen.
    /// An attribute within the Shared or Per-Frame Functional Groups
    /// Sequence is looked for in the Functional Group Macros of the IOD,
    /// and has the entity of the Multi-frame Functional Groups Module.
    ///
    /// - Parameters:
    ///   - path: the tags from the top-level attribute to the attribute,
    ///     each as 8 hexadecimal digits, such as `["00100010"]` or
    ///     `["00081115", "0020000E"]`.
    ///   - sopClassUID: the SOP Class of the instance.
    /// - Returns: the Information Entities, without duplicates; nil when
    ///   the SOP Class has no IOD here, or when no module of the IOD holds
    ///   the attribute there (a private attribute, or one outside the IOD).
    public func informationEntities(ofAttributeAt path: [String], sopClassUID: String) -> [DICOMInformationEntity]? {
        let uid = sopClassUID.trimmingCharacters(in: CharacterSet(charactersIn: " \0"))
        guard !path.isEmpty, let iod = iod(forSOPClass: uid) else { return nil }
        let tags = path.map { $0.uppercased() }
        var found: [DICOMInformationEntity] = []
        for module in iod.modules {
            guard let entity = module.informationEntity, !found.contains(entity), let table = module.table else { continue }
            let roots = tree(table)
            var holds = Self.holds(roots, tags[...])
            // Within the Functional Groups Sequences: the macros of the IOD.
            if !holds, tags.count > 1, ["52009229", "52009230"].contains(tags[0]), roots.contains(where: { $0.tag == tags[0] }) {
                holds = iod.functionalGroups.compactMap(\.table).contains { Self.holds(tree($0), tags.dropFirst()) }
            }
            if holds { found.append(entity) }
        }
        return found.isEmpty ? nil : found
    }

    /// The Information Entities of a top-level attribute in the IOD of a
    /// SOP Class; see ``informationEntities(ofAttributeAt:sopClassUID:)``.
    ///
    /// - Parameters:
    ///   - tag: the tag as 8 hexadecimal digits, such as "00100010".
    ///   - sopClassUID: the SOP Class of the instance.
    public func informationEntities(ofAttribute tag: String, sopClassUID: String) -> [DICOMInformationEntity]? {
        informationEntities(ofAttributeAt: [tag], sopClassUID: sopClassUID)
    }

    /// The Information Entities of an attribute of a data set, by its
    /// keyword, in the IOD of the SOP Class UID (0008,0016) of the data set.
    ///
    /// - Parameters:
    ///   - keyword: the keyword of a top-level attribute, such as "PatientName".
    ///   - dataSet: the instance.
    public func informationEntities(ofAttributeNamed keyword: String, in dataSet: DataSet) -> [DICOMInformationEntity]? {
        guard let tag = DicomSpec.shared.dataTag(forName: keyword),
              let uid = dataSet.string(forTag: "SOPClassUID") else { return nil }
        return informationEntities(ofAttributeAt: [tag.code], sopClassUID: uid)
    }

    /// Whether a tree of attributes holds the attribute at a path of tags.
    private static func holds(_ nodes: [Node], _ path: ArraySlice<String>) -> Bool {
        guard let tag = path.first else { return false }
        let rest = path.dropFirst()
        return nodes.contains { node in
            guard matches(tag, node.tag) else { return false }
            return rest.isEmpty || holds(node.children, rest)
        }
    }

    /// A tag against a tag of PS3.3, whose "X" stand for the digits of a repeating group.
    private static func matches(_ tag: String, _ pattern: String) -> Bool {
        tag.count == pattern.count && zip(tag, pattern).allSatisfy { $1 == "X" || $0 == $1 }
    }
}
