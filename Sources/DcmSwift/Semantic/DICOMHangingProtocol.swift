//
//  DICOMHangingProtocol.swift
//  DcmSwift
//
//  The Hanging Protocol IOD (PS3.3 A.44): the studies a protocol is for,
//  the sets of images it selects, current and prior, the screens it
//  expects, and the display sets it lays out on them, filtered, sorted,
//  reformatted, and synchronized. Its modules are Hanging Protocol
//  Definition (C.23.1), Environment (C.23.2) and Display (C.23.3), with the
//  Selector Attribute Context and Value Macros (C.23.4). Read tolerantly:
//  what deviates is kept as far as possible and reported in `issues`.
//

import Foundation

/// A Hanging Protocol instance (PS3.3 A.44), read or to write.
public struct DICOMHangingProtocol: Sendable, Equatable {
    public static let sopClassUID = "1.2.840.10008.5.1.4.38.1"

    /// Hanging Protocol Level (0072,0006).
    public enum Level: String, Sendable, CaseIterable {
        case manufacturer = "MANUFACTURER", site = "SITE", userGroup = "USER_GROUP", singleUser = "SINGLE_USER"
    }

    /// Image Set Selector Usage Flag (0072,0024): whether an image without the selector attribute matches anyway (MATCH) or not (NO_MATCH).
    public enum Usage: String, Sendable, CaseIterable {
        case match = "MATCH", noMatch = "NO_MATCH"
    }

    /// An Item of Hanging Protocol Definition Sequence (0072,000C): a kind of study the protocol is for.
    public struct Definition: Sendable, Equatable {
        public var modality: String?
        /// Anatomic Region Sequence (0008,2218) and its Anatomic Region Modifier Sequence (0008,2220).
        public var anatomicRegion: DICOMCode?
        public var anatomicRegionModifiers: [DICOMCode]
        /// Laterality (0020,0060): R, L, B or U; written empty with an anatomic region when nil.
        public var laterality: String?
        /// Procedure Code Sequence (0008,1032).
        public var procedures: [DICOMCode]
        /// Reason for Requested Procedure Code Sequence (0040,100A).
        public var reasons: [DICOMCode]

        public init(modality: String? = nil, anatomicRegion: DICOMCode? = nil, anatomicRegionModifiers: [DICOMCode] = [],
                    laterality: String? = nil, procedures: [DICOMCode] = [], reasons: [DICOMCode] = []) {
            self.modality = modality
            self.anatomicRegion = anatomicRegion
            self.anatomicRegionModifiers = anatomicRegionModifiers
            self.laterality = laterality
            self.procedures = procedures
            self.reasons = reasons
        }
    }

    /// An attribute of the instances to select, filter or sort by, and its
    /// values: the Selector Attribute Context and Value Macros (C.23.4).
    public struct Selector: Sendable, Equatable {
        /// Selector values, in the form their VR gives them.
        public enum Values: Sendable, Equatable {
            /// AE, AS, CS, DA, DS, DT, IS, LO, LT, PN, SH, ST, TM, UC, UI, UR and UT.
            case texts([String])
            /// US, SS, UL and SL.
            case integers([Int])
            /// FL and FD.
            case reals([Double])
            /// AT, as tags such as 0x00200062.
            case tags([UInt32])
            /// SQ: Selector Code Sequence Value (0072,0080).
            case codes([DICOMCode])
        }

        /// Selector Attribute (0072,0026), such as 0x00180015 for Body Part Examined.
        public var attribute: UInt32?
        /// Selector Attribute VR (0072,0050).
        public var vr: String?
        /// Selector Sequence Pointer (0072,0052): the Sequences the attribute is nested in, outermost first.
        public var sequencePointers: [UInt32]
        public var sequencePointerPrivateCreators: [String]
        /// Functional Group Pointer (0020,9167): the Functional Group Sequence holding the attribute.
        public var functionalGroupPointer: UInt32?
        public var functionalGroupPrivateCreator: String?
        /// Selector Attribute Private Creator (0072,0056).
        public var privateCreator: String?
        /// Selector Value Number (0072,0028): the value of the attribute compared, from 1; 0 for every value.
        public var valueNumber: Int?
        public var values: Values?

        public init(attribute: UInt32? = nil, vr: String? = nil, valueNumber: Int? = nil, values: Values? = nil,
                    sequencePointers: [UInt32] = [], sequencePointerPrivateCreators: [String] = [],
                    functionalGroupPointer: UInt32? = nil, functionalGroupPrivateCreator: String? = nil,
                    privateCreator: String? = nil) {
            self.attribute = attribute
            self.vr = vr
            self.valueNumber = valueNumber
            self.values = values
            self.sequencePointers = sequencePointers
            self.sequencePointerPrivateCreators = sequencePointerPrivateCreators
            self.functionalGroupPointer = functionalGroupPointer
            self.functionalGroupPrivateCreator = functionalGroupPrivateCreator
            self.privateCreator = privateCreator
        }

        /// A selector on a code or text attribute matching any of `values`.
        public static func text(_ attribute: UInt32, vr: String = "CS", _ values: [String]) -> Selector {
            Selector(attribute: attribute, vr: vr, valueNumber: 1, values: .texts(values))
        }
    }

    /// An Item of Image Set Selector Sequence (0072,0022).
    public struct ImageSetSelector: Sendable, Equatable {
        public var usage: Usage
        public var selector: Selector

        public init(usage: Usage = .match, selector: Selector) {
            self.usage = usage
            self.selector = selector
        }
    }

    /// An Item of Time Based Image Sets Sequence (0072,0030): an image set
    /// of the current study or of a prior one.
    public struct TimeBasedImageSet: Sendable, Equatable {
        /// Relative Time Units (0072,003A).
        public enum Units: String, Sendable, CaseIterable {
            case seconds = "SECONDS", minutes = "MINUTES", hours = "HOURS", days = "DAYS", weeks = "WEEKS",
                 months = "MONTHS", years = "YEARS"
        }

        /// How the study of the image set is chosen: Image Set Selector Category (0072,0034).
        public enum Selection: Sendable, Equatable {
            /// RELATIVE_TIME: a study from `start` to `end` before the current one, 0 to 0 for the current study.
            case relativeTime(start: Int, end: Int, units: Units)
            /// ABSTRACT_PRIOR by Abstract Prior Value (0072,003C): 1 for the most recent prior, -1 for the oldest.
            case abstractPrior(start: Int, end: Int)
            /// ABSTRACT_PRIOR by Abstract Prior Code Sequence (0072,003E).
            case abstractPriorCode(DICOMCode)
        }

        /// Image Set Number (0072,0032).
        public var number: Int
        /// Nil when the Item gives no complete selection.
        public var selection: Selection?
        /// Image Set Label (0072,0040).
        public var label: String?

        public init(number: Int, selection: Selection?, label: String? = nil) {
            self.number = number
            self.selection = selection
            self.label = label
        }

        /// The image set of the current study.
        public static func current(_ number: Int, label: String? = nil) -> TimeBasedImageSet {
            TimeBasedImageSet(number: number, selection: .relativeTime(start: 0, end: 0, units: .days), label: label)
        }
    }

    /// An Item of Image Sets Sequence (0072,0020): selectors, and the image sets they make, one per study chosen.
    public struct ImageSet: Sendable, Equatable {
        public var selectors: [ImageSetSelector]
        public var timeBasedSets: [TimeBasedImageSet]

