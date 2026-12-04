import Foundation

/// A Measurement Report, PS3.16 TID 1500, with Measurement Groups of TID
/// 1501 (measurements, each inferred from coordinates on an image, or in
/// the patient, when the group has some) and of TID 1410 (measurements of
/// a planar region of an image): the report most quantitative imaging
/// results use.
public struct DICOMMeasurementReport: Sendable {
    /// A measurement of TID 300: a concept, a value, and UCUM units.
    public struct Measurement: Sendable {
        public var concept: DICOMCode
        public var value: Double
        public var units: DICOMCode

        public init(concept: DICOMCode, value: Double, units: DICOMCode) {
            self.concept = concept
            self.value = value
            self.units = units
        }
    }

    /// Where a group was measured: coordinates on an image (PS3.3 C.18.6).
    public struct Region: Sendable, Equatable {
        /// Graphic Type: POINT, MULTIPOINT, POLYLINE, CIRCLE, or ELLIPSE.
        public var graphicType: String
        /// Graphic Data: column and row of each point, in pixels from the
        /// top left corner of the image, the center of the first pixel at (0.5, 0.5).
        public var points: [Double]
        public var image: DICOMSRReference
        /// A closed region the measurements are of (TID 1410, Image
        /// Region); else coordinates each measurement is inferred from
        /// (TID 1501 and TID 320), such as the ends of a length.
        public var isROI: Bool

        public init(graphicType: String, points: [Double], image: DICOMSRReference, isROI: Bool) {
            self.graphicType = graphicType
            self.points = points
            self.image = image
            self.isROI = isROI
        }
    }

    /// Where a group was measured in the patient: coordinates in a Frame of
    /// Reference (SCOORD3D, PS3.3 C.18.9), such as the ends of a length taken
    /// in a volume, each measurement inferred from them (TID 320).
    public struct SpatialRegion: Sendable, Equatable {
        /// Graphic Type: POINT, MULTIPOINT, POLYLINE, POLYGON, ELLIPSE, or ELLIPSOID.
        public var graphicType: String
        /// Graphic Data: x, y and z of each point, in millimeters, in the patient.
        public var points: [Double]
        /// Referenced Frame of Reference UID (3006,0024).
        public var frameOfReferenceUID: String

        public init(graphicType: String, points: [Double], frameOfReferenceUID: String) {
            self.graphicType = graphicType
            self.points = points
            self.frameOfReferenceUID = frameOfReferenceUID
        }
    }

    /// Coordinates a group holds in the patient for themselves (TID 1501,
    /// row 10e: SCOORD3D contained by the group), not inferred by a
    /// measurement: such as the path of a curve drawn in a volume.
    public struct SpatialContent: Sendable, Equatable {
        /// The concept of the coordinates, such as (121055, DCM, "Path").
        public var concept: DICOMCode
        public var region: SpatialRegion

        public init(concept: DICOMCode, region: SpatialRegion) {
            self.concept = concept
            self.region = region
        }
    }

    /// A Measurement Group of TID 1501, or of TID 1410 when it has a region.
    public struct Group: Sendable {
        /// The coordinates the group was measured at, on an image.
        public var region: Region?
        /// The coordinates the group was measured at in the patient, when it
        /// has no region on an image.
        public var spatialRegion: SpatialRegion?
        /// Tracking Identifier (112039, DCM), human readable.
        public var trackingIdentifier: String
        /// Tracking Unique Identifier (112040, DCM).
        public var trackingUID: String
        /// Finding (121071, DCM).
        public var finding: DICOMCode?
        /// Finding Site (363698007, SCT).
        public var findingSite: DICOMCode?
        /// Laterality (272741003, SCT) of the finding site, written only with one.
        public var laterality: DICOMCode?
        public var measurements: [Measurement]
        /// Coordinates in the patient the group contains, after its measurements.
        public var spatialContent: [SpatialContent] = []

        /// A new Tracking Unique Identifier is made when none is given.
        public init(trackingIdentifier: String, trackingUID: String? = nil,
                    finding: DICOMCode? = nil, findingSite: DICOMCode? = nil, measurements: [Measurement]) {
            self.trackingIdentifier = trackingIdentifier
            self.trackingUID = trackingUID ?? DICOMEncapsulatedDocument.newUID()
            self.finding = finding
            self.findingSite = findingSite
            self.measurements = measurements
        }
    }

