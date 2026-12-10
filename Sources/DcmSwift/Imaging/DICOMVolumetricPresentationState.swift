import Foundation

/// A Volumetric Presentation State (PS3.3 A.80): how a volume is shown,
/// as a planar multi-planar reconstruction (Planar MPR, grayscale or
/// compositing) or as a volume rendering (single, segmented or multiple
/// volumes).
///
/// The reader is tolerant: what it finds missing, out of its enumerated
/// values or inconsistent is reported in `issues`, and the rest is read as
/// far as it goes. The writer makes a new instance of the study of a
/// context, with the modules the IODs require (A.80.1.3, A.80.2.3).
public struct DICOMVolumetricPresentationState: Sendable, Equatable {
    /// The SOP Classes of the Volumetric Presentation States (PS3.4 B.5).
    public enum Kind: String, Sendable, CaseIterable {
        /// Planar MPR Volumetric Presentation State Storage, grayscale.
        case planarMPR = "1.2.840.10008.5.1.4.1.1.11.6"
        /// Compositing Planar MPR Volumetric Presentation State Storage.
        case compositingPlanarMPR = "1.2.840.10008.5.1.4.1.1.11.7"
        /// Volume Rendering Volumetric Presentation State Storage.
        case volumeRendering = "1.2.840.10008.5.1.4.1.1.11.9"
        /// Segmented Volume Rendering Volumetric Presentation State Storage.
        case segmentedVolumeRendering = "1.2.840.10008.5.1.4.1.1.11.10"
        /// Multiple Volume Rendering Volumetric Presentation State Storage.
        case multipleVolumeRendering = "1.2.840.10008.5.1.4.1.1.11.11"

        /// Whether the state is a Planar MPR one (A.80.1), else a volume rendering (A.80.2).
        public var isPlanarMPR: Bool { self == .planarMPR || self == .compositingPlanarMPR }
    }

    /// An instance referenced (Image SOP Instance Reference Macro, PS3.3 Table 10-3).
    public struct Reference: Sendable, Equatable {
        public var sopClassUID: String
        public var sopInstanceUID: String
        /// Referenced Frame Number (0008,1160), from 1; empty for every frame.
        public var frames: [Int]
        /// Referenced Segment Number (0062,000B); empty for every segment.
        public var segments: [Int]

        public init(sopClassUID: String, sopInstanceUID: String, frames: [Int] = [], segments: [Int] = []) {
            self.sopClassUID = sopClassUID
            self.sopInstanceUID = sopInstanceUID
            self.frames = frames
            self.segments = segments
        }
    }

    /// The instances of a series a state references (Common Instance Reference Module, C.12.2).
    public struct SeriesReference: Sendable, Equatable {
        /// The study of the series; nil for the study of the state.
        public var studyInstanceUID: String?
        public var seriesInstanceUID: String
        public var instances: [Reference]

        public init(studyInstanceUID: String? = nil, seriesInstanceUID: String, instances: [Reference]) {
            self.studyInstanceUID = studyInstanceUID
            self.seriesInstanceUID = seriesInstanceUID
            self.instances = instances
        }
    }

    /// A set of images that make one volume (Volumetric Presentation Input Set Sequence, C.11.23).
    public struct InputSet: Sendable, Equatable {
        public var uid: String
        /// Presentation Input Type (0070,1202): VOLUME.
        public var type: String
        public var images: [Reference]
        /// Referenced Spatial Registration Sequence (0070,0404), when the images are in another Frame of Reference.
        public var spatialRegistrations: [Reference]

        /// - Parameters:
        ///   - uid: Volumetric Presentation Input Set UID (0070,1209); a new one when nil.
        ///   - type: Presentation Input Type (0070,1202).
        ///   - images: The images that make the volume.
        ///   - spatialRegistrations: The registrations that bring the images into the Frame of Reference of the state.
        public init(uid: String? = nil, type: String = "VOLUME", images: [Reference], spatialRegistrations: [Reference] = []) {
            self.uid = uid ?? DICOMNewInstance.newUID()
            self.type = type
            self.images = images
            self.spatialRegistrations = spatialRegistrations
        }
    }

    /// A window of an input (VOI LUT Macro, C.11-2b).
    public struct Window: Sendable, Equatable {
        public var center: Double
        public var width: Double
        public var explanation: String?
        /// VOI LUT Function (0028,1056); nil for LINEAR.
        public var function: String?

        public init(center: Double, width: Double, explanation: String? = nil, function: String? = nil) {
            self.center = center
            self.width = width
            self.explanation = explanation
            self.function = function
        }
    }

    /// Slab rendering methods of an input (C.11.23) and of a volume rendering (C.11.30).
    public enum RenderingMethod: String, Sendable, CaseIterable {
        case maximum = "MAXIMUM_IP"
        case minimum = "MINIMUM_IP"
        case average = "AVERAGE_IP"
        /// Volume rendering only: the samples along the ray accumulated.
        case volumeRendered = "VOLUME_RENDERED"
    }

    /// An input of the state (Volumetric Presentation State Input Sequence, C.11.23).
    public struct Input: Sendable, Equatable {
        /// Volumetric Presentation Input Number (0070,1207), from 1.
        public var number: Int
        public var inputSetUID: String
        /// Input Sequence Position Index (0070,1203), for an INPUT_SEQ animation.
        public var sequencePosition: Int?
        /// The window of the input; nil when it is a VOI LUT table, or absent.
        public var window: Window?
        /// Whether the VOI is a VOI LUT Sequence table rather than a window.
        public var hasVOITable: Bool
        /// Crop (0070,1204) and the cropping specifications applied, by their number.
        public var crop: Bool
        public var croppingIndices: [Int]
        /// Rendering Method (0070,120D) of a slab; nil for a thin MPR.
        public var renderingMethod: RenderingMethod?

        public init(number: Int = 1, inputSetUID: String, sequencePosition: Int? = nil, window: Window?, hasVOITable: Bool = false,
                    crop: Bool = false, croppingIndices: [Int] = [], renderingMethod: RenderingMethod? = nil) {
            self.number = number
            self.inputSetUID = inputSetUID
            self.sequencePosition = sequencePosition
            self.window = window
            self.hasVOITable = hasVOITable
            self.crop = crop
            self.croppingIndices = croppingIndices
            self.renderingMethod = renderingMethod
        }
    }

    /// A cropping specification (Volume Cropping Module, C.11.24).
    public struct Cropping: Sendable, Equatable {
        /// An oblique cropping plane: Ax + By + Cz + D = 0, and its normal pointing out of what is kept, in mm.
        public struct Plane: Sendable, Equatable {
            public var plane: [Double]
            public var normal: [Double]

            public init(plane: [Double], normal: [Double]) {
                self.plane = plane
                self.normal = normal
            }
        }

        public enum Method: Sendable, Equatable {
            /// Two opposite corners, x y z each, in mm, of a box along the axes of the volume.
            case boundingBox([Double])
            case obliquePlanes([Plane])
            case includeSegmentation([Reference])
            case excludeSegmentation([Reference])

            /// Volume Cropping Method (0070,1302).
            public var name: String {
                switch self {
                case .boundingBox: "BOUNDING_BOX"
                case .obliquePlanes: "OBLIQUE_PLANES"
                case .includeSegmentation: "INCLUDE_SEG"
                case .excludeSegmentation: "EXCLUDE_SEG"
                }
            }
        }

        /// Cropping Specification Number (0070,1309), from 1.
        public var number: Int
        public var method: Method

        public init(number: Int, method: Method) {
            self.number = number
            self.method = method
        }
    }

    /// The plane of a Planar MPR (Multi-Planar Reconstruction Geometry Module, C.11.26), in mm.
    public struct MPRGeometry: Sendable, Equatable {
        /// The upper left hand corner of the view rectangle.
        public var topLeft: [Double]
        /// Along its top row, and down its leftmost column: direction cosines.
        public var widthDirection: [Double]
        public var heightDirection: [Double]
        public var width: Double
        public var height: Double
        /// MPR Slab Thickness (0070,1503), the plane at its middle; nil for THIN.
        public var slabThickness: Double?

