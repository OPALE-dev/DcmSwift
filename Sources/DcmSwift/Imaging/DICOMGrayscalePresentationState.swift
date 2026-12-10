//
//  DICOMGrayscalePresentationState.swift
//  DcmSwift
//
//  A Grayscale Softcopy Presentation State made (PS3.3 A.33.1): how images
//  of a study are to be shown, as a new instance of that study; the images
//  are not changed. Its identification (C.11.10) and the images it applies
//  to (C.11.11), the area displayed (C.10.4), the rotation and the flip
//  (C.10.6), the rescale of the images (C.11.1), the window (C.11.8), the
//  Presentation LUT Shape (C.11.6), the graphics and the texts (C.10.5) in
//  their layers (C.10.7), and the shapes of a shutter (C.7.6.11, C.11.12).
//

import Foundation

extension DICOMPresentationState {
    /// What a Grayscale Softcopy Presentation State to make holds.
    public struct Grayscale: Sendable {
        /// A series of the study and the images of it the state applies to: an Item of Referenced Series Sequence.
        public struct Series: Sendable, Equatable {
            public var seriesInstanceUID: String
            public var images: [ImageReference]

            public init(seriesInstanceUID: String, images: [ImageReference]) {
                self.seriesInstanceUID = seriesInstanceUID
                self.images = images
            }
        }

        /// The images the state applies to, by series: all of the study of the state, and of one SOP Class (C.11.11).
        public var series: [Series]
        /// Content Label (0070,0080), made a Code String: capitals, digits, spaces and underscores, 16 at most.
        public var label: String
        /// Content Description (0070,0081).
        public var stateDescription: String
        /// Content Creator's Name (0070,0084), a person name.
        public var creator: String
        /// The area displayed of the images: one at least, the Displayed Area module being mandatory. An area
        /// without images is that of every image of the state.
        public var areas: [DisplayedArea]
        /// Image Rotation, clockwise, in degrees: 0, 90, 180 or 270; nil for no Spatial Transformation.
        public var rotation: Int?
        /// Image Horizontal Flip, after the rotation.
        public var isFlipped: Bool
        /// The rescale the windows are counted after (Modality LUT, C.11.1): that of the images when they have
        /// one, since a state replaces it; nil for stored values.
        public var rescale: (intercept: Double, slope: Double, type: String)?
        /// The windows; those that give a table are not written.
        public var windows: [VOI]
        /// Presentation LUT Shape: IDENTITY, the lowest value black, or INVERSE, the lowest value white whatever
        /// the Photometric Interpretation of the images.
        public var presentationShape: String
        public var annotations: [Annotation]
        /// The layers of the annotations; one an annotation names and that is not given is added after them.
        public var layers: [Layer]
        /// The shapes of a shutter; a bitmap is not written.
        public var shutter: Shutter?
        /// The equipment that makes the state; "DcmSwift" when none is given.
        public var equipment: DICOMStructuredReport.Equipment?

        public init(series: [Series], label: String, stateDescription: String = "", creator: String = "", areas: [DisplayedArea],
                    rotation: Int? = nil, isFlipped: Bool = false, rescale: (intercept: Double, slope: Double, type: String)? = nil,
                    windows: [VOI] = [], presentationShape: String = "IDENTITY", annotations: [Annotation] = [], layers: [Layer] = [],
                    shutter: Shutter? = nil, equipment: DICOMStructuredReport.Equipment? = nil) {
            self.series = series
            self.label = label
            self.stateDescription = stateDescription
            self.creator = creator
            self.areas = areas
            self.rotation = rotation
            self.isFlipped = isFlipped
            self.rescale = rescale
            self.windows = windows
            self.presentationShape = presentationShape
            self.annotations = annotations
            self.layers = layers
            self.shutter = shutter
            self.equipment = equipment
        }

