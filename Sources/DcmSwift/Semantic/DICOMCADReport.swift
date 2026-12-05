import Foundation

/// A coded modifier of a content item: a HAS CONCEPT MOD or HAS PROPERTIES
/// child with a code, such as Finding Site or Laterality.
public struct DICOMSRModifier: Sendable, Equatable {
    public var concept: DICOMCode
    public var value: DICOMCode

    public init(concept: DICOMCode, value: DICOMCode) {
        self.concept = concept
        self.value = value
    }
}

/// A Computer Aided Detection report read back: Mammography CAD (PS3.3
/// A.35.5, PS3.16 TID 4000) or Chest CAD (TID 4100). The reader keeps the
/// processing summary, the Image Library, the detections and analyses
/// performed (TID 4015, 4016), and the findings (TID 4006 single image
/// findings, TID 4004 composite features) with their rendering intent
/// (CID 6034), certainty, tracking, algorithm and geometry (TID 4021):
/// coordinates on an image, the image found by value or by reference to the
/// Image Library; SCOORD3D in a Frame of Reference, which breast
/// tomosynthesis CAD writes outside TID 4021, kept as geometry in the
/// patient. The properties of TID 4005 and 4007 to 4014 (shape, margins,
/// calcification type and distribution, density, composition…) are kept as
/// written, and so is the source of a finding restated from another report
/// (TID 4022). SNOMED RT codes of older files are classified by value
/// (DICOMLegacySNOMED). What deviates is reported in `issues`, the report
/// read as far as it goes. It does not make CAD reports.
public struct DICOMCADReport: Sendable {
    public enum Kind: String, Sendable { case mammography, chest }

    /// Rendering Intent (111056), CID 6034: whether a display is expected to show a finding.
    public enum RenderingIntent: String, Sendable, CaseIterable {
        /// (111150, DCM, "Presentation Required: Rendering device is expected to present").
        case presentationRequired
        /// (111151, DCM, "Presentation Optional: Rendering device may present").
        case presentationOptional
        /// (111152, DCM, "Not for Presentation: Rendering device expected not to present").
        case notForPresentation

        public var code: DICOMCode {
            switch self {
            case .presentationRequired: Codes.dcm("111150", "Presentation Required: Rendering device is expected to present")
            case .presentationOptional: Codes.dcm("111151", "Presentation Optional: Rendering device may present")
            case .notForPresentation: Codes.dcm("111152", "Not for Presentation: Rendering device expected not to present")
            }
        }

        /// The intent of a code of CID 6034; nil for another code.
        public init?(code: DICOMCode) {
            guard let found = Self.allCases.first(where: { code.sameConcept(as: $0.code) }) else { return nil }
            self = found
        }
    }

    /// A broad category of a finding type, to sort and filter findings: by the
    /// SNOMED CT code of CID 6014 to 6017, or the SNOMED RT code it replaced,
    /// else by the meaning of the code.
    public enum Category: String, Sendable, CaseIterable {
        case mass, calcificationCluster, individualCalcification, architecturalDistortion, density, other

        /// The category of a finding type.
        /// - Parameter type: the value of a Single Image Finding or a Composite Feature.
        public init(type: DICOMCode) {
            // The SNOMED RT code of older files by value; an SCT value written under SRT is taken as SCT.
            let type = type.replacingLegacySNOMED
            switch (type.scheme == "SRT" ? "SCT" : type.scheme, type.value) {
            case ("SCT", "129788004"), ("SCT", "4147007"), ("DCM", "111459"), ("DCM", "111112"), ("DCM", "111113"): self = .mass
            case ("SCT", "129769006"): self = .calcificationCluster
            case ("SCT", "129770007"): self = .individualCalcification
            case ("SCT", "129792006"): self = .architecturalDistortion
            case ("SCT", "129793001"), ("SCT", "129789007"), ("SCT", "129790003"), ("SCT", "129794007"): self = .density
            default:
                // Older files and local codes: by the words of the meaning.
                let meaning = type.meaning.lowercased()
                if meaning.contains("cluster") { self = .calcificationCluster }
                else if meaning.contains("calcification") { self = .individualCalcification }
                else if meaning.contains("architectural distortion") { self = .architecturalDistortion }
                else if meaning.contains("mass") { self = .mass }
                else if meaning.contains("density") || meaning.contains("asymmetr") { self = .density }
                else { self = .other }
            }
        }
    }