        public init(topLeft: [Double], widthDirection: [Double], heightDirection: [Double], width: Double, height: Double,
                    slabThickness: Double? = nil) {
            self.topLeft = topLeft
            self.widthDirection = widthDirection
            self.heightDirection = heightDirection
            self.width = width
            self.height = height
            self.slabThickness = slabThickness
        }

        /// The middle of the view, in mm.
        public var center: [Double] {
            (0..<3).map { topLeft[$0] + widthDirection[$0] * width / 2 + heightDirection[$0] * height / 2 }
        }
    }

    /// Render Projection (0070,1602).
    public enum Projection: String, Sendable, CaseIterable {
        case orthographic = "ORTHOGRAPHIC"
        case perspective = "PERSPECTIVE"
    }

    /// Where a volume rendering is seen from (Volume Render Geometry Module, C.11.30).
    public struct RenderGeometry: Sendable, Equatable {
        public var projection: Projection
        /// The eye, the point it looks at, and the up of the view, in mm.
        public var viewpoint: [Double]
        public var lookAt: [Double]
        public var up: [Double]
        /// Render Field of View (0070,1606): Xleft, Xright, Ytop, Ybottom, near and far distances, in mm, in the viewpoint coordinates.
        public var fieldOfView: [Double]
        public var renderingMethod: RenderingMethod
        public var samplingStepSize: Double?

        public init(projection: Projection, viewpoint: [Double], lookAt: [Double], up: [Double], fieldOfView: [Double],
                    renderingMethod: RenderingMethod, samplingStepSize: Double? = nil) {
            self.projection = projection
            self.viewpoint = viewpoint
            self.lookAt = lookAt
            self.up = up
            self.fieldOfView = fieldOfView
            self.renderingMethod = renderingMethod
            self.samplingStepSize = samplingStepSize
        }

        /// The direction the view looks along: from the eye to the point looked at.
        public var forward: [Double]? {
            let vector = (0..<3).map { lookAt[$0] - viewpoint[$0] }
            let length = vector.reduce(0) { $0 + $1 * $1 }.squareRoot()
            return length > 0 ? vector.map { $0 / length } : nil
        }
    }

    /// The lighting of a volume rendering (Render Shading Module, C.11.31).
    public struct Shading: Sendable, Equatable {
        public enum Style: String, Sendable, CaseIterable {
            case singleSided = "SINGLESIDED"
            case doubleSided = "DOUBLESIDED"
        }

        public var style: Style
        /// 0 to 1 each.
        public var ambient: Double
        public var diffuse: Double?
        public var specular: Double?
        public var shininess: Double?
        /// The direction the light travels in, from a white source at infinity.
        public var lightDirection: [Double]?

        public init(style: Style, ambient: Double, diffuse: Double? = nil, specular: Double? = nil, shininess: Double? = nil,
                    lightDirection: [Double]? = nil) {
            self.style = style
            self.ambient = ambient
            self.diffuse = diffuse
            self.specular = specular
            self.shininess = shininess
            self.lightDirection = lightDirection
        }
    }

    /// How the values of inputs become colors and opacities
    /// (Presentation State Classification Component Sequence, C.11.27, C.11.32).
    public struct Classification: Sendable, Equatable {
        public enum ComponentType: String, Sendable, CaseIterable {
            case oneToRGBA = "ONE_TO_RGBA"
            case twoToRGBA = "TWO_TO_RGBA"
        }

        public enum RGBFunction: String, Sendable, CaseIterable {
            case equalRGB = "EQUAL_RGB"
            case table = "TABLE"
        }

        public enum AlphaFunction: String, Sendable, CaseIterable {
            case none = "NONE"
            case identity = "IDENTITY"
            case table = "TABLE"
        }

        public var componentType: ComponentType
        /// The inputs classified, by their Volumetric Presentation Input Number; Bits Mapped to Color Lookup Table of each.
        public var inputs: [Int]
        public var bitsMapped: [Int?]
        public var rgbFunction: RGBFunction
        public var alphaFunction: AlphaFunction?
        public var red: DICOMLookupTable?
        public var green: DICOMLookupTable?
        public var blue: DICOMLookupTable?
        public var alpha: DICOMLookupTable?
        /// RGBA Transfer Function Description (0070,1A09).
        public var transferDescription: String?

        public init(componentType: ComponentType = .oneToRGBA, inputs: [Int] = [1], bitsMapped: [Int?] = [8],
                    rgbFunction: RGBFunction, alphaFunction: AlphaFunction?, red: DICOMLookupTable? = nil, green: DICOMLookupTable? = nil,
                    blue: DICOMLookupTable? = nil, alpha: DICOMLookupTable? = nil, transferDescription: String? = nil) {
            self.componentType = componentType
            self.inputs = inputs
            self.bitsMapped = bitsMapped
            self.rgbFunction = rgbFunction
            self.alphaFunction = alphaFunction
            self.red = red
            self.green = green
            self.blue = blue
            self.alpha = alpha
            self.transferDescription = transferDescription
        }

        /// A classification of one input by 256-entry tables of 8-bit colors and opacities: a palette and an opacity curve.
        /// Nil when a table has not 256 entries.
        public init?(input: Int = 1, red: [UInt8], green: [UInt8], blue: [UInt8], alpha: [UInt8]?, transferDescription: String? = nil) {
            guard red.count == 256, green.count == 256, blue.count == 256, alpha.map({ $0.count == 256 }) ?? true else { return nil }
            func table(_ values: [UInt8]) -> DICOMLookupTable {
                DICOMLookupTable(firstValueMapped: 0, bitsPerEntry: 16, entries: values.map { UInt16($0) * 257 })
            }
            self.init(inputs: [input], rgbFunction: .table, alphaFunction: alpha == nil ? DICOMVolumetricPresentationState.Classification.AlphaFunction.none : .table,
                      red: table(red), green: table(green), blue: table(blue), alpha: alpha.map(table), transferDescription: transferDescription)
        }

        /// The 256 entries of a table, as 8 bits: the output of an 8-bit VOI; nil without the table.
        public static func bytes(of table: DICOMLookupTable?) -> [UInt8]? {
            guard let table, !table.entries.isEmpty else { return nil }
            let shift = max(0, table.bitsPerEntry - 8)
            return (0..<256).map { UInt8(truncatingIfNeeded: Int(table.entry(for: $0)) >> shift) }
        }
    }

    /// The classified inputs of one volume rendered (Volume Stream Sequence, C.11.32).
    public struct VolumeStream: Sendable, Equatable {
        public var inputSetUID: String
        public var classifications: [Classification]

        public init(inputSetUID: String, classifications: [Classification]) {
            self.inputSetUID = inputSetUID
            self.classifications = classifications
        }
    }

    /// The animation recommended (Presentation Animation Module, C.11.29).
    public struct Animation: Sendable, Equatable {
        public enum Style: String, Sendable, CaseIterable {
            case inputSequence = "INPUT_SEQ"
            case presentationSequence = "PRESENTATION_SEQ"
            case crossCurve = "CROSSCURVE"
            case flyThrough = "FLYTHROUGH"
            case swivel = "SWIVEL"
        }

        public var style: Style
        /// Steps a second, or degrees a second for SWIVEL.
        public var rate: Double?
        /// Distance in mm between two steps along the curve (CROSSCURVE, FLYTHROUGH).
        public var stepSize: Double?
        /// Degrees swiveled (SWIVEL).
        public var swivelRange: Double?
        /// The points of the curve, x y z each, and their up directions (FLYTHROUGH).
        public var curvePoints: [Double]
        public var curveUpDirections: [Double]