        /// A new Grayscale Softcopy Presentation State instance of the study of `context`.
        ///
        /// - Parameters:
        ///   - context: an instance of the study, such as an image the state applies to: it gives the patient and the study.
        ///   - seriesNumber: Series Number (0020,0011) of the series the state is the only instance of.
        ///   - date: Presentation Creation Date and Time.
        /// - Returns: the Data Set; nil when the state references no image or images of several SOP Classes,
        ///   displays no area, or its rotation is not a quarter turn.
        public func dataSet(context: DataSet, seriesNumber: Int = 1, date: Date = Date()) -> DataSet? {
            let series = series.filter { !$0.seriesInstanceUID.isEmpty && !$0.images.isEmpty }
            guard !series.isEmpty, Set(series.flatMap { $0.images.map(\.sopClassUID) }).count == 1, !areas.isEmpty,
                  rotation.map({ [0, 90, 180, 270].contains($0) }) ?? true else { return nil }
            let scope = DICOMAttributeScope(dataset: context)
            let builder = DICOMDataSetBuilder()
            let (day, time) = DICOMDataSetBuilder.dateAndTime(date)
            typealias Bytes = DICOMMaskSubtraction
            builder.set("SOPClassUID", DICOMPresentationState.grayscaleSOPClassUID)
            builder.set("SOPInstanceUID", DICOMDataSetBuilder.newUID())
            // Patient, General Study.
            builder.copy(["PatientName", "PatientID", "PatientBirthDate", "PatientSex", "StudyDate", "StudyTime",
                          "ReferringPhysicianName", "StudyID", "AccessionNumber"], from: context)
            builder.copy(["SpecificCharacterSet", "StudyDescription"], from: context, empty: false)
            builder.set("StudyInstanceUID", scope.strings("StudyInstanceUID").first ?? DICOMDataSetBuilder.newUID())
            let equipment = equipment ?? .init(manufacturer: "DcmSwift", modelName: "DcmSwift", serialNumber: "0",
                                               softwareVersions: DICOMImplementation.versionName)
            // Text outside the default repertoire needs a character set; UTF-8 when the context gives none.
            let texts = [stateDescription, creator, equipment.manufacturer, equipment.modelName]
                + windows.compactMap(\.explanation) + layers.compactMap(\.layerDescription) + annotations.flatMap { $0.texts.map(\.text) }
            if scope.strings("SpecificCharacterSet").first?.isEmpty ?? true,
               texts.contains(where: { $0.unicodeScalars.contains { $0.value > 0x7E } }) {
                builder.set("SpecificCharacterSet", "ISO_IR 192")
            }
            // General Series, Presentation Series, General Equipment.
            builder.set("Modality", "PR")
            builder.set("SeriesInstanceUID", DICOMDataSetBuilder.newUID())
            builder.set("SeriesNumber", String(seriesNumber))
            builder.set("Manufacturer", equipment.manufacturer)
            builder.set("ManufacturerModelName", equipment.modelName)
            builder.set("DeviceSerialNumber", equipment.serialNumber)
            builder.set("SoftwareVersions", equipment.softwareVersions)
            // Presentation State Identification.
            builder.set("InstanceNumber", "1")
            builder.set("ContentLabel", Self.codeString(label, default: "PRESENTATION"))
            builder.set("ContentDescription", String(stateDescription.prefix(64)))
            builder.set("ContentCreatorName", creator)
            builder.set("PresentationCreationDate", day)
            builder.set("PresentationCreationTime", time)

            func images(_ references: [ImageReference], in parent: DataItem) {
                guard !references.isEmpty else { return }
                builder.sequence("ReferencedImageSequence", in: parent, items: references.map { reference in
                    { image in
                        builder.set("ReferencedSOPClassUID", reference.sopClassUID, in: image)
                        builder.set("ReferencedSOPInstanceUID", reference.sopInstanceUID, in: image)
                        if !reference.frames.isEmpty { builder.set("ReferencedFrameNumber", reference.frames.map(String.init), in: image) }
                    }
                })
            }
            // Presentation State Relationship.
            builder.sequence("ReferencedSeriesSequence", items: series.map { entry in
                { item in
                    builder.set("SeriesInstanceUID", entry.seriesInstanceUID, in: item)
                    images(entry.images, in: item)
                }
            })
            // Display Shutter, and the value it is shown at (Presentation State Shutter).
            if let shutter {
                var shapes: [String] = []
                if let rectangle = shutter.rectangle {
                    shapes.append("RECTANGULAR")
                    builder.set("ShutterLeftVerticalEdge", String(rectangle.left))
                    builder.set("ShutterRightVerticalEdge", String(rectangle.right))
                    builder.set("ShutterUpperHorizontalEdge", String(rectangle.upper))
                    builder.set("ShutterLowerHorizontalEdge", String(rectangle.lower))
                }
                if let circle = shutter.circle {
                    shapes.append("CIRCULAR")
                    builder.set("CenterOfCircularShutter", [String(circle.centerRow), String(circle.centerColumn)])
                    builder.set("RadiusOfCircularShutter", String(circle.radius))
                }
                if shutter.polygon.count >= 3 {
                    shapes.append("POLYGONAL")
                    builder.set("VerticesOfThePolygonalShutter", shutter.polygon.flatMap { [String($0.row), String($0.column)] })
                }
                if !shapes.isEmpty {
                    builder.set("ShutterShape", shapes)
                    builder.set("ShutterPresentationValue", UInt16(clamping: shutter.presentationValue ?? 0))
                    if let color = shutter.color {
                        let scaled = [color.l / 100, (color.a + 128) / 255, (color.b + 128) / 255].map { Int((min(max($0, 0), 1) * 65535).rounded()) }
                        builder.set("ShutterPresentationColorCIELabValue", Bytes.words(scaled), vr: .US)
                    }
                }
            }
            // Displayed Area.
            builder.sequence("DisplayedAreaSelectionSequence", items: areas.map { area in
                { item in
                    images(area.references, in: item)
                    builder.set("DisplayedAreaTopLeftHandCorner", Bytes.signedLongs([area.left, area.top]), vr: .SL, in: item)
                    builder.set("DisplayedAreaBottomRightHandCorner", Bytes.signedLongs([area.right, area.bottom]), vr: .SL, in: item)
                    let magnification = area.sizeMode == "MAGNIFY" ? area.magnification : nil
                    let spacing = area.pixelSpacing.flatMap { $0.count == 2 && $0.allSatisfy { $0 > 0 } ? $0 : nil }
                    // TRUE SIZE needs a spacing, MAGNIFY a ratio: fitted without them.
                    let mode = (area.sizeMode == "TRUE SIZE" && spacing == nil) || (area.sizeMode == "MAGNIFY" && magnification == nil)
                        || !["SCALE TO FIT", "TRUE SIZE", "MAGNIFY"].contains(area.sizeMode) ? "SCALE TO FIT" : area.sizeMode
                    builder.set("PresentationSizeMode", mode, in: item)
                    if let spacing {
                        builder.set("PresentationPixelSpacing", spacing.map(DICOMSRContentItem.decimalString), in: item)
                    } else {
                        let ratio = area.aspectRatio.flatMap { $0.count == 2 && $0.allSatisfy { $0 > 0 } ? $0 : nil } ?? [1, 1]
                        builder.set("PresentationPixelAspectRatio", ratio.map(String.init), in: item)
                    }
                    if let magnification { builder.set("PresentationPixelMagnificationRatio", Bytes.floats([magnification]), vr: .FL, in: item) }
                }
            })
            // Graphic Annotation, Graphic Layer.
            let written = annotations.compactMap { annotation -> Annotation? in
                let texts = annotation.texts.filter { ($0.topLeft != nil && $0.bottomRight != nil) || $0.anchor != nil }
                let needed: [Graphic.Kind: Int] = [.point: 1, .polyline: 2, .interpolated: 2, .circle: 2, .ellipse: 4]
                let graphics = annotation.graphics.filter { $0.points.count >= (needed[$0.kind] ?? 1) }
                guard !texts.isEmpty || !graphics.isEmpty else { return nil }
                return Annotation(layer: Self.codeString(annotation.layer, default: "LAYER"), references: annotation.references,
                                  texts: texts, graphics: graphics)
            }
            if !written.isEmpty {
                builder.sequence("GraphicAnnotationSequence", items: written.map { annotation in
                    { item in
                        images(annotation.references, in: item)
                        builder.set("GraphicLayer", annotation.layer, in: item)
                        if !annotation.texts.isEmpty {
                            builder.sequence("TextObjectSequence", in: item, items: annotation.texts.map { text in
                                { object in
                                    builder.set("UnformattedTextValue", String(text.text.prefix(1024)), in: object)
                                    if let topLeft = text.topLeft, let bottomRight = text.bottomRight {
                                        builder.set("BoundingBoxAnnotationUnits", text.boxUnits.rawValue, in: object)
                                        builder.set("BoundingBoxTopLeftHandCorner", Bytes.floats([topLeft.x, topLeft.y]), vr: .FL, in: object)
                                        builder.set("BoundingBoxBottomRightHandCorner", Bytes.floats([bottomRight.x, bottomRight.y]), vr: .FL, in: object)
                                        builder.set("BoundingBoxTextHorizontalJustification",
                                                    ["LEFT", "RIGHT", "CENTER"].contains(text.justification) ? text.justification : "LEFT", in: object)
                                    }
                                    if let anchor = text.anchor {
                                        builder.set("AnchorPointAnnotationUnits", text.anchorUnits.rawValue, in: object)
                                        builder.set("AnchorPoint", Bytes.floats([anchor.x, anchor.y]), vr: .FL, in: object)
                                        builder.set("AnchorPointVisibility", text.anchorIsVisible ? "Y" : "N", in: object)
                                    }
                                }
                            })
                        }
                        if !annotation.graphics.isEmpty {
                            builder.sequence("GraphicObjectSequence", in: item, items: annotation.graphics.map { graphic in
                                { object in
                                    // The points its type takes: one for a point, two for a circle, four for an ellipse.
                                    let taken: [Graphic.Kind: Int] = [.point: 1, .circle: 2, .ellipse: 4]
                                    let points = Array(graphic.points.prefix(taken[graphic.kind] ?? graphic.points.count))
                                    builder.set("GraphicAnnotationUnits", graphic.units.rawValue, in: object)
                                    builder.set("GraphicDimensions", UInt16(2), in: object)
                                    builder.set("NumberOfGraphicPoints", UInt16(clamping: points.count), in: object)
                                    builder.set("GraphicData", Bytes.floats(points.flatMap { [$0.x, $0.y] }), vr: .FL, in: object)
                                    builder.set("GraphicType", graphic.kind.rawValue, in: object)
                                    // Graphic Filled of a closed graphic only: a circle, an ellipse, a line back to its start.
                                    let closed = graphic.kind == .circle || graphic.kind == .ellipse
                                        || (graphic.kind != .point && points.count > 2 && points.first == points.last)
                                    if closed { builder.set("GraphicFilled", graphic.isFilled ? "Y" : "N", in: object) }
                                }
                            })
                        }
                    }
                })
                var defined: [Layer] = []
                for layer in layers.map({ Layer(name: Self.codeString($0.name, default: "LAYER"), order: $0.order, layerDescription: $0.layerDescription,
                                                 grayscale: $0.grayscale, cielab: $0.cielab) })
                where !defined.contains(where: { $0.name == layer.name }) {
                    defined.append(layer)
                }
                for annotation in written where !defined.contains(where: { $0.name == annotation.layer }) {
                    defined.append(Layer(name: annotation.layer, order: (defined.map(\.order).max() ?? 0) + 1))
                }
                builder.sequence("GraphicLayerSequence", items: defined.map { layer in
                    { item in
                        builder.set("GraphicLayer", layer.name, in: item)
                        builder.set("GraphicLayerOrder", String(layer.order), in: item)
                        if let gray = layer.grayscale {
                            builder.set("GraphicLayerRecommendedDisplayGrayscaleValue", UInt16(clamping: gray), in: item)
                        }
                        if let lab = layer.cielab, lab.count == 3 {
                            builder.set("GraphicLayerRecommendedDisplayCIELabValue", Bytes.words(lab), vr: .US, in: item)
                        }
                        if let description = layer.layerDescription, !description.isEmpty {
                            builder.set("GraphicLayerDescription", String(description.prefix(64)), in: item)
                        }
                    }
                })
            }
            // Spatial Transformation.
            if let rotation {
                builder.set("ImageRotation", UInt16(rotation))
                builder.set("ImageHorizontalFlip", isFlipped ? "Y" : "N")
            }
            // Modality LUT: the rescale of the images, which the state stands in for.
            if let rescale {
                builder.set("RescaleIntercept", DICOMSRContentItem.decimalString(rescale.intercept))
                builder.set("RescaleSlope", DICOMSRContentItem.decimalString(rescale.slope))
                builder.set("RescaleType", rescale.type.isEmpty ? "US" : rescale.type)
            }
            // Softcopy VOI LUT.
            let windows = windows.filter { !$0.hasTable && $0.center != nil && ($0.width ?? 0) >= 1 }
            if !windows.isEmpty {
                builder.sequence("SoftcopyVOILUTSequence", items: windows.map { window in
                    { item in
                        images(window.references, in: item)
                        builder.set("WindowCenter", DICOMSRContentItem.decimalString(window.center ?? 0), in: item)
                        builder.set("WindowWidth", DICOMSRContentItem.decimalString(window.width ?? 1), in: item)
                        if let explanation = window.explanation, !explanation.isEmpty {
                            builder.set("WindowCenterWidthExplanation", String(explanation.prefix(64)), in: item)
                        }
                        if window.function != "LINEAR", !window.function.isEmpty { builder.set("VOILUTFunction", window.function, in: item) }
                    }
                })
            }
            // Softcopy Presentation LUT.
            builder.set("PresentationLUTShape", presentationShape == "INVERSE" ? "INVERSE" : "IDENTITY")
            return builder.finish()
        }

