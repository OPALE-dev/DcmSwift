//
//  DICOMStructuredDisplay.swift
//  DcmSwift
//
//  The Basic Structured Display IOD (PS3.3 A.33.5): the screen of a
//  display, its image boxes, the images and frames each shows with the
//  presentation states applied to them, the boxes that move together, and
//  text annotations. Its modules are Structured Display (C.11.16),
//  Structured Display Image Box (C.11.17), Structured Display Annotation
//  (C.11.18) and Common Instance Reference (C.12.2). Read tolerantly: what
//  deviates is kept as far as possible and reported in `issues`.
//

import Foundation

/// A Structured Display instance (PS3.3 A.33.5), read or to write.
public struct DICOMStructuredDisplay: Sendable, Equatable {
    public static let sopClassUID = "1.2.840.10008.5.1.4.1.1.131"

    /// Display Environment Spatial Position (0072,0108), from (0, 0) at the lower left to (1, 1) at the upper right.
    public typealias Area = DICOMHangingProtocol.Area
    /// An Item of Nominal Screen Definition Sequence (0072,0102).
    public typealias Screen = DICOMHangingProtocol.Screen
    public typealias HorizontalJustification = DICOMHangingProtocol.HorizontalJustification
    public typealias VerticalJustification = DICOMHangingProtocol.VerticalJustification

    /// An instance referenced, with its series and study when the Common Instance Reference Module gives them.
    public struct InstanceReference: Sendable, Equatable {
        public var sopClassUID: String
        public var sopInstanceUID: String
        public var seriesInstanceUID: String?
        public var studyInstanceUID: String?

        public init(sopClassUID: String, sopInstanceUID: String, seriesInstanceUID: String? = nil, studyInstanceUID: String? = nil) {
            self.sopClassUID = sopClassUID
            self.sopInstanceUID = sopInstanceUID
            self.seriesInstanceUID = seriesInstanceUID
            self.studyInstanceUID = studyInstanceUID
        }
    }

    /// An Item of Referenced Image Sequence (0008,1140): an image, the frames shown (from 1, empty
    /// for all), and the presentation states applied to it (0008,9237).
    public struct ImageReference: Sendable, Equatable {
        public var image: InstanceReference
        public var frames: [Int]
        public var presentationStates: [InstanceReference]

        public init(image: InstanceReference, frames: [Int] = [], presentationStates: [InstanceReference] = []) {
            self.image = image
            self.frames = frames
            self.presentationStates = presentationStates
        }
    }

    /// Image Box Layout Type (0072,0304) defined terms (C.11.17.1.1).
    public static let layoutTypes = ["TILED", "STACK", "CINE", "VOLUME_VIEW", "VOLUME_CINE", "SINGLE"]
    /// Type of Synchronization (0072,0434) defined terms (C.11.17.1.2).
    public static let synchronizationTypes = ["FRAME", "POSITION", "TIME", "PHASE"]

    /// An Item of Structured Display Image Box Sequence (0072,0422).
    public struct ImageBox: Sendable, Equatable {
        public var number: Int
        public var position: Area
        /// Image Box Layout Type (0072,0304): TILED, STACK, CINE, VOLUME_VIEW, VOLUME_CINE or SINGLE.
        public var layoutType: String
        public var tileColumns: Int?
        public var tileRows: Int?
        public var overlapPriority: Int?
        public var horizontalJustification: HorizontalJustification?
        public var verticalJustification: VerticalJustification?
        /// For CINE: Preferred Playback Sequencing (0018,1244), 0 looping, 1 sweeping, 2 stop.
        public var playbackSequencing: Int?
        public var frameRate: Int?
        public var cineRelativeToRealTime: Double?
        /// Initial Cine Run State (0018,0042): STOPPED or RUNNING.
        public var initialCineRunState: String?
        public var startTrim: Int?
        public var stopTrim: Int?
        /// Referenced First Frame Sequence (0072,0427): the frame a STACK shows first.
        public var firstFrame: ImageReference?
        /// Referenced Image Sequence (0008,1140).
        public var images: [ImageReference]
        /// Referenced Presentation State Sequence (0008,9237) of the box: states that name their images.
        public var presentationStates: [InstanceReference]
        /// Referenced Instance Sequence (0008,114A): non-image objects.
        public var instances: [InstanceReference]
        /// Referenced Stereometric Instance Sequence (0008,1134).
        public var stereometricInstances: [InstanceReference]