        public init(style: Style, rate: Double? = nil, stepSize: Double? = nil, swivelRange: Double? = nil,
                    curvePoints: [Double] = [], curveUpDirections: [Double] = []) {
            self.style = style
            self.rate = rate
            self.stepSize = stepSize
            self.swivelRange = swivelRange
            self.curvePoints = curvePoints
            self.curveUpDirections = curveUpDirections
        }
    }

    /// The equipment that wrote the state (Enhanced General Equipment Module, C.7.5.2).
    public struct Equipment: Sendable, Equatable {
        public var manufacturer: String
        public var modelName: String
        public var serialNumber: String
        public var softwareVersions: String

        public init(manufacturer: String, modelName: String, serialNumber: String, softwareVersions: String) {
            self.manufacturer = manufacturer
            self.modelName = modelName
            self.serialNumber = serialNumber
            self.softwareVersions = softwareVersions
        }

        public static let dcmSwift = Equipment(manufacturer: "DcmSwift", modelName: "DcmSwift", serialNumber: "0",
                                               softwareVersions: DICOMImplementation.versionName)
    }

    /// What does not hold together in a state read.
    public enum Issue: Sendable, Equatable, CustomStringConvertible {
        /// A required attribute is absent or empty, by keyword, where it lacks.
        case missing(String, in: String)
        /// An attribute holds a value outside its enumerated values or of the wrong form.
        case invalid(String, value: String, in: String)
        /// An input names an input set the state does not define.
        case unknownInputSet(String)
        /// An input names a cropping specification the state does not define.
        case unknownCropping(Int)
        /// A classification names an input the state does not define.
        case unknownInput(Int)
        /// A Planar MPR state in MONOCHROME holds more than one input (A.80.1.4.1).
        case tooManyInputs(Int)
        /// Pixel Presentation does not suit the SOP Class.
        case pixelPresentation(String)

        public var description: String {
            func place(_ context: String) -> String { context.isEmpty ? "" : " in \(context)" }
            switch self {
            case .missing(let keyword, let context): return "\(keyword) is missing\(place(context))"
            case .invalid(let keyword, let value, let context): return "\(keyword) has the invalid value \"\(value)\"\(place(context))"
            case .unknownInputSet(let uid): return "an input names the input set \(uid), which is not defined"
            case .unknownCropping(let number): return "cropping specification \(number) is referenced but not defined"
            case .unknownInput(let number): return "input \(number) is classified but not defined"
            case .tooManyInputs(let count): return "a MONOCHROME Planar MPR state holds \(count) inputs, not one"
            case .pixelPresentation(let value): return "Pixel Presentation \(value) does not suit the SOP Class"
            }
        }
    }

    public var kind: Kind
    public var sopInstanceUID: String

    // MARK: Volumetric Presentation State Identification (C.11.22)

    public var instanceNumber: Int
    /// Content Label (0070,0080), Content Description (0070,0081) and Content Creator's Name (0070,0084).
    public var label: String
    public var contentDescription: String?
    public var creator: String?
    /// Presentation Creation Date and Time (0070,0082, 0070,0083), as written.
    public var creationDate: String
    public var creationTime: String
    /// Presentation Display Collection UID (0070,1101), Presentation Sequence Collection UID (0070,1102) and position.
    public var displayCollectionUID: String?
    public var sequenceCollectionUID: String?
    public var sequencePosition: Int?

    // MARK: Frame of Reference, Relationship (C.11.23), Cropping (C.11.24)

    public var frameOfReferenceUID: String
    public var inputSets: [InputSet]
    public var inputs: [Input]
    public var globalCrop: Bool
    public var globalCroppingIndices: [Int]
    public var croppings: [Cropping]

    // MARK: Planar MPR (C.11.26, C.11.27)

    public var mpr: MPRGeometry?
    /// Pixel Presentation (0008,9205): MONOCHROME or TRUE_COLOR.
    public var pixelPresentation: String
    /// Presentation LUT Shape (2050,0020) of a MONOCHROME MPR: IDENTITY or INVERSE.
    public var presentationShape: String?
    /// The classification of the inputs of a compositing MPR.
    public var classifications: [Classification]

    // MARK: Volume rendering (C.11.30, C.11.31, C.11.32)

    public var render: RenderGeometry?
    public var shading: Shading?
    public var streams: [VolumeStream]
    /// Presentation State Compositor Component Sequence (0070,1805): the two weighting tables of each, 8-bit entries.
    public var compositors: [[[UInt16]]]
    public var iccProfile: Data?
    public var colorSpace: String?

    // MARK: Animation (C.11.29), annotations (C.11.28), references (C.12.2)

    public var animation: Animation?
    /// The Items of Volumetric Annotation Sequence and Volumetric Presentation Input Annotation Sequence: counted, not read.
    public var annotationCount: Int
    public var referencedSeries: [SeriesReference]
    /// The equipment written in the General and Enhanced General Equipment Modules.
    public var equipment: Equipment

    /// Deviations found while reading; empty for a state made in code.
    public var issues: [Issue]

    /// A new state, to complete before it is written: its geometry, its display, its inputs.
    public init(kind: Kind, label: String, frameOfReferenceUID: String, inputSets: [InputSet], inputs: [Input],
                referencedSeries: [SeriesReference], sopInstanceUID: String? = nil) {
        self.kind = kind
        self.sopInstanceUID = sopInstanceUID ?? DICOMDataSetBuilder.newUID()
        instanceNumber = 1
        self.label = label
        contentDescription = nil
        creator = nil
        (creationDate, creationTime) = DICOMDataSetBuilder.dateAndTime()
        displayCollectionUID = nil
        sequenceCollectionUID = nil
        sequencePosition = nil
        self.frameOfReferenceUID = frameOfReferenceUID
        self.inputSets = inputSets
        self.inputs = inputs
        globalCrop = false
        globalCroppingIndices = []
        croppings = []
        mpr = nil
        pixelPresentation = kind == .planarMPR ? "MONOCHROME" : "TRUE_COLOR"
        presentationShape = kind == .planarMPR ? "IDENTITY" : nil
        classifications = []
        render = nil
        shading = nil
        streams = []
        compositors = []
        iccProfile = nil
        colorSpace = nil
        animation = nil
        annotationCount = 0
        self.referencedSeries = referencedSeries
        equipment = .dcmSwift
        issues = []
    }

    /// Whether a Data Set is a Volumetric Presentation State by its SOP Class.
    /// - Parameter dataSet: the Data Set.
    public static func isVolumetricPresentationState(_ dataSet: DataSet) -> Bool {
        kind(of: dataSet) != nil
    }

    static func kind(of dataSet: DataSet) -> Kind? {
        dataSet.string(forTag: "SOPClassUID").flatMap { Kind(rawValue: $0.trimmingCharacters(in: CharacterSet(charactersIn: " \0"))) }
    }

    /// Whether the state presents an instance: one of its input images.
    /// - Parameter sopInstanceUID: the SOP Instance UID of an image.
    public func references(_ sopInstanceUID: String) -> Bool {
        inputSets.contains { $0.images.contains { $0.sopInstanceUID == sopInstanceUID } }
    }

    /// The input set an input stands for.
    public func inputSet(of input: Input) -> InputSet? { inputSets.first { $0.uid == input.inputSetUID } }

    /// The cropping specifications applied to an input: those of the input, then the global ones.
    public func croppings(of input: Input) -> [Cropping] {
        var numbers = input.crop ? input.croppingIndices : []
        if globalCrop { numbers += globalCroppingIndices }
        return numbers.compactMap { number in croppings.first { $0.number == number } }
    }
}

// MARK: - Reading

/// Reads the attributes of a state, noting what deviates.
private final class VolumetricReader {
    var issues: [DICOMVolumetricPresentationState.Issue] = []

    func text(_ scope: DICOMAttributeScope, _ keyword: String) -> String? {
        // The texts as written: a DA or TM value is not turned into a date.
        let texts = scope.element(keyword)?.decodedTexts ?? scope.strings(keyword)
        let value = texts.joined(separator: "\\").trimmingCharacters(in: CharacterSet(charactersIn: " \0"))
        return value.isEmpty ? nil : value
    }