    /// A spatial coordinate of a finding and the image it was selected from.
    public struct Location: Sendable, Equatable {
        /// Concept of the coordinate, such as (111010, DCM, "Center") or (111041, DCM, "Outline").
        public var concept: DICOMCode?
        /// POINT, MULTIPOINT, POLYLINE, CIRCLE or ELLIPSE.
        public var graphicType: String
        /// Column and row of each point, in pixels from the top left corner of the image (PS3.3 C.18.6.1.2);
        /// for SCOORD3D, x, y and z of each point in the patient, in millimeters (C.18.9.1.3).
        public var points: [Double]
        /// The image, with its frames: by value, or the IMAGE item of the Image Library referenced.
        public var image: DICOMSRReference?
        /// The content item identifier of the SCOORD (PS3.3 C.17.3.2.5).
        public var identifier: [Int] = []
        /// The Frame of Reference of a SCOORD3D; nil for coordinates on an image.
        public var frameOfReferenceUID: String? = nil

        /// Whether its points are in the patient (SCOORD3D) rather than on an image.
        public var isInPatient: Bool { frameOfReferenceUID != nil }
    }

    /// A property of a finding as written (TID 4005, 4007 to 4014): a code, a number or a text,
    /// with the properties of the property nested below it.
    public struct Property: Sendable, Equatable {
        public enum Value: Sendable, Equatable {
            case code(DICOMCode)
            /// Numeric Value and Measurement Units; nil when the Numeric Value Qualifier tells why there is none.
            case number(Double?, units: DICOMCode?)
            case text(String)
        }

        /// Concept Name, such as (111009, DCM, "Calcification Type").
        public var concept: DICOMCode
        public var value: Value
        /// 0 for a property of the finding, 1 for a property of that property, and so on.
        public var depth: Int
    }

    /// A Single Image Finding (111059) or a Composite Feature (111015).
    public struct Finding: Sendable, Equatable {
        public var composite: Bool
        /// The finding type, such as (129788004, SCT, "Mammographic breast mass").
        public var type: DICOMCode
        /// Rendering Intent (111056) of the finding, as written; nil when it has none.
        public var renderingIntent: DICOMCode?
        /// Certainty of Finding (111012), or of Feature (111011), 0 to 100.
        public var certainty: Double?
        public var locations: [Location]
        /// For a composite feature, the findings it is inferred from, by value or by reference.
        public var components: [Finding]
        public var modifiers: [DICOMSRModifier]
        /// The content item identifier of the finding.
        public var identifier: [Int] = []
        /// The intent of its Rendering Intent; that of the finding or impression it belongs to when it has none.
        public var intent: RenderingIntent?
        /// Probability of cancer (111047), 0 to 100.
        public var probabilityOfCancer: Double?
        /// CAD Operating Point (111071), of a finding whose presentation is optional.
        public var operatingPoint: Double?
        /// Tracking Identifier (112039) and Tracking Unique Identifier (112040), TID 4108.
        public var trackingIdentifier: String?
        public var trackingUID: String?
        /// The algorithm that found it, TID 4019.
        public var algorithm: Algorithm?
        /// The properties of TID 4005, 4007 to 4014 and others, as written, depth first: shape, margins,
        /// calcification type and distribution, density, breast composition… Those read above are left out.
        public var properties: [Property] = []
        /// Original Source (111040) of a finding restated from another report, TID 4022.
        public var originalSource: DICOMSRReference?
        /// The observers of a finding restated from another report, TID 4022 (TID 1001).
        public var observers: [DICOMSRObserver] = []