        public init(number: Int, position: Area = .whole, layoutType: String = "STACK", tileColumns: Int? = nil, tileRows: Int? = nil,
                    overlapPriority: Int? = nil, horizontalJustification: HorizontalJustification? = nil,
                    verticalJustification: VerticalJustification? = nil, playbackSequencing: Int? = nil, frameRate: Int? = nil,
                    cineRelativeToRealTime: Double? = nil, initialCineRunState: String? = nil, startTrim: Int? = nil,
                    stopTrim: Int? = nil, firstFrame: ImageReference? = nil, images: [ImageReference] = [],
                    presentationStates: [InstanceReference] = [], instances: [InstanceReference] = [],
                    stereometricInstances: [InstanceReference] = []) {
            self.number = number
            self.position = position
            self.layoutType = layoutType
            self.tileColumns = tileColumns
            self.tileRows = tileRows
            self.overlapPriority = overlapPriority
            self.horizontalJustification = horizontalJustification
            self.verticalJustification = verticalJustification
            self.playbackSequencing = playbackSequencing
            self.frameRate = frameRate
            self.cineRelativeToRealTime = cineRelativeToRealTime
            self.initialCineRunState = initialCineRunState
            self.startTrim = startTrim
            self.stopTrim = stopTrim
            self.firstFrame = firstFrame
            self.images = images
            self.presentationStates = presentationStates
            self.instances = instances
            self.stereometricInstances = stereometricInstances
        }

        /// Every instance the box references, its first frame and presentation states included.
        public var references: [InstanceReference] {
            var found: [InstanceReference] = []
            if let firstFrame { found.append(firstFrame.image) }
            for image in images { found += [image.image] + image.presentationStates }
            found += presentationStates
            found += instances
            return found + stereometricInstances
        }
    }

    /// An Item of Image Box Synchronization Sequence (0072,0430): boxes whose frames are linked.
    public struct Synchronization: Sendable, Equatable {
        /// Synchronized Image Box List (0072,0432): two Image Box Numbers or more.
        public var boxes: [Int]
        /// Type of Synchronization (0072,0434): FRAME, POSITION, TIME or PHASE.
        public var type: String

        public init(boxes: [Int], type: String) {
            self.boxes = boxes
            self.type = type
        }
    }

    /// Bounding Box Text Horizontal Justification (0070,0012).
    public enum TextJustification: String, Sendable, CaseIterable {
        case left = "LEFT", right = "RIGHT", center = "CENTER"
    }

    /// An Item of Structured Display Text Box Sequence (0072,0424).
    public struct TextBox: Sendable, Equatable {
        public var text: String
        public var position: Area
        public var justification: TextJustification
        /// Graphic Layer Recommended Display CIELab Value (0070,0401).
        public var color: DICOMCIELab?

        public init(text: String, position: Area, justification: TextJustification = .left, color: DICOMCIELab? = nil) {
            self.text = text
            self.position = position
            self.justification = justification
            self.color = color
        }
    }

    /// A deviation found while reading; what can be read is kept.
    public enum Issue: Sendable, Equatable, CustomStringConvertible {
        /// The SOP Class is not Basic Structured Display Storage, though the content is a structured display.
        case otherSOPClass(String)
        /// A required attribute is absent or empty, by keyword, where it lacks.
        case missing(String, in: String)
        /// An attribute holds a value outside its enumerated values or of the wrong form.
        case invalid(String, value: String, in: String)
        /// Two image boxes have one number.
        case duplicateImageBox(Int)
        /// A synchronization names an image box that is not defined.
        case unknownImageBox(Int)
        /// An image box references no image, presentation state nor instance.
        case emptyImageBox(Int)
        /// An instance referenced is not listed in the Common Instance Reference Module.
        case unlistedReference(String)