    func required(_ scope: DICOMAttributeScope, _ keyword: String, in context: String) -> String? {
        if let value = text(scope, keyword) { return value }
        issues.append(.missing(keyword, in: context))
        return nil
    }

    /// The numbers of an attribute; noted when required and absent or not of the count expected.
    func numbers(_ scope: DICOMAttributeScope, _ keyword: String, count: Int? = nil, required: Bool, in context: String) -> [Double]? {
        let values = scope.numbers(keyword)
        if values.isEmpty {
            if required { issues.append(.missing(keyword, in: context)) }
            return nil
        }
        if let count, values.count != count {
            issues.append(.invalid(keyword, value: values.map { String($0) }.joined(separator: "\\"), in: context))
            return nil
        }
        return values
    }

    func number(_ scope: DICOMAttributeScope, _ keyword: String, required: Bool, in context: String) -> Double? {
        numbers(scope, keyword, count: 1, required: required, in: context)?.first
    }

    func integers(_ scope: DICOMAttributeScope, _ keyword: String) -> [Int] {
        scope.numbers(keyword).map { Int($0) }
    }

    func enumerated<T: RawRepresentable>(_ scope: DICOMAttributeScope, _ keyword: String, required: Bool, in context: String) -> T?
        where T.RawValue == String {
        guard let value = text(scope, keyword) else {
            if required { issues.append(.missing(keyword, in: context)) }
            return nil
        }
        guard let found = T(rawValue: value) else {
            issues.append(.invalid(keyword, value: value, in: context))
            return nil
        }
        return found
    }

    func flag(_ scope: DICOMAttributeScope, _ keyword: String, in context: String) -> Bool {
        switch text(scope, keyword) {
        case "YES": return true
        case "NO": return false
        case nil: issues.append(.missing(keyword, in: context)); return false
        case let other?: issues.append(.invalid(keyword, value: other, in: context)); return false
        }
    }

    func reference(_ item: DataItem) -> DICOMVolumetricPresentationState.Reference {
        let scope = DICOMAttributeScope(item: item)
        return .init(sopClassUID: text(scope, "ReferencedSOPClassUID") ?? "", sopInstanceUID: text(scope, "ReferencedSOPInstanceUID") ?? "",
                     frames: integers(scope, "ReferencedFrameNumber"), segments: integers(scope, "ReferencedSegmentNumber"))
    }

    func table(_ scope: DICOMAttributeScope, _ color: String, in context: String) -> DICOMLookupTable? {
        let name = "\(color)PaletteColorLookupTableDescriptor"
        guard let descriptor = scope.element(name) else {
            issues.append(.missing(name, in: context))
            return nil
        }
        do {
            return try DICOMLookupTable(descriptor: descriptor, data: scope.element("\(color)PaletteColorLookupTableData"),
                                        segmentedData: scope.element("Segmented\(color)PaletteColorLookupTableData"),
                                        signedFirstValue: false, allowedBits: 8...16, name: name)
        } catch {
            issues.append(.invalid(name, value: String(describing: error), in: context))
            return nil
        }
    }

    func classification(_ item: DataItem, at index: Int, alphaRequired: Bool, parent: String) -> DICOMVolumetricPresentationState.Classification {
        let scope = DICOMAttributeScope(item: item)
        let context = "\(parent) > PresentationStateClassificationComponentSequence[\(index + 1)]"
        let type: DICOMVolumetricPresentationState.Classification.ComponentType = enumerated(scope, "ComponentType", required: true, in: context) ?? .oneToRGBA
        let inputItems = scope.items("ComponentInputSequence")
        if inputItems.isEmpty { issues.append(.missing("ComponentInputSequence", in: context)) }
        let inputs = inputItems.map { item -> (Int, Int?) in
            let input = DICOMAttributeScope(item: item)
            let number = integers(input, "VolumetricPresentationInputIndex").first
            if number == nil { issues.append(.missing("VolumetricPresentationInputIndex", in: context)) }
            return (number ?? 0, integers(input, "BitsMappedToColorLookupTable").first)
        }
        let rgb: DICOMVolumetricPresentationState.Classification.RGBFunction = enumerated(scope, "RGBLUTTransferFunction", required: true, in: context) ?? .equalRGB
        let alpha: DICOMVolumetricPresentationState.Classification.AlphaFunction? = enumerated(scope, "AlphaLUTTransferFunction", required: alphaRequired, in: context)
        var made = DICOMVolumetricPresentationState.Classification(
            componentType: type, inputs: inputs.map(\.0), bitsMapped: inputs.map(\.1), rgbFunction: rgb, alphaFunction: alpha,
            transferDescription: text(scope, "RGBATransferFunctionDescription"))
        if rgb == .table {
            made.red = table(scope, "Red", in: context)
            made.green = table(scope, "Green", in: context)
            made.blue = table(scope, "Blue", in: context)
        }
        if alpha == .table { made.alpha = table(scope, "Alpha", in: context) }
        return made
    }

    func compositors(_ scope: DICOMAttributeScope) -> [[[UInt16]]] {
        scope.items("PresentationStateCompositorComponentSequence").enumerated().map { index, item in
            let context = "PresentationStateCompositorComponentSequence[\(index + 1)]"
            return DICOMAttributeScope(item: item).items("WeightingTransferFunctionSequence").map { weighting in
                let lut = DICOMAttributeScope(item: weighting)
                guard let data = lut.element("LUTData") else {
                    issues.append(.missing("LUTData", in: context))
                    return []
                }
                return lut.words(of: data)
            }
        }
    }
}

