//
//  DICOMLegacySNOMED.swift
//  DcmSwift
//
//  The SNOMED RT codes (scheme SRT) that older files carry, with the SNOMED
//  CT concept that replaced each one (PS3.16 2017e, the SNOMED-CT Concept
//  ID column of the context groups; PS3.16 now lists SCT codes only). Kept
//  for the context groups DcmSwift recognizes by value: views and view
//  modifiers of mammography (CID 4014, 4015), the findings of mammography
//  CAD (CID 6014 to 6017), and laterality (CID 244).
//

import Foundation

/// SNOMED RT codes of older files and the SNOMED CT concepts that replaced them.
public enum DICOMLegacySNOMED {
    /// SNOMED RT Code Value → SNOMED CT Concept ID, with the meaning PS3.16 2017e gives.
    public static let table: [String: (sct: String, meaning: String)] = [
        // CID 4014, View for Mammography.
        "R-10224": ("399260004", "medio-lateral"),
        "R-10226": ("399368009", "medio-lateral oblique"),
        "R-10228": ("399352003", "latero-medial"),
        "R-10230": ("399099002", "latero-medial oblique"),
        "R-10242": ("399162004", "cranio-caudal"),
        "R-10244": ("399196006", "caudo-cranial (from below)"),
        "R-102D0": ("399188001", "superolateral to inferomedial oblique"),
        "R-40AAA": ("441555000", "inferomedial to superolateral oblique"),
        "R-1024A": ("399192008", "cranio-caudal exaggerated laterally"),
        "R-1024B": ("399101009", "cranio-caudal exaggerated medially"),
        "G-8310": ("127457009", "tissue specimen from breast"),
        // CID 4015, View Modifier for Mammography.
        "R-102D2": ("399161006", "Cleavage"),
        "R-102D1": ("399011000", "Axillary Tail"),
        "R-102D3": ("399197002", "Rolled Lateral"),
        "R-102D4": ("399226006", "Rolled Medial"),
        "R-102CA": ("414493004", "Rolled Inferior"),
        "R-102C9": ("415670009", "Rolled Superior"),
        "R-102D5": ("399209000", "Implant Displaced"),
        "R-102D6": ("399163009", "Magnification"),
        "R-102D7": ("399055006", "Spot Compression"),
        "R-102C2": ("399110001", "Tangential"),
        "R-40AB3": ("442581004", "Nipple in profile"),
        "P2-00161": ("441752004", "Anterior compression"),
        "R-40ABE": ("442593008", "Infra-mammary fold"),
        "R-40AB2": ("442580003", "Axillary tissue"),
        // CID 6014, 6015 and 6017, findings of Mammography CAD.
        "T-04100": ("24142002", "Nipple"),
        "F-01796": ("129793001", "Mammography breast density"),
        "F-01776": ("129770007", "Individual Calcification"),
        "F-01775": ("129769006", "Calcification Cluster"),
        "F-01795": ("129792006", "Architectural distortion of breast"),
        "F-01797": ("129794007", "Tubular density"),
        "T-C430B": ("443808008", "Intramammary lymph node"),
        "F-01798": ("129795008", "Trabecular thickening of breast"),
        "F-01710": ("129715009", "Breast composition"),
        "F-01799": ("129796009", "Skin retraction of breast"),
        "F-0179A": ("129797000", "Skin thickening of breast"),
        "DC-721C4": ("127189005", "Axillary adenopathy"),
        "D0-00050": ("95324001", "Skin lesion"),
        "M-36300": ("79654002", "Edema"),
        "T-C4710": ("68171009", "Axillary lymph node"),
        "F-01791": ("129788004", "Mammographic breast mass"),
        "F-01792": ("129789007", "Focal asymmetric breast tissue"),
        "F-01793": ("129790003", "Asymmetric breast tissue"),
        // CID 244, Laterality.
        "G-A100": ("24028007", "Right"),
        "G-A101": ("7771000", "Left"),
        "G-A102": ("51440002", "Right and left"),
    ]

    /// SNOMED CT Concept ID → SNOMED RT Code Value.
    public static let bySNOMEDCT: [String: String] = Dictionary(table.map { ($0.value.sct, $0.key) }, uniquingKeysWith: { first, _ in first })

    /// The Coding Scheme Designators older files give SNOMED RT: SRT, and the SNM3 and
    /// 99SDM it replaced, the same codes (PS3.16 8.1.1).
    public static let designators: Set<String> = ["SRT", "SNM3", "99SDM"]

    /// The SNOMED CT code of a SNOMED RT code of the table; nil for another.
    /// - Parameter code: a code of scheme SRT, SNM3 or 99SDM.
    public static func snomedCT(of code: DICOMCode) -> DICOMCode? {
        guard designators.contains(code.scheme), let found = table[code.value] else { return nil }
        return DICOMCode(found.sct, scheme: "SCT", meaning: code.meaning.isEmpty ? found.meaning : code.meaning)
    }

    /// The SNOMED RT code older files wrote for a SNOMED CT concept of the table; nil for another.
    /// - Parameter code: a code of scheme SCT.
    public static func snomedRT(of code: DICOMCode) -> DICOMCode? {
        guard code.scheme == "SCT", let value = bySNOMEDCT[code.value] else { return nil }
        return DICOMCode(value, scheme: "SRT", meaning: code.meaning)
    }
}

extension DICOMCode {
    /// The SNOMED CT code of a SNOMED RT code of `DICOMLegacySNOMED`; the code itself otherwise.
    public var replacingLegacySNOMED: DICOMCode { DICOMLegacySNOMED.snomedCT(of: self) ?? self }
}
