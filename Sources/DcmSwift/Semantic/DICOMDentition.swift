//
//  DICOMDentition.swift
//  DcmSwift
//
//  The teeth an intra-oral or panoramic image shows (PS3.3 C.8.11.7, 10.5):
//  its Anatomic Region Sequence and their modifiers (CID 4016, 4017), and
//  its Primary Anatomic Structure Sequence (CID 4018 permanent, 4019
//  deciduous, 4025 supernumerary teeth). A tooth is read from a code of
//  those groups, from a code of ISO 3950 (FDI two-digit notation) or of the
//  Universal numbering system, whatever the scheme names them, and else
//  from its Code Meaning.
//

import Foundation

/// A tooth, in the notation of ISO 3950: its quadrant, from the upper right of the patient around to the lower right,
/// and its position from the midline.
public struct DICOMTooth: Hashable, Sendable, Comparable, CustomStringConvertible {
    public enum Dentition: String, Sendable, CaseIterable {
        case permanent, deciduous
    }

    /// The kinds of teeth, from the midline.
    public enum Kind: String, Sendable, CaseIterable {
        case centralIncisor, lateralIncisor, canine, firstPremolar, secondPremolar, firstMolar, secondMolar, thirdMolar
    }

    public let dentition: Dentition
    /// 1 upper right, 2 upper left, 3 lower left, 4 lower right of the patient.
    public let quadrant: Int
    /// From the midline: 1 to 8 for a permanent tooth, 1 to 5 for a deciduous one.
    public let position: Int
    /// A tooth in excess of the normal dentition, at the place of the one named (CID 4025).
    public let isSupernumerary: Bool

    /// Nil unless the quadrant is 1 to 4 and the position one of the dentition.
    /// - Parameters:
    ///   - dentition: permanent or deciduous.
    ///   - quadrant: 1 upper right, 2 upper left, 3 lower left, 4 lower right.
    ///   - position: from the midline, 1 to 8 (permanent) or 1 to 5 (deciduous).
    ///   - supernumerary: a tooth in excess at that place.
    public init?(_ dentition: Dentition, quadrant: Int, position: Int, supernumerary: Bool = false) {
        guard (1...4).contains(quadrant), (1...(dentition == .permanent ? 8 : 5)).contains(position) else { return nil }
        self.dentition = dentition
        self.quadrant = quadrant
        self.position = position
        isSupernumerary = supernumerary
    }

    /// A tooth by its ISO 3950 (FDI) designation: two digits, 11 to 48 permanent, 51 to 85 deciduous.
    /// - Parameter iso3950: the designation, such as "16".
    public init?(iso3950: String) {
        let digits = iso3950.trimmingCharacters(in: .whitespaces)
        guard digits.count == 2, let first = digits.first?.wholeNumberValue, let second = digits.last?.wholeNumberValue else { return nil }
        if (1...4).contains(first) {
            self.init(.permanent, quadrant: first, position: second)
        } else {
            self.init(.deciduous, quadrant: first - 4, position: second)
        }
    }

    /// A tooth by its number in the Universal numbering system: 1 to 32 permanent, from the upper right third molar
    /// to the lower right one, A to T deciduous; 51 to 82, or a letter followed by S, a supernumerary tooth.
    /// - Parameter universal: the number or letter, such as "3" or "A".
    public init?(universal: String) {
        var text = universal.trimmingCharacters(in: .whitespaces).uppercased()
        if let number = Int(text) {
            let supernumerary = (51...82).contains(number)
            let n = supernumerary ? number - 50 : number
            switch n {
            case 1...8: self.init(.permanent, quadrant: 1, position: 9 - n, supernumerary: supernumerary)
            case 9...16: self.init(.permanent, quadrant: 2, position: n - 8, supernumerary: supernumerary)
            case 17...24: self.init(.permanent, quadrant: 3, position: 25 - n, supernumerary: supernumerary)
            case 25...32: self.init(.permanent, quadrant: 4, position: n - 24, supernumerary: supernumerary)
            default: return nil
            }
            return
        }
        let supernumerary = text.count == 2 && text.hasSuffix("S")
        if supernumerary { text.removeLast() }
        guard text.count == 1, let scalar = text.unicodeScalars.first, ("A"..."T").contains(scalar) else { return nil }
        let i = Int(scalar.value) - 65
        switch i {
        case 0...4: self.init(.deciduous, quadrant: 1, position: 5 - i, supernumerary: supernumerary)
        case 5...9: self.init(.deciduous, quadrant: 2, position: i - 4, supernumerary: supernumerary)
        case 10...14: self.init(.deciduous, quadrant: 3, position: 15 - i, supernumerary: supernumerary)
        default: self.init(.deciduous, quadrant: 4, position: i - 14, supernumerary: supernumerary)
        }
    }