extension DICOMVolumetricPresentationState {
    /// Reads a Volumetric Presentation State; nil unless the Data Set is one
    /// by its SOP Class. Deviations are reported in `issues`.
    /// - Parameter dataSet: the Data Set of the instance.
    public init?(dataSet: DataSet) {
        guard let kind = Self.kind(of: dataSet) else { return nil }
        let reader = VolumetricReader()
        let top = DICOMAttributeScope(dataset: dataSet)
        self.kind = kind
        sopInstanceUID = reader.required(top, "SOPInstanceUID", in: "") ?? ""
        instanceNumber = reader.integers(top, "InstanceNumber").first ?? 0
        label = reader.required(top, "ContentLabel", in: "") ?? ""
        contentDescription = reader.text(top, "ContentDescription")
        creator = reader.text(top, "ContentCreatorName")
        creationDate = reader.required(top, "PresentationCreationDate", in: "") ?? ""
        creationTime = reader.required(top, "PresentationCreationTime", in: "") ?? ""
        displayCollectionUID = reader.text(top, "PresentationDisplayCollectionUID")
        sequenceCollectionUID = reader.text(top, "PresentationSequenceCollectionUID")
        sequencePosition = reader.integers(top, "PresentationSequencePositionIndex").first
        frameOfReferenceUID = reader.required(top, "FrameOfReferenceUID", in: "") ?? ""

        // Relationship.
        let setItems = top.items("VolumetricPresentationInputSetSequence")
        if setItems.isEmpty { reader.issues.append(.missing("VolumetricPresentationInputSetSequence", in: "")) }
        inputSets = setItems.enumerated().map { index, item in
            let scope = DICOMAttributeScope(item: item)
            let context = "VolumetricPresentationInputSetSequence[\(index + 1)]"
            let type = reader.required(scope, "PresentationInputType", in: context) ?? "VOLUME"
            if type != "VOLUME" { reader.issues.append(.invalid("PresentationInputType", value: type, in: context)) }
            let images = scope.items("ReferencedImageSequence").map(reader.reference)
            if images.isEmpty { reader.issues.append(.missing("ReferencedImageSequence", in: context)) }
            return InputSet(uid: reader.required(scope, "VolumetricPresentationInputSetUID", in: context) ?? "", type: type, images: images,
                            spatialRegistrations: scope.items("ReferencedSpatialRegistrationSequence").map(reader.reference))
        }
        let inputItems = top.items("VolumetricPresentationStateInputSequence")
        if inputItems.isEmpty { reader.issues.append(.missing("VolumetricPresentationStateInputSequence", in: "")) }
        let slab = reader.text(top, "MPRThicknessType") == "SLAB"
        inputs = inputItems.enumerated().map { index, item in
            let scope = DICOMAttributeScope(item: item)
            let context = "VolumetricPresentationStateInputSequence[\(index + 1)]"
            var window: Window?
            if let center = scope.numbers("WindowCenter").first, let width = scope.numbers("WindowWidth").first {
                window = Window(center: center, width: width, explanation: reader.text(scope, "WindowCenterWidthExplanation"),
                                function: reader.text(scope, "VOILUTFunction"))
            }
            let table = !scope.items("VOILUTSequence").isEmpty
            if window == nil, !table { reader.issues.append(.missing("WindowCenter", in: context)) }
            let crop = reader.flag(scope, "Crop", in: context)
            let indices = reader.integers(scope, "CroppingSpecificationIndex")
            if crop, indices.isEmpty { reader.issues.append(.missing("CroppingSpecificationIndex", in: context)) }
            let method: RenderingMethod? = reader.enumerated(scope, "RenderingMethod", required: slab, in: context)
            if method == .volumeRendered { reader.issues.append(.invalid("RenderingMethod", value: "VOLUME_RENDERED", in: context)) }
            let number = reader.integers(scope, "VolumetricPresentationInputNumber").first
            if number == nil { reader.issues.append(.missing("VolumetricPresentationInputNumber", in: context)) }
            return Input(number: number ?? index + 1, inputSetUID: reader.required(scope, "VolumetricPresentationInputSetUID", in: context) ?? "",
                         sequencePosition: reader.integers(scope, "InputSequencePositionIndex").first, window: window, hasVOITable: table,
                         crop: crop, croppingIndices: indices, renderingMethod: method == .volumeRendered ? nil : method)
        }
        globalCrop = reader.flag(top, "GlobalCrop", in: "")
        globalCroppingIndices = reader.integers(top, "GlobalCroppingSpecificationIndex")
        if globalCrop, globalCroppingIndices.isEmpty { reader.issues.append(.missing("GlobalCroppingSpecificationIndex", in: "")) }

        // Cropping.
        croppings = top.items("VolumeCroppingSequence").enumerated().compactMap { index, item in
            let scope = DICOMAttributeScope(item: item)
            let context = "VolumeCroppingSequence[\(index + 1)]"
            let number = reader.integers(scope, "CroppingSpecificationNumber").first ?? index + 1
            switch reader.required(scope, "VolumeCroppingMethod", in: context) {
            case "BOUNDING_BOX":
                return reader.numbers(scope, "BoundingBoxCrop", count: 6, required: true, in: context)
                    .map { Cropping(number: number, method: .boundingBox($0)) }
            case "OBLIQUE_PLANES":
                let planes = scope.items("ObliqueCroppingPlaneSequence").compactMap { plane -> Cropping.Plane? in
                    let values = DICOMAttributeScope(item: plane)
                    guard let equation = reader.numbers(values, "Plane", count: 4, required: true, in: context),
                          let normal = reader.numbers(values, "PlaneNormal", count: 3, required: true, in: context) else { return nil }
                    return Cropping.Plane(plane: equation, normal: normal)
                }
                if planes.isEmpty { reader.issues.append(.missing("ObliqueCroppingPlaneSequence", in: context)) }
                return Cropping(number: number, method: .obliquePlanes(planes))
            case let method? where method == "INCLUDE_SEG" || method == "EXCLUDE_SEG":
                let references = scope.items("ReferencedImageSequence").map(reader.reference)
                if references.isEmpty { reader.issues.append(.missing("ReferencedImageSequence", in: context)) }
                return Cropping(number: number, method: method == "INCLUDE_SEG" ? .includeSegmentation(references) : .excludeSegmentation(references))
            case let other?:
                reader.issues.append(.invalid("VolumeCroppingMethod", value: other, in: context))
                return nil
            case nil:
                return nil
            }
        }
        let numbers = Set(croppings.map(\.number))
        let wanted = inputs.flatMap { $0.crop ? $0.croppingIndices : [] } + (globalCrop ? globalCroppingIndices : [])
        for number in Set(wanted).sorted() where !numbers.contains(number) { reader.issues.append(.unknownCropping(number)) }
        let setUIDs = Set(inputSets.map(\.uid))
        for input in inputs where !setUIDs.contains(input.inputSetUID) { reader.issues.append(.unknownInputSet(input.inputSetUID)) }

        // Planar MPR geometry and display.
        if kind.isPlanarMPR {
            let style = reader.required(top, "MultiPlanarReconstructionStyle", in: "")
            if let style, style != "PLANAR" { reader.issues.append(.invalid("MultiPlanarReconstructionStyle", value: style, in: "")) }
            let thickness = reader.required(top, "MPRThicknessType", in: "")
            if let thickness, thickness != "THIN", thickness != "SLAB" { reader.issues.append(.invalid("MPRThicknessType", value: thickness, in: "")) }
            let slabThickness = slab ? reader.number(top, "MPRSlabThickness", required: true, in: "") : nil
            if let topLeft = reader.numbers(top, "MPRTopLeftHandCorner", count: 3, required: true, in: ""),
               let across = reader.numbers(top, "MPRViewWidthDirection", count: 3, required: true, in: ""),
               let width = reader.number(top, "MPRViewWidth", required: true, in: ""),
               let down = reader.numbers(top, "MPRViewHeightDirection", count: 3, required: true, in: ""),
               let height = reader.number(top, "MPRViewHeight", required: true, in: "") {
                mpr = MPRGeometry(topLeft: topLeft, widthDirection: across, heightDirection: down, width: width, height: height,
                                  slabThickness: slabThickness)
            } else {
                mpr = nil
            }
        } else {
            mpr = nil
        }
        pixelPresentation = reader.required(top, "PixelPresentation", in: "") ?? ""
        switch (kind, pixelPresentation) {
        case (.planarMPR, "MONOCHROME"), (.compositingPlanarMPR, "TRUE_COLOR"), (.volumeRendering, "TRUE_COLOR"),
             (.segmentedVolumeRendering, "TRUE_COLOR"), (.multipleVolumeRendering, "TRUE_COLOR"), (_, ""): break
        default: reader.issues.append(.pixelPresentation(pixelPresentation))
        }
        if kind.isPlanarMPR, pixelPresentation == "MONOCHROME", inputs.count > 1 { reader.issues.append(.tooManyInputs(inputs.count)) }
        presentationShape = reader.text(top, "PresentationLUTShape")
        if let shape = presentationShape, shape != "IDENTITY", shape != "INVERSE" {
            reader.issues.append(.invalid("PresentationLUTShape", value: shape, in: ""))
        }
        if kind.isPlanarMPR, pixelPresentation == "MONOCHROME", presentationShape == nil {
            reader.issues.append(.missing("PresentationLUTShape", in: ""))
        }
        let trueColor = pixelPresentation == "TRUE_COLOR"
        classifications = kind.isPlanarMPR
            ? top.items("PresentationStateClassificationComponentSequence").enumerated().map { index, item in
                reader.classification(item, at: index, alphaRequired: top.items("PresentationStateClassificationComponentSequence").count > 1, parent: "")
            } : []

        // Volume rendering geometry, shading and display.
        if kind.isPlanarMPR {
            render = nil
            shading = nil
            streams = []
        } else {
            let projection: Projection? = reader.enumerated(top, "RenderProjection", required: true, in: "")
            let method: RenderingMethod? = reader.enumerated(top, "RenderingMethod", required: true, in: "")
            if method == .average { reader.issues.append(.invalid("RenderingMethod", value: "AVERAGE_IP", in: "")) }
            if let projection, let method, method != .average,
               let viewpoint = reader.numbers(top, "ViewpointPosition", count: 3, required: true, in: ""),
               let lookAt = reader.numbers(top, "ViewpointLookAtPoint", count: 3, required: true, in: ""),
               let up = reader.numbers(top, "ViewpointUpDirection", count: 3, required: true, in: ""),
               let field = reader.numbers(top, "RenderFieldOfView", count: 6, required: true, in: "") {
                render = RenderGeometry(projection: projection, viewpoint: viewpoint, lookAt: lookAt, up: up, fieldOfView: field,
                                        renderingMethod: method, samplingStepSize: top.numbers("SamplingStepSize").first)
            } else {
                render = nil
            }
            if top.element("ShadingStyle") != nil {
                let style: Shading.Style = reader.enumerated(top, "ShadingStyle", required: true, in: "") ?? .doubleSided
                let diffuse = top.numbers("DiffuseReflectionIntensity").first, specular = top.numbers("SpecularReflectionIntensity").first
                shading = Shading(style: style, ambient: reader.number(top, "AmbientReflectionIntensity", required: true, in: "") ?? 0,
                                  diffuse: diffuse, specular: specular, shininess: top.numbers("Shininess").first,
                                  lightDirection: reader.numbers(top, "LightDirection", count: 3, required: diffuse != nil || specular != nil, in: ""))
            } else {
                shading = nil
            }
            let streamItems = top.items("VolumeStreamSequence")
            if streamItems.isEmpty { reader.issues.append(.missing("VolumeStreamSequence", in: "")) }
            streams = streamItems.enumerated().map { index, item in
                let scope = DICOMAttributeScope(item: item)
                let context = "VolumeStreamSequence[\(index + 1)]"
                let items = scope.items("PresentationStateClassificationComponentSequence")
                if items.isEmpty { reader.issues.append(.missing("PresentationStateClassificationComponentSequence", in: context)) }
                return VolumeStream(inputSetUID: reader.required(scope, "VolumetricPresentationInputSetUID", in: context) ?? "",
                                    classifications: items.enumerated().map { reader.classification($1, at: $0, alphaRequired: true, parent: context) })
            }
            for stream in streams where !setUIDs.contains(stream.inputSetUID) { reader.issues.append(.unknownInputSet(stream.inputSetUID)) }
        }
        let inputNumbers = Set(inputs.map(\.number))
        let classified = (classifications + streams.flatMap(\.classifications)).flatMap(\.inputs)
        for number in Set(classified).sorted() where !inputNumbers.contains(number) { reader.issues.append(.unknownInput(number)) }
        compositors = reader.compositors(top)
        iccProfile = top.element("ICCProfile").flatMap { try? $0.loadData() }
        colorSpace = reader.text(top, "ColorSpace")
        if trueColor, iccProfile == nil { reader.issues.append(.missing("ICCProfile", in: "")) }

        // Animation.
        if top.element("PresentationAnimationStyle") != nil, let style: Animation.Style = reader.enumerated(top, "PresentationAnimationStyle", required: true, in: "") {
            let curve = top.items("AnimationCurveSequence").first.map(DICOMAttributeScope.init(item:))
            let alongCurve = style == .crossCurve || style == .flyThrough
            if alongCurve, curve == nil { reader.issues.append(.missing("AnimationCurveSequence", in: "")) }
            animation = Animation(style: style, rate: top.numbers("RecommendedAnimationRate").first,
                                  stepSize: reader.number(top, "AnimationStepSize", required: alongCurve, in: ""),
                                  swivelRange: reader.number(top, "SwivelRange", required: style == .swivel, in: ""),
                                  curvePoints: curve?.numbers("VolumetricCurvePoints") ?? [],
                                  curveUpDirections: curve?.numbers("VolumetricCurveUpDirections") ?? [])
        } else {
            animation = nil
        }
        annotationCount = top.items("VolumetricAnnotationSequence").count + top.items("VolumetricPresentationInputAnnotationSequence").count

        // References.
        func series(_ items: [DataItem], study: String?) -> [SeriesReference] {
            items.map { item in
                let scope = DICOMAttributeScope(item: item)
                return SeriesReference(studyInstanceUID: study, seriesInstanceUID: reader.text(scope, "SeriesInstanceUID") ?? "",
                                       instances: scope.items("ReferencedInstanceSequence").map(reader.reference))
            }
        }
        referencedSeries = series(top.items("ReferencedSeriesSequence"), study: nil)
            + top.items("StudiesContainingOtherReferencedInstancesSequence").flatMap { item in
                let scope = DICOMAttributeScope(item: item)
                return series(scope.items("ReferencedSeriesSequence"), study: reader.text(scope, "StudyInstanceUID"))
            }
        equipment = Equipment(manufacturer: reader.text(top, "Manufacturer") ?? "", modelName: reader.text(top, "ManufacturerModelName") ?? "",
                              serialNumber: reader.text(top, "DeviceSerialNumber") ?? "", softwareVersions: reader.text(top, "SoftwareVersions") ?? "")
        issues = reader.issues
    }
}

