//
//  DICOMMammographyView.swift
//  DcmSwift
//
//  The view of a mammogram (PS3.3 C.8.11.7, C.8.11.5): its View Code
//  Sequence (0054,0220) of CID 4014 and the View Modifier Code Sequence
//  (0054,0222) of CID 4015 nested in it, its laterality, and View Position
//  (0018,5101) when the codes are missing. The ACR abbreviation of the view
//  (“RMLO”, “LCC SPOT MAG”), and what deviates from the IOD: no code, a
//  code outside the context group, a View Position that says another view,
//  a code value its own meaning and View Position both contradict, a
//  missing laterality. In a multi-frame breast image (Breast
//  Tomosynthesis, Breast Projection X-Ray), the view code a Functional
//  Group of the frame holds comes first, and so does its View Position.
//  SNOMED RT codes of older files are known by value (DICOMLegacySNOMED). The intent of a projection image, For Presentation
//  or For Processing (C.8.11.1.1.1), from Presentation Intent Type or the
//  SOP class.
//

import Foundation

/// The view of a mammogram and the modifiers of its view.
public struct DICOMMammographyView: Sendable, Equatable {
    /// A view of CID 4014, by its ACR abbreviation.
    public enum View: String, Sendable, CaseIterable {
        case mediolateral = "ML"
        case mediolateralOblique = "MLO"
        case lateromedial = "LM"
        case lateromedialOblique = "LMO"
        case craniocaudal = "CC"
        case caudocranial = "FB"
        case superolateralToInferomedialOblique = "SIO"
        case inferomedialToSuperolateralOblique = "ISO"
        case craniocaudalExaggeratedLaterally = "XCCL"
        case craniocaudalExaggeratedMedially = "XCCM"
        case specimen = "SPECIMEN"

        /// The SNOMED CT code of CID 4014 (PS3.16 2026d).
        public var code: DICOMCode {
            switch self {
            case .mediolateral: DICOMCode("399260004", scheme: "SCT", meaning: "medio-lateral")
            case .mediolateralOblique: DICOMCode("399368009", scheme: "SCT", meaning: "medio-lateral oblique")
            case .lateromedial: DICOMCode("399352003", scheme: "SCT", meaning: "latero-medial")
            case .lateromedialOblique: DICOMCode("399099002", scheme: "SCT", meaning: "latero-medial oblique")
            case .craniocaudal: DICOMCode("399162004", scheme: "SCT", meaning: "cranio-caudal")
            case .caudocranial: DICOMCode("399196006", scheme: "SCT", meaning: "caudo-cranial (from below)")
            case .superolateralToInferomedialOblique: DICOMCode("399188001", scheme: "SCT", meaning: "superolateral to inferomedial oblique")
            case .inferomedialToSuperolateralOblique: DICOMCode("441555000", scheme: "SCT", meaning: "inferomedial to superolateral oblique")
            case .craniocaudalExaggeratedLaterally: DICOMCode("399192008", scheme: "SCT", meaning: "cranio-caudal exaggerated laterally")
            case .craniocaudalExaggeratedMedially: DICOMCode("399101009", scheme: "SCT", meaning: "cranio-caudal exaggerated medially")
            case .specimen: DICOMCode("127457009", scheme: "SCT", meaning: "tissue specimen from breast")
            }
        }

        /// The SNOMED RT code older files carry (SRT), from `DICOMLegacySNOMED`.
        public var legacyCode: DICOMCode? { DICOMLegacySNOMED.snomedRT(of: code) }

        /// The view of a View Position (0018,5101) as modalities write it: “CC”, “MLO”, “XCCL”…; nil for another.
        public init?(viewPosition: String) {
            let text = viewPosition.uppercased().filter { $0.isLetter }
            guard let found = View(rawValue: text), found != .specimen else { return nil }
            self = found
        }
    }

    /// A view modifier of CID 4015, by its abbreviation.
    public enum Modifier: String, Sendable, CaseIterable {
        case cleavage = "CV"
        case axillaryTail = "AT"
        case rolledLateral = "RL"
        case rolledMedial = "RM"
        case rolledInferior = "RI"
        case rolledSuperior = "RS"
        case implantDisplaced = "ID"
        case magnification = "MAG"
        case spotCompression = "SPOT"
        case tangential = "TAN"
        case nippleInProfile = "NP"
        case anteriorCompression = "AC"
        case inframammaryFold = "IMF"
        case axillaryTissue = "AX"