        public init(selectors: [ImageSetSelector], timeBasedSets: [TimeBasedImageSet]) {
            self.selectors = selectors
            self.timeBasedSets = timeBasedSets
        }
    }

    /// Display Environment Spatial Position (0072,0108): a rectangle of
    /// the display environment, from (0, 0) at its lower left to (1, 1) at
    /// its upper right.
    public struct Area: Sendable, Equatable {
        public var left: Double
        public var top: Double
        public var right: Double
        public var bottom: Double

        public init(left: Double, top: Double, right: Double, bottom: Double) {
            self.left = left
            self.top = top
            self.right = right
            self.bottom = bottom
        }

        /// The whole display environment.
        public static let whole = Area(left: 0, top: 1, right: 1, bottom: 0)

        var values: [Double] { [left, top, right, bottom] }
    }

    /// An Item of Nominal Screen Definition Sequence (0072,0102).
    public struct Screen: Sendable, Equatable {
        public var verticalPixels: Int
        public var horizontalPixels: Int
        public var position: Area
        public var grayscaleBitDepth: Int?
        public var colorBitDepth: Int?
        /// Application Maximum Repaint Time (0072,010E), in milliseconds.
        public var maximumRepaintTime: Int?

        public init(verticalPixels: Int, horizontalPixels: Int, position: Area = .whole, grayscaleBitDepth: Int? = nil,
                    colorBitDepth: Int? = nil, maximumRepaintTime: Int? = nil) {
            self.verticalPixels = verticalPixels
            self.horizontalPixels = horizontalPixels
            self.position = position
            self.grayscaleBitDepth = grayscaleBitDepth
            self.colorBitDepth = colorBitDepth
            self.maximumRepaintTime = maximumRepaintTime
        }
    }

    /// Image Box Scroll Direction (0072,0310).
    public enum ScrollDirection: String, Sendable, CaseIterable {
        case vertical = "VERTICAL", horizontal = "HORIZONTAL"
    }

    /// Image Box Small and Large Scroll Type (0072,0312), (0072,0316).
    public enum ScrollType: String, Sendable, CaseIterable {
        case page = "PAGE", rowColumn = "ROW_COLUMN", image = "IMAGE"
    }

    /// An Item of Image Boxes Sequence (0072,0300).
    public struct ImageBox: Sendable, Equatable {
        public var number: Int
        public var position: Area
        /// Image Box Layout Type (0072,0304): STACK, TILED, CINE, PROCESSED or SINGLE.
        public var layoutType: String
        /// Image Box Tile Horizontal and Vertical Dimension (0072,0306), (0072,0308).
        public var tileColumns: Int?
        public var tileRows: Int?
        public var scrollDirection: ScrollDirection?
        public var smallScrollType: ScrollType?
        public var smallScrollAmount: Int?
        public var largeScrollType: ScrollType?
        public var largeScrollAmount: Int?
        public var overlapPriority: Int?
        /// Preferred Playback Sequencing (0018,1244): 0 looping, 1 sweeping, 2 stop.
        public var playbackSequencing: Int?
        /// Recommended Display Frame Rate (0008,2144), in frames per second.
        public var frameRate: Int?
        public var cineRelativeToRealTime: Double?

        public init(number: Int, position: Area = .whole, layoutType: String = "STACK", tileColumns: Int? = nil,
                    tileRows: Int? = nil, scrollDirection: ScrollDirection? = nil, smallScrollType: ScrollType? = nil,
                    smallScrollAmount: Int? = nil, largeScrollType: ScrollType? = nil, largeScrollAmount: Int? = nil,
                    overlapPriority: Int? = nil, playbackSequencing: Int? = nil, frameRate: Int? = nil,
                    cineRelativeToRealTime: Double? = nil) {
            self.number = number
            self.position = position
            self.layoutType = layoutType
            self.tileColumns = tileColumns
            self.tileRows = tileRows
            self.scrollDirection = scrollDirection
            self.smallScrollType = smallScrollType
            self.smallScrollAmount = smallScrollAmount
            self.largeScrollType = largeScrollType
            self.largeScrollAmount = largeScrollAmount
            self.overlapPriority = overlapPriority
            self.playbackSequencing = playbackSequencing
            self.frameRate = frameRate
            self.cineRelativeToRealTime = cineRelativeToRealTime
        }
    }

    /// An Item of Filter Operations Sequence (0072,0400).
    public struct FilterOperation: Sendable, Equatable {
        /// Filter-by Attribute Presence (0072,0404).
        public enum Presence: String, Sendable, CaseIterable {
            case present = "PRESENT", notPresent = "NOT_PRESENT"
        }

        /// Filter-by Operator (0072,0406).
        public enum Operator: String, Sendable, CaseIterable {
            case rangeIncluded = "RANGE_INCL", rangeExcluded = "RANGE_EXCL", greaterOrEqual = "GREATER_OR_EQUAL",
                 lessOrEqual = "LESS_OR_EQUAL", greaterThan = "GREATER_THAN", lessThan = "LESS_THAN",
                 memberOf = "MEMBER_OF", notMemberOf = "NOT_MEMBER_OF"
        }

        /// The attribute filtered by, absent when filtering by category.
        public var selector: Selector
        /// Filter-by Category (0072,0402), such as IMAGE_PLANE.
        public var category: String?
        public var presence: Presence?
        public var filterOperator: Operator?
        /// Image Set Selector Usage Flag (0072,0024) of the filter.
        public var usage: Usage?

        public init(selector: Selector = Selector(), category: String? = nil, presence: Presence? = nil,
                    filterOperator: Operator? = nil, usage: Usage? = nil) {
            self.selector = selector
            self.category = category
            self.presence = presence
            self.filterOperator = filterOperator
            self.usage = usage
        }
    }

    /// An Item of Sorting Operations Sequence (0072,0600).
    public struct SortingOperation: Sendable, Equatable {
        /// Sorting Direction (0072,0604).
        public enum Direction: String, Sendable, CaseIterable {
            case increasing = "INCREASING", decreasing = "DECREASING"
        }

        /// The attribute sorted by, absent when sorting by category. Only its attribute, context and
        /// Value Number belong to a sort: its VR and values are not written (PS3.3 Table C.23.3-1).
        public var selector: Selector
        /// Sort-by Category (0072,0602): ALONG_AXIS or BY_ACQ_TIME.
        public var category: String?
        public var direction: Direction

        public init(selector: Selector = Selector(), category: String? = nil, direction: Direction = .increasing) {
            self.selector = selector
            self.category = category
            self.direction = direction
        }
    }

    /// The reformatting of a display set: MPR, 3D rendering or slab.
    public struct Reformatting: Sendable, Equatable {
        /// Reformatting Operation Type (0072,0510): MPR, 3D_RENDERING or SLAB.
        public var type: String
        /// Reformatting Thickness and Interval (0072,0512), (0072,0514), in millimeters.
        public var thickness: Double?
        public var interval: Double?
        /// Reformatting Operation Initial View Direction (0072,0516): SAGITTAL, TRANSVERSE, CORONAL or OBLIQUE.
        public var initialViewDirection: String?
        /// 3D Rendering Type (0072,0520): MIP, SURFACE, VOLUME, and sub-types.
        public var renderingTypes: [String]

        public init(type: String, thickness: Double? = nil, interval: Double? = nil, initialViewDirection: String? = nil,
                    renderingTypes: [String] = []) {
            self.type = type
            self.thickness = thickness
            self.interval = interval
            self.initialViewDirection = initialViewDirection
            self.renderingTypes = renderingTypes
        }
    }