        public var category: Category { Category(type: type) }
        /// Center (111010), TID 4021.
        public var center: Location? { locations.first { $0.concept?.sameConcept(as: Codes.center) == true } }
        /// Outline (111041), TID 4021.
        public var outline: Location? { locations.first { $0.concept?.sameConcept(as: Codes.outline) == true } }
        /// The image the finding lies on: that of its center, else of its first coordinates.
        public var image: DICOMSRReference? { center?.image ?? locations.lazy.compactMap(\.image).first }
        /// The Frame of Reference of its coordinates in the patient (SCOORD3D): of its center, else of the first.
        public var frameOfReferenceUID: String? {
            center?.frameOfReferenceUID ?? locations.lazy.compactMap(\.frameOfReferenceUID).first
        }
    }

    /// An algorithm of the report: Algorithm Name (111001), Algorithm Version (111003).
    public struct Algorithm: Sendable, Hashable {
        public var name: String
        public var version: String
    }

    /// An image of the Image Library (111028), TID 4020.
    public struct Image: Sendable, Equatable {
        public var reference: DICOMSRReference
        /// Image Laterality (111027) and Image View (111031), as coded.
        public var laterality: DICOMCode?
        public var view: DICOMCode?
        public var identifier: [Int]
    }

    /// A Detection Performed (111022, TID 4017) or an Analysis Performed (111004, TID 4018).
    public struct Performed: Sendable, Equatable {
        public var code: DICOMCode
        /// Listed among the successful ones; else among the failed ones.
        public var succeeded: Bool
        public var algorithm: Algorithm?
    }

    /// What deviates from TID 4000 and its sub-templates; the report is still read.
    public enum Issue: Sendable, Equatable {
        /// The SOP class is not that of the kind of report.
        case unexpectedSOPClass(String)
        /// No Image Library (111028).
        case noImageLibrary
        /// A finding without Rendering Intent: that of its parent applies, when it has one.
        case noRenderingIntent(finding: [Int])
        /// A Rendering Intent outside CID 6034.
        case unknownRenderingIntent(finding: [Int], code: DICOMCode)
        /// A single image finding that needs a geometry (TID 4021) without a Center.
        case noCenter(finding: [Int])
        /// A Center whose Graphic Type is not POINT.
        case centerNotAPoint(item: [Int], graphicType: String)
        /// Graphic Data whose count of values does not fit its Graphic Type.
        case unreadableGraphicData(item: [Int], graphicType: String, count: Int)
        /// Coordinates without the image they were selected from.
        case coordinatesWithoutImage(item: [Int])
        /// A by-reference relationship to an item that is not in the tree, or not of the right kind.
        case unresolvedReference(item: [Int], target: [Int])
        /// Coordinates on an image that the Image Library does not list.
        case imageNotInLibrary(item: [Int], sopInstanceUID: String)
        /// Coordinates in the patient (SCOORD3D), which TID 4021 does not have: read in their Frame of Reference.
        case coordinatesInPatient(item: [Int], frameOfReferenceUID: String)
    }

