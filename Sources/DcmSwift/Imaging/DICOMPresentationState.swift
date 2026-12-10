//
//  DICOMPresentationState.swift
//  DcmSwift
//
//  A Softcopy Presentation State: Grayscale (PS3.3 A.33.1), and what the
//  Color (A.33.2), Pseudo-Color (A.33.3), Blending (A.33.4) and Advanced
//  Blending (A.33.7) ones add: an ICC Profile, a Palette Color LUT, two sets
//  of images blended, several series blended. How images
//  stored elsewhere are to be shown. It names its images, and gives the
//  graphics and the texts drawn over them (C.10.5) in layers (C.10.7), the
//  shutter that masks them (C.7.6.11), the area displayed (C.10.4), the
//  rotation and the flip (C.10.6), and the grayscale transformations
//  (C.11.1, C.11.8, C.11.6). A state that does not hold together is read
//  as far as it goes, and says what is wrong with it.
//

import Foundation

public struct DICOMPresentationState: Sendable, Equatable {
    /// An image the state, or a part of it, applies to.
    public struct ImageReference: Sendable, Equatable {
        public let sopClassUID: String
        public let sopInstanceUID: String
        /// Referenced Frame Number, from 1; empty for every frame.
        public let frames: [Int]

        /// An image, or some of its frames from 1.
        public init(sopClassUID: String, sopInstanceUID: String, frames: [Int] = []) {
            self.sopClassUID = sopClassUID
            self.sopInstanceUID = sopInstanceUID
            self.frames = frames
        }

        public func holds(_ sopInstanceUID: String, frame: Int) -> Bool {
            self.sopInstanceUID == sopInstanceUID && (frames.isEmpty || frames.contains(frame + 1))
        }
    }

    /// What coordinates are counted in.
    public enum Units: String, Sendable {
        /// Pixels of the image, column then row, 0\0 at the top left corner of the first pixel.
        case pixel = "PIXEL"
        /// Fractions of the area displayed, 0\0 at its top left, 1\1 at its bottom right.
        case display = "DISPLAY"
    }

    public struct Point: Sendable, Equatable {
        public let x: Double
        public let y: Double
        public init(x: Double, y: Double) { self.x = x; self.y = y }
    }

    /// An item of Text Object Sequence.
    public struct Text: Sendable, Equatable {
        public let text: String
        /// The box the text is written in, when it has one.
        public let boxUnits: Units
        public let topLeft: Point?
        public let bottomRight: Point?
        /// LEFT, RIGHT or CENTER.
        public let justification: String
        /// The point the text is about, when it has one.
        public let anchorUnits: Units
        public let anchor: Point?
        public let anchorIsVisible: Bool

        /// A text in a box, about a point, or both; one with neither has no place and is not written.
        public init(text: String, boxUnits: Units = .pixel, topLeft: Point? = nil, bottomRight: Point? = nil,
                    justification: String = "LEFT", anchorUnits: Units = .pixel, anchor: Point? = nil, anchorIsVisible: Bool = false) {
            self.text = text
            self.boxUnits = boxUnits
            self.topLeft = topLeft
            self.bottomRight = bottomRight
            self.justification = justification
            self.anchorUnits = anchorUnits
            self.anchor = anchor
            self.anchorIsVisible = anchorIsVisible
        }
    }

    /// An item of Graphic Object Sequence.
    public struct Graphic: Sendable, Equatable {
        public enum Kind: String, Sendable {
            case point = "POINT"
            case polyline = "POLYLINE"
            case interpolated = "INTERPOLATED"
            /// Its center, then a point of its perimeter.
            case circle = "CIRCLE"
            /// The ends of its major axis, then those of its minor axis.
            case ellipse = "ELLIPSE"
        }
        public let kind: Kind
        public let units: Units
        public let points: [Point]
        public let isFilled: Bool

        /// A graphic by its points: one for a point, the vertices of a polyline, the center of a circle then a point
        /// of its perimeter, the ends of the major axis of an ellipse then those of its minor axis.
        public init(kind: Kind, units: Units = .pixel, points: [Point], isFilled: Bool = false) {
            self.kind = kind
            self.units = units
            self.points = points
            self.isFilled = isFilled
        }
    }

    /// An item of Graphic Annotation Sequence: what is drawn in a layer, over some images.
    public struct Annotation: Sendable, Equatable {
        public let layer: String
        /// Empty for every image of the state.
        public let references: [ImageReference]
        public let texts: [Text]
        public let graphics: [Graphic]

        /// What is drawn in a layer, by its name, over the images given; over every image of the state without any.
        public init(layer: String, references: [ImageReference] = [], texts: [Text] = [], graphics: [Graphic] = []) {
            self.layer = layer
            self.references = references
            self.texts = texts
            self.graphics = graphics
        }
    }