    /// An instance referenced by its SOP Class and Instance UIDs (SOP Instance Reference Macro, PS3.3 10-11).
    public struct InstanceReference: Sendable, Equatable {
        public var sopClassUID: String
        public var sopInstanceUID: String

        public init(sopClassUID: String, sopInstanceUID: String) {
            self.sopClassUID = sopClassUID
            self.sopInstanceUID = sopInstanceUID
        }
    }

    /// Display Set Horizontal Justification (0072,0717).
    public enum HorizontalJustification: String, Sendable, CaseIterable {
        case left = "LEFT", center = "CENTER", right = "RIGHT"
    }

    /// Display Set Vertical Justification (0072,0718).
    public enum VerticalJustification: String, Sendable, CaseIterable {
        case top = "TOP", center = "CENTER", bottom = "BOTTOM"
    }

    /// An Item of Display Sets Sequence (0072,0200): images of an image set in image boxes, and how they show.
    public struct DisplaySet: Sendable, Equatable {
        public var number: Int
        public var label: String?
        /// Display Set Presentation Group (0072,0204): display sets shown together, from 1.
        public var presentationGroup: Int
        public var presentationGroupDescription: String?
        /// Image Set Number (0072,0032) of the image set shown.
        public var imageSetNumber: Int
        public var imageBoxes: [ImageBox]
        public var filters: [FilterOperation]
        public var sorts: [SortingOperation]
        /// Blending Operation Type (0072,0500), such as COLOR.
        public var blendingOperationType: String?
        public var reformatting: Reformatting?
        /// Display Set Patient Orientation (0072,0700): the directions of the rows and of the columns, such as A and F.
        public var patientOrientation: [String]
        public var horizontalJustification: HorizontalJustification?
        public var verticalJustification: VerticalJustification?
        /// VOI Type (0072,0702), such as LUNG or BONE.
        public var voiType: String?
        /// Pseudo-Color Type (0072,0704) and the palette it names.
        public var pseudoColorType: String?
        public var pseudoColorPalette: InstanceReference?
        /// Show Grayscale Inverted, Image True Size, Graphic Annotation, Patient Demographics, Acquisition Techniques.
        public var showGrayscaleInverted: Bool?
        public var showImageTrueSize: Bool?
        public var showGraphicAnnotation: Bool?
        public var showPatientDemographics: Bool?
        public var showAcquisitionTechniques: Bool?

        public init(number: Int, label: String? = nil, presentationGroup: Int = 1, presentationGroupDescription: String? = nil,
                    imageSetNumber: Int, imageBoxes: [ImageBox], filters: [FilterOperation] = [], sorts: [SortingOperation] = [],
                    blendingOperationType: String? = nil, reformatting: Reformatting? = nil, patientOrientation: [String] = [],
                    horizontalJustification: HorizontalJustification? = nil, verticalJustification: VerticalJustification? = nil,
                    voiType: String? = nil, pseudoColorType: String? = nil, pseudoColorPalette: InstanceReference? = nil,
                    showGrayscaleInverted: Bool? = nil, showImageTrueSize: Bool? = nil, showGraphicAnnotation: Bool? = nil,
                    showPatientDemographics: Bool? = nil, showAcquisitionTechniques: Bool? = nil) {
            self.number = number
            self.label = label
            self.presentationGroup = presentationGroup
            self.presentationGroupDescription = presentationGroupDescription
            self.imageSetNumber = imageSetNumber
            self.imageBoxes = imageBoxes
            self.filters = filters
            self.sorts = sorts
            self.blendingOperationType = blendingOperationType
            self.reformatting = reformatting
            self.patientOrientation = patientOrientation
            self.horizontalJustification = horizontalJustification
            self.verticalJustification = verticalJustification
            self.voiType = voiType
            self.pseudoColorType = pseudoColorType
            self.pseudoColorPalette = pseudoColorPalette
            self.showGrayscaleInverted = showGrayscaleInverted
            self.showImageTrueSize = showImageTrueSize
            self.showGraphicAnnotation = showGraphicAnnotation
            self.showPatientDemographics = showPatientDemographics
            self.showAcquisitionTechniques = showAcquisitionTechniques
        }
    }

    /// Partial Data Display Handling (0072,0208).
    public enum PartialDataDisplayHandling: String, Sendable, CaseIterable {
        case maintainLayout = "MAINTAIN_LAYOUT", adaptLayout = "ADAPT_LAYOUT"
    }

    /// An Item of Navigation Indicator Sequence (0072,0214).
    public struct NavigationIndicator: Sendable, Equatable {
        /// Navigation Display Set (0072,0216): the display set showing where the others are.
        public var navigationDisplaySet: Int?
        /// Reference Display Sets (0072,0218).
        public var referenceDisplaySets: [Int]

        public init(navigationDisplaySet: Int? = nil, referenceDisplaySets: [Int]) {
            self.navigationDisplaySet = navigationDisplaySet
            self.referenceDisplaySets = referenceDisplaySets
        }
    }

    /// A deviation found while reading; what can be read is kept.
    public enum Issue: Sendable, Equatable, CustomStringConvertible {
        /// The SOP Class is not Hanging Protocol Storage, though the content is a hanging protocol.
        case otherSOPClass(String)
        /// A required attribute is absent or empty, by keyword, where it lacks.
        case missing(String, in: String)
        /// An attribute holds a value outside its enumerated values or of the wrong form.
        case invalid(String, value: String, in: String)
        /// A selector value of a VR whose values are not read, such as OB.
        case selectorValueUnread(vr: String, in: String)
        /// A display set shows an image set no Time Based Image Sets Item defines.
        case unknownImageSet(displaySet: Int, imageSet: Int)
        /// Synchronized scrolling or navigation names a display set that is not defined.
        case unknownDisplaySet(Int)
        /// A Definition Item gives none of modality, anatomic region, procedure, or reason.
        case definitionWithoutCriterion(in: String)

        public var description: String {
            func place(_ context: String) -> String { context.isEmpty ? "" : " in \(context)" }
            switch self {
            case .otherSOPClass(let uid): return "SOP Class \(uid) is not Hanging Protocol Storage"
            case .missing(let keyword, let context): return "\(keyword) is missing\(place(context))"
            case .invalid(let keyword, let value, let context): return "\(keyword) has the invalid value \"\(value)\"\(place(context))"
            case .selectorValueUnread(let vr, let context): return "a selector value of VR \(vr) is not read\(place(context))"
            case .unknownImageSet(let displaySet, let imageSet): return "display set \(displaySet) shows image set \(imageSet), which is not defined"
            case .unknownDisplaySet(let number): return "display set \(number) is referenced but not defined"
            case .definitionWithoutCriterion(let context): return "a definition gives no modality, anatomic region, procedure or reason\(place(context))"
            }
        }
    }

    // MARK: Hanging Protocol Definition (C.23.1)

    public var sopInstanceUID: String
    public var name: String
    public var protocolDescription: String
    public var level: Level
    public var creator: String
    /// Hanging Protocol Creation DateTime (0072,000A), as written (DT).
    public var creationDateTime: String
    public var definitions: [Definition]
    public var numberOfPriorsReferenced: Int
    public var imageSets: [ImageSet]
    /// Hanging Protocol User Identification Code Sequence (0072,000E).
    public var userIdentificationCodes: [DICOMCode]
    public var userGroupName: String?
    /// Source Hanging Protocol Sequence (0072,0012): the protocols this one derives from.
    public var sourceProtocols: [InstanceReference]

    // MARK: Hanging Protocol Environment (C.23.2)