    /// Procedure reported (121058, DCM), such as (77477000, SCT, "CT").
    public var procedure: DICOMCode
    /// Person Observer Name (121008, DCM).
    public var observerName: String
    /// The images measured, in the Image Library (111028, DCM).
    public var images: [DICOMSRReference]
    public var groups: [Group]
    /// Language of Content Item and Descendants (121049, DCM).
    public var language = DICOMCode("en-US", scheme: "RFC5646", meaning: "English (United States)")

    public init(procedure: DICOMCode, observerName: String, images: [DICOMSRReference] = [], groups: [Group]) {
        self.procedure = procedure
        self.observerName = observerName
        self.images = images
        self.groups = groups
    }

    static let report = DICOMCode("126000", scheme: "DCM", meaning: "Imaging Measurement Report")
    static let languageConcept = DICOMCode("121049", scheme: "DCM", meaning: "Language of Content Item and Descendants")
    static let observerType = DICOMCode("121005", scheme: "DCM", meaning: "Observer Type")
    static let person = DICOMCode("121006", scheme: "DCM", meaning: "Person")
    static let observerNameConcept = DICOMCode("121008", scheme: "DCM", meaning: "Person Observer Name")
    static let procedureReported = DICOMCode("121058", scheme: "DCM", meaning: "Procedure reported")
    static let imageLibrary = DICOMCode("111028", scheme: "DCM", meaning: "Image Library")
    static let imageLibraryGroup = DICOMCode("126200", scheme: "DCM", meaning: "Image Library Group")
    static let imagingMeasurements = DICOMCode("126010", scheme: "DCM", meaning: "Imaging Measurements")
    static let measurementGroup = DICOMCode("125007", scheme: "DCM", meaning: "Measurement Group")
    static let trackingIdentifierConcept = DICOMCode("112039", scheme: "DCM", meaning: "Tracking Identifier")
    static let trackingUIDConcept = DICOMCode("112040", scheme: "DCM", meaning: "Tracking Unique Identifier")
    static let findingConcept = DICOMCode("121071", scheme: "DCM", meaning: "Finding")
    static let findingSiteConcept = DICOMCode("363698007", scheme: "SCT", meaning: "Finding Site")
    static let lateralityConcept = DICOMCode("272741003", scheme: "SCT", meaning: "Laterality")
    static let imageRegion = DICOMCode("111030", scheme: "DCM", meaning: "Image Region")
    static let path = DICOMCode("121055", scheme: "DCM", meaning: "Path")

    private static func coordinates(_ region: Region, relationship: String, concept: DICOMCode) -> DICOMSRContentItem {
        DICOMSRContentItem(relationship, concept, .spatialCoordinates(graphicType: region.graphicType, points: region.points),
                           children: [DICOMSRContentItem("SELECTED FROM", nil, .image(region.image))])
    }

    private static func region(of item: DICOMSRContentItem, isROI: Bool) -> Region? {
        guard case .spatialCoordinates(let type, let points) = item.value else { return nil }
        for child in item.children {
            if case .image(let reference) = child.value { return Region(graphicType: type, points: points, image: reference, isROI: isROI) }
        }
        return nil
    }