    /// A tooth by the words of its name, as the Code Meanings of CID 4018, 4019 and 4025 give it: "Permanent
    /// maxillary right third molar tooth", "Deciduous mandibular left canine tooth". Upper and lower, primary
    /// and cuspid are read as well; a name without its jaw, side or kind is not a tooth.
    /// - Parameter meaning: the name.
    public init?(meaning: String) {
        let words = meaning.lowercased().split { !$0.isLetter }.map(String.init)
        func has(_ word: String) -> Bool { words.contains(word) }
        let deciduous = has("deciduous") || has("primary") || has("milk")
        let upper = has("maxillary") || has("upper"), lower = has("mandibular") || has("lower")
        let right = has("right"), left = has("left")
        guard upper != lower, right != left, ["tooth", "incisor", "molar", "premolar", "bicuspid", "canine", "cuspid"].contains(where: has) else { return nil }
        let quadrant = upper ? (right ? 1 : 2) : (left ? 3 : 4)
        let position: Int
        if has("third"), has("molar") { position = 8 }
        else if has("second"), has("molar") { position = deciduous ? 5 : 7 }
        else if has("first"), has("molar") { position = deciduous ? 4 : 6 }
        else if has("second"), has("premolar") || has("bicuspid") { position = 5 }
        else if has("first"), has("premolar") || has("bicuspid") { position = 4 }
        else if has("canine") || has("cuspid") { position = 3 }
        else if has("lateral") { position = 2 }
        else if has("central") { position = 1 }
        else { return nil }
        self.init(deciduous ? .deciduous : .permanent, quadrant: quadrant, position: position, supernumerary: has("supernumerary"))
    }

    /// A tooth by a code: of CID 4018, 4019 or 4025 by its value, of a scheme of ISO 3950 or FDI (a designator holding
    /// "3950" or "FDI") by its two digits, of the Universal numbering system (a designator holding "UNIVERSAL", or UNS)
    /// by its number or letter; else by its Code Meaning.
    /// - Parameter code: the code of a Primary Anatomic Structure.
    public init?(code: DICOMCode) {
        let scheme = code.scheme.uppercased()
        if scheme.contains("3950") || scheme.contains("FDI") {
            guard let tooth = DICOMTooth(iso3950: code.value) else { return nil }
            self = tooth
        } else if scheme.contains("UNIVERSAL") || scheme == "UNS" {
            guard let tooth = DICOMTooth(universal: code.value) else { return nil }
            self = tooth
        } else if let tooth = DICOMTooth.byCode[code.value] {
            self = tooth
        } else if let tooth = DICOMTooth(meaning: code.meaning) {
            self = tooth
        } else {
            return nil
        }
    }

    /// The ISO 3950 designation: "16", "55".
    public var iso3950: String { "\(dentition == .permanent ? quadrant : quadrant + 4)\(position)" }

    /// The Universal number of a permanent tooth, "1" to "32", or the letter of a deciduous one, "A" to "T";
    /// "S" follows the letter of a supernumerary deciduous tooth, 50 is added to the number of a permanent one.
    public var universal: String {
        if dentition == .permanent {
            let n = switch quadrant {
            case 1: 9 - position
            case 2: 8 + position
            case 3: 25 - position
            default: 24 + position
            }
            return String(isSupernumerary ? n + 50 : n)
        }
        let i = switch quadrant {
        case 1: 5 - position
        case 2: 4 + position
        case 3: 15 - position
        default: 14 + position
        }
        return String(UnicodeScalar(UInt8(65 + i))) + (isSupernumerary ? "S" : "")
    }

    /// In the upper jaw.
    public var isMaxillary: Bool { quadrant <= 2 }
    /// On the right side of the patient.
    public var isRight: Bool { quadrant == 1 || quadrant == 4 }

    /// The kind of the tooth; a deciduous molar is a first or second molar.
    public var kind: Kind {
        switch (dentition, position) {
        case (_, 1): .centralIncisor
        case (_, 2): .lateralIncisor
        case (_, 3): .canine
        case (.deciduous, 4): .firstMolar
        case (.deciduous, _): .secondMolar
        case (_, 4): .firstPremolar
        case (_, 5): .secondPremolar
        case (_, 6): .firstMolar
        case (_, 7): .secondMolar
        default: .thirdMolar
        }
    }