        public var description: String {
            func place(_ context: String) -> String { context.isEmpty ? "" : " in \(context)" }
            switch self {
            case .otherSOPClass(let uid): return "SOP Class \(uid) is not Basic Structured Display Storage"
            case .missing(let keyword, let context): return "\(keyword) is missing\(place(context))"
            case .invalid(let keyword, let value, let context): return "\(keyword) has the invalid value \"\(value)\"\(place(context))"
            case .duplicateImageBox(let number): return "image box \(number) is defined twice"
            case .unknownImageBox(let number): return "image box \(number) is synchronized but not defined"
            case .emptyImageBox(let number): return "image box \(number) references nothing"
            case .unlistedReference(let uid): return "\(uid) is referenced but not listed in Referenced Series Sequence"
            }
        }
    }

    public var sopInstanceUID: String
    /// The study and the series of the instance: those of `context` and a new series when written, unless given.
    public var studyInstanceUID: String?
    public var seriesInstanceUID: String
    public var seriesNumber: Int?
    public var seriesDescription: String?
    public var manufacturer: String?

    // MARK: Content Identification (10-12)

    public var instanceNumber: Int
    /// Content Label (0070,0080), a CS: upper case, digits, space and underscore.
    public var contentLabel: String
    public var contentDescription: String?
    public var contentCreatorName: String?

    // MARK: Structured Display (C.11.16)

    public var creationDate: String
    public var creationTime: String
    public var numberOfScreens: Int
    public var screens: [Screen]
    public var backgroundColor: DICOMCIELab?
    public var emptyImageBoxColor: DICOMCIELab?
    /// The Hanging Protocol the display was made from, when it was.
    public var hangingProtocolName: String?
    public var hangingProtocolCreator: String?

    // MARK: Image boxes (C.11.17) and annotation (C.11.18)

    public var imageBoxes: [ImageBox]
    public var synchronizations: [Synchronization]
    public var textBoxes: [TextBox]

    /// Deviations found while reading; empty for a display made in code.
    public var issues: [Issue]

    /// A new display of one screen, to complete with its boxes before it is written.
    public init(label: String = "DISPLAY", description: String? = nil, creator: String? = nil,
                screen: Screen = Screen(verticalPixels: 1080, horizontalPixels: 1920, colorBitDepth: 8),
                date: Date = Date(), sopInstanceUID: String? = nil, seriesInstanceUID: String? = nil) {
        self.sopInstanceUID = sopInstanceUID ?? DICOMDataSetBuilder.newUID()
        self.seriesInstanceUID = seriesInstanceUID ?? DICOMDataSetBuilder.newUID()
        studyInstanceUID = nil
        seriesNumber = nil
        seriesDescription = nil
        manufacturer = nil
        instanceNumber = 1
        contentLabel = label
        contentDescription = description
        contentCreatorName = creator
        (creationDate, creationTime) = DICOMDataSetBuilder.dateAndTime(date)
        numberOfScreens = 1
        screens = [screen]
        backgroundColor = nil
        emptyImageBoxColor = nil
        hangingProtocolName = nil
        hangingProtocolCreator = nil
        imageBoxes = []
        synchronizations = []
        textBoxes = []
        issues = []
    }

    /// Whether a Data Set is a Structured Display by its SOP Class.
    /// - Parameter dataSet: the Data Set.
    public static func isStructuredDisplay(_ dataSet: DataSet) -> Bool {
        dataSet.string(forTag: "SOPClassUID")?.trimmingCharacters(in: CharacterSet(charactersIn: " \0")) == sopClassUID
    }

    /// Every instance the display references, once each, in the order of its boxes.
    public var references: [InstanceReference] {
        var seen = Set<String>()
        return imageBoxes.flatMap(\.references).filter { seen.insert($0.sopInstanceUID).inserted }
    }
}

// MARK: - Reading