        /// The SNOMED CT code of CID 4015 (PS3.16 2026d).
        public var code: DICOMCode {
            switch self {
            case .cleavage: DICOMCode("399161006", scheme: "SCT", meaning: "Cleavage")
            case .axillaryTail: DICOMCode("399011000", scheme: "SCT", meaning: "Axillary Tail")
            case .rolledLateral: DICOMCode("399197002", scheme: "SCT", meaning: "Rolled Lateral")
            case .rolledMedial: DICOMCode("399226006", scheme: "SCT", meaning: "Rolled Medial")
            case .rolledInferior: DICOMCode("414493004", scheme: "SCT", meaning: "Rolled Inferior")
            case .rolledSuperior: DICOMCode("415670009", scheme: "SCT", meaning: "Rolled Superior")
            case .implantDisplaced: DICOMCode("399209000", scheme: "SCT", meaning: "Implant Displaced")
            case .magnification: DICOMCode("399163009", scheme: "SCT", meaning: "Magnification")
            case .spotCompression: DICOMCode("399055006", scheme: "SCT", meaning: "Spot Compression")
            case .tangential: DICOMCode("399110001", scheme: "SCT", meaning: "Tangential")
            case .nippleInProfile: DICOMCode("442581004", scheme: "SCT", meaning: "Nipple in profile")
            case .anteriorCompression: DICOMCode("441752004", scheme: "SCT", meaning: "Anterior compression")
            case .inframammaryFold: DICOMCode("442593008", scheme: "SCT", meaning: "Infra-mammary fold")
            case .axillaryTissue: DICOMCode("442580003", scheme: "SCT", meaning: "Axillary tissue")
            }
        }

        /// The SNOMED RT code older files carry (SRT), from `DICOMLegacySNOMED`.
        public var legacyCode: DICOMCode? { DICOMLegacySNOMED.snomedRT(of: code) }
    }

    /// Where the view was read from.
    public enum Source: Sendable, Equatable {
        case viewCode
        case viewPosition
        /// The Code Meaning of View Code Sequence, its value saying another view that View Position contradicts too.
        case viewCodeMeaning
    }

    /// What deviates from the Mammography Image Module, the view still read as far as it goes.
    public enum Deviation: Sendable, Equatable {
        /// No View Code Sequence: the view, if any, comes from View Position.
        case noViewCode
        /// A view code outside CID 4014, recognized by its meaning or not at all.
        case viewCodeOutsideContextGroup(DICOMCode)
        /// A modifier code outside CID 4015, recognized by its meaning or not at all.
        case modifierOutsideContextGroup(DICOMCode)
        /// View Position says another view than the View Code Sequence.
        case viewPositionDisagrees(viewPosition: String, viewCode: View)
        /// The value of the view code says another view than its Code Meaning and View Position, which agree:
        /// the view of the meaning is read.
        case viewCodeValueDisagreesWithMeaning(code: DICOMCode, byValue: View, byMeaning: View)
        /// Neither Image Laterality nor Laterality.
        case noLaterality
        /// Image Laterality and the Laterality of the series disagree.
        case lateralityDisagrees(image: String, series: String)
    }

    /// R, L or B (both); nil when not given.
    public let laterality: String?
    /// The view; nil when neither a code nor View Position names one.
    public let view: View?
    /// The modifiers, in the order of the file.
    public let modifiers: [Modifier]
    /// The first item of View Code Sequence, as written.
    public let viewCode: DICOMCode?
    /// View Position, as written; nil when absent or empty.
    public let viewPosition: String?
    public let source: Source?
    /// Where View Code Sequence was read: a Functional Group of the frame, the shared ones, or the top level.
    public let viewCodeSource: DICOMFunctionalGroups.Source?
    /// Where View Position was read: a Functional Group of the frame, the shared ones, or the top level.
    public var viewPositionSource: DICOMFunctionalGroups.Source?
    public let deviations: [Deviation]

    public init(laterality: String?, view: View?, modifiers: [Modifier] = [], viewCode: DICOMCode? = nil,
                viewPosition: String? = nil, source: Source? = nil, viewCodeSource: DICOMFunctionalGroups.Source? = nil,
                deviations: [Deviation] = []) {
        self.laterality = laterality
        self.view = view
        self.modifiers = modifiers
        self.viewCode = viewCode
        self.viewPosition = viewPosition
        self.source = source
        self.viewCodeSource = viewCodeSource
        self.deviations = deviations
    }