    /// An item of Graphic Layer Sequence.
    public struct Layer: Sendable, Equatable {
        public let name: String
        public let order: Int
        public let layerDescription: String?
        /// Recommended Display Grayscale Value, 0 to 65535.
        public let grayscale: Int?
        /// Recommended Display CIELab Value, as written: L, a, b on 16 bits.
        public let cielab: [Int]?

        /// A layer by its name, a Code String, and its order: the lowest is drawn first.
        public init(name: String, order: Int, layerDescription: String? = nil, grayscale: Int? = nil, cielab: [Int]? = nil) {
            self.name = name
            self.order = order
            self.layerDescription = layerDescription
            self.grayscale = grayscale
            self.cielab = cielab
        }
    }

    /// Display Shutter: what lies outside every shape given is masked.
    public struct Shutter: Sendable, Equatable {
        public struct Rectangle: Sendable, Equatable {
            /// Columns and rows of the image, from 1; the edges themselves are shown.
            public let left: Int, right: Int, upper: Int, lower: Int

            public init(left: Int, right: Int, upper: Int, lower: Int) {
                self.left = left
                self.right = right
                self.upper = upper
                self.lower = lower
            }
        }
        public struct Circle: Sendable, Equatable {
            public let centerRow: Int, centerColumn: Int, radius: Int

            public init(centerRow: Int, centerColumn: Int, radius: Int) {
                self.centerRow = centerRow
                self.centerColumn = centerColumn
                self.radius = radius
            }
        }
        public let rectangle: Rectangle?
        public let circle: Circle?
        /// Row and column of each vertex, from 1.
        public let polygon: [(row: Int, column: Int)]
        /// The group of the Overlay Plane of the state that is the shutter (Bitmap Display Shutter).
        public let bitmapGroup: UInt16?
        /// Shutter Presentation Value, a P-Value: 0 is black, 65535 white.
        public let presentationValue: Int?
        /// Shutter Presentation Color CIELab Value (0018,1624), for a color display.
        public var color: DICOMCIELab? = nil

        public init(rectangle: Rectangle?, circle: Circle?, polygon: [(row: Int, column: Int)], bitmapGroup: UInt16?,
                    presentationValue: Int?, color: DICOMCIELab? = nil) {
            self.rectangle = rectangle
            self.circle = circle
            self.polygon = polygon
            self.bitmapGroup = bitmapGroup
            self.presentationValue = presentationValue
            self.color = color
        }

        /// Whether it masks anything: a shape, or a bitmap.
        public var isEmpty: Bool { rectangle == nil && circle == nil && polygon.count < 3 && bitmapGroup == nil }

        /// The shutter an image carries for a frame, from 0 (PS3.3 C.7.6.11, C.7.6.15): that of the Frame Display
        /// Shutter Sequence (0018,9472) of its functional groups, else that of the image; nil without one.
        public static func ofImage(_ dataSet: DataSet, frame: Int = 0) -> Shutter? {
            var issues: [Issue] = []
            if let macro = DICOMFunctionalGroups(dataSet: dataSet).macro("FrameDisplayShutterSequence", frame: frame) {
                return read(DICOMAttributeScope(item: macro.item), issues: &issues)
            }
            return read(DICOMAttributeScope(dataset: dataSet), issues: &issues)
        }

        /// The shutter of Display Shutter and Bitmap Display Shutter attributes; nil without Shutter Shape.
        static func read(_ scope: DICOMAttributeScope, issues: inout [Issue]) -> Shutter? {
            let shapes = scope.strings("ShutterShape").filter { !$0.isEmpty }
            guard !shapes.isEmpty else { return nil }
            var rectangle: Shutter.Rectangle?, circle: Shutter.Circle?, polygon: [(row: Int, column: Int)] = [], bitmap: UInt16?
            for shape in shapes {
                switch shape {
                case "RECTANGULAR":
                    if let left = scope.integer("ShutterLeftVerticalEdge"), let right = scope.integer("ShutterRightVerticalEdge"),
                       let upper = scope.integer("ShutterUpperHorizontalEdge"), let lower = scope.integer("ShutterLowerHorizontalEdge") {
                        rectangle = .init(left: left, right: right, upper: upper, lower: lower)
                    } else { issues.append(.shutterIncomplete(shape)) }
                case "CIRCULAR":
                    let center = scope.numbers("CenterOfCircularShutter")
                    if center.count >= 2, let radius = scope.integer("RadiusOfCircularShutter") {
                        circle = .init(centerRow: Int(center[0]), centerColumn: Int(center[1]), radius: radius)
                    } else { issues.append(.shutterIncomplete(shape)) }
                case "POLYGONAL":
                    let vertices = scope.numbers("VerticesOfThePolygonalShutter")
                    if vertices.count >= 6 {
                        polygon = stride(from: 0, to: vertices.count - 1, by: 2).map { (Int(vertices[$0]), Int(vertices[$0 + 1])) }
                    } else { issues.append(.shutterIncomplete(shape)) }
                case "BITMAP":
                    if let group = scope.integer("ShutterOverlayGroup") { bitmap = UInt16(truncatingIfNeeded: group) }
                    else { issues.append(.shutterIncomplete(shape)) }
                default: issues.append(.shutterIncomplete(shape))
                }
            }
            let color = scope.element("ShutterPresentationColorCIELabValue").flatMap { element in
                DICOMCIELab(scaled: scope.words(of: element).map(Int.init))
            }
            return Shutter(rectangle: rectangle, circle: circle, polygon: polygon, bitmapGroup: bitmap,
                           presentationValue: scope.integer("ShutterPresentationValue"), color: color)
        }