// MARK: - Writing

extension DICOMVolumetricPresentationState {
    /// Why a state cannot be written.
    public struct MakingError: Error, CustomStringConvertible, Equatable {
        public let description: String
    }

    /// A new instance of the state in the study of `context`, such as an
    /// image of its input, with the modules of its IOD (PS3.3 A.80.1.3,
    /// A.80.2.3): a new series of modality PR.
    ///
    /// - Parameters:
    ///   - context: an instance of the patient and study; nil for a new study.
    ///   - seriesInstanceUID: the series of the state; a new one when nil.
    ///   - seriesNumber: Series Number (0020,0011).
    /// - Throws: `MakingError` when what the IOD requires is missing.
    public func dataSet(context: DataSet? = nil, seriesInstanceUID: String? = nil, seriesNumber: Int = 1) throws -> DataSet {
        try check()
        let builder = DICOMDataSetBuilder()
        let fd = { (values: [Double]) -> Data in
            var data = Data()
            for value in values { withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) } }
            return data
        }
        let us = { (values: [Int]) -> Data in Data(values.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8(truncatingIfNeeded: $0 >> 8)] }) }
        let decimal = { (value: Double) -> String in
            var text = String(format: "%.6f", value)
            while text.contains("."), text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
            return text == "-0" ? "0" : String(text.prefix(16))
        }
        builder.set("SOPClassUID", kind.rawValue)
        builder.set("SOPInstanceUID", sopInstanceUID)
        // Patient, General Study.
        let (day, time) = DICOMDataSetBuilder.dateAndTime()
        DICOMNewInstance.setPatientAndStudy(of: builder.dataSet, context: context, day: day, time: time)
        if let context { builder.copy(["SpecificCharacterSet"], from: context, empty: false) }
        DICOMNewInstance.setCharacterSet(of: builder.dataSet, texts: [label, contentDescription ?? "", creator ?? ""], context: context)
        // General Series, Presentation Series.
        builder.set("Modality", "PR")
        builder.set("SeriesInstanceUID", seriesInstanceUID ?? DICOMDataSetBuilder.newUID())
        builder.set("SeriesNumber", String(seriesNumber))
        // Frame of Reference.
        builder.set("FrameOfReferenceUID", frameOfReferenceUID)
        builder.set("PositionReferenceIndicator", "")
        // General and Enhanced General Equipment.
        builder.set("Manufacturer", equipment.manufacturer)
        builder.set("ManufacturerModelName", equipment.modelName)
        builder.set("DeviceSerialNumber", equipment.serialNumber)
        builder.set("SoftwareVersions", equipment.softwareVersions)
        // Volumetric Presentation State Identification.
        builder.set("InstanceNumber", String(instanceNumber))
        builder.set("ContentLabel", label)
        builder.set("ContentDescription", contentDescription ?? "")
        if let creator { builder.set("ContentCreatorName", creator) }
        builder.set("PresentationCreationDate", creationDate)
        builder.set("PresentationCreationTime", creationTime)
        if let displayCollectionUID { builder.set("PresentationDisplayCollectionUID", displayCollectionUID) }
        if let sequenceCollectionUID {
            builder.set("PresentationSequenceCollectionUID", sequenceCollectionUID)
            builder.set("PresentationSequencePositionIndex", us([sequencePosition ?? 1]), vr: .US)
        }
        // Volumetric Presentation State Relationship.
        let writeReference = { (reference: Reference, item: DataItem) in
            builder.set("ReferencedSOPClassUID", reference.sopClassUID, in: item)
            builder.set("ReferencedSOPInstanceUID", reference.sopInstanceUID, in: item)
            if !reference.frames.isEmpty { builder.set("ReferencedFrameNumber", reference.frames.map(String.init), in: item) }
            if !reference.segments.isEmpty { builder.set("ReferencedSegmentNumber", us(reference.segments), vr: .US, in: item) }
        }
        builder.sequence("VolumetricPresentationInputSetSequence", items: inputSets.map { set in
            { item in
                builder.set("VolumetricPresentationInputSetUID", set.uid, in: item)
                builder.set("PresentationInputType", set.type, in: item)
                builder.sequence("ReferencedImageSequence", in: item, items: set.images.map { reference in { writeReference(reference, $0) } })
                if !set.spatialRegistrations.isEmpty {
                    builder.sequence("ReferencedSpatialRegistrationSequence", in: item,
                                     items: set.spatialRegistrations.map { reference in { writeReference(reference, $0) } })
                }
            }
        })
        let slab = mpr?.slabThickness != nil
        builder.sequence("VolumetricPresentationStateInputSequence", items: inputs.map { input in
            { item in
                builder.set("VolumetricPresentationInputNumber", us([input.number]), vr: .US, in: item)
                builder.set("VolumetricPresentationInputSetUID", input.inputSetUID, in: item)
                if let position = input.sequencePosition { builder.set("InputSequencePositionIndex", us([position]), vr: .US, in: item) }
                if let window = input.window {
                    builder.set("WindowCenter", decimal(window.center), in: item)
                    builder.set("WindowWidth", decimal(max(window.width, 1)), in: item)
                    if let explanation = window.explanation { builder.set("WindowCenterWidthExplanation", explanation, in: item) }
                    if let function = window.function { builder.set("VOILUTFunction", function, in: item) }
                }
                builder.set("Crop", input.crop ? "YES" : "NO", in: item)
                if input.crop { builder.set("CroppingSpecificationIndex", us(input.croppingIndices), vr: .US, in: item) }
                if slab { builder.set("RenderingMethod", (input.renderingMethod ?? .maximum).rawValue, in: item) }
            }
        })
        builder.set("GlobalCrop", globalCrop ? "YES" : "NO")
        if globalCrop { builder.set("GlobalCroppingSpecificationIndex", us(globalCroppingIndices), vr: .US) }
        // Volume Cropping, when a crop is applied.
        if !croppings.isEmpty {
            builder.sequence("VolumeCroppingSequence", items: croppings.map { cropping in
                { item in
                    builder.set("CroppingSpecificationNumber", us([cropping.number]), vr: .US, in: item)
                    builder.set("VolumeCroppingMethod", cropping.method.name, in: item)
                    switch cropping.method {
                    case .boundingBox(let corners):
                        builder.set("BoundingBoxCrop", fd(corners), vr: .FD, in: item)
                    case .obliquePlanes(let planes):
                        builder.sequence("ObliqueCroppingPlaneSequence", in: item, items: planes.map { plane in
                            { planeItem in
                                builder.set("Plane", fd(plane.plane), vr: .FD, in: planeItem)
                                builder.set("PlaneNormal", fd(plane.normal), vr: .FD, in: planeItem)
                            }
                        })
                    case .includeSegmentation(let references), .excludeSegmentation(let references):
                        builder.sequence("ReferencedImageSequence", in: item, items: references.map { reference in { writeReference(reference, $0) } })
                    }
                }
            })
        }
        // Presentation View Description: no anatomy nor view coded.
        builder.sequence("AnatomicRegionSequence", items: [])
        builder.sequence("ViewCodeSequence", items: [])
        builder.set("ImageLaterality", "")
        let writeClassification = { (classification: Classification, item: DataItem) in
            builder.set("ComponentType", classification.componentType.rawValue, in: item)
            builder.sequence("ComponentInputSequence", in: item, items: classification.inputs.enumerated().map { index, input in
                { inputItem in
                    builder.set("VolumetricPresentationInputIndex", us([input]), vr: .US, in: inputItem)
                    if let bits = classification.bitsMapped.indices.contains(index) ? classification.bitsMapped[index] : nil {
                        builder.set("BitsMappedToColorLookupTable", us([bits]), vr: .US, in: inputItem)
                    }
                }
            })
            if let description = classification.transferDescription { builder.set("RGBATransferFunctionDescription", description, in: item) }
            builder.set("RGBLUTTransferFunction", classification.rgbFunction.rawValue, in: item)
            if let alpha = classification.alphaFunction { builder.set("AlphaLUTTransferFunction", alpha.rawValue, in: item) }
            func table(_ color: String, _ lut: DICOMLookupTable?) {
                guard let lut else { return }
                builder.set("\(color)PaletteColorLookupTableDescriptor",
                            us([lut.entries.count == 65536 ? 0 : lut.entries.count, lut.firstValueMapped, lut.bitsPerEntry]), vr: .US, in: item)
                builder.set("\(color)PaletteColorLookupTableData", us(lut.entries.map(Int.init)), vr: .OW, in: item)
            }
            if classification.rgbFunction == .table {
                table("Red", classification.red)
                table("Green", classification.green)
                table("Blue", classification.blue)
            }
            if classification.alphaFunction == .table { table("Alpha", classification.alpha) }
        }
        let writeCompositors = {
            builder.sequence("PresentationStateCompositorComponentSequence", items: compositors.map { weights in
                { item in
                    builder.sequence("WeightingTransferFunctionSequence", in: item, items: weights.map { table in
                        { lut in
                            builder.set("LUTDescriptor", us([table.count == 65536 ? 0 : table.count, 0, 8]), vr: .US, in: lut)
                            builder.set("LUTData", us(table.map(Int.init)), vr: .OW, in: lut)
                        }
                    })
                }
            })
        }
        if let mpr {
            // Multi-Planar Reconstruction Geometry.
            builder.set("MultiPlanarReconstructionStyle", "PLANAR")
            builder.set("MPRThicknessType", mpr.slabThickness == nil ? "THIN" : "SLAB")
            if let thickness = mpr.slabThickness { builder.set("MPRSlabThickness", fd([thickness]), vr: .FD) }
            builder.set("MPRTopLeftHandCorner", fd(mpr.topLeft), vr: .FD)
            builder.set("MPRViewWidthDirection", fd(mpr.widthDirection), vr: .FD)
            builder.set("MPRViewWidth", fd([mpr.width]), vr: .FD)
            builder.set("MPRViewHeightDirection", fd(mpr.heightDirection), vr: .FD)
            builder.set("MPRViewHeight", fd([mpr.height]), vr: .FD)
            // MPR Volumetric Presentation State Display.
            builder.set("PixelPresentation", pixelPresentation)
            if pixelPresentation == "TRUE_COLOR" {
                builder.sequence("PresentationStateClassificationComponentSequence", items: classifications.map { classification in
                    { writeClassification(classification, $0) }
                })
                writeCompositors()
            } else {
                builder.set("PresentationLUTShape", presentationShape ?? "IDENTITY")
            }
        }
        if let render {
            // Volume Render Geometry.
            builder.set("RenderProjection", render.projection.rawValue)
            builder.set("ViewpointPosition", fd(render.viewpoint), vr: .FD)
            builder.set("ViewpointLookAtPoint", fd(render.lookAt), vr: .FD)
            builder.set("ViewpointUpDirection", fd(render.up), vr: .FD)
            builder.set("RenderFieldOfView", fd(render.fieldOfView), vr: .FD)
            builder.set("RenderingMethod", render.renderingMethod.rawValue)
            if let step = render.samplingStepSize { builder.set("SamplingStepSize", fd([step]), vr: .FD) }
            // Render Shading.
            if let shading {
                builder.set("ShadingStyle", shading.style.rawValue)
                builder.set("AmbientReflectionIntensity", fd([shading.ambient]), vr: .FD)
                if let light = shading.lightDirection { builder.set("LightDirection", fd(light), vr: .FD) }
                if let diffuse = shading.diffuse { builder.set("DiffuseReflectionIntensity", fd([diffuse]), vr: .FD) }
                if let specular = shading.specular { builder.set("SpecularReflectionIntensity", fd([specular]), vr: .FD) }
                if let shininess = shading.shininess { builder.set("Shininess", fd([shininess]), vr: .FD) }
            }
            // Render Display.
            builder.set("PixelPresentation", "TRUE_COLOR")
            builder.sequence("VolumeStreamSequence", items: streams.map { stream in
                { item in
                    builder.set("VolumetricPresentationInputSetUID", stream.inputSetUID, in: item)
                    builder.sequence("PresentationStateClassificationComponentSequence", in: item, items: stream.classifications.map { classification in
                        { writeClassification(classification, $0) }
                    })
                }
            })
            writeCompositors()
        }
        if pixelPresentation == "TRUE_COLOR" {
            builder.set("ICCProfile", iccProfile ?? Data(), vr: .OB)
            if let colorSpace { builder.set("ColorSpace", colorSpace) }
        }
        // Presentation Animation.
        if let animation {
            builder.set("PresentationAnimationStyle", animation.style.rawValue)
            if let rate = animation.rate { builder.set("RecommendedAnimationRate", fd([rate]), vr: .FD) }
            if animation.style == .crossCurve || animation.style == .flyThrough {
                builder.sequence("AnimationCurveSequence", items: [{ item in
                    builder.set("NumberOfVolumetricCurvePoints", UInt32(animation.curvePoints.count / 3), vr: .UL, in: item)
                    builder.set("VolumetricCurvePoints", fd(animation.curvePoints), vr: .OD, in: item)
                    if animation.style == .flyThrough { builder.set("VolumetricCurveUpDirections", fd(animation.curveUpDirections), vr: .OD, in: item) }
                }])
                builder.set("AnimationStepSize", fd([animation.stepSize ?? 1]), vr: .FD)
            }
            if animation.style == .swivel { builder.set("SwivelRange", fd([animation.swivelRange ?? 360]), vr: .FD) }
        }
        // Common Instance Reference.
        let study = builder.dataSet.string(forTag: "StudyInstanceUID")
        let here = referencedSeries.filter { $0.studyInstanceUID == nil || $0.studyInstanceUID == study }
        let elsewhere = Dictionary(grouping: referencedSeries.filter { $0.studyInstanceUID != nil && $0.studyInstanceUID != study },
                                   by: { $0.studyInstanceUID ?? "" })
        let writeSeries = { (series: [SeriesReference], parent: DataItem?) in
            builder.sequence("ReferencedSeriesSequence", in: parent, items: series.map { reference in
                { item in
                    builder.set("SeriesInstanceUID", reference.seriesInstanceUID, in: item)
                    builder.sequence("ReferencedInstanceSequence", in: item, items: reference.instances.map { instance in
                        { instanceItem in
                            builder.set("ReferencedSOPClassUID", instance.sopClassUID, in: instanceItem)
                            builder.set("ReferencedSOPInstanceUID", instance.sopInstanceUID, in: instanceItem)
                        }
                    })
                }
            })
        }
        if !here.isEmpty { writeSeries(here, nil) }
        if !elsewhere.isEmpty {
            builder.sequence("StudiesContainingOtherReferencedInstancesSequence", items: elsewhere.keys.sorted().map { uid in
                { item in
                    builder.set("StudyInstanceUID", uid, in: item)
                    writeSeries(elsewhere[uid] ?? [], item)
                }
            })
        }
        return builder.finish()
    }

    /// Writes the state as a DICOM file.
    /// - Parameters:
    ///   - url: where the file goes.
    ///   - context: an instance of the patient and study; nil for a new study.
    public func write(to url: URL, context: DataSet? = nil) throws {
        try dataSet(context: context).writePart10(to: url)
    }

    /// What the IOD requires before the state is written.
    private func check() throws {
        func fail(_ reason: String) -> MakingError { MakingError(description: reason) }
        guard !frameOfReferenceUID.isEmpty else { throw fail("a Frame of Reference UID is needed") }
        guard !label.isEmpty else { throw fail("a Content Label is needed") }
        guard !inputSets.isEmpty, inputSets.allSatisfy({ !$0.images.isEmpty }) else { throw fail("each input set needs its images") }
        guard !inputs.isEmpty else { throw fail("an input is needed") }
        let uids = Set(inputSets.map(\.uid))
        guard inputs.allSatisfy({ uids.contains($0.inputSetUID) }) else { throw fail("an input names an input set that is not defined") }
        guard !referencedSeries.isEmpty else { throw fail("the series of the referenced images are needed") }
        let numbers = Set(croppings.map(\.number))
        let wanted = inputs.flatMap { $0.crop ? $0.croppingIndices : [] } + (globalCrop ? globalCroppingIndices : [])
        guard wanted.allSatisfy(numbers.contains) else { throw fail("a cropping specification applied is not defined") }
        if kind.isPlanarMPR {
            guard let mpr else { throw fail("a Planar MPR state needs its plane") }
            guard mpr.topLeft.count == 3, mpr.widthDirection.count == 3, mpr.heightDirection.count == 3, mpr.width > 0, mpr.height > 0
            else { throw fail("the plane needs a corner, two directions and a size") }
            if let thickness = mpr.slabThickness, !(thickness > 0) { throw fail("a slab thickness is greater than zero") }
            if kind == .planarMPR {
                guard pixelPresentation == "MONOCHROME", inputs.count == 1 else { throw fail("a grayscale Planar MPR state has one input in MONOCHROME") }
            } else {
                guard pixelPresentation == "TRUE_COLOR", !classifications.isEmpty else { throw fail("a compositing Planar MPR state classifies its inputs in TRUE_COLOR") }
                guard compositors.count == classifications.count - 1 else { throw fail("one compositor less than classifications is needed") }
            }
        } else {
            guard let render else { throw fail("a volume rendering state needs its viewpoint") }
            guard render.viewpoint.count == 3, render.lookAt.count == 3, render.up.count == 3, render.fieldOfView.count == 6,
                  render.renderingMethod != .average else { throw fail("the viewpoint needs a position, a point, an up and a field of view") }
            guard !streams.isEmpty, streams.allSatisfy({ !$0.classifications.isEmpty }) else { throw fail("a volume stream with its classification is needed") }
            guard streams.allSatisfy({ uids.contains($0.inputSetUID) }) else { throw fail("a volume stream names an input set that is not defined") }
            guard compositors.count == streams.count - 1 else { throw fail("one compositor less than volume streams is needed") }
            guard pixelPresentation == "TRUE_COLOR" else { throw fail("a volume rendering is in TRUE_COLOR") }
        }
        if pixelPresentation == "TRUE_COLOR", iccProfile?.isEmpty ?? true { throw fail("an ICC Profile is needed in TRUE_COLOR") }
        let classified = (classifications + streams.flatMap(\.classifications))
        let inputNumbers = Set(inputs.map(\.number))
        for classification in classified {
            guard classification.inputs.allSatisfy(inputNumbers.contains) else { throw fail("a classification names an input that is not defined") }
            if classification.rgbFunction == .table, classification.red == nil || classification.green == nil || classification.blue == nil {
                throw fail("a TABLE RGB transfer function needs its three tables")
            }
            if classification.alphaFunction == .table, classification.alpha == nil { throw fail("a TABLE alpha transfer function needs its table") }
        }
    }
}