    public enum Codes {
        static let dcm = DICOMSRCodes.dcm
        public static let mammographyCADReport = dcm("111036", "Mammography CAD Report")
        public static let chestCADReport = dcm("112000", "Chest CAD Report")
        public static let summary = dcm("111017", "CAD Processing and Findings Summary")
        public static let singleImageFinding = dcm("111059", "Single Image Finding")
        public static let compositeFeature = dcm("111015", "Composite Feature")
        public static let renderingIntent = dcm("111056", "Rendering Intent")
        public static let certaintyOfFinding = dcm("111012", "Certainty of Finding")
        public static let algorithmName = dcm("111001", "Algorithm Name")
        public static let algorithmVersion = dcm("111003", "Algorithm Version")
        public static let certaintyOfFeature = dcm("111011", "Certainty of Feature")
        public static let probabilityOfCancer = dcm("111047", "Probability of cancer")
        public static let operatingPoint = dcm("111071", "CAD Operating Point")
        public static let center = dcm("111010", "Center")
        public static let outline = dcm("111041", "Outline")
        public static let imageLibrary = dcm("111028", "Image Library")
        public static let imageLaterality = dcm("111027", "Image Laterality")
        public static let imageView = dcm("111031", "Image View")
        public static let individualImpression = dcm("111034", "Individual Impression/Recommendation")
        public static let trackingIdentifier = dcm("112039", "Tracking Identifier")
        public static let trackingUID = dcm("112040", "Tracking Unique Identifier")
        public static let summaryOfDetections = dcm("111064", "Summary of Detections")
        public static let summaryOfAnalyses = dcm("111065", "Summary of Analyses")
        public static let successfulDetections = dcm("111063", "Successful Detections")
        public static let failedDetections = dcm("111025", "Failed Detections")
        public static let successfulAnalyses = dcm("111062", "Successful Analyses")
        public static let failedAnalyses = dcm("111024", "Failed Analyses")
        public static let detectionPerformed = dcm("111022", "Detection Performed")
        public static let analysisPerformed = dcm("111004", "Analysis Performed")
        public static let algorithmParameters = dcm("111002", "Algorithm Parameters")
        public static let originalSource = dcm("111040", "Original Source")
    }

    public var kind: Kind
    /// CAD Processing and Findings Summary, CID 6047, such as "All algorithms succeeded; with findings".
    public var summary: DICOMCode?
    public var algorithms: [Algorithm]
    /// The findings at the top: composite features with their components, and
    /// single image findings that belong to no composite feature.
    public var findings: [Finding]
    /// The images of the Image Library.
    public var images: [Image] = []
    /// Summary of Detections (111064) and of Analyses (111065), CID 6042.
    public var summaryOfDetections: DICOMCode?
    public var summaryOfAnalyses: DICOMCode?
    public var detections: [Performed] = []
    public var analyses: [Performed] = []
    public var issues: [Issue] = []

    /// Every finding once, depth first: each composite feature before its components.
    public var allFindings: [Finding] {
        var seen = Set<[Int]>(), all: [Finding] = []
        func add(_ finding: Finding) {
            guard seen.insert(finding.identifier).inserted else { return }
            all.append(finding)
            finding.components.forEach(add)
        }
        findings.forEach(add)
        return all
    }