    public var numberOfScreens: Int?
    public var screens: [Screen]

    // MARK: Hanging Protocol Display (C.23.3)

    public var displaySets: [DisplaySet]
    public var partialDataDisplayHandling: PartialDataDisplayHandling?
    /// Synchronized Scrolling Sequence (0072,0210): each Item, the display sets that scroll together.
    public var synchronizedScrolling: [[Int]]
    public var navigationIndicators: [NavigationIndicator]

    /// Deviations found while reading; empty for a protocol made in code.
    public var issues: [Issue]

    /// A new protocol, to complete before it is written.
    public init(name: String, description: String, level: Level = .singleUser, creator: String,
                creationDateTime: String? = nil, sopInstanceUID: String? = nil) {
        self.sopInstanceUID = sopInstanceUID ?? DICOMDataSetBuilder.newUID()
        self.name = name
        self.protocolDescription = description
        self.level = level
        self.creator = creator
        let (day, time) = DICOMDataSetBuilder.dateAndTime()
        self.creationDateTime = creationDateTime ?? day + time
        definitions = []
        numberOfPriorsReferenced = 0
        imageSets = []
        userIdentificationCodes = []
        userGroupName = nil
        sourceProtocols = []
        numberOfScreens = nil
        screens = []
        displaySets = []
        partialDataDisplayHandling = nil
        synchronizedScrolling = []
        navigationIndicators = []
        issues = []
    }

    /// Whether a Data Set is a Hanging Protocol by its SOP Class.
    /// - Parameter dataSet: the Data Set.
    public static func isHangingProtocol(_ dataSet: DataSet) -> Bool {
        dataSet.string(forTag: "SOPClassUID")?.trimmingCharacters(in: CharacterSet(charactersIn: " \0")) == sopClassUID
    }
}

// MARK: - Reading

extension DICOMHangingProtocol {
    /// Reads a Hanging Protocol; nil unless the Data Set is one by its SOP
    /// Class or holds one of its Image Sets, Display Sets or Definition
    /// Sequences. Deviations are reported in `issues`.
    /// - Parameter dataSet: the Data Set of the instance.
    public init?(dataSet: DataSet) {
        let top = HangingFields(dataSet.datasetElements, context: "")
        let sopClass = top.text("SOPClassUID") ?? ""
        guard sopClass == Self.sopClassUID
                || ["HangingProtocolDefinitionSequence", "ImageSetsSequence", "DisplaySetsSequence"].contains(where: top.has)
        else { return nil }
        let reader = HangingReader()
        if sopClass != Self.sopClassUID { reader.issues.append(.otherSOPClass(sopClass)) }

        sopInstanceUID = reader.required(top, "SOPInstanceUID") ?? ""
        name = reader.required(top, "HangingProtocolName") ?? ""
        protocolDescription = reader.required(top, "HangingProtocolDescription") ?? ""
        level = reader.enumerated(top, "HangingProtocolLevel", required: true) ?? .singleUser
        creator = reader.required(top, "HangingProtocolCreator") ?? ""
        creationDateTime = reader.required(top, "HangingProtocolCreationDateTime") ?? ""
        definitions = reader.items(top, "HangingProtocolDefinitionSequence", required: true).map(reader.definition)
        numberOfPriorsReferenced = reader.requiredInt(top, "NumberOfPriorsReferenced") ?? 0
        imageSets = reader.items(top, "ImageSetsSequence", required: true).map(reader.imageSet)
        userIdentificationCodes = top.codes("HangingProtocolUserIdentificationCodeSequence")
        userGroupName = top.text("HangingProtocolUserGroupName")
        sourceProtocols = top.items("SourceHangingProtocolSequence").compactMap(reader.reference)

        numberOfScreens = top.int("NumberOfScreens")
        screens = reader.items(top, "NominalScreenDefinitionSequence", required: false).map(reader.screen)

        displaySets = reader.items(top, "DisplaySetsSequence", required: true).map(reader.displaySet)
        partialDataDisplayHandling = reader.enumerated(top, "PartialDataDisplayHandling", required: false)
        synchronizedScrolling = top.items("SynchronizedScrollingSequence").map { item in
            let fields = top.nested(item, "SynchronizedScrollingSequence")
            let group = fields.ints("DisplaySetScrollingGroup")
            if group.isEmpty { reader.issues.append(.missing("DisplaySetScrollingGroup", in: fields.context)) }
            return group
        }
        navigationIndicators = top.items("NavigationIndicatorSequence").map { item in
            let fields = top.nested(item, "NavigationIndicatorSequence")
            let references = fields.ints("ReferenceDisplaySets")
            if references.isEmpty { reader.issues.append(.missing("ReferenceDisplaySets", in: fields.context)) }
            return NavigationIndicator(navigationDisplaySet: fields.int("NavigationDisplaySet"), referenceDisplaySets: references)
        }

        // References between the parts.
        let imageSetNumbers = Set(imageSets.flatMap { $0.timeBasedSets.map(\.number) })
        for set in displaySets where !imageSetNumbers.contains(set.imageSetNumber) {
            reader.issues.append(.unknownImageSet(displaySet: set.number, imageSet: set.imageSetNumber))
        }
        let displaySetNumbers = Set(displaySets.map(\.number))
        var unknown: [Int] = []
        for number in synchronizedScrolling.flatMap({ $0 })
            + navigationIndicators.flatMap({ $0.referenceDisplaySets + ($0.navigationDisplaySet.map { [$0] } ?? []) })
        where !displaySetNumbers.contains(number) && !unknown.contains(number) {
            unknown.append(number)
        }
        reader.issues += unknown.map(Issue.unknownDisplaySet)
        issues = reader.issues
    }
}

/// The attributes of a Data Set or of an Item, and where they are, for issues.
struct HangingFields {
    let elements: [DataElement]
    let context: String

    init(_ elements: [DataElement], context: String) {
        self.elements = elements
        self.context = context
    }

    func nested(_ item: DataItem, _ sequence: String) -> HangingFields {
        let index = (elements.first { $0.name == sequence } as? DataSequence)?.items.firstIndex { $0 === item } ?? 0
        let place = "\(sequence)[\(index + 1)]"
        return HangingFields(item.elements, context: context.isEmpty ? place : context + " > " + place)
    }

    func element(_ keyword: String) -> DataElement? { elements.first { $0.name == keyword } }

    func has(_ keyword: String) -> Bool { element(keyword) != nil }

    /// The values as text, each trimmed of its padding.
    func texts(_ keyword: String) -> [String] {
        (element(keyword)?.decodedTexts ?? []).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \0")) }
    }

    /// The first value, nil when absent or empty.
    func text(_ keyword: String) -> String? {
        texts(keyword).first.flatMap { $0.isEmpty ? nil : $0 }
    }

    func numbers(_ keyword: String) -> [Double] { element(keyword)?.decodedNumbers ?? [] }

    func ints(_ keyword: String) -> [Int] { numbers(keyword).map { Int($0) } }

    func int(_ keyword: String) -> Int? { numbers(keyword).first.map { Int($0) } }

    func double(_ keyword: String) -> Double? { numbers(keyword).first }

    func items(_ keyword: String) -> [DataItem] { (element(keyword) as? DataSequence)?.items ?? [] }

    func codes(_ keyword: String) -> [DICOMCode] { items(keyword).compactMap(DICOMCode.init(item:)) }

    func tags(_ keyword: String) -> [UInt32] {
        (element(keyword)?.attributeTagValues ?? []).compactMap { UInt32($0.group + $0.element, radix: 16) }
    }