extension DICOMStructuredDisplay {
    /// Reads a Structured Display; nil unless the Data Set is one by its SOP Class or holds a Structured
    /// Display Image Box Sequence. Deviations are reported in `issues`.
    /// - Parameter dataSet: the Data Set of the instance.
    public init?(dataSet: DataSet) {
        let top = HangingFields(dataSet.datasetElements, context: "")
        let sopClass = top.text("SOPClassUID") ?? ""
        guard sopClass == Self.sopClassUID || top.has("StructuredDisplayImageBoxSequence") else { return nil }
        let reader = StructuredDisplayReader()
        if sopClass != Self.sopClassUID { reader.issues.append(.otherSOPClass(sopClass)) }

        sopInstanceUID = reader.required(top, "SOPInstanceUID") ?? ""
        studyInstanceUID = top.text("StudyInstanceUID")
        seriesInstanceUID = reader.required(top, "SeriesInstanceUID") ?? ""
        seriesNumber = top.int("SeriesNumber")
        seriesDescription = top.text("SeriesDescription")
        manufacturer = top.text("Manufacturer")
        if let modality = top.text("Modality"), modality != "PR" { reader.issues.append(.invalid("Modality", value: modality, in: "")) }

        instanceNumber = reader.requiredInt(top, "InstanceNumber") ?? 0
        contentLabel = reader.required(top, "ContentLabel") ?? ""
        contentDescription = top.text("ContentDescription")
        contentCreatorName = top.text("ContentCreatorName")

        creationDate = reader.required(top, "PresentationCreationDate") ?? ""
        creationTime = reader.required(top, "PresentationCreationTime") ?? ""
        numberOfScreens = reader.requiredInt(top, "NumberOfScreens") ?? 1
        screens = reader.items(top, "NominalScreenDefinitionSequence").map(reader.screen)
        backgroundColor = DICOMCIELab(scaled: top.ints("StructuredDisplayBackgroundCIELabValue"))
        emptyImageBoxColor = DICOMCIELab(scaled: top.ints("EmptyImageBoxCIELabValue"))
        hangingProtocolName = top.text("HangingProtocolName")
        hangingProtocolCreator = top.text("HangingProtocolCreator")

        // Where each instance referenced is, by the Common Instance Reference Module.
        var listed: [String: (series: String, study: String?)] = [:]
        func list(_ fields: HangingFields, study: String?) {
            for series in fields.items("ReferencedSeriesSequence") {
                let item = HangingFields(series.elements, context: "")
                guard let uid = item.text("SeriesInstanceUID") else { continue }
                for instance in item.items("ReferencedInstanceSequence") {
                    if let sop = HangingFields(instance.elements, context: "").text("ReferencedSOPInstanceUID") { listed[sop] = (uid, study) }
                }
            }
        }
        list(top, study: studyInstanceUID)
        for study in top.items("StudiesContainingOtherReferencedInstancesSequence") {
            let item = HangingFields(study.elements, context: "")
            list(item, study: item.text("StudyInstanceUID"))
        }
        reader.listed = listed

        imageBoxes = reader.items(top, "StructuredDisplayImageBoxSequence", required: true).map(reader.imageBox)
        synchronizations = top.items("ImageBoxSynchronizationSequence").map { item in
            let fields = top.nested(item, "ImageBoxSynchronizationSequence")
            let boxes = fields.ints("SynchronizedImageBoxList")
            if boxes.isEmpty {
                reader.issues.append(.missing("SynchronizedImageBoxList", in: fields.context))
            } else if boxes.count < 2 {
                reader.issues.append(.invalid("SynchronizedImageBoxList", value: boxes.map(String.init).joined(separator: "\\"), in: fields.context))
            }
            let type = reader.required(fields, "TypeOfSynchronization") ?? ""
            return Synchronization(boxes: boxes, type: type)
        }
        textBoxes = top.items("StructuredDisplayTextBoxSequence").map { item in
            let fields = top.nested(item, "StructuredDisplayTextBoxSequence")
            return TextBox(text: reader.required(fields, "UnformattedTextValue") ?? "", position: reader.area(fields),
                           justification: reader.enumerated(fields, "BoundingBoxTextHorizontalJustification", required: true) ?? .left,
                           color: DICOMCIELab(scaled: fields.ints("GraphicLayerRecommendedDisplayCIELabValue")))
        }

        // References between the parts.
        var numbers = Set<Int>()
        for box in imageBoxes where !numbers.insert(box.number).inserted { reader.issues.append(.duplicateImageBox(box.number)) }
        var unknown: [Int] = []
        for number in synchronizations.flatMap(\.boxes) where !numbers.contains(number) && !unknown.contains(number) {
            unknown.append(number)
        }
        reader.issues += unknown.map(Issue.unknownImageBox)
        for box in imageBoxes where box.images.isEmpty && box.presentationStates.isEmpty && box.instances.isEmpty
            && box.stereometricInstances.isEmpty {
            reader.issues.append(.emptyImageBox(box.number))
        }
        var reported = Set<String>()
        for reference in imageBoxes.flatMap(\.references) where reference.seriesInstanceUID == nil {
            if reported.insert(reference.sopInstanceUID).inserted { reader.issues.append(.unlistedReference(reference.sopInstanceUID)) }
        }
        issues = reader.issues
    }
}