        public static func == (a: Shutter, b: Shutter) -> Bool {
            a.rectangle == b.rectangle && a.circle == b.circle && a.bitmapGroup == b.bitmapGroup && a.color == b.color
                && a.presentationValue == b.presentationValue && a.polygon.count == b.polygon.count
                && zip(a.polygon, b.polygon).allSatisfy { $0.row == $1.row && $0.column == $1.column }
        }

        /// Whether a pixel of the image, from 0, is masked by the shapes; the bitmap is not looked at.
        public func masks(row: Int, column: Int) -> Bool {
            if let rectangle, column + 1 < rectangle.left || column + 1 > rectangle.right
                || row + 1 < rectangle.upper || row + 1 > rectangle.lower { return true }
            if let circle {
                let dx = Double(column + 1 - circle.centerColumn), dy = Double(row + 1 - circle.centerRow)
                if dx * dx + dy * dy > Double(circle.radius * circle.radius) { return true }
            }
            if polygon.count >= 3 {
                // Even-odd, at the center of the pixel.
                let x = Double(column) + 0.5, y = Double(row) + 0.5
                var inside = false
                var last = polygon[polygon.count - 1]
                for vertex in polygon {
                    let ax = Double(vertex.column) - 0.5, ay = Double(vertex.row) - 0.5
                    let bx = Double(last.column) - 0.5, by = Double(last.row) - 0.5
                    if (ay > y) != (by > y), x < (bx - ax) * (y - ay) / (by - ay) + ax { inside.toggle() }
                    last = vertex
                }
                if !inside { return true }
            }
            return false
        }
    }

    /// An item of Displayed Area Selection Sequence.
    public struct DisplayedArea: Sendable, Equatable {
        public let references: [ImageReference]
        /// Column and row, from 1, of the pixels at its corners, both shown.
        public let left: Int, top: Int, right: Int, bottom: Int
        /// SCALE TO FIT, TRUE SIZE or MAGNIFY.
        public let sizeMode: String
        /// Presentation Pixel Spacing, row then column, in mm.
        public let pixelSpacing: [Double]?
        /// Presentation Pixel Aspect Ratio, vertical then horizontal.
        public let aspectRatio: [Int]?
        public let magnification: Double?

        /// An area by the pixels at its corners, column and row from 1, for the images given; for every image of
        /// the state without any.
        public init(references: [ImageReference] = [], left: Int, top: Int, right: Int, bottom: Int, sizeMode: String = "SCALE TO FIT",
                    pixelSpacing: [Double]? = nil, aspectRatio: [Int]? = nil, magnification: Double? = nil) {
            self.references = references
            self.left = left
            self.top = top
            self.right = right
            self.bottom = bottom
            self.sizeMode = sizeMode
            self.pixelSpacing = pixelSpacing
            self.aspectRatio = aspectRatio
            self.magnification = magnification
        }
    }

    /// An item of Softcopy VOI LUT Sequence.
    public struct VOI: Sendable, Equatable {
        public let references: [ImageReference]
        public let center: Double?
        public let width: Double?
        public let explanation: String?
        /// VOI LUT Function: LINEAR when absent.
        public let function: String
        /// Whether it gives a table (VOI LUT Sequence) in place of a window.
        public let hasTable: Bool

        /// A window, in the values the Modality LUT of the state gives, for the images given; for every image of
        /// the state without any.
        public init(references: [ImageReference] = [], center: Double, width: Double, explanation: String? = nil, function: String = "LINEAR") {
            self.references = references
            self.center = center
            self.width = width
            self.explanation = explanation
            self.function = function
            hasTable = false
        }