    /// The ACR abbreviation: the side then the view, then each modifier (“RMLO”, “LCC SPOT MAG”, “RCC ID”).
    public var label: String {
        let base = (laterality ?? "") + (view?.rawValue ?? "")
        return ([base] + modifiers.map(\.rawValue)).filter { !$0.isEmpty }.joined(separator: " ")
    }

    // MARK: - Codes

    /// The view of a code: by its value and scheme (SCT, or the SRT of older files), else by its meaning.
    /// - Parameter code: an item of View Code Sequence.
    /// - Returns: the view, and whether the code is of CID 4014.
    public static func view(of code: DICOMCode) -> (view: View, isOfContextGroup: Bool)? {
        if let found = View.allCases.first(where: { code.sameConcept(as: $0.code) || $0.legacyCode.map(code.sameConcept(as:)) == true }) {
            return (found, true)
        }
        return viewOfMeaning(code).map { ($0, false) }
    }

    /// The view the Code Meaning of a code names, whatever its value.
    /// - Parameter code: an item of View Code Sequence.
    public static func viewOfMeaning(_ code: DICOMCode) -> View? {
        let meaning = normalized(code.meaning)
        return meaning.isEmpty ? nil : View.allCases.first { normalized($0.code.meaning) == meaning }
    }

    /// The modifier of a code: by its value and scheme (SCT, or the SRT of older files), else by its meaning.
    /// - Parameter code: an item of View Modifier Code Sequence.
    /// - Returns: the modifier, and whether the code is of CID 4015.
    public static func modifier(of code: DICOMCode) -> (modifier: Modifier, isOfContextGroup: Bool)? {
        if let found = Modifier.allCases.first(where: { code.sameConcept(as: $0.code) || $0.legacyCode.map(code.sameConcept(as:)) == true }) {
            return (found, true)
        }
        let meaning = normalized(code.meaning)
        return Modifier.allCases.first { !meaning.isEmpty && normalized($0.code.meaning) == meaning }.map { ($0, false) }
    }

    private static func normalized(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter }
    }

    // MARK: - From a Data Set

    /// The SOP classes of mammography: Digital Mammography X-Ray Image For Presentation and For Processing,
    /// Breast Tomosynthesis, Breast Projection X-Ray For Presentation and For Processing.
    public static let sopClasses: Set<String> = [
        "1.2.840.10008.5.1.4.1.1.1.2", "1.2.840.10008.5.1.4.1.1.1.2.1", "1.2.840.10008.5.1.4.1.1.13.1.3",
        "1.2.840.10008.5.1.4.1.1.13.1.4", "1.2.840.10008.5.1.4.1.1.13.1.5",
    ]

    /// The view of a mammogram; nil for an image that is neither of modality MG, nor of a SOP class of
    /// mammography, nor of a view of CID 4014.
    /// - Parameters:
    ///   - dataSet: the image.
    ///   - frame: the frame, from 0: its Frame Laterality, and the View Code Sequence a Functional Group of the
    ///     frame holds, else the shared Functional Groups, else the top level of the Data Set.
    public static func of(_ dataSet: DataSet, frame: Int = 0) -> DICOMMammographyView? {
        let scope = DICOMAttributeScope(dataset: dataSet)
        let modality = scope.strings("Modality").first?.uppercased() ?? ""
        let sopClass = scope.strings("SOPClassUID").first ?? ""
        let framed = DICOMFunctionalGroups(dataSet: dataSet).macro(holding: "ViewCodeSequence", frame: frame)
        let viewScope = framed.map { DICOMAttributeScope(item: $0.item) } ?? scope
        let item = viewScope.items("ViewCodeSequence").first
        let viewCodeSource: DICOMFunctionalGroups.Source? = item == nil ? nil : framed?.source ?? .dataSet
        let code = item.flatMap(DICOMCode.init(item:))
        let found = code.flatMap(view(of:))
        guard modality == "MG" || sopClasses.contains(sopClass) || found?.isOfContextGroup == true else { return nil }

        var deviations: [Deviation] = []
        let positioned = DICOMViewPosition.of(dataSet, frame: frame)
        let position = positioned?.value
        var shown = found?.view
        var source: Source? = found == nil ? nil : .viewCode
        if let code, found?.isOfContextGroup != true { deviations.append(.viewCodeOutsideContextGroup(code)) }
        if code == nil {
            deviations.append(.noViewCode)
            shown = position.flatMap(View.init(viewPosition:))
            if shown != nil { source = .viewPosition }
        } else if let code, let position, let byCode = found?.view, let byPosition = View(viewPosition: position), byPosition != byCode {
            if found?.isOfContextGroup == true, viewOfMeaning(code) == byPosition {
                // A value its own meaning and View Position both contradict, as some modalities write a single
                // code for every view: the view they agree on is read.
                deviations.append(.viewCodeValueDisagreesWithMeaning(code: code, byValue: byCode, byMeaning: byPosition))
                shown = byPosition
                source = .viewCodeMeaning
            } else {
                deviations.append(.viewPositionDisagrees(viewPosition: position, viewCode: byCode))
            }
        }

        // The modifiers nested in the view code, else at the top level as some modalities write them.
        let modifierItems = item.map { DICOMAttributeScope(item: $0).items("ViewModifierCodeSequence") } ?? []
        var modifiers: [Modifier] = []
        for modifierCode in (modifierItems.isEmpty ? viewScope.items("ViewModifierCodeSequence") : modifierItems).compactMap(DICOMCode.init(item:)) {
            let read = modifier(of: modifierCode)
            if read?.isOfContextGroup != true { deviations.append(.modifierOutsideContextGroup(modifierCode)) }
            if let read, !modifiers.contains(read.modifier) { modifiers.append(read.modifier) }
        }

        let laterality = DICOMLaterality.of(dataSet, frame: frame)
        if laterality == nil { deviations.append(.noLaterality) }
        let image = scope.strings("ImageLaterality").first?.uppercased() ?? ""
        let series = scope.strings("Laterality").first?.uppercased() ?? ""
        if !image.isEmpty, !series.isEmpty, image != series { deviations.append(.lateralityDisagrees(image: image, series: series)) }

        var read = DICOMMammographyView(laterality: laterality, view: shown, modifiers: modifiers, viewCode: code, viewPosition: position,
                                        source: source, viewCodeSource: viewCodeSource, deviations: deviations)
        read.viewPositionSource = positioned?.source
        return read
    }
}