    /// The tooth of the normal dentition at the same place: itself, unless supernumerary.
    public var regular: DICOMTooth {
        isSupernumerary ? DICOMTooth(dentition, quadrant: quadrant, position: position) ?? self : self
    }

    /// The permanent place of the arch it takes: a deciduous molar stands where the premolar of its number comes.
    public var place: DICOMTooth {
        DICOMTooth(.permanent, quadrant: quadrant, position: position) ?? self
    }

    /// The code of the tooth in CID 4018, 4019 or 4025 (SCT).
    public var code: DICOMCode? { Self.codes[self] }

    public var description: String { iso3950 + (isSupernumerary ? "s" : "") }

    /// The permanent teeth before the deciduous ones, then by quadrant and position.
    public static func < (a: DICOMTooth, b: DICOMTooth) -> Bool {
        (a.dentition == .deciduous ? 1 : 0, a.quadrant, a.position, a.isSupernumerary ? 1 : 0)
            < (b.dentition == .deciduous ? 1 : 0, b.quadrant, b.position, b.isSupernumerary ? 1 : 0)
    }

    /// Every tooth of a dentition, by quadrant then from the midline.
    public static func all(_ dentition: Dentition) -> [DICOMTooth] {
        (1...4).flatMap { quadrant in (1...(dentition == .permanent ? 8 : 5)).compactMap { DICOMTooth(dentition, quadrant: quadrant, position: $0) } }
    }

    /// The codes of the teeth in the groups of PS3.16, read from their meanings once.
    private static let table: (byCode: [String: DICOMTooth], codes: [DICOMTooth: DICOMCode]) = {
        var byCode: [String: DICOMTooth] = [:], codes: [DICOMTooth: DICOMCode] = [:]
        for cid in [4018, 4019, 4025] {
            for code in DICOMTerminology.shared.contextGroup(cid)?.codes ?? [] {
                guard let tooth = DICOMTooth(meaning: code.meaning) else { continue }
                byCode[code.value] = tooth
                if codes[tooth] == nil { codes[tooth] = code }
            }
        }
        return (byCode, codes)
    }()
    private static var byCode: [String: DICOMTooth] { table.byCode }
    private static var codes: [DICOMTooth: DICOMCode] { table.codes }
}

/// What an image shows of the mouth: its anatomic regions and their modifiers, its primary anatomic structures,
/// and the teeth among them (PS3.3 10.5, C.8.11.7).
public struct DICOMDentalAnatomy: Sendable, Equatable {
    /// Anatomic Region Sequence (0008,2218): Maxilla, Mandible, Jaw region… (CID 4016).
    public var regions: [DICOMCode] = []
    /// Anatomic Region Modifier Sequence (0008,2220) of those regions: First molar region… (CID 4017).
    public var regionModifiers: [DICOMCode] = []
    /// Primary Anatomic Structure Sequence (0008,2228).
    public var structures: [DICOMCode] = []
    /// The teeth among the structures, each once, in order.
    public var teeth: [DICOMTooth] = []
    /// The structures that are not read as teeth.
    public var otherStructures: [DICOMCode] = []

    public init() {}

    /// The anatomy of an image or of a frame: from the Frame Anatomy macro of the frame (C.7.6.16.2.8) when it gives
    /// a region or structures, else from the top level of the Data Set.
    /// - Parameters:
    ///   - dataSet: the image.
    ///   - frame: the frame of a multi-frame image, from 0.
    public static func of(_ dataSet: DataSet, frame: Int = 0) -> DICOMDentalAnatomy {
        if let macro = DICOMFunctionalGroups(dataSet: dataSet).macro("FrameAnatomySequence", frame: frame) {
            let read = DICOMDentalAnatomy(scope: DICOMAttributeScope(item: macro.item))
            if !read.regions.isEmpty || !read.structures.isEmpty { return read }
        }
        return DICOMDentalAnatomy(scope: DICOMAttributeScope(dataset: dataSet))
    }

    init(scope: DICOMAttributeScope) {
        let regionItems = scope.items("AnatomicRegionSequence")
        regions = regionItems.compactMap(DICOMCode.init(item:))
        regionModifiers = regionItems.flatMap { DICOMAttributeScope(item: $0).items("AnatomicRegionModifierSequence").compactMap(DICOMCode.init(item:)) }
        structures = scope.items("PrimaryAnatomicStructureSequence").compactMap(DICOMCode.init(item:))
        var found = Set<DICOMTooth>()
        for structure in structures {
            if let tooth = DICOMTooth(code: structure) { found.insert(tooth) } else { otherStructures.append(structure) }
        }
        teeth = found.sorted()
    }