        init(references: [ImageReference], center: Double?, width: Double?, explanation: String?, function: String, hasTable: Bool) {
            self.references = references
            self.center = center
            self.width = width
            self.explanation = explanation
            self.function = function
            self.hasTable = hasTable
        }
    }

    /// The class of the state, as far as its content is read here.
    public enum Kind: String, Sendable, Equatable, CaseIterable {
        /// Grayscale Softcopy Presentation State (PS3.3 A.33.1).
        case grayscale = "1.2.840.10008.5.1.4.1.1.11.1"
        /// Color Softcopy Presentation State (A.33.2): true color images, through an ICC Profile.
        case color = "1.2.840.10008.5.1.4.1.1.11.2"
        /// Pseudo-Color Softcopy Presentation State (A.33.3): grayscale images through a Palette Color LUT.
        case pseudoColor = "1.2.840.10008.5.1.4.1.1.11.3"
        /// Blending Softcopy Presentation State (A.33.4): a set of images superimposed in color on another.
        case blending = "1.2.840.10008.5.1.4.1.1.11.4"
        /// Advanced Blending Presentation State (A.33.7): several series, each through its window or thresholds and palette, blended by steps.
        case advancedBlending = "1.2.840.10008.5.1.4.1.1.11.8"
        /// XA/XRF Grayscale Softcopy Presentation State Storage (A.33.6): a grayscale state with the mask
        /// subtraction of an angiography.
        case xaxrfGrayscale = "1.2.840.10008.5.1.4.1.1.11.5"
        /// Any other class (volumetric…): what it shares with a grayscale state is read, the rest is not.
        case other = ""
    }

    /// One of the two sets of images of a Blending Sequence (0070,0402).
    public struct BlendingSet: Sendable, Equatable {
        public let studyInstanceUID: String?
        /// The Series Instance UID of each Item of its Referenced Series Sequence.
        public let seriesInstanceUIDs: [String]
        public let references: [ImageReference]
        /// The Window Center and Width of the first Item of its Softcopy VOI LUT Sequence.
        public let window: (center: Double, width: Double)?

        public static func == (a: BlendingSet, b: BlendingSet) -> Bool {
            a.studyInstanceUID == b.studyInstanceUID && a.seriesInstanceUIDs == b.seriesInstanceUIDs && a.references == b.references
                && a.window?.center == b.window?.center && a.window?.width == b.window?.width
        }
    }

    /// The Presentation State Blending Module (C.11.14): the set shown in
    /// gray, the set laid over it through the palette of the state, and how opaque.
    public struct Blending: Sendable, Equatable {
        public let underlying: BlendingSet
        public let superimposed: BlendingSet
        /// Relative Opacity (0070,0403): 1 for the superimposed set alone, 0 for the underlying one alone.
        public let relativeOpacity: Double
    }

    public enum Issue: Sendable, Equatable {
        /// The SOP Class is one whose own content is not read: what it shares with a grayscale state is.
        case otherSOPClass(String)
        /// The Palette Color Lookup Table of the state cannot be used, and why.
        case paletteUnreadable(String)
        /// A Pseudo-Color or Blending state without a Palette Color Lookup Table.
        case noPalette
        /// A Blending state whose Blending Sequence does not hold an underlying and a superimposed set and their opacity.
        case blendingIncomplete
        /// An Advanced Blending state without an Item in Advanced Blending Sequence.
        case advancedBlendingWithoutInput
        /// The Blending Input Numbers of the inputs are not the ordinals from 1.
        case blendingInputNumbers([Int])
        /// A threshold of an input of an unknown type, or without the values its type needs.
        case thresholdUnreadable(input: Int, type: String, values: Int)
        /// A Blending Mode other than EQUAL and FOREGROUND.
        case blendingModeUnknown(String)
        /// An Item of Blending Display Sequence whose inputs or Relative Opacity do not fit its mode, by its place from 1.
        case blendingStepUnreadable(step: Int)
        /// The blending steps do not make a single output from the inputs: a missing input, a number given twice, or no last step.
        case blendingWithoutOutput
        /// No Referenced Series Sequence, or no image in it.
        case noReferencedImage
        /// A part of the state names an image the state does not reference.
        case imageNotReferenced(part: String, sopInstanceUID: String)
        /// An annotation lies in a layer that Graphic Layer Sequence does not define.
        case layerNotDefined(String)
        /// A graphic of an unknown type, or without enough points for its type.
        case graphicUnreadable(type: String, points: Int)
        /// A text with neither a box nor an anchor point.
        case textWithoutPlace(String)
        /// Shutter Shape names a shape whose attributes are missing.
        case shutterIncomplete(String)
        /// Image Rotation is not 0, 90, 180 or 270.
        case rotation(Int)
        /// A Displayed Area without its two corners.
        case areaIncomplete
        /// No Softcopy Presentation LUT: neither a shape nor a table.
        case noPresentationLUT
    }