    /// YES or NO as a Boolean.
    func flag(_ keyword: String) -> Bool? {
        switch text(keyword) {
        case "YES": true
        case "NO": false
        default: nil
        }
    }
}

/// Reads the parts of a protocol, collecting what deviates.
private final class HangingReader {
    var issues: [DICOMHangingProtocol.Issue] = []

    func required(_ fields: HangingFields, _ keyword: String) -> String? {
        guard let value = fields.text(keyword) else {
            issues.append(.missing(keyword, in: fields.context))
            return nil
        }
        return value
    }

    func requiredInt(_ fields: HangingFields, _ keyword: String) -> Int? {
        guard let value = fields.int(keyword) else {
            issues.append(.missing(keyword, in: fields.context))
            return nil
        }
        return value
    }

    func enumerated<Value: RawRepresentable>(_ fields: HangingFields, _ keyword: String, required: Bool) -> Value?
    where Value.RawValue == String {
        guard let text = fields.text(keyword) else {
            if required { issues.append(.missing(keyword, in: fields.context)) }
            return nil
        }
        guard let value = Value(rawValue: text) else {
            issues.append(.invalid(keyword, value: text, in: fields.context))
            return nil
        }
        return value
    }

    func flag(_ fields: HangingFields, _ keyword: String) -> Bool? {
        if let text = fields.text(keyword), fields.flag(keyword) == nil {
            issues.append(.invalid(keyword, value: text, in: fields.context))
        }
        return fields.flag(keyword)
    }

    func items(_ fields: HangingFields, _ keyword: String, required: Bool) -> [HangingFields] {
        let items = fields.items(keyword)
        if items.isEmpty && required { issues.append(.missing(keyword, in: fields.context)) }
        return items.map { fields.nested($0, keyword) }
    }

    func area(_ fields: HangingFields) -> DICOMHangingProtocol.Area {
        let values = fields.numbers("DisplayEnvironmentSpatialPosition")
        guard values.count == 4 else {
            if values.isEmpty { issues.append(.missing("DisplayEnvironmentSpatialPosition", in: fields.context)) } else {
                issues.append(.invalid("DisplayEnvironmentSpatialPosition",
                                       value: values.map { String($0) }.joined(separator: "\\"), in: fields.context))
            }
            return .whole
        }
        return DICOMHangingProtocol.Area(left: values[0], top: values[1], right: values[2], bottom: values[3])
    }

    func reference(_ item: DataItem) -> DICOMHangingProtocol.InstanceReference? {
        let fields = HangingFields(item.elements, context: "")
        guard let instance = fields.text("ReferencedSOPInstanceUID") else { return nil }
        return DICOMHangingProtocol.InstanceReference(sopClassUID: fields.text("ReferencedSOPClassUID") ?? "",
                                                      sopInstanceUID: instance)
    }

    func definition(_ fields: HangingFields) -> DICOMHangingProtocol.Definition {
        let region = fields.items("AnatomicRegionSequence").first
        let definition = DICOMHangingProtocol.Definition(
            modality: fields.text("Modality"),
            anatomicRegion: region.flatMap(DICOMCode.init(item:)),
            anatomicRegionModifiers: region.map { HangingFields($0.elements, context: "").codes("AnatomicRegionModifierSequence") } ?? [],
            laterality: fields.text("Laterality"),
            procedures: fields.codes("ProcedureCodeSequence"),
            reasons: fields.codes("ReasonForRequestedProcedureCodeSequence"))
        if definition.modality == nil && definition.anatomicRegion == nil {
            if definition.procedures.isEmpty && definition.reasons.isEmpty {
                issues.append(.definitionWithoutCriterion(in: fields.context))
            } else {
                issues.append(.missing("Modality", in: fields.context))
            }
        }
        if let laterality = definition.laterality, !["R", "L", "B", "U"].contains(laterality) {
            issues.append(.invalid("Laterality", value: laterality, in: fields.context))
        }
        return definition
    }

    /// The Selector Attribute Context and Value Macros of an Item.
    func selector(_ fields: HangingFields) -> DICOMHangingProtocol.Selector {
        var selector = DICOMHangingProtocol.Selector(
            attribute: fields.tags("SelectorAttribute").first,
            vr: fields.text("SelectorAttributeVR"),
            valueNumber: fields.int("SelectorValueNumber"),
            sequencePointers: fields.tags("SelectorSequencePointer"),
            sequencePointerPrivateCreators: fields.texts("SelectorSequencePointerPrivateCreator").filter { !$0.isEmpty },
            functionalGroupPointer: fields.tags("FunctionalGroupPointer").first,
            functionalGroupPrivateCreator: fields.text("FunctionalGroupPrivateCreator"),
            privateCreator: fields.text("SelectorAttributePrivateCreator"))
        guard let vr = selector.vr else { return selector }
        let keyword = vr == "SQ" ? "SelectorCodeSequenceValue" : "Selector\(vr)Value"
        guard fields.has(keyword) else { return selector }
        switch vr {
        case "AE", "AS", "CS", "DA", "DS", "DT", "IS", "LO", "LT", "PN", "SH", "ST", "TM", "UC", "UI", "UR", "UT":
            selector.values = .texts(fields.texts(keyword))
        case "US", "SS", "UL", "SL":
            selector.values = .integers(fields.ints(keyword))
        case "FL", "FD":
            selector.values = .reals(fields.numbers(keyword))
        case "AT":
            selector.values = .tags(fields.tags(keyword))
        case "SQ":
            selector.values = .codes(fields.codes(keyword))
        default:
            issues.append(.selectorValueUnread(vr: vr, in: fields.context))
        }
        return selector
    }

    func imageSet(_ fields: HangingFields) -> DICOMHangingProtocol.ImageSet {
        let selectors = items(fields, "ImageSetSelectorSequence", required: true).map { item in
            let selector = selector(item)
            if selector.attribute == nil { issues.append(.missing("SelectorAttribute", in: item.context)) }
            if selector.vr == nil { issues.append(.missing("SelectorAttributeVR", in: item.context)) }
            if selector.valueNumber == nil { issues.append(.missing("SelectorValueNumber", in: item.context)) }
            let usage: DICOMHangingProtocol.Usage? = enumerated(item, "ImageSetSelectorUsageFlag", required: true)
            return DICOMHangingProtocol.ImageSetSelector(usage: usage ?? .match, selector: selector)
        }
        let sets = items(fields, "TimeBasedImageSetsSequence", required: true).map { item in
            DICOMHangingProtocol.TimeBasedImageSet(number: requiredInt(item, "ImageSetNumber") ?? 0,
                                                   selection: selection(item), label: item.text("ImageSetLabel"))
        }
        return DICOMHangingProtocol.ImageSet(selectors: selectors, timeBasedSets: sets)
    }

    func selection(_ fields: HangingFields) -> DICOMHangingProtocol.TimeBasedImageSet.Selection? {
        switch required(fields, "ImageSetSelectorCategory") {
        case "RELATIVE_TIME":
            let times = fields.ints("RelativeTime")
            let units: DICOMHangingProtocol.TimeBasedImageSet.Units? = enumerated(fields, "RelativeTimeUnits", required: true)
            guard times.count == 2 else {
                issues.append(times.isEmpty ? .missing("RelativeTime", in: fields.context)
                              : .invalid("RelativeTime", value: times.map(String.init).joined(separator: "\\"), in: fields.context))
                return nil
            }
            return units.map { .relativeTime(start: times[0], end: times[1], units: $0) }
        case "ABSTRACT_PRIOR":
            let values = fields.ints("AbstractPriorValue")
            if values.count == 2 { return .abstractPrior(start: values[0], end: values[1]) }
            if let code = fields.codes("AbstractPriorCodeSequence").first { return .abstractPriorCode(code) }
            issues.append(.missing("AbstractPriorValue", in: fields.context))
            return nil
        case let other?:
            issues.append(.invalid("ImageSetSelectorCategory", value: other, in: fields.context))
            return nil
        case nil:
            return nil
        }
    }