        /// The rescale a state of an image takes for a frame of it, from 0 (C.11.1): Rescale Intercept, Slope and
        /// Type of its Pixel Value Transformation functional group (C.7.6.16.2.9), else of the image.
        ///
        /// - Returns: nil when the image gives no usable slope and intercept: its windows are in stored values.
        public static func rescale(of image: DataSet, frame: Int = 0) -> (intercept: Double, slope: Double, type: String)? {
            let source = DICOMFunctionalGroups(dataSet: image).macro("PixelValueTransformationSequence", frame: frame)
                .map { DICOMAttributeScope(item: $0.item) } ?? DICOMAttributeScope(dataset: image)
            guard let slope = source.doubles("RescaleSlope")?.first, let intercept = source.doubles("RescaleIntercept")?.first,
                  slope.isFinite, intercept.isFinite, slope != 0 else { return nil }
            let type = source.strings("RescaleType").first.flatMap { $0.isEmpty ? nil : $0 }
            // Hounsfield units for a CT image that does not say (C.11.1.1.2), else unspecified.
            let modality = DICOMAttributeScope(dataset: image).strings("Modality").first
            return (intercept, slope, type ?? (modality == "CT" ? "HU" : "US"))
        }

        /// A Code String of a name: capitals, digits, spaces and underscores, 16 at most; the default for none.
        static func codeString(_ text: String, default name: String) -> String {
            let kept = text.uppercased().unicodeScalars.map { scalar -> Character in
                (scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == " " || scalar == "_")) ? Character(scalar) : "_"
            }
            let value = String(String(kept).prefix(16)).trimmingCharacters(in: .whitespaces)
            return value.isEmpty || value.allSatisfy({ $0 == "_" }) ? name : value
        }
    }
}