    public let sopClassUID: String
    public let kind: Kind
    /// The Palette Color Lookup Table of the state (C.7.9), or the well-known one its Palette Color Lookup Table UID names.
    public let palette: DICOMColorPalette?
    /// ICC Profile (0028,2000) of the state (C.11.15).
    public let iccProfile: Data?
    public let blending: Blending?
    /// The inputs and the steps of an Advanced Blending state.
    public let advancedBlending: AdvancedBlending?
    /// The masks of an XA/XRF state (C.11.19) and how its frames are to be seen (C.11.21); nil without a Mask
    /// Subtraction Sequence.
    public let mask: DICOMMaskSubtraction?
    public let sopInstanceUID: String
    public let label: String?
    public let stateDescription: String?
    public let creator: String?
    /// Presentation Creation Date and Time, as written.
    public let created: String?
    public let references: [ImageReference]
    public let annotations: [Annotation]
    public let layers: [Layer]
    public let shutter: Shutter?
    public let areas: [DisplayedArea]
    /// Image Rotation, clockwise, in degrees: 0, 90, 180 or 270; nil without a Spatial Transformation.
    public let rotation: Int?
    /// Image Horizontal Flip, after the rotation.
    public let isFlipped: Bool
    public let windows: [VOI]
    /// Rescale Intercept and Slope of the state, when it gives them.
    public let rescale: (intercept: Double, slope: Double)?
    public let hasModalityTable: Bool
    /// Presentation LUT Shape: IDENTITY or INVERSE.
    public let presentationShape: String?
    public let hasPresentationTable: Bool
    public let issues: [Issue]

    public static func == (a: DICOMPresentationState, b: DICOMPresentationState) -> Bool {
        a.sopInstanceUID == b.sopInstanceUID && a.references == b.references && a.annotations == b.annotations
            && a.layers == b.layers && a.shutter == b.shutter && a.areas == b.areas && a.rotation == b.rotation
            && a.isFlipped == b.isFlipped && a.windows == b.windows && a.presentationShape == b.presentationShape
            && a.issues == b.issues && a.kind == b.kind && a.palette == b.palette && a.iccProfile == b.iccProfile
            && a.blending == b.blending && a.advancedBlending == b.advancedBlending && a.mask == b.mask
    }

    /// Grayscale Softcopy Presentation State Storage.
    public static let grayscaleSOPClassUID = "1.2.840.10008.5.1.4.1.1.11.1"

    /// Whether a Data Set is a presentation state: by its SOP Class, or by its Modality; a Structured Display is not.
    public static func isPresentationState(_ dataSet: DataSet) -> Bool {
        let scope = DICOMAttributeScope(dataset: dataSet)
        let sopClass = scope.strings("SOPClassUID").first ?? ""
        // A Structured Display is of modality PR too, but presents no image itself.
        guard sopClass != DICOMStructuredDisplay.sopClassUID else { return false }
        return sopClass.hasPrefix("1.2.840.10008.5.1.4.1.1.11.") || scope.strings("Modality").first == "PR"
    }

    /// Whether the state references a frame of an image, from 0.
    public func applies(to sopInstanceUID: String, frame: Int = 0) -> Bool {
        references.contains { $0.holds(sopInstanceUID, frame: frame) }
    }

    /// Whether the state applies to a frame of an image of a series: by its references, or, for an Advanced Blending
    /// state, by an input that stands for every image of the series.
    public func applies(to sopInstanceUID: String, frame: Int = 0, seriesInstanceUID: String?) -> Bool {
        applies(to: sopInstanceUID, frame: frame)
            || advancedBlending?.input(holding: sopInstanceUID, frame: frame, seriesInstanceUID: seriesInstanceUID) != nil
    }

    private static func holds(_ references: [ImageReference], _ sopInstanceUID: String, _ frame: Int) -> Bool {
        references.isEmpty || references.contains { $0.holds(sopInstanceUID, frame: frame) }
    }

    /// The annotations drawn over a frame of an image, in the order of their layers.
    public func annotations(for sopInstanceUID: String, frame: Int = 0) -> [Annotation] {
        let order = Dictionary(layers.map { ($0.name, $0.order) }, uniquingKeysWith: { first, _ in first })
        return annotations.enumerated()
            .filter { Self.holds($0.element.references, sopInstanceUID, frame) }
            .sorted { (order[$0.element.layer] ?? Int.max, $0.offset) < (order[$1.element.layer] ?? Int.max, $1.offset) }
            .map(\.element)
    }