    func screen(_ fields: HangingFields) -> DICOMHangingProtocol.Screen {
        let screen = DICOMHangingProtocol.Screen(
            verticalPixels: requiredInt(fields, "NumberOfVerticalPixels") ?? 0,
            horizontalPixels: requiredInt(fields, "NumberOfHorizontalPixels") ?? 0,
            position: area(fields),
            grayscaleBitDepth: fields.int("ScreenMinimumGrayscaleBitDepth"),
            colorBitDepth: fields.int("ScreenMinimumColorBitDepth"),
            maximumRepaintTime: fields.int("ApplicationMaximumRepaintTime"))
        if screen.grayscaleBitDepth == nil && screen.colorBitDepth == nil {
            issues.append(.missing("ScreenMinimumGrayscaleBitDepth", in: fields.context))
        }
        return screen
    }

    func imageBox(_ fields: HangingFields) -> DICOMHangingProtocol.ImageBox {
        let box = DICOMHangingProtocol.ImageBox(
            number: requiredInt(fields, "ImageBoxNumber") ?? 0,
            position: area(fields),
            layoutType: required(fields, "ImageBoxLayoutType") ?? "",
            tileColumns: fields.int("ImageBoxTileHorizontalDimension"),
            tileRows: fields.int("ImageBoxTileVerticalDimension"),
            scrollDirection: enumerated(fields, "ImageBoxScrollDirection", required: false),
            smallScrollType: enumerated(fields, "ImageBoxSmallScrollType", required: false),
            smallScrollAmount: fields.int("ImageBoxSmallScrollAmount"),
            largeScrollType: enumerated(fields, "ImageBoxLargeScrollType", required: false),
            largeScrollAmount: fields.int("ImageBoxLargeScrollAmount"),
            overlapPriority: fields.int("ImageBoxOverlapPriority"),
            playbackSequencing: fields.int("PreferredPlaybackSequencing"),
            frameRate: fields.int("RecommendedDisplayFrameRate"),
            cineRelativeToRealTime: fields.double("CineRelativeToRealTime"))
        if box.layoutType == "TILED" {
            if box.tileColumns == nil { issues.append(.missing("ImageBoxTileHorizontalDimension", in: fields.context)) }
            if box.tileRows == nil { issues.append(.missing("ImageBoxTileVerticalDimension", in: fields.context)) }
        }
        return box
    }

    func displaySet(_ fields: HangingFields) -> DICOMHangingProtocol.DisplaySet {
        let filters = fields.items("FilterOperationsSequence").map { item in
            let item = fields.nested(item, "FilterOperationsSequence")
            let filter = DICOMHangingProtocol.FilterOperation(
                selector: selector(item), category: item.text("FilterByCategory"),
                presence: enumerated(item, "FilterByAttributePresence", required: false),
                filterOperator: enumerated(item, "FilterByOperator", required: false),
                usage: enumerated(item, "ImageSetSelectorUsageFlag", required: false))
            if filter.selector.attribute == nil && filter.category == nil {
                issues.append(.missing("SelectorAttribute", in: item.context))
            }
            return filter
        }
        let sorts = fields.items("SortingOperationsSequence").map { item in
            let item = fields.nested(item, "SortingOperationsSequence")
            let sort = DICOMHangingProtocol.SortingOperation(
                selector: selector(item), category: item.text("SortByCategory"),
                direction: enumerated(item, "SortingDirection", required: true) ?? .increasing)
            if sort.selector.attribute == nil && sort.category == nil {
                issues.append(.missing("SortByCategory", in: item.context))
            }
            return sort
        }
        let reformatting = fields.text("ReformattingOperationType").map { type in
            DICOMHangingProtocol.Reformatting(
                type: type, thickness: fields.double("ReformattingThickness"), interval: fields.double("ReformattingInterval"),
                initialViewDirection: fields.text("ReformattingOperationInitialViewDirection"),
                renderingTypes: fields.texts("ThreeDRenderingType").filter { !$0.isEmpty })
        }
        let orientation = fields.texts("DisplaySetPatientOrientation")
        return DICOMHangingProtocol.DisplaySet(
            number: requiredInt(fields, "DisplaySetNumber") ?? 0,
            label: fields.text("DisplaySetLabel"),
            presentationGroup: requiredInt(fields, "DisplaySetPresentationGroup") ?? 1,
            presentationGroupDescription: fields.text("DisplaySetPresentationGroupDescription"),
            imageSetNumber: requiredInt(fields, "ImageSetNumber") ?? 0,
            imageBoxes: items(fields, "ImageBoxesSequence", required: true).map(imageBox),
            filters: filters, sorts: sorts,
            blendingOperationType: fields.text("BlendingOperationType"),
            reformatting: reformatting,
            patientOrientation: orientation.allSatisfy(\.isEmpty) ? [] : orientation,
            horizontalJustification: enumerated(fields, "DisplaySetHorizontalJustification", required: false),
            verticalJustification: enumerated(fields, "DisplaySetVerticalJustification", required: false),
            voiType: fields.text("VOIType"),
            pseudoColorType: fields.text("PseudoColorType"),
            pseudoColorPalette: fields.items("PseudoColorPaletteInstanceReferenceSequence").first.flatMap(reference),
            showGrayscaleInverted: flag(fields, "ShowGrayscaleInverted"),
            showImageTrueSize: flag(fields, "ShowImageTrueSizeFlag"),
            showGraphicAnnotation: flag(fields, "ShowGraphicAnnotationFlag"),
            showPatientDemographics: flag(fields, "ShowPatientDemographicsFlag"),
            showAcquisitionTechniques: flag(fields, "ShowAcquisitionTechniquesFlag"))
    }
}

// MARK: - Writing