    /// The SR document of the report.
    public func document() -> DICOMStructuredReport {
        var children: [DICOMSRContentItem] = [
            DICOMSRContentItem("HAS CONCEPT MOD", Self.languageConcept, .code(language)),
            DICOMSRContentItem("HAS OBS CONTEXT", Self.observerType, .code(Self.person)),
            DICOMSRContentItem("HAS OBS CONTEXT", Self.observerNameConcept, .personName(observerName)),
            DICOMSRContentItem("HAS CONCEPT MOD", Self.procedureReported, .code(procedure)),
        ]
        if !images.isEmpty {
            children.append(DICOMSRContentItem("CONTAINS", Self.imageLibrary, .container(continuity: "SEPARATE"), children: [
                DICOMSRContentItem("CONTAINS", Self.imageLibraryGroup, .container(continuity: "SEPARATE"),
                                   children: images.map { DICOMSRContentItem("CONTAINS", nil, .image($0)) }),
            ]))
        }
        children.append(DICOMSRContentItem("CONTAINS", Self.imagingMeasurements, .container(continuity: "SEPARATE"),
                                           children: groups.map { group in
            var items = [
                DICOMSRContentItem("HAS OBS CONTEXT", Self.trackingIdentifierConcept, .text(group.trackingIdentifier)),
                DICOMSRContentItem("HAS OBS CONTEXT", Self.trackingUIDConcept, .uidReference(group.trackingUID)),
            ]
            if let region = group.region, region.isROI {
                items.append(Self.coordinates(region, relationship: "CONTAINS", concept: Self.imageRegion))
            }
            if let finding = group.finding {
                items.append(DICOMSRContentItem("CONTAINS", Self.findingConcept, .code(finding)))
            }
            if let site = group.findingSite {
                let laterality = group.laterality.map { [DICOMSRContentItem("HAS CONCEPT MOD", Self.lateralityConcept, .code($0))] } ?? []
                items.append(DICOMSRContentItem("HAS CONCEPT MOD", Self.findingSiteConcept, .code(site), children: laterality))
            }
            items += group.measurements.map {
                var inferred = group.region.flatMap { $0.isROI ? nil : [Self.coordinates($0, relationship: "INFERRED FROM", concept: Self.path)] } ?? []
                if group.region == nil, let spatial = group.spatialRegion {
                    inferred = [DICOMSRContentItem("INFERRED FROM", Self.path, .spatialCoordinates3D(
                        graphicType: spatial.graphicType, points: spatial.points, frameOfReferenceUID: spatial.frameOfReferenceUID))]
                }
                return DICOMSRContentItem("CONTAINS", $0.concept, .number($0.value, units: $0.units, qualifier: nil), children: inferred)
            }
            items += group.spatialContent.map {
                DICOMSRContentItem("CONTAINS", $0.concept, .spatialCoordinates3D(
                    graphicType: $0.region.graphicType, points: $0.region.points, frameOfReferenceUID: $0.region.frameOfReferenceUID))
            }
            return DICOMSRContentItem("CONTAINS", Self.measurementGroup, .container(continuity: "SEPARATE"), children: items)
        }))
        return DICOMStructuredReport(
            template: (mappingResource: "DCMR", identifier: "1500"),
            root: DICOMSRContentItem(nil, Self.report, .container(continuity: "SEPARATE"), children: children))
    }

    /// Reads a TID 1500 report back: its procedure, observer, images, and
    /// TID 1501 Measurement Groups.
    public init?(document: DICOMStructuredReport) {
        let root = document.root
        guard root.conceptName?.sameConcept(as: Self.report) == true else { return nil }
        func code(_ item: DICOMSRContentItem?) -> DICOMCode? {
            if case .code(let code)? = item?.value { return code }
            return nil
        }
        procedure = code(root.children(named: Self.procedureReported).first) ?? DICOMCode("", scheme: "", meaning: "")
        if case .personName(let name)? = root.children(named: Self.observerNameConcept).first?.value {
            observerName = name
        } else {
            observerName = ""
        }
        language = code(root.children(named: Self.languageConcept).first) ?? language
        images = root.children(named: Self.imageLibrary).flatMap(\.children).flatMap(\.children).compactMap {
            if case .image(let reference) = $0.value { return reference }
            return nil
        }
        groups = root.children(named: Self.imagingMeasurements).flatMap { $0.children(named: Self.measurementGroup) }.map { group in
            var identifier = "", uid = ""
            if case .text(let text)? = group.children(named: Self.trackingIdentifierConcept).first?.value { identifier = text }
            if case .uidReference(let value)? = group.children(named: Self.trackingUIDConcept).first?.value { uid = value }
            let measurements = group.children.compactMap { item -> Measurement? in
                guard let concept = item.conceptName, case .number(let value?, let units?, _) = item.value else { return nil }
                return Measurement(concept: concept, value: value, units: units)
            }
            let site = group.children(named: Self.findingSiteConcept).first
            var made = Group(trackingIdentifier: identifier, trackingUID: uid,
                             finding: code(group.children(named: Self.findingConcept).first),
                             findingSite: code(site), measurements: measurements)
            made.laterality = code(site?.children(named: Self.lateralityConcept).first)
            made.spatialContent = group.children.compactMap { item -> SpatialContent? in
                guard let concept = item.conceptName, case .spatialCoordinates3D(let type, let points, let frame) = item.value else { return nil }
                return SpatialContent(concept: concept, region: SpatialRegion(graphicType: type, points: points, frameOfReferenceUID: frame))
            }
            // The region of the group, else the coordinates its first measurement is inferred from.
            let inferred = group.children.filter { if case .number = $0.value { return true } else { return false } }.flatMap(\.children)
            made.region = group.children(named: Self.imageRegion).lazy.compactMap { Self.region(of: $0, isROI: true) }.first
                ?? inferred.lazy.compactMap { Self.region(of: $0, isROI: false) }.first
            made.spatialRegion = inferred.lazy.compactMap { item -> SpatialRegion? in
                guard case .spatialCoordinates3D(let type, let points, let frame) = item.value else { return nil }
                return SpatialRegion(graphicType: type, points: points, frameOfReferenceUID: frame)
            }.first
            return made
        }
    }
}