    /// Reads a CAD report: a document declaring TID 4000 or 4100, or whose
    /// root is a Mammography or Chest CAD Report.
    public init?(document: DICOMStructuredReport) {
        let root = document.root
        switch (document.template?.identifier, root.conceptName) {
        case ("4000", _): kind = .mammography
        case ("4100", _): kind = .chest
        case (_, let title?) where title.sameConcept(as: Codes.mammographyCADReport): kind = .mammography
        case (_, let title?) where title.sameConcept(as: Codes.chestCADReport): kind = .chest
        default: return nil
        }
        var issues: [Issue] = []
        let expected = kind == .mammography ? DICOMStructuredReport.mammographyCAD : DICOMStructuredReport.chestCAD
        if document.sopClassUID != expected { issues.append(.unexpectedSOPClass(document.sopClassUID)) }
        let flat = root.flattened()
        let all = flat.map(\.item)
        var byIdentifier: [[Int]: DICOMSRContentItem] = [:]
        for (identifier, item) in flat { byIdentifier[identifier] = item }
        summary = all.first { $0.conceptName?.sameConcept(as: Codes.summary) == true }.flatMap {
            if case .code(let code) = $0.value { return code }
            return nil
        }
        func algorithm(of item: DICOMSRContentItem) -> Algorithm? {
            var name = item.text(of: Codes.algorithmName)
            if name == nil, let code = item.code(of: Codes.algorithmName) { name = code.meaning.isEmpty ? code.value : code.meaning }
            return name.map { Algorithm(name: $0, version: item.text(of: Codes.algorithmVersion) ?? "") }
        }
        var algorithms: [Algorithm] = [], seen = Set<Algorithm>()
        for item in all {
            guard let algorithm = algorithm(of: item) else { continue }
            if seen.insert(algorithm).inserted { algorithms.append(algorithm) }
        }
        self.algorithms = algorithms

        // The Image Library: its IMAGE items, in groups or not.
        var images: [Image] = []
        let libraries = root.children(named: Codes.imageLibrary)
        if libraries.isEmpty, kind == .mammography { issues.append(.noImageLibrary) }
        func collect(_ item: DICOMSRContentItem, _ identifier: [Int]) {
            for (index, child) in item.children.enumerated() {
                let id = identifier + [index + 1]
                switch child.value {
                case .image(let reference):
                    images.append(Image(reference: reference, laterality: child.code(of: Codes.imageLaterality),
                                        view: child.code(of: Codes.imageView), identifier: id))
                case .container: collect(child, id)
                default: break
                }
            }
        }
        for (index, child) in root.children.enumerated() where child.conceptName?.sameConcept(as: Codes.imageLibrary) == true {
            collect(child, [1, index + 1])
        }
        self.images = images
        let libraryUIDs = Set(images.map(\.reference.sopInstanceUID))

        // The image of a coordinate: by value, or the IMAGE item it references.
        func image(of item: DICOMSRContentItem, _ identifier: [Int]) -> DICOMSRReference? {
            for child in item.children {
                switch child.value {
                case .image(let reference): return reference
                case .reference(let target):
                    if case .image(let reference)? = byIdentifier[target]?.value { return reference }
                    issues.append(.unresolvedReference(item: identifier, target: target))
                    return nil
                default: continue
                }
            }
            issues.append(.coordinatesWithoutImage(item: identifier))
            return nil
        }
        func location(of child: DICOMSRContentItem, _ identifier: [Int]) -> Location? {
            if case .spatialCoordinates3D(let graphicType, let points, let frame) = child.value {
                // Breast tomosynthesis CAD: points in the patient, in a Frame of Reference, three values each.
                issues.append(.coordinatesInPatient(item: identifier, frameOfReferenceUID: frame))
                let minimum = ["POINT": 3, "POLYLINE": 6, "POLYGON": 9, "ELLIPSE": 12, "ELLIPSOID": 18, "MULTIPOINT": 3][graphicType] ?? 3
                if points.count % 3 != 0 || points.count < minimum || (graphicType == "POINT" && points.count != 3)
                    || (graphicType == "ELLIPSE" && points.count != 12) || (graphicType == "ELLIPSOID" && points.count != 18) {
                    issues.append(.unreadableGraphicData(item: identifier, graphicType: graphicType, count: points.count))
                }
                if child.conceptName?.sameConcept(as: Codes.center) == true, graphicType != "POINT" {
                    issues.append(.centerNotAPoint(item: identifier, graphicType: graphicType))
                }
                return Location(concept: child.conceptName, graphicType: graphicType, points: points, image: nil, identifier: identifier,
                                frameOfReferenceUID: frame)
            }
            guard case .spatialCoordinates(let graphicType, let points) = child.value else { return nil }
            let minimum = ["POINT": 2, "CIRCLE": 4, "ELLIPSE": 8, "POLYLINE": 4, "MULTIPOINT": 2][graphicType] ?? 2
            if points.count % 2 != 0 || points.count < minimum || (graphicType == "POINT" && points.count != 2)
                || (graphicType == "CIRCLE" && points.count != 4) || (graphicType == "ELLIPSE" && points.count != 8) {
                issues.append(.unreadableGraphicData(item: identifier, graphicType: graphicType, count: points.count))
            }
            if child.conceptName?.sameConcept(as: Codes.center) == true, graphicType != "POINT" {
                issues.append(.centerNotAPoint(item: identifier, graphicType: graphicType))
            }
            let reference = image(of: child, identifier)
            if let reference, !libraryUIDs.isEmpty, !libraryUIDs.contains(reference.sopInstanceUID) {
                issues.append(.imageNotInLibrary(item: identifier, sopInstanceUID: reference.sopInstanceUID))
            }
            return Location(concept: child.conceptName, graphicType: graphicType, points: points, image: reference, identifier: identifier)
        }

        func isFinding(_ item: DICOMSRContentItem?) -> Bool {
            guard let item, let concept = item.conceptName, case .code = item.value else { return false }
            return concept.sameConcept(as: Codes.singleImageFinding) || concept.sameConcept(as: Codes.compositeFeature)
        }
        func number(_ item: DICOMSRContentItem, _ concepts: DICOMCode...) -> Double? {
            for concept in concepts {
                if case .number(let value?, _, _)? = item.children(named: concept).first?.value { return value }
            }
            return nil
        }
        // The properties of a finding not read elsewhere, with theirs below them.
        let readElsewhere = [Codes.renderingIntent, Codes.certaintyOfFinding, Codes.certaintyOfFeature, Codes.probabilityOfCancer,
                             Codes.operatingPoint, Codes.algorithmName, Codes.algorithmVersion, Codes.algorithmParameters,
                             Codes.trackingIdentifier, Codes.trackingUID]
        func properties(of item: DICOMSRContentItem, depth: Int = 0) -> [Property] {
            var found: [Property] = []
            for child in item.children where ["HAS PROPERTIES", "HAS CONCEPT MOD", "CONTAINS"].contains(child.relationship ?? "") {
                guard let concept = child.conceptName, !isFinding(child),
                      depth > 0 || !readElsewhere.contains(where: concept.sameConcept(as:)) else { continue }
                let value: Property.Value
                switch child.value {
                case .code(let code): value = .code(code)
                case .number(let number, let units, _): value = .number(number, units: units)
                case .text(let text): value = .text(text)
                default: continue
                }
                found.append(Property(concept: concept, value: value, depth: depth))
                found += properties(of: child, depth: depth + 1)
            }
            return found
        }
        // Types for which TID 4006 requires no geometry.
        let withoutGeometry = [DICOMCode("129715009", scheme: "SCT", meaning: "Breast composition"),
                               Codes.dcm("111100", "Breast geometry"), Codes.dcm("111101", "Image Quality")]
        var made: [[Int]: Finding] = [:]
        func finding(_ item: DICOMSRContentItem, _ identifier: [Int], inherited: RenderingIntent?) -> Finding {
            if let done = made[identifier] { return done }
            guard case .code(let type) = item.value else { preconditionFailure() }
            let composite = item.conceptName?.sameConcept(as: Codes.compositeFeature) == true
            let written = item.code(of: Codes.renderingIntent)
            var intent = written.flatMap(RenderingIntent.init(code:))
            if let written, intent == nil { issues.append(.unknownRenderingIntent(finding: identifier, code: written)) }
            if written == nil { issues.append(.noRenderingIntent(finding: identifier)) }
            if intent == nil { intent = inherited }
            var locations: [Location] = [], components: [Finding] = []
            for (index, child) in item.children.enumerated() {
                let id = identifier + [index + 1]
                if let location = location(of: child, id) { locations.append(location) }
                if isFinding(child) { components.append(finding(child, id, inherited: intent)) }
                if case .reference(let target) = child.value, ["INFERRED FROM", "CONTAINS"].contains(child.relationship ?? "") {
                    if let referenced = byIdentifier[target], isFinding(referenced) {
                        components.append(finding(referenced, target, inherited: intent))
                    } else {
                        issues.append(.unresolvedReference(item: id, target: target))
                    }
                }
            }
            let modifiers = item.children.compactMap { child -> DICOMSRModifier? in
                guard ["HAS CONCEPT MOD", "HAS PROPERTIES"].contains(child.relationship ?? ""), let concept = child.conceptName,
                      !concept.sameConcept(as: Codes.renderingIntent), case .code(let value) = child.value else { return nil }
                return DICOMSRModifier(concept: concept, value: value)
            }
            if !composite, !locations.contains(where: { $0.concept?.sameConcept(as: Codes.center) == true }),
               !withoutGeometry.contains(where: type.sameConcept(as:)) {
                issues.append(.noCenter(finding: identifier))
            }
            var trackingUID: String?
            if case .uidReference(let uid)? = item.children(named: Codes.trackingUID).first?.value { trackingUID = uid }
            var originalSource: DICOMSRReference?
            if case .composite(let reference)? = item.children(named: Codes.originalSource).first?.value { originalSource = reference }
            // CAD Operating Point: a property of the Rendering Intent, or of the finding.
            let operatingPoint = item.children(named: Codes.renderingIntent).first.flatMap { number($0, Codes.operatingPoint) }
                ?? number(item, Codes.operatingPoint)
            let result = Finding(composite: composite, type: type, renderingIntent: written,
                                 certainty: number(item, Codes.certaintyOfFinding, Codes.certaintyOfFeature),
                                 locations: locations, components: components, modifiers: modifiers, identifier: identifier,
                                 intent: intent, probabilityOfCancer: number(item, Codes.probabilityOfCancer),
                                 operatingPoint: operatingPoint, trackingIdentifier: item.text(of: Codes.trackingIdentifier),
                                 trackingUID: trackingUID, algorithm: algorithm(of: item),
                                 properties: properties(of: item), originalSource: originalSource,
                                 observers: originalSource == nil ? [] : DICOMSRObserver.read(item))
            made[identifier] = result
            return result
        }
        // Findings nested in a composite feature are listed under it only; an
        // Individual Impression/Recommendation gives its intent to findings without one.
        var top: [Finding] = []
        func walk(_ item: DICOMSRContentItem, _ identifier: [Int], inherited: RenderingIntent?) {
            for (index, child) in item.children.enumerated() {
                let id = identifier + [index + 1]
                if isFinding(child) {
                    top.append(finding(child, id, inherited: inherited))
                } else {
                    let own = child.conceptName?.sameConcept(as: Codes.individualImpression) == true
                        ? child.code(of: Codes.renderingIntent).flatMap(RenderingIntent.init(code:)) : nil
                    walk(child, id, inherited: own ?? inherited)
                }
            }
        }
        walk(root, [1], inherited: nil)
        findings = top

        // TID 4015 and 4016: what was attempted, and whether it succeeded.
        func performed(_ summary: DICOMCode, _ successful: DICOMCode, _ failed: DICOMCode, _ concept: DICOMCode) -> (DICOMCode?, [Performed]) {
            guard let item = root.children(named: summary).first else { return (nil, []) }
            var code: DICOMCode?
            if case .code(let value) = item.value { code = value }
            var list: [Performed] = []
            for (container, succeeded) in [(successful, true), (failed, false)] {
                for group in item.children(named: container) {
                    for entry in group.children(named: concept) {
                        guard case .code(let value) = entry.value else { continue }
                        list.append(Performed(code: value, succeeded: succeeded, algorithm: algorithm(of: entry)))
                    }
                }
            }
            return (code, list)
        }
        (summaryOfDetections, detections) = performed(Codes.summaryOfDetections, Codes.successfulDetections, Codes.failedDetections,
                                                      Codes.detectionPerformed)
        (summaryOfAnalyses, analyses) = performed(Codes.summaryOfAnalyses, Codes.successfulAnalyses, Codes.failedAnalyses,
                                                  Codes.analysisPerformed)
        self.issues = issues
    }
}