extension DICOMHangingProtocol {
    /// The protocol as a Hanging Protocol Storage instance: SOP Common and
    /// the Hanging Protocol Definition, Environment and Display Modules.
    /// Specific Character Set is ISO_IR 192 when a text is not ASCII.
    public func makeDataSet() -> DataSet {
        let writer = HangingWriter()
        let builder = writer.builder
        if texts.contains(where: { $0.unicodeScalars.contains { $0.value > 0x7F } }) {
            builder.set("SpecificCharacterSet", "ISO_IR 192")
        }
        builder.set("SOPClassUID", Self.sopClassUID)
        builder.set("SOPInstanceUID", sopInstanceUID)
        // Definition.
        builder.set("HangingProtocolName", name)
        builder.set("HangingProtocolDescription", protocolDescription)
        builder.set("HangingProtocolLevel", level.rawValue)
        builder.set("HangingProtocolCreator", creator)
        builder.set("HangingProtocolCreationDateTime", creationDateTime)
        builder.sequence("HangingProtocolDefinitionSequence", items: definitions.map { definition in
            { item in writer.write(definition, in: item) }
        })
        writer.int("NumberOfPriorsReferenced", numberOfPriorsReferenced)
        builder.sequence("ImageSetsSequence", items: imageSets.map { set in
            { item in writer.write(set, in: item) }
        })
        writer.codes("HangingProtocolUserIdentificationCodeSequence", userIdentificationCodes)
        writer.text("HangingProtocolUserGroupName", userGroupName)
        if !sourceProtocols.isEmpty {
            builder.sequence("SourceHangingProtocolSequence", items: sourceProtocols.map { reference in
                { item in writer.write(reference, in: item) }
            })
        }
        // Environment.
        if let numberOfScreens { writer.int("NumberOfScreens", numberOfScreens) } else { builder.set("NumberOfScreens", Data()) }
        builder.sequence("NominalScreenDefinitionSequence", items: screens.map { screen in
            { item in writer.write(screen, in: item) }
        })
        // Display.
        builder.sequence("DisplaySetsSequence", items: displaySets.map { set in
            { item in writer.write(set, in: item) }
        })
        builder.set("PartialDataDisplayHandling", partialDataDisplayHandling?.rawValue ?? "")
        if !synchronizedScrolling.isEmpty {
            builder.sequence("SynchronizedScrollingSequence", items: synchronizedScrolling.map { group in
                { item in writer.ints("DisplaySetScrollingGroup", group, in: item) }
            })
        }
        if !navigationIndicators.isEmpty {
            builder.sequence("NavigationIndicatorSequence", items: navigationIndicators.map { indicator in
                { item in
                    writer.int("NavigationDisplaySet", indicator.navigationDisplaySet, in: item)
                    writer.ints("ReferenceDisplaySets", indicator.referenceDisplaySets, in: item)
                }
            })
        }
        return builder.finish()
    }

    /// Writes the protocol as a Part 10 file.
    /// - Parameter url: the file to write.
    public func write(to url: URL) throws {
        try makeDataSet().writePart10(to: url)
    }

    /// The free texts of the protocol, for its character set.
    private var texts: [String] {
        func codeTexts(_ codes: [DICOMCode]) -> [String] { codes.map(\.meaning) }
        var texts = [name, protocolDescription, creator, userGroupName ?? ""] + codeTexts(userIdentificationCodes)
        for definition in definitions {
            texts += codeTexts(definition.procedures + definition.reasons + definition.anatomicRegionModifiers)
            texts += codeTexts(definition.anatomicRegion.map { [$0] } ?? [])
        }
        for set in imageSets {
            texts += set.timeBasedSets.compactMap(\.label)
            for selector in set.selectors { texts += Self.texts(of: selector.selector) }
        }
        for set in displaySets {
            texts += [set.label, set.presentationGroupDescription].compactMap { $0 }
            texts += set.filters.flatMap { Self.texts(of: $0.selector) } + set.sorts.flatMap { Self.texts(of: $0.selector) }
        }
        return texts
    }

    private static func texts(of selector: Selector) -> [String] {
        switch selector.values {
        case .texts(let values): values
        case .codes(let codes): codes.map(\.meaning)
        default: []
        }
    }
}

/// Writes the parts of a protocol in a builder.
private final class HangingWriter {
    let builder = DICOMDataSetBuilder()

    func text(_ keyword: String, _ value: String?, in item: DataItem? = nil) {
        if let value { builder.set(keyword, value, in: item) }
    }

    /// An integer in a binary or Integer String attribute.
    func int(_ keyword: String, _ value: Int?, in item: DataItem? = nil) {
        if let value { builder.set(keyword, String(value), in: item) }
    }

    func ints(_ keyword: String, _ values: [Int], in item: DataItem? = nil) {
        if !values.isEmpty { builder.set(keyword, values.map(String.init).joined(separator: "\\"), in: item) }
    }

    /// Doubles in an FD or FL attribute, as text that parses back to the same values.
    func reals(_ keyword: String, _ values: [Double], in item: DataItem? = nil) {
        if !values.isEmpty { builder.set(keyword, values.map { String($0) }.joined(separator: "\\"), in: item) }
    }

    func tags(_ keyword: String, _ tags: [UInt32], in item: DataItem? = nil) {
        guard !tags.isEmpty else { return }
        builder.set(keyword, tags.map { DataTag(withGroup: String(format: "%04X", $0 >> 16), element: String(format: "%04X", $0 & 0xFFFF)) },
                    vr: .AT, in: item)
    }

    func flag(_ keyword: String, _ value: Bool?, in item: DataItem) {
        if let value { builder.set(keyword, value ? "YES" : "NO", in: item) }
    }

    func code(_ code: DICOMCode, in item: DataItem) {
        builder.set(code.value.count > 16 ? "LongCodeValue" : "CodeValue", code.value, in: item)
        builder.set("CodingSchemeDesignator", code.scheme, in: item)
        if let version = code.schemeVersion { builder.set("CodingSchemeVersion", version, in: item) }
        builder.set("CodeMeaning", code.meaning, in: item)
    }

    /// A Code Sequence, empty without codes.
    func codes(_ keyword: String, _ codes: [DICOMCode], in parent: DataItem? = nil) {
        builder.sequence(keyword, in: parent, items: codes.map { code in { item in self.code(code, in: item) } })
    }

    func write(_ reference: DICOMHangingProtocol.InstanceReference, in item: DataItem) {
        builder.set("ReferencedSOPClassUID", reference.sopClassUID, in: item)
        builder.set("ReferencedSOPInstanceUID", reference.sopInstanceUID, in: item)
    }

    func write(_ definition: DICOMHangingProtocol.Definition, in item: DataItem) {
        text("Modality", definition.modality, in: item)
        if let region = definition.anatomicRegion {
            builder.sequence("AnatomicRegionSequence", in: item, items: [{ regionItem in
                self.code(region, in: regionItem)
                if !definition.anatomicRegionModifiers.isEmpty {
                    self.codes("AnatomicRegionModifierSequence", definition.anatomicRegionModifiers, in: regionItem)
                }
            }])
            builder.set("Laterality", definition.laterality ?? "", in: item)
        } else {
            text("Laterality", definition.laterality, in: item)
        }
        codes("ProcedureCodeSequence", definition.procedures, in: item)
        codes("ReasonForRequestedProcedureCodeSequence", definition.reasons, in: item)
    }

    /// A selector with its Selector Attribute VR (0072,0050) and the Selector Attribute Value Macro
    /// (PS3.3 Table C.23.4-2), as in the Items of Image Set Selector Sequence and Filter Operations
    /// Sequence.
    func write(_ selector: DICOMHangingProtocol.Selector, in item: DataItem) {
        writeAttribute(of: selector, in: item)
        text("SelectorAttributeVR", selector.vr, in: item)
        guard let vr = selector.vr, let values = selector.values else { return }
        let keyword = "Selector\(vr)Value"
        switch values {
        case .texts(let texts): builder.set(keyword, texts, in: item)
        case .integers(let numbers): ints(keyword, numbers, in: item)
        case .reals(let numbers): reals(keyword, numbers, in: item)
        case .tags(let values): tags("SelectorATValue", values, in: item)
        case .codes(let values): codes("SelectorCodeSequenceValue", values, in: item)
        }
    }

