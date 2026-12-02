import Foundation

/// What a segment is: its Segmented Property Category (PS3.16 CID 7150)
/// and its Segmented Property Type (CID 7151 and the like), as a
/// Segmentation states them (PS3.3 C.8.20.4).
public struct DICOMSegmentProperty: Sendable, Equatable, Identifiable {
    /// A short name of the pair, stable: what a setting or a draft keeps.
    public let id: String
    public let category: DICOMCode
    public let type: DICOMCode

    public init(id: String, category: DICOMCode, type: DICOMCode) {
        self.id = id
        self.category = category
        self.type = type
    }

    static let tissueCategory = DICOMCode("85756007", scheme: "SCT", meaning: "Tissue")
    static let anatomicalStructure = DICOMCode("123037004", scheme: "SCT", meaning: "Anatomical Structure")
    static let alteredStructure = DICOMCode("49755003", scheme: "SCT", meaning: "Morphologically Altered Structure")

    /// Tissue, of no kind stated: what a segment is when nothing else is known.
    public static let tissue = DICOMSegmentProperty(id: "tissue", category: tissueCategory, type: tissueCategory)

    /// A short list of what segments drawn by hand most often are.
    public static let common: [DICOMSegmentProperty] = [
        tissue,
        .init(id: "organ", category: anatomicalStructure, type: DICOMCode("113343008", scheme: "SCT", meaning: "Organ")),
        .init(id: "bone", category: tissueCategory, type: DICOMCode("272673000", scheme: "SCT", meaning: "Bone")),
        .init(id: "muscle", category: tissueCategory, type: DICOMCode("71616004", scheme: "SCT", meaning: "Muscle")),
        .init(id: "fat", category: tissueCategory, type: DICOMCode("55603005", scheme: "SCT", meaning: "Adipose tissue")),
        .init(id: "vessel", category: anatomicalStructure, type: DICOMCode("59820001", scheme: "SCT", meaning: "Blood vessel")),
        .init(id: "lesion", category: alteredStructure, type: DICOMCode("52988006", scheme: "SCT", meaning: "Lesion")),
        .init(id: "mass", category: alteredStructure, type: DICOMCode("4147007", scheme: "SCT", meaning: "Mass")),
        .init(id: "neoplasm", category: alteredStructure, type: DICOMCode("108369006", scheme: "SCT", meaning: "Neoplasm")),
    ]

    /// The property of the list a segment read states, by its type and category codes.
    public static func common(category: DICOMCode?, type: DICOMCode?) -> DICOMSegmentProperty? {
        common.first { $0.type.value == type?.value && $0.type.scheme == type?.scheme && $0.category.value == category?.value }
    }
}