    public func area(for sopInstanceUID: String, frame: Int = 0) -> DisplayedArea? {
        areas.first { Self.holds($0.references, sopInstanceUID, frame) }
    }

    public func window(for sopInstanceUID: String, frame: Int = 0) -> VOI? {
        windows.first { Self.holds($0.references, sopInstanceUID, frame) }
    }

    /// Reads a presentation state; nil when the Data Set is not one.
    public init?(dataSet: DataSet) {
        guard Self.isPresentationState(dataSet) else { return nil }
        let scope = DICOMAttributeScope(dataset: dataSet)
        var issues: [Issue] = []
        func text(_ scope: DICOMAttributeScope, _ keyword: String) -> String? {
            var value = scope.strings(keyword).joined(separator: "\\")
            // A date or a time is not kept as text: read as written.
            if value.isEmpty, let data = scope.element(keyword).flatMap({ try? $0.loadData() }) {
                value = String(decoding: data, as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
            }
            return value.isEmpty ? nil : value
        }
        func images(_ scope: DICOMAttributeScope) -> [ImageReference] {
            scope.items("ReferencedImageSequence").map { item in
                let image = DICOMAttributeScope(item: item)
                return ImageReference(sopClassUID: image.strings("ReferencedSOPClassUID").first ?? "",
                                      sopInstanceUID: image.strings("ReferencedSOPInstanceUID").first ?? "",
                                      frames: (image.doubles("ReferencedFrameNumber") ?? []).map { Int($0) })
            }
        }
        func points(_ values: [Double]) -> [Point] {
            stride(from: 0, to: values.count - 1, by: 2).map { Point(x: values[$0], y: values[$0 + 1]) }
        }

        sopClassUID = scope.strings("SOPClassUID").first ?? ""
        sopInstanceUID = scope.strings("SOPInstanceUID").first ?? ""
        let kind = Kind(rawValue: sopClassUID) ?? .other
        self.kind = kind
        if kind == .other, sopClassUID != Self.grayscaleSOPClassUID { issues.append(.otherSOPClass(sopClassUID)) }
        // The palette that colors the images of a Pseudo-Color state, and the superimposed ones of a Blending state.
        var palette: DICOMColorPalette?
        do {
            palette = try DICOMColorPalette(supplementalIn: dataSet)
        } catch {
            issues.append(.paletteUnreadable(String(describing: error)))
        }
        if palette == nil { palette = scope.strings("PaletteColorLookupTableUID").first.flatMap(DICOMColorPalette.init(uid:)) }
        self.palette = palette
        if palette == nil, kind == .pseudoColor || kind == .blending,
           !issues.contains(where: { if case .paletteUnreadable = $0 { true } else { false } }) {
            issues.append(.noPalette)
        }
        iccProfile = scope.element("ICCProfile").flatMap { try? $0.loadData() }.flatMap { $0.isEmpty ? nil : $0 }
        var blending: Blending?
        if kind == .blending {
            func set(_ position: String) -> BlendingSet? {
                guard let item = scope.items("BlendingSequence").first(where: { DICOMAttributeScope(item: $0).strings("BlendingPosition").first == position })
                else { return nil }
                let part = DICOMAttributeScope(item: item)
                let series = part.items("ReferencedSeriesSequence").map(DICOMAttributeScope.init(item:))
                let voi = part.items("SoftcopyVOILUTSequence").first.map(DICOMAttributeScope.init(item:))
                var window: (center: Double, width: Double)?
                if let center = voi?.doubles("WindowCenter")?.first, let width = voi?.doubles("WindowWidth")?.first { window = (center, width) }
                return BlendingSet(studyInstanceUID: part.strings("StudyInstanceUID").first,
                                   seriesInstanceUIDs: series.compactMap { $0.strings("SeriesInstanceUID").first },
                                   references: series.flatMap(images), window: window)
            }
            if let underlying = set("UNDERLYING"), let superimposed = set("SUPERIMPOSED"),
               let opacity = scope.numbers("RelativeOpacity").first, (0...1).contains(opacity) {
                blending = Blending(underlying: underlying, superimposed: superimposed, relativeOpacity: opacity)
            } else {
                issues.append(.blendingIncomplete)
            }
        }
        self.blending = blending
        let advancedBlending = kind == .advancedBlending ? Self.readAdvancedBlending(scope, issues: &issues) : nil
        self.advancedBlending = advancedBlending
        mask = DICOMMaskSubtraction(dataSet: dataSet, frameCount: Int.max)
        label = text(scope, "ContentLabel")
        stateDescription = text(scope, "ContentDescription")
        creator = text(scope, "ContentCreatorName")
        created = [text(scope, "PresentationCreationDate"), text(scope, "PresentationCreationTime")].compactMap { $0 }
            .joined(separator: " ").nilIfEmpty

        // A Blending state references its images in its two sets: the state applies to the underlying ones.
        // An Advanced Blending state references them in its inputs: it applies to each.
        let references = blending?.underlying.references ?? advancedBlending?.inputs.flatMap(\.references)
            ?? scope.items("ReferencedSeriesSequence").flatMap { images(DICOMAttributeScope(item: $0)) }
        self.references = references
        if references.isEmpty, advancedBlending == nil, kind != .advancedBlending { issues.append(.noReferencedImage) }
        func check(_ part: String, _ named: [ImageReference]) {
            for image in named where !references.contains(where: { $0.sopInstanceUID == image.sopInstanceUID }) {
                issues.append(.imageNotReferenced(part: part, sopInstanceUID: image.sopInstanceUID))
            }
        }

        let layers = scope.items("GraphicLayerSequence").map { item -> Layer in
            let layer = DICOMAttributeScope(item: item)
            return Layer(name: layer.strings("GraphicLayer").first ?? "", order: layer.integer("GraphicLayerOrder") ?? 0,
                         layerDescription: text(layer, "GraphicLayerDescription"),
                         grayscale: layer.integer("GraphicLayerRecommendedDisplayGrayscaleValue"),
                         cielab: layer.element("GraphicLayerRecommendedDisplayCIELabValue").map { layer.words(of: $0).map(Int.init) })
        }
        self.layers = layers

        annotations = scope.items("GraphicAnnotationSequence").map { item -> Annotation in
            let annotation = DICOMAttributeScope(item: item)
            let named = images(annotation)
            check("GraphicAnnotationSequence", named)
            let layer = annotation.strings("GraphicLayer").first ?? ""
            if !layers.contains(where: { $0.name == layer }), !issues.contains(.layerNotDefined(layer)) {
                issues.append(.layerNotDefined(layer))
            }
            let texts = annotation.items("TextObjectSequence").map { item -> Text in
                let object = DICOMAttributeScope(item: item)
                let value = (object.element("UnformattedTextValue")?.value as? String ?? "")
                    .trimmingCharacters(in: CharacterSet(charactersIn: " \0"))
                let topLeft = points(object.numbers("BoundingBoxTopLeftHandCorner")).first
                let bottomRight = points(object.numbers("BoundingBoxBottomRightHandCorner")).first
                let anchor = points(object.numbers("AnchorPoint")).first
                if (topLeft == nil || bottomRight == nil) && anchor == nil { issues.append(.textWithoutPlace(value)) }
                return Text(text: value, boxUnits: Units(rawValue: object.strings("BoundingBoxAnnotationUnits").first ?? "") ?? .pixel,
                            topLeft: topLeft, bottomRight: bottomRight,
                            justification: object.strings("BoundingBoxTextHorizontalJustification").first ?? "LEFT",
                            anchorUnits: Units(rawValue: object.strings("AnchorPointAnnotationUnits").first ?? "") ?? .pixel,
                            anchor: anchor, anchorIsVisible: object.strings("AnchorPointVisibility").first == "Y")
            }
            let graphics = annotation.items("GraphicObjectSequence").compactMap { item -> Graphic? in
                let object = DICOMAttributeScope(item: item)
                let type = object.strings("GraphicType").first ?? ""
                let found = points(object.numbers("GraphicData"))
                let needed: [Graphic.Kind: Int] = [.point: 1, .polyline: 2, .interpolated: 2, .circle: 2, .ellipse: 4]
                guard let kind = Graphic.Kind(rawValue: type), found.count >= (needed[kind] ?? 1) else {
                    issues.append(.graphicUnreadable(type: type, points: found.count))
                    return nil
                }
                return Graphic(kind: kind, units: Units(rawValue: object.strings("GraphicAnnotationUnits").first ?? "") ?? .pixel,
                               points: found, isFilled: object.strings("GraphicFilled").first == "Y")
            }
            return Annotation(layer: layer, references: named, texts: texts, graphics: graphics)
        }

        // Display Shutter (C.7.6.11) and Bitmap Display Shutter (C.7.6.15).
        // An XA/XRF state holds its shapes in Frame Display Shutter Sequence (C.11.20): the first item is read.
        var shutter = Shutter.read(scope, issues: &issues)
        if shutter == nil, let item = scope.items("FrameDisplayShutterSequence").first,
           let read = Shutter.read(DICOMAttributeScope(item: item), issues: &issues) {
            shutter = Shutter(rectangle: read.rectangle, circle: read.circle, polygon: read.polygon, bitmapGroup: read.bitmapGroup,
                              presentationValue: read.presentationValue ?? scope.integer("ShutterPresentationValue"),
                              color: read.color ?? scope.element("ShutterPresentationColorCIELabValue").flatMap { element in
                                  DICOMCIELab(scaled: scope.words(of: element).map(Int.init))
                              })
        }
        self.shutter = shutter

        areas = scope.items("DisplayedAreaSelectionSequence").compactMap { item -> DisplayedArea? in
            let area = DICOMAttributeScope(item: item)
            let named = images(area)
            check("DisplayedAreaSelectionSequence", named)
            let topLeft = area.numbers("DisplayedAreaTopLeftHandCorner"), bottomRight = area.numbers("DisplayedAreaBottomRightHandCorner")
            guard topLeft.count >= 2, bottomRight.count >= 2 else {
                issues.append(.areaIncomplete)
                return nil
            }
            return DisplayedArea(references: named, left: Int(topLeft[0]), top: Int(topLeft[1]),
                                 right: Int(bottomRight[0]), bottom: Int(bottomRight[1]),
                                 sizeMode: area.strings("PresentationSizeMode").first ?? "SCALE TO FIT",
                                 pixelSpacing: area.doubles("PresentationPixelSpacing"),
                                 aspectRatio: area.doubles("PresentationPixelAspectRatio")?.map { Int($0) },
                                 magnification: area.numbers("PresentationPixelMagnificationRatio").first)
        }

        if let turned = scope.integer("ImageRotation") {
            if [0, 90, 180, 270].contains(turned) {
                rotation = turned
            } else {
                rotation = 0
                issues.append(.rotation(turned))
            }
        } else {
            rotation = scope.element("ImageHorizontalFlip") == nil ? nil : 0
        }
        isFlipped = scope.strings("ImageHorizontalFlip").first == "Y"

        windows = scope.items("SoftcopyVOILUTSequence").map { item -> VOI in
            let voi = DICOMAttributeScope(item: item)
            let named = images(voi)
            check("SoftcopyVOILUTSequence", named)
            return VOI(references: named, center: voi.doubles("WindowCenter")?.first, width: voi.doubles("WindowWidth")?.first,
                       explanation: text(voi, "WindowCenterWidthExplanation"),
                       function: voi.strings("VOILUTFunction").first.flatMap { $0.isEmpty ? nil : $0 } ?? "LINEAR",
                       hasTable: !voi.items("VOILUTSequence").isEmpty)
        }
        if let intercept = scope.doubles("RescaleIntercept")?.first, let slope = scope.doubles("RescaleSlope")?.first {
            rescale = (intercept, slope)
        } else {
            rescale = nil
        }
        hasModalityTable = !scope.items("ModalityLUTSequence").isEmpty
        presentationShape = scope.strings("PresentationLUTShape").first.flatMap { $0.isEmpty ? nil : $0 }
        hasPresentationTable = !scope.items("PresentationLUTSequence").isEmpty
        // The output of an Advanced Blending state is in color: it has no Presentation LUT.
        if presentationShape == nil && !hasPresentationTable, kind != .advancedBlending { issues.append(.noPresentationLUT) }
        self.issues = issues
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

extension DICOMAttributeScope {
    /// Every value of a numeric attribute, binary (US, SS, UL, SL, FL, FD, OF, OD) or text (IS, DS).
    func numbers(_ keyword: String) -> [Double] {
        guard let element = element(keyword) else { return [] }
        let size: Int
        switch element.vr {
        case .US, .SS: size = 2
        case .UL, .SL, .FL, .OF: size = 4
        case .FD, .OD: size = 8
        default: return doubles(keyword) ?? []
        }
        guard let data = try? element.loadData() else { return [] }
        let bytes = [UInt8](data)
        let bigEndian = element.byteOrder == .BigEndian
        return stride(from: 0, to: bytes.count - size + 1, by: size).map { at -> Double in
            var raw: UInt64 = 0
            for index in 0..<size { raw |= UInt64(bytes[at + (bigEndian ? size - 1 - index : index)]) << UInt64(8 * index) }
            switch element.vr {
            case .US: return Double(raw)
            case .SS: return Double(Int16(truncatingIfNeeded: raw))
            case .UL: return Double(raw)
            case .SL: return Double(Int32(truncatingIfNeeded: raw))
            case .FL, .OF: return Double(Float(bitPattern: UInt32(truncatingIfNeeded: raw)))
            default: return Double(bitPattern: raw)
            }
        }
    }
}