    /// Selector Attribute (0072,0026), the Selector Attribute Context Macro (PS3.3 Table C.23.4-1) and
    /// Selector Value Number (0072,0028): all that an Item of Sorting Operations Sequence holds of a
    /// selector. It has no Selector Attribute VR and no value (PS3.3 Table C.23.3-1).
    func writeAttribute(of selector: DICOMHangingProtocol.Selector, in item: DataItem) {
        tags("SelectorAttribute", selector.attribute.map { [$0] } ?? [], in: item)
        tags("SelectorSequencePointer", selector.sequencePointers, in: item)
        if !selector.sequencePointerPrivateCreators.isEmpty {
            builder.set("SelectorSequencePointerPrivateCreator", selector.sequencePointerPrivateCreators, in: item)
        }
        tags("FunctionalGroupPointer", selector.functionalGroupPointer.map { [$0] } ?? [], in: item)
        text("FunctionalGroupPrivateCreator", selector.functionalGroupPrivateCreator, in: item)
        text("SelectorAttributePrivateCreator", selector.privateCreator, in: item)
        int("SelectorValueNumber", selector.valueNumber, in: item)
    }

    func write(_ set: DICOMHangingProtocol.ImageSet, in item: DataItem) {
        builder.sequence("ImageSetSelectorSequence", in: item, items: set.selectors.map { selector in
            { selectorItem in
                self.builder.set("ImageSetSelectorUsageFlag", selector.usage.rawValue, in: selectorItem)
                self.write(selector.selector, in: selectorItem)
            }
        })
        builder.sequence("TimeBasedImageSetsSequence", in: item, items: set.timeBasedSets.map { timeBased in
            { setItem in
                self.int("ImageSetNumber", timeBased.number, in: setItem)
                switch timeBased.selection {
                case .relativeTime(let start, let end, let units)?:
                    self.builder.set("ImageSetSelectorCategory", "RELATIVE_TIME", in: setItem)
                    self.ints("RelativeTime", [start, end], in: setItem)
                    self.builder.set("RelativeTimeUnits", units.rawValue, in: setItem)
                case .abstractPrior(let start, let end)?:
                    self.builder.set("ImageSetSelectorCategory", "ABSTRACT_PRIOR", in: setItem)
                    self.ints("AbstractPriorValue", [start, end], in: setItem)
                case .abstractPriorCode(let code)?:
                    self.builder.set("ImageSetSelectorCategory", "ABSTRACT_PRIOR", in: setItem)
                    self.codes("AbstractPriorCodeSequence", [code], in: setItem)
                case nil:
                    break
                }
                self.text("ImageSetLabel", timeBased.label, in: setItem)
            }
        })
    }

    func write(_ screen: DICOMHangingProtocol.Screen, in item: DataItem) {
        int("NumberOfVerticalPixels", screen.verticalPixels, in: item)
        int("NumberOfHorizontalPixels", screen.horizontalPixels, in: item)
        reals("DisplayEnvironmentSpatialPosition", screen.position.values, in: item)
        int("ScreenMinimumGrayscaleBitDepth", screen.grayscaleBitDepth, in: item)
        int("ScreenMinimumColorBitDepth", screen.colorBitDepth, in: item)
        int("ApplicationMaximumRepaintTime", screen.maximumRepaintTime, in: item)
    }

    func write(_ box: DICOMHangingProtocol.ImageBox, in item: DataItem) {
        int("ImageBoxNumber", box.number, in: item)
        reals("DisplayEnvironmentSpatialPosition", box.position.values, in: item)
        builder.set("ImageBoxLayoutType", box.layoutType, in: item)
        int("ImageBoxTileHorizontalDimension", box.tileColumns, in: item)
        int("ImageBoxTileVerticalDimension", box.tileRows, in: item)
        text("ImageBoxScrollDirection", box.scrollDirection?.rawValue, in: item)
        // Type 2C: present, empty when unknown, for a tiled box of several tiles.
        let scrolls = box.layoutType == "TILED" && max(box.tileColumns ?? 1, box.tileRows ?? 1) > 1
        text("ImageBoxSmallScrollType", box.smallScrollType?.rawValue ?? (scrolls ? "" : nil), in: item)
        int("ImageBoxSmallScrollAmount", box.smallScrollAmount, in: item)
        text("ImageBoxLargeScrollType", box.largeScrollType?.rawValue ?? (scrolls ? "" : nil), in: item)
        int("ImageBoxLargeScrollAmount", box.largeScrollAmount, in: item)
        int("ImageBoxOverlapPriority", box.overlapPriority, in: item)
        int("PreferredPlaybackSequencing", box.playbackSequencing, in: item)
        int("RecommendedDisplayFrameRate", box.frameRate, in: item)
        reals("CineRelativeToRealTime", box.cineRelativeToRealTime.map { [$0] } ?? [], in: item)
    }

    func write(_ set: DICOMHangingProtocol.DisplaySet, in item: DataItem) {
        int("DisplaySetNumber", set.number, in: item)
        text("DisplaySetLabel", set.label, in: item)
        int("DisplaySetPresentationGroup", set.presentationGroup, in: item)
        text("DisplaySetPresentationGroupDescription", set.presentationGroupDescription, in: item)
        int("ImageSetNumber", set.imageSetNumber, in: item)
        builder.sequence("ImageBoxesSequence", in: item, items: set.imageBoxes.map { box in
            { boxItem in self.write(box, in: boxItem) }
        })
        builder.sequence("FilterOperationsSequence", in: item, items: set.filters.map { filter in
            { filterItem in
                self.write(filter.selector, in: filterItem)
                self.text("FilterByCategory", filter.category, in: filterItem)
                self.text("FilterByAttributePresence", filter.presence?.rawValue, in: filterItem)
                self.text("FilterByOperator", filter.filterOperator?.rawValue, in: filterItem)
                self.text("ImageSetSelectorUsageFlag", filter.usage?.rawValue, in: filterItem)
            }
        })
        builder.sequence("SortingOperationsSequence", in: item, items: set.sorts.map { sort in
            { sortItem in
                self.writeAttribute(of: sort.selector, in: sortItem)
                self.text("SortByCategory", sort.category, in: sortItem)
                self.builder.set("SortingDirection", sort.direction.rawValue, in: sortItem)
            }
        })
        text("BlendingOperationType", set.blendingOperationType, in: item)
        if let reformatting = set.reformatting {
            builder.set("ReformattingOperationType", reformatting.type, in: item)
            reals("ReformattingThickness", reformatting.thickness.map { [$0] } ?? [], in: item)
            reals("ReformattingInterval", reformatting.interval.map { [$0] } ?? [], in: item)
            text("ReformattingOperationInitialViewDirection", reformatting.initialViewDirection, in: item)
            if !reformatting.renderingTypes.isEmpty { builder.set("ThreeDRenderingType", reformatting.renderingTypes, in: item) }
        }
        if !set.patientOrientation.isEmpty { builder.set("DisplaySetPatientOrientation", set.patientOrientation, in: item) }
        text("DisplaySetHorizontalJustification", set.horizontalJustification?.rawValue, in: item)
        text("DisplaySetVerticalJustification", set.verticalJustification?.rawValue, in: item)
        text("VOIType", set.voiType, in: item)
        text("PseudoColorType", set.pseudoColorType, in: item)
        if let palette = set.pseudoColorPalette {
            builder.sequence("PseudoColorPaletteInstanceReferenceSequence", in: item, items: [{ self.write(palette, in: $0) }])
        }
        flag("ShowGrayscaleInverted", set.showGrayscaleInverted, in: item)
        flag("ShowImageTrueSizeFlag", set.showImageTrueSize, in: item)
        flag("ShowGraphicAnnotationFlag", set.showGraphicAnnotation, in: item)
        flag("ShowPatientDemographicsFlag", set.showPatientDemographics, in: item)
        flag("ShowAcquisitionTechniquesFlag", set.showAcquisitionTechniques, in: item)
    }
}