/// Reads the parts of a structured display, collecting what deviates.
private final class StructuredDisplayReader {
    var issues: [DICOMStructuredDisplay.Issue] = []
    /// The series and the study of each instance listed in the Common Instance Reference Module.
    var listed: [String: (series: String, study: String?)] = [:]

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

    func items(_ fields: HangingFields, _ keyword: String, required: Bool = true) -> [HangingFields] {
        let items = fields.items(keyword)
        if items.isEmpty && required { issues.append(.missing(keyword, in: fields.context)) }
        return items.map { fields.nested($0, keyword) }
    }

    func area(_ fields: HangingFields) -> DICOMStructuredDisplay.Area {
        let values = fields.numbers("DisplayEnvironmentSpatialPosition")
        guard values.count == 4, values.allSatisfy({ (0...1).contains($0) }) else {
            if values.isEmpty { issues.append(.missing("DisplayEnvironmentSpatialPosition", in: fields.context)) } else {
                issues.append(.invalid("DisplayEnvironmentSpatialPosition",
                                       value: values.map { String($0) }.joined(separator: "\\"), in: fields.context))
            }
            guard values.count == 4 else { return .whole }
            let clamped = values.map { min(max($0, 0), 1) }
            return DICOMStructuredDisplay.Area(left: clamped[0], top: clamped[1], right: clamped[2], bottom: clamped[3])
        }
        return DICOMStructuredDisplay.Area(left: values[0], top: values[1], right: values[2], bottom: values[3])
    }