/// The measurements of an ultrasound procedure report: OB-GYN (PS3.16 TID
/// 5000), vascular (TID 5100), or adult echocardiography (TID 5200). Each
/// numeric value keeps the containers it sits in and the coded modifiers in
/// effect, such as Finding Site, Laterality, Derivation, or Measurement
/// Method; the nearest modifier of a concept wins.
public struct DICOMUltrasoundReport: Sendable {
    public enum Kind: String, Sendable { case obstetricGynecologic, vascular, echocardiography }

    public struct Measurement: Sendable, Equatable {
        public var concept: DICOMCode
        public var value: Double
        public var units: DICOMCode?
        /// The concepts of the containers from the root's child down, such as
        /// "Fetal Biometry" then "Biometry Group".
        public var path: [DICOMCode]
        public var modifiers: [DICOMSRModifier]

        /// The value of a modifier, such as Laterality.
        public func modifier(_ concept: DICOMCode) -> DICOMCode? {
            modifiers.first { $0.concept.sameConcept(as: concept) }?.value
        }
    }

    public enum Codes {
        static let dcm = DICOMSRCodes.dcm
        public static let obstetricGynecologicReport = dcm("125000", "OB-GYN Ultrasound Procedure Report")
        public static let vascularReport = dcm("125100", "Vascular Ultrasound Procedure Report")
        public static let echocardiographyReport = dcm("125200", "Adult Echocardiography Procedure Report")
        public static let findingSite = DICOMCode("363698007", scheme: "SCT", meaning: "Finding Site")
        public static let laterality = DICOMCode("272741003", scheme: "SCT", meaning: "Laterality")
        public static let derivation = dcm("121401", "Derivation")
    }