/// What a projection image is for (PS3.3 C.8.11.1.1.1): shown as it is, or processed first.
public enum DICOMPresentationIntent: String, Sendable, Equatable {
    case forPresentation = "FOR PRESENTATION"
    case forProcessing = "FOR PROCESSING"

    /// The intent a SOP class says: the For Presentation and For Processing classes of DX, MG, IO and
    /// Breast Projection X-Ray; nil for another.
    /// - Parameter uid: a SOP Class UID.
    public static func ofSOPClass(_ uid: String) -> DICOMPresentationIntent? {
        switch uid.trimmingCharacters(in: CharacterSet(charactersIn: " \0")) {
        case "1.2.840.10008.5.1.4.1.1.1.1", "1.2.840.10008.5.1.4.1.1.1.2", "1.2.840.10008.5.1.4.1.1.1.3",
             "1.2.840.10008.5.1.4.1.1.13.1.4": .forPresentation
        case "1.2.840.10008.5.1.4.1.1.1.1.1", "1.2.840.10008.5.1.4.1.1.1.2.1", "1.2.840.10008.5.1.4.1.1.1.3.1",
             "1.2.840.10008.5.1.4.1.1.13.1.5": .forProcessing
        default: nil
        }
    }

    /// The intent of an image: Presentation Intent Type (0008,0068), else that of its SOP class; nil when neither says.
    /// - Parameter dataSet: the image.
    public static func of(_ dataSet: DataSet) -> DICOMPresentationIntent? {
        let scope = DICOMAttributeScope(dataset: dataSet)
        if let written = scope.strings("PresentationIntentType").first.flatMap({ DICOMPresentationIntent(rawValue: $0.uppercased()) }) {
            return written
        }
        return scope.strings("SOPClassUID").first.flatMap(ofSOPClass)
    }

    /// Presentation Intent Type and the SOP class saying different intents, as written.
    /// - Parameter dataSet: the image.
    /// - Returns: the intent written and that of the SOP class; nil when they agree or one is missing.
    public static func disagreement(in dataSet: DataSet) -> (written: DICOMPresentationIntent, sopClass: DICOMPresentationIntent)? {
        let scope = DICOMAttributeScope(dataset: dataSet)
        guard let written = scope.strings("PresentationIntentType").first.flatMap({ DICOMPresentationIntent(rawValue: $0.uppercased()) }),
              let byClass = scope.strings("SOPClassUID").first.flatMap(ofSOPClass), written != byClass else { return nil }
        return (written, byClass)
    }
}