    func screen(_ fields: HangingFields) -> DICOMStructuredDisplay.Screen {
        let screen = DICOMStructuredDisplay.Screen(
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

    /// The SOP Instance Reference Macro of an Item, its series and study from the Common Instance Reference.
    func reference(_ fields: HangingFields) -> DICOMStructuredDisplay.InstanceReference? {
        guard let instance = required(fields, "ReferencedSOPInstanceUID") else { return nil }
        let sopClass = required(fields, "ReferencedSOPClassUID") ?? ""
        let place = listed[instance]
        return DICOMStructuredDisplay.InstanceReference(sopClassUID: sopClass, sopInstanceUID: instance,
                                                        seriesInstanceUID: place?.series, studyInstanceUID: place?.study)
    }

    func references(_ fields: HangingFields, _ keyword: String) -> [DICOMStructuredDisplay.InstanceReference] {
        items(fields, keyword, required: false).compactMap(reference)
    }

    /// The Image SOP Instance Reference Macro of an Item, and the states of its image.
    func image(_ fields: HangingFields) -> DICOMStructuredDisplay.ImageReference? {
        guard let image = reference(fields) else { return nil }
        let frames = fields.ints("ReferencedFrameNumber")
        for frame in frames where frame < 1 { issues.append(.invalid("ReferencedFrameNumber", value: String(frame), in: fields.context)) }
        return DICOMStructuredDisplay.ImageReference(image: image, frames: frames.filter { $0 >= 1 },
                                                     presentationStates: references(fields, "ReferencedPresentationStateSequence"))
    }

    func imageBox(_ fields: HangingFields) -> DICOMStructuredDisplay.ImageBox {
        let layoutType = required(fields, "ImageBoxLayoutType") ?? ""
        if !layoutType.isEmpty, !DICOMStructuredDisplay.layoutTypes.contains(layoutType) {
            issues.append(.invalid("ImageBoxLayoutType", value: layoutType, in: fields.context))
        }
        let box = DICOMStructuredDisplay.ImageBox(
            number: requiredInt(fields, "ImageBoxNumber") ?? 0,
            position: area(fields),
            layoutType: layoutType,
            tileColumns: fields.int("ImageBoxTileHorizontalDimension"),
            tileRows: fields.int("ImageBoxTileVerticalDimension"),
            overlapPriority: fields.int("ImageBoxOverlapPriority"),
            horizontalJustification: enumerated(fields, "DisplaySetHorizontalJustification", required: false),
            verticalJustification: enumerated(fields, "DisplaySetVerticalJustification", required: false),
            playbackSequencing: fields.int("PreferredPlaybackSequencing"),
            frameRate: fields.int("RecommendedDisplayFrameRate"),
            cineRelativeToRealTime: fields.double("CineRelativeToRealTime"),
            initialCineRunState: fields.text("InitialCineRunState"),
            startTrim: fields.int("StartTrim"),
            stopTrim: fields.int("StopTrim"),
            firstFrame: items(fields, "ReferencedFirstFrameSequence", required: false).first.flatMap(image),
            images: items(fields, "ReferencedImageSequence", required: false).compactMap(image),
            presentationStates: references(fields, "ReferencedPresentationStateSequence"),
            instances: references(fields, "ReferencedInstanceSequence"),
            stereometricInstances: references(fields, "ReferencedStereometricInstanceSequence"))
        switch layoutType {
        case "TILED":
            if box.tileColumns == nil { issues.append(.missing("ImageBoxTileHorizontalDimension", in: fields.context)) }
            if box.tileRows == nil { issues.append(.missing("ImageBoxTileVerticalDimension", in: fields.context)) }
        case "CINE":
            if box.playbackSequencing == nil { issues.append(.missing("PreferredPlaybackSequencing", in: fields.context)) }
            if box.frameRate == nil && box.cineRelativeToRealTime == nil {
                issues.append(.missing("RecommendedDisplayFrameRate", in: fields.context))
            }
            if box.initialCineRunState == nil { issues.append(.missing("InitialCineRunState", in: fields.context)) }
        default:
            break
        }
        return box
    }
}

// MARK: - Writing

extension DICOMStructuredDisplay {
    /// The display as a Basic Structured Display Storage instance: SOP Common, Patient and General Study
    /// copied from `context` (an instance of the study shown) or new, General and Presentation Series,
    /// General Equipment, the Structured Display, Image Box and Annotation Modules, and the Common
    /// Instance Reference Module listing every instance referenced by its series and study. A reference
    /// without its series is written in its box but cannot be listed there. Specific Character Set is
    /// ISO_IR 192 when a text, or a text copied from the context, is not ASCII.
    /// - Parameter context: an instance of the study the display belongs to.
    public func makeDataSet(context: DataSet? = nil) -> DataSet {
        let writer = StructuredDisplayWriter()
        let builder = writer.builder
        let dataSet = builder.dataSet
        let texts = [contentDescription, contentCreatorName, seriesDescription, hangingProtocolName, hangingProtocolCreator,
                     manufacturer].compactMap { $0 } + textBoxes.map(\.text)
        DICOMNewInstance.setCharacterSet(of: dataSet, texts: texts, context: context)
        builder.set("SOPClassUID", Self.sopClassUID)
        builder.set("SOPInstanceUID", sopInstanceUID)
        DICOMNewInstance.setPatientAndStudy(of: dataSet, context: context, day: creationDate, time: creationTime)
        if let studyInstanceUID { _ = dataSet.set(value: studyInstanceUID, forTagName: "StudyInstanceUID") }
        let study = dataSet.string(forTag: "StudyInstanceUID") ?? ""
        // General and Presentation Series, General Equipment.
        builder.set("Modality", "PR")
        builder.set("SeriesInstanceUID", seriesInstanceUID)
        builder.set("SeriesNumber", seriesNumber.map(String.init) ?? "")
        writer.text("SeriesDescription", seriesDescription)
        builder.set("Manufacturer", manufacturer ?? "")
        // Content Identification and Structured Display.
        writer.int("InstanceNumber", instanceNumber)
        builder.set("ContentLabel", contentLabel)
        builder.set("ContentDescription", contentDescription ?? "")
        builder.set("ContentCreatorName", contentCreatorName ?? "")
        builder.set("PresentationCreationDate", creationDate)
        builder.set("PresentationCreationTime", creationTime)
        writer.int("NumberOfScreens", numberOfScreens)
        builder.sequence("NominalScreenDefinitionSequence", items: screens.map { screen in
            { item in writer.write(screen, in: item) }
        })
        writer.color("StructuredDisplayBackgroundCIELabValue", backgroundColor)
        writer.color("EmptyImageBoxCIELabValue", emptyImageBoxColor)
        writer.text("HangingProtocolName", hangingProtocolName)
        writer.text("HangingProtocolCreator", hangingProtocolCreator)
        // Image boxes and their synchronization.
        builder.sequence("StructuredDisplayImageBoxSequence", items: imageBoxes.map { box in
            { item in writer.write(box, in: item) }
        })
        if !synchronizations.isEmpty {
            builder.sequence("ImageBoxSynchronizationSequence", items: synchronizations.map { synchronization in
                { item in
                    writer.ints("SynchronizedImageBoxList", synchronization.boxes, in: item)
                    builder.set("TypeOfSynchronization", synchronization.type, in: item)
                }
            })
        }
        // Annotation.
        if !textBoxes.isEmpty {
            builder.sequence("StructuredDisplayTextBoxSequence", items: textBoxes.map { box in
                { item in
                    builder.set("UnformattedTextValue", box.text, in: item)
                    writer.reals("DisplayEnvironmentSpatialPosition", box.position.values, in: item)
                    builder.set("BoundingBoxTextHorizontalJustification", box.justification.rawValue, in: item)
                    writer.color("GraphicLayerRecommendedDisplayCIELabValue", box.color, in: item)
                }
            })
        }
        writer.commonInstanceReference(references, study: study)
        return builder.finish()
    }

    /// Writes the display as a Part 10 file.
    /// - Parameters:
    ///   - url: the file to write.
    ///   - context: an instance of the study the display belongs to.
    public func write(to url: URL, context: DataSet? = nil) throws {
        try makeDataSet(context: context).writePart10(to: url)
    }
}

/// Writes the parts of a structured display in a builder.
private final class StructuredDisplayWriter {
    let builder = DICOMDataSetBuilder()

    func text(_ keyword: String, _ value: String?, in item: DataItem? = nil) {
        if let value { builder.set(keyword, value, in: item) }
    }

    func int(_ keyword: String, _ value: Int?, in item: DataItem? = nil) {
        if let value { builder.set(keyword, String(value), in: item) }
    }

    func ints(_ keyword: String, _ values: [Int], in item: DataItem? = nil) {
        if !values.isEmpty { builder.set(keyword, values.map(String.init).joined(separator: "\\"), in: item) }
    }

    func reals(_ keyword: String, _ values: [Double], in item: DataItem? = nil) {
        if !values.isEmpty { builder.set(keyword, values.map { String($0) }.joined(separator: "\\"), in: item) }
    }

    /// A CIELab value, its three scaled values in US.
    func color(_ keyword: String, _ color: DICOMCIELab?, in item: DataItem? = nil) {
        guard let color else { return }
        let values = color.scaled.map { UInt16(min(65535, max(0, $0))) }
        builder.set(keyword, Data(values.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }), vr: .US, in: item)
    }

    func write(_ screen: DICOMStructuredDisplay.Screen, in item: DataItem) {
        int("NumberOfVerticalPixels", screen.verticalPixels, in: item)
        int("NumberOfHorizontalPixels", screen.horizontalPixels, in: item)
        reals("DisplayEnvironmentSpatialPosition", screen.position.values, in: item)
        int("ScreenMinimumGrayscaleBitDepth", screen.grayscaleBitDepth, in: item)
        int("ScreenMinimumColorBitDepth", screen.colorBitDepth, in: item)
        int("ApplicationMaximumRepaintTime", screen.maximumRepaintTime, in: item)
    }

    func write(_ reference: DICOMStructuredDisplay.InstanceReference, in item: DataItem) {
        builder.set("ReferencedSOPClassUID", reference.sopClassUID, in: item)
        builder.set("ReferencedSOPInstanceUID", reference.sopInstanceUID, in: item)
    }

    func references(_ keyword: String, _ references: [DICOMStructuredDisplay.InstanceReference], in item: DataItem) {
        guard !references.isEmpty else { return }
        builder.sequence(keyword, in: item, items: references.map { reference in { self.write(reference, in: $0) } })
    }

    func write(_ image: DICOMStructuredDisplay.ImageReference, in item: DataItem) {
        write(image.image, in: item)
        ints("ReferencedFrameNumber", image.frames, in: item)
        references("ReferencedPresentationStateSequence", image.presentationStates, in: item)
    }

    func write(_ box: DICOMStructuredDisplay.ImageBox, in item: DataItem) {
        reals("DisplayEnvironmentSpatialPosition", box.position.values, in: item)
        int("ImageBoxNumber", box.number, in: item)
        builder.set("ImageBoxLayoutType", box.layoutType, in: item)
        int("ImageBoxTileHorizontalDimension", box.tileColumns, in: item)
        int("ImageBoxTileVerticalDimension", box.tileRows, in: item)
        int("ImageBoxOverlapPriority", box.overlapPriority, in: item)
        text("DisplaySetHorizontalJustification", box.horizontalJustification?.rawValue, in: item)
        text("DisplaySetVerticalJustification", box.verticalJustification?.rawValue, in: item)
        int("PreferredPlaybackSequencing", box.playbackSequencing, in: item)
        int("RecommendedDisplayFrameRate", box.frameRate, in: item)
        reals("CineRelativeToRealTime", box.cineRelativeToRealTime.map { [$0] } ?? [], in: item)
        text("InitialCineRunState", box.initialCineRunState, in: item)
        if box.layoutType == "CINE" {
            // Type 2C: present, empty when unknown.
            builder.set("StartTrim", box.startTrim.map(String.init) ?? "", in: item)
            builder.set("StopTrim", box.stopTrim.map(String.init) ?? "", in: item)
        } else {
            int("StartTrim", box.startTrim, in: item)
            int("StopTrim", box.stopTrim, in: item)
        }
        if box.layoutType == "STACK" || box.firstFrame != nil {
            // Type 2C for a STACK: zero or one Item.
            builder.sequence("ReferencedFirstFrameSequence", in: item, items: box.firstFrame.map { first in [{ self.write(first, in: $0) }] } ?? [])
        }
        if !box.images.isEmpty || (box.presentationStates.isEmpty && box.instances.isEmpty && box.stereometricInstances.isEmpty) {
            // Type 2C: empty when the box references nothing else either.
            builder.sequence("ReferencedImageSequence", in: item, items: box.images.map { image in { self.write(image, in: $0) } })
        }
        references("ReferencedPresentationStateSequence", box.presentationStates, in: item)
        references("ReferencedInstanceSequence", box.instances, in: item)
        references("ReferencedStereometricInstanceSequence", box.stereometricInstances, in: item)
    }

    /// The Common Instance Reference Module: the instances of the study by series, those of other studies
    /// by study then series. References without their series are left out.
    func commonInstanceReference(_ references: [DICOMStructuredDisplay.InstanceReference], study: String) {
        let placed = references.filter { !($0.seriesInstanceUID ?? "").isEmpty }
        func seriesItems(_ references: [DICOMStructuredDisplay.InstanceReference]) -> [(DataItem) -> Void] {
            var order: [String] = []
            var grouped: [String: [DICOMStructuredDisplay.InstanceReference]] = [:]
            for reference in references {
                let series = reference.seriesInstanceUID ?? ""
                if grouped[series] == nil { order.append(series) }
                grouped[series, default: []].append(reference)
            }
            return order.map { series in
                { item in
                    self.builder.set("SeriesInstanceUID", series, in: item)
                    self.references("ReferencedInstanceSequence", grouped[series] ?? [], in: item)
                }
            }
        }
        let own = placed.filter { ($0.studyInstanceUID ?? study) == study }
        if !own.isEmpty { builder.sequence("ReferencedSeriesSequence", items: seriesItems(own)) }
        let others = placed.filter { ($0.studyInstanceUID ?? study) != study }
        guard !others.isEmpty else { return }
        var studies: [String] = []
        for reference in others where !studies.contains(reference.studyInstanceUID ?? "") { studies.append(reference.studyInstanceUID ?? "") }
        builder.sequence("StudiesContainingOtherReferencedInstancesSequence", items: studies.map { uid in
            { item in
                self.builder.set("StudyInstanceUID", uid, in: item)
                self.builder.sequence("ReferencedSeriesSequence", in: item,
                                      items: seriesItems(others.filter { $0.studyInstanceUID == uid }))
            }
        })
    }
}