    public var kind: Kind
    public var observers: [DICOMSRObserver]
    public var measurements: [Measurement]

    public init?(document: DICOMStructuredReport) {
        let root = document.root
        switch (document.template?.identifier, root.conceptName) {
        case ("5000", _): kind = .obstetricGynecologic
        case ("5100", _): kind = .vascular
        case ("5200", _): kind = .echocardiography
        case (_, let title?) where title.sameConcept(as: Codes.obstetricGynecologicReport): kind = .obstetricGynecologic
        case (_, let title?) where title.sameConcept(as: Codes.vascularReport): kind = .vascular
        case (_, let title?) where title.sameConcept(as: Codes.echocardiographyReport): kind = .echocardiography
        default: return nil
        }
        observers = DICOMSRObserver.read(root)
        func modifiers(_ item: DICOMSRContentItem) -> [DICOMSRModifier] {
            item.children.compactMap { child in
                guard ["HAS CONCEPT MOD", "HAS PROPERTIES", "HAS ACQ CONTEXT"].contains(child.relationship ?? ""),
                      let concept = child.conceptName, case .code(let value) = child.value else { return nil }
                return DICOMSRModifier(concept: concept, value: value)
            }
        }
        var measurements: [Measurement] = []
        func walk(_ item: DICOMSRContentItem, path: [DICOMCode], inherited: [DICOMSRModifier]) {
            for child in item.children {
                switch child.value {
                case .container:
                    let own = modifiers(child)
                    walk(child, path: path + [child.conceptName].compactMap { $0 },
                         inherited: own + inherited.filter { old in !own.contains { $0.concept.sameConcept(as: old.concept) } })
                case .number(let value?, let units, _):
                    guard let concept = child.conceptName else { continue }
                    let own = modifiers(child)
                    measurements.append(Measurement(concept: concept, value: value, units: units, path: path,
                        modifiers: own + inherited.filter { old in !own.contains { $0.concept.sameConcept(as: old.concept) } }))
                default: break
                }
            }
        }
        walk(root, path: [], inherited: modifiers(root))
        self.measurements = measurements
    }
}