    /// A jaw, and its codes of PS3.16: as the anatomic region of an image (CID 4016, 4028) and as its dental arch
    /// (CID 4061), such as the Finding Site and the Finding of a curve drawn along it.
    public enum Jaw: String, Sendable, CaseIterable {
        case maxilla, mandible

        /// Maxilla (SCT 70925003) or Mandible (SCT 91609006): CID 4016, 4028, 4031.
        public var region: DICOMCode {
            switch self {
            case .maxilla: DICOMCode("70925003", scheme: "SCT", meaning: "Maxilla")
            case .mandible: DICOMCode("91609006", scheme: "SCT", meaning: "Mandible")
            }
        }

        /// Maxillary dental arch (SCT 39481002) or Mandibular dental arch (SCT 88176008): CID 4061.
        public var arch: DICOMCode {
            switch self {
            case .maxilla: DICOMCode("39481002", scheme: "SCT", meaning: "Maxillary dental arch")
            case .mandible: DICOMCode("88176008", scheme: "SCT", meaning: "Mandibular dental arch")
            }
        }

        /// The jaw of a code of its region or of its arch: by its SNOMED value (SCT or SRT), else by the words of its
        /// Code Meaning; nil for any other.
        public init?(code: DICOMCode) {
            if ["SCT", "SRT", "SNM3"].contains(code.scheme.uppercased()) {
                if ["70925003", "39481002"].contains(code.value) { self = .maxilla; return }
                if ["91609006", "88176008"].contains(code.value) { self = .mandible; return }
            }
            let meaning = code.meaning.lowercased()
            if meaning.contains("maxilla") { self = .maxilla } else if meaning.contains("mandib") { self = .mandible } else { return nil }
        }
    }

    /// Whether the image is of the upper jaw, the lower one, or both, by its regions: Maxilla, Mandible, or the
    /// jaws, the teeth or the mouth as a whole; nil when no region says.
    public var jaws: (upper: Bool, lower: Bool)? {
        var upper = false, lower = false
        for region in regions {
            let meaning = region.meaning.lowercased()
            switch region.value {
            case Jaw.maxilla.region.value: upper = true
            case Jaw.mandible.region.value: lower = true
            case "661005", "28035005", "123851003": upper = true; lower = true
            default:
                if meaning.contains("maxilla") { upper = true }
                if meaning.contains("mandible") { lower = true }
                if meaning.contains("jaw") || meaning.contains("teeth") || meaning.contains("mouth") { upper = true; lower = true }
            }
        }
        return upper || lower ? (upper, lower) : nil
    }

    /// The positions from the midline the region modifiers name (CID 4017): 1 for the central incisor region to 8
    /// for the third molar region, read by code value or by meaning.
    public var modifierPositions: [Int] {
        let byValue = ["699453001": 1, "699511000": 2, "699510004": 3, "699509009": 4, "699508001": 5,
                       "699507006": 6, "699505003": 7, "699503005": 8]
        return Set(regionModifiers.compactMap { modifier -> Int? in
            if let position = byValue[modifier.value] { return position }
            let meaning = modifier.meaning.lowercased()
            if meaning.contains("third molar") { return 8 }
            if meaning.contains("second molar") { return 7 }
            if meaning.contains("first molar") { return 6 }
            if meaning.contains("second premolar") { return 5 }
            if meaning.contains("first premolar") { return 4 }
            if meaning.contains("canine") { return 3 }
            if meaning.contains("lateral incisor") { return 2 }
            if meaning.contains("central incisor") { return 1 }
            return nil
        }).sorted()
    }

    /// The permanent teeth the regions and their modifiers point at, when no tooth is named: the positions of the
    /// modifiers in the jaws of the regions, on the side given, or on both sides without one. Empty when a tooth is
    /// named, or when the jaw or the position is not given.
    /// - Parameter laterality: the side of the image, R or L; another value or nil for both sides.
    public func impliedTeeth(laterality: String?) -> [DICOMTooth] {
        guard teeth.isEmpty, let jaws, !modifierPositions.isEmpty else { return [] }
        let side = laterality?.trimmingCharacters(in: .whitespaces).uppercased()
        var quadrants: [Int] = []
        if jaws.upper { quadrants += side == "R" ? [1] : side == "L" ? [2] : [1, 2] }
        if jaws.lower { quadrants += side == "R" ? [4] : side == "L" ? [3] : [3, 4] }
        return quadrants.flatMap { quadrant in modifierPositions.compactMap { DICOMTooth(.permanent, quadrant: quadrant, position: $0) } }.sorted()
    }
}
