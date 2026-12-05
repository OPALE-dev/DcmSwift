//
//  DICOMBulkAnnotations.swift
//  DcmSwift
//
//  Microscopy Bulk Simple Annotations (PS3.3 A.87, C.37.1.2): points,
//  polylines, polygons, ellipses and rectangles by the thousands, in groups
//  that share a graphic type, a property and a color, their coordinates
//  packed in one Point Coordinates Data or Double Point Coordinates Data
//  value, with the measurements of each annotation. Coordinates are decoded
//  in one pass into flat arrays: no allocation per point or per annotation.
//

import Foundation

/// A Microscopy Bulk Simple Annotations instance: its groups of annotations and what they lie on.
public struct DICOMBulkAnnotations: Sendable {
    /// Microscopy Bulk Simple Annotations Storage.
    public static let sopClassUID = "1.2.840.10008.5.1.4.1.1.91.1"

    /// Annotation Coordinate Type (006A,0001).
    public enum CoordinateType: String, Sendable, Equatable {
        /// Columns and rows of the referenced image, in pixels (C.37.1.2.1.1).
        case twoDimensional = "2D"
        /// X, Y and Z of the Slide Coordinate System, in millimeters.
        case threeDimensional = "3D"
    }

    /// Pixel Origin Interpretation (0048,0301) of 2D coordinates.
    public enum PixelOrigin: String, Sendable, Equatable {
        /// From the top left corner of the referenced frame.
        case frame = "FRAME"
        /// From the top left corner of the Total Pixel Matrix.
        case volume = "VOLUME"
    }

    /// Graphic Type (0070,0023) of a group.
    public enum GraphicType: String, Sendable, Equatable {
        case point = "POINT"
        /// Open, its vertices in order.
        case polyline = "POLYLINE"
        /// Closed implicitly: the last vertex joins the first.
        case polygon = "POLYGON"
        /// Four points: the ends of the major axis, then of the minor axis.
        case ellipse = "ELLIPSE"
        /// Four corners: top left, top right, bottom right, bottom left.
        case rectangle = "RECTANGLE"

        /// The points of each annotation when the type fixes it.
        public var fixedPointCount: Int? {
            switch self {
            case .point: 1
            case .ellipse, .rectangle: 4
            case .polyline, .polygon: nil
            }
        }
    }

    /// The image the coordinates are on: the Item of Referenced Image Sequence (0008,1140).
    public struct ReferencedImage: Sendable, Equatable {
        public let sopClassUID: String?
        public let sopInstanceUID: String
        /// Referenced Frame Number, from 1, for FRAME coordinates.
        public let frame: Int?
    }

    /// The values of one measurement across the annotations of a group (C.37.1.2.1.3).
    public struct Measurement: Sendable, Equatable {
        /// Concept Name Code Sequence (0040,A043).
        public let name: DICOMCode?
        /// Measurement Units Code Sequence (0040,08EA).
        public let unit: DICOMCode?
        /// The value of each annotation of the group, NaN for those not measured.
        public let values: [Float]

        /// The value of an annotation, if it was measured.
        ///
        /// - Parameter annotation: The annotation, from 0.
        public func value(of annotation: Int) -> Float? {
            guard values.indices.contains(annotation), !values[annotation].isNaN else { return nil }
            return values[annotation]
        }
    }

    /// An item of Annotation Group Sequence (006A,0002): annotations of one graphic type.
    public struct Group: Sendable {
        /// Annotation Group Number (0040,A180), from 1.
        public let number: Int
        /// Annotation Group UID (006A,0003).
        public let uid: String
        /// Annotation Group Label (006A,0005) and Description (006A,0006).
        public let label: String
        public let groupDescription: String?
        /// Annotation Group Generation Type (006A,0007): AUTOMATIC, SEMIAUTOMATIC or MANUAL.
        public let generationType: String?
        /// Annotation Property Category and Type Code Sequences (006A,0009, 006A,000A).
        public let category: DICOMCode?
        public let type: DICOMCode?
        public let graphicType: GraphicType
        /// Recommended Display CIELab Value (0062,000D).
        public let displayColor: DICOMCIELab?
        /// Annotation Applies to All Optical Paths (006A,000D), and Referenced Optical Path Identifier (006A,000E).
        public let appliesToAllOpticalPaths: Bool
        public let opticalPathIdentifiers: [String]
        /// Annotation Applies to All Z Planes (006A,000F); nil when absent.
        public let appliesToAllZPlanes: Bool?
        /// Common ZCoordinate Value (006A,0010), in millimeters: the Z of every point when its own is not given.
        public let commonZ: [Double]
        /// The values of each point: X and Y, or X, Y and Z; ``dimensions`` a point.
        public let coordinates: [Double]
        public let dimensions: Int
        /// Where each annotation starts in the points, from 0, followed by the number of points.
        public let starts: [Int]
        public let measurements: [Measurement]

        /// The number of annotations read.
        public var count: Int { starts.count - 1 }
        public var pointCount: Int { coordinates.count / dimensions }

        /// The points of an annotation, by their index.
        ///
        /// - Parameter annotation: The annotation, from 0.
        public func points(of annotation: Int) -> Range<Int> { starts[annotation]..<starts[annotation + 1] }

        /// The X and Y of a point.
        ///
        /// - Parameter point: The point, from 0.
        public func point(_ point: Int) -> (x: Double, y: Double) {
            (coordinates[point * dimensions], coordinates[point * dimensions + 1])
        }

        /// The Z of a point in millimeters: its own, else the first common Z; nil in 2D.
        ///
        /// - Parameter point: The point, from 0.
        public func z(of point: Int) -> Double? {
            dimensions == 3 ? coordinates[point * 3 + 2] : commonZ.first
        }

        /// The smallest rectangle around each annotation, four values each: X and Y least, then greatest.
        public func boundingBoxes() -> [Double] {
            var boxes = [Double](repeating: 0, count: count * 4)
            coordinates.withUnsafeBufferPointer { values in
                for annotation in 0..<count {
                    var minX = Double.infinity, minY = Double.infinity, maxX = -Double.infinity, maxY = -Double.infinity
                    for point in starts[annotation]..<starts[annotation + 1] {
                        let x = values[point * dimensions], y = values[point * dimensions + 1]
                        minX = min(minX, x); maxX = max(maxX, x)
                        minY = min(minY, y); maxY = max(maxY, y)
                    }
                    boxes[annotation * 4] = minX
                    boxes[annotation * 4 + 1] = minY
                    boxes[annotation * 4 + 2] = maxX
                    boxes[annotation * 4 + 3] = maxY
                }
            }
            return boxes
        }
    }

    public let sopInstanceUID: String
    public let seriesInstanceUID: String?
    public let frameOfReferenceUID: String?
    public let containerIdentifier: String?
    /// Content Label (0070,0080) and Content Description (0070,0081).
    public let contentLabel: String?
    public let contentDescription: String?
    public let coordinateType: CoordinateType
    /// Pixel Origin Interpretation of 2D coordinates; nil in 3D.
    public let pixelOrigin: PixelOrigin?
    public let referencedImage: ReferencedImage?
    public let groups: [Group]
    /// What deviates from the Standard and how it was read instead.
    public let issues: [String]

    /// Whether a Data Set is a Microscopy Bulk Simple Annotations instance.
    public static func isBulkAnnotations(_ dataSet: DataSet) -> Bool {
        dataSet.string(forTag: "SOPClassUID")?.trimmingCharacters(in: .whitespaces.union(.init(charactersIn: "\0"))) == sopClassUID
    }

    /// Reads the annotations of a Data Set, as far as they go: what deviates is told in ``issues``.
    ///
    /// - Parameter dataSet: The Data Set of the instance.
    /// - Throws: ``DICOMPixelDataError/invalidAttribute(_:_:)`` without an Annotation Group Sequence.
    public init(dataSet: DataSet) throws {
        let scope = DICOMAttributeScope(dataset: dataSet)
        var issues: [String] = []
        func text(_ keyword: String, in scope: DICOMAttributeScope) -> String? {
            scope.strings(keyword).first.flatMap { $0.isEmpty ? nil : $0 }
        }

        sopInstanceUID = text("SOPInstanceUID", in: scope) ?? ""
        seriesInstanceUID = text("SeriesInstanceUID", in: scope)
        frameOfReferenceUID = text("FrameOfReferenceUID", in: scope)
        containerIdentifier = text("ContainerIdentifier", in: scope)
        contentLabel = text("ContentLabel", in: scope)
        contentDescription = text("ContentDescription", in: scope)

        let declared = text("AnnotationCoordinateType", in: scope)?.uppercased()
        let groupItems = scope.items("AnnotationGroupSequence")
        guard !groupItems.isEmpty else {
            throw DICOMPixelDataError.invalidAttribute("AnnotationGroupSequence", "no annotation group")
        }
        if let declared, let type = CoordinateType(rawValue: declared) {
            coordinateType = type
        } else {
            coordinateType = .twoDimensional
            issues.append(declared == nil ? "Annotation Coordinate Type missing: read as 2D" : "Annotation Coordinate Type \(declared!) unknown: read as 2D")
        }

        if let item = scope.items("ReferencedImageSequence").first {
            let reference = DICOMAttributeScope(item: item)
            if let uid = text("ReferencedSOPInstanceUID", in: reference) {
                referencedImage = ReferencedImage(sopClassUID: text("ReferencedSOPClassUID", in: reference), sopInstanceUID: uid,
                                                  frame: reference.doubles("ReferencedFrameNumber")?.first.map { Int($0) })
            } else {
                referencedImage = nil
            }
        } else {
            referencedImage = nil
        }

        if coordinateType == .twoDimensional {
            if let origin = text("PixelOriginInterpretation", in: scope).flatMap({ PixelOrigin(rawValue: $0.uppercased()) }) {
                pixelOrigin = origin
            } else {
                pixelOrigin = .volume
                issues.append("Pixel Origin Interpretation missing: 2D coordinates read from the Total Pixel Matrix (VOLUME)")
            }
            if referencedImage == nil { issues.append("Referenced Image Sequence missing: the image of the 2D coordinates is not known") }
            if pixelOrigin == .frame, referencedImage?.frame == nil {
                issues.append("FRAME coordinates without a Referenced Frame Number: read from the first frame")
            }
        } else {
            pixelOrigin = nil
            if frameOfReferenceUID == nil { issues.append("Frame of Reference UID missing: the space of the 3D coordinates is not known") }
        }

        var groups: [Group] = []
        for (index, item) in groupItems.enumerated() {
            let name = "group \(index + 1)"
            if let group = Self.group(item, index: index, coordinateType: coordinateType, issues: &issues, name: name) {
                groups.append(group)
            }
        }
        self.groups = groups
        self.issues = issues
    }

    /// Reads a group; nil, with an issue, when it has no coordinates.
    private static func group(_ item: DataItem, index: Int, coordinateType: CoordinateType,
                              issues: inout [String], name: String) -> Group? {
        let scope = DICOMAttributeScope(item: item)
        func text(_ keyword: String) -> String? { scope.strings(keyword).first.flatMap { $0.isEmpty ? nil : $0 } }
        func code(_ keyword: String) -> DICOMCode? { scope.items(keyword).first.flatMap(DICOMCode.init(item:)) }

        let number = scope.integer("AnnotationGroupNumber") ?? {
            issues.append("\(name): Annotation Group Number missing, numbered \(index + 1)")
            return index + 1
        }()
        let label = text("AnnotationGroupLabel") ?? {
            issues.append("\(name): Annotation Group Label missing")
            return ""
        }()
        let declaredType = text("GraphicType")?.uppercased()
        let graphicType: GraphicType
        if let declaredType, let type = GraphicType(rawValue: declaredType) {
            graphicType = type
        } else {
            issues.append("\(name): Graphic Type \(declaredType ?? "missing") read as POINT")
            graphicType = .point
        }

        // Z planes: a common Z leaves two values a point (C.37.1.2.1.2).
        let commonZ = scope.element("CommonZCoordinateValue")?.decodedNumbers ?? []
        let dimensions = coordinateType == .threeDimensional && commonZ.isEmpty ? 3 : 2

        let single = scope.element("PointCoordinatesData"), double = scope.element("DoublePointCoordinatesData")
        if single != nil, double != nil { issues.append("\(name): both Point Coordinates Data and Double Point Coordinates Data: the double ones read") }
        guard let element = double ?? single, let data = try? element.loadData() else {
            issues.append("\(name): no Point Coordinates Data: left out")
            return nil
        }
        var coordinates = double != nil ? Self.doubles(data, order: element.byteOrder) : Self.floats(data, order: element.byteOrder)
        if coordinates.count % dimensions != 0 {
            issues.append("\(name): \(coordinates.count) coordinate values, not a multiple of \(dimensions): the last left out")
            coordinates.removeLast(coordinates.count % dimensions)
        }
        let points = coordinates.count / dimensions
        let declaredCount = scope.integer("NumberOfAnnotations")

        // Where each annotation starts.
        var starts: [Int] = []
        if let fixed = graphicType.fixedPointCount {
            if scope.element("LongPrimitivePointIndexList") != nil {
                issues.append("\(name): Long Primitive Point Index List ignored for \(graphicType.rawValue)")
            }
            let count = points / fixed
            if points % fixed != 0 { issues.append("\(name): \(points) points, not a multiple of \(fixed): the last left out") }
            starts = Array(stride(from: 0, through: count * fixed, by: fixed))
        } else if let list = scope.element("LongPrimitivePointIndexList"), let data = try? list.loadData() {
            // Indices from 1 of the first value of each annotation's first point.
            let values = Self.integers(data, order: list.byteOrder)
            starts.reserveCapacity(values.count + 1)
            var previous = -1
            var dropped = 0
            for value in values {
                let offset = Int(value) - 1
                guard offset >= 0, offset % dimensions == 0, offset / dimensions < points, offset / dimensions > previous else {
                    dropped += 1
                    continue
                }
                previous = offset / dimensions
                starts.append(previous)
            }
            if dropped > 0 { issues.append("\(name): \(dropped) indices of the Long Primitive Point Index List out of order or of range: left out") }
            if starts.first.map({ $0 != 0 }) ?? false { issues.append("\(name): the first annotation does not start at the first point") }
            starts.append(points)
        } else {
            issues.append("\(name): Long Primitive Point Index List missing for \(graphicType.rawValue): its points read as one annotation")
            starts = points > 0 ? [0, points] : [0]
        }
        let count = starts.count - 1
        if let declaredCount, declaredCount != count {
            issues.append("\(name): Number of Annotations is \(declaredCount), \(count) read")
        }
        if graphicType == .polygon || graphicType == .polyline {
            let short = (0..<count).reduce(0) { $0 + (starts[$1 + 1] - starts[$1] < 2 ? 1 : 0) }
            if short > 0 { issues.append("\(name): \(short) annotations of fewer than two points") }
        }

        // Measurements: values for all annotations, or for those of an index list.
        var measurements: [Measurement] = []
        for (position, measure) in scope.items("MeasurementsSequence").enumerated() {
            let scope = DICOMAttributeScope(item: measure)
            let label = "\(name), measurement \(position + 1)"
            var values = [Float](repeating: .nan, count: count)
            for valuesItem in scope.items("MeasurementValuesSequence") {
                let item = DICOMAttributeScope(item: valuesItem)
                guard let element = item.element("FloatingPointValues"), let data = try? element.loadData() else {
                    issues.append("\(label): no Floating Point Values")
                    continue
                }
                let floats = Self.floats(data, order: element.byteOrder)
                if let list = item.element("AnnotationIndexList"), let data = try? list.loadData() {
                    let indices = Self.integers(data, order: list.byteOrder)
                    if indices.count != floats.count { issues.append("\(label): \(floats.count) values for \(indices.count) annotations") }
                    var outside = 0
                    for (value, index) in zip(floats, indices) {
                        // Annotation indices from 1.
                        let annotation = Int(index) - 1
                        if values.indices.contains(annotation) { values[annotation] = Float(value) } else { outside += 1 }
                    }
                    if outside > 0 { issues.append("\(label): \(outside) annotation indices out of range") }
                } else {
                    if floats.count != count { issues.append("\(label): \(floats.count) values for \(count) annotations") }
                    for annotation in 0..<min(count, floats.count) { values[annotation] = Float(floats[annotation]) }
                }
            }
            measurements.append(Measurement(name: scope.items("ConceptNameCodeSequence").first.flatMap(DICOMCode.init(item:)),
                                            unit: scope.items("MeasurementUnitsCodeSequence").first.flatMap(DICOMCode.init(item:)),
                                            values: values))
        }

        let color = scope.element("RecommendedDisplayCIELabValue")?.decodedNumbers.map { Int($0) }
        let allPaths = text("AnnotationAppliesToAllOpticalPaths")?.uppercased()
        let allPlanes = text("AnnotationAppliesToAllZPlanes")?.uppercased()
        if coordinateType == .threeDimensional, allPlanes == nil { issues.append("\(name): Annotation Applies to All Z Planes missing") }
        return Group(number: number, uid: text("AnnotationGroupUID") ?? "", label: label,
                     groupDescription: text("AnnotationGroupDescription"), generationType: text("AnnotationGroupGenerationType"),
                     category: code("AnnotationPropertyCategoryCodeSequence"), type: code("AnnotationPropertyTypeCodeSequence"),
                     graphicType: graphicType, displayColor: color.flatMap(DICOMCIELab.init(scaled:)),
                     appliesToAllOpticalPaths: allPaths != "NO", opticalPathIdentifiers: scope.strings("ReferencedOpticalPathIdentifier").filter { !$0.isEmpty },
                     appliesToAllZPlanes: allPlanes.map { $0 == "YES" }, commonZ: commonZ,
                     coordinates: coordinates, dimensions: dimensions, starts: starts, measurements: measurements)
    }

    // MARK: Bulk decoding

    /// 32-bit floats (OF) as doubles, in one pass.
    static func floats(_ data: Data, order: ByteOrder) -> [Double] {
        let count = data.count / 4
        let swap = order == .BigEndian
        return data.withUnsafeBytes { raw in
            [Double](unsafeUninitializedCapacity: count) { buffer, initialized in
                for index in 0..<count {
                    let bits = raw.loadUnaligned(fromByteOffset: index * 4, as: UInt32.self)
                    buffer[index] = Double(Float(bitPattern: swap ? bits.byteSwapped : UInt32(littleEndian: bits)))
                }
                initialized = count
            }
        }
    }

    /// 64-bit floats (OD), in one pass.
    static func doubles(_ data: Data, order: ByteOrder) -> [Double] {
        let count = data.count / 8
        let swap = order == .BigEndian
        return data.withUnsafeBytes { raw in
            [Double](unsafeUninitializedCapacity: count) { buffer, initialized in
                for index in 0..<count {
                    let bits = raw.loadUnaligned(fromByteOffset: index * 8, as: UInt64.self)
                    buffer[index] = Double(bitPattern: swap ? bits.byteSwapped : UInt64(littleEndian: bits))
                }
                initialized = count
            }
        }
    }

    /// 32-bit unsigned integers (OL), in one pass.
    static func integers(_ data: Data, order: ByteOrder) -> [UInt32] {
        let count = data.count / 4
        let swap = order == .BigEndian
        return data.withUnsafeBytes { raw in
            [UInt32](unsafeUninitializedCapacity: count) { buffer, initialized in
                for index in 0..<count {
                    let bits = raw.loadUnaligned(fromByteOffset: index * 4, as: UInt32.self)
                    buffer[index] = swap ? bits.byteSwapped : UInt32(littleEndian: bits)
                }
                initialized = count
            }
        }
    }
}

/// An affine map of the plane: from the coordinates of annotations to pixels of a slide.
public struct DICOMSlidePlacement: Sendable, Equatable {
    /// x' = a·x + b·y + c, y' = d·x + e·y + f.
    public let a, b, c, d, e, f: Double

    public init(a: Double, b: Double, c: Double, d: Double, e: Double, f: Double) {
        self.a = a; self.b = b; self.c = c; self.d = d; self.e = e; self.f = f
    }

    /// Scaled then moved.
    public init(scaleX: Double, scaleY: Double, offsetX: Double = 0, offsetY: Double = 0) {
        self.init(a: scaleX, b: 0, c: offsetX, d: 0, e: scaleY, f: offsetY)
    }

    public func apply(x: Double, y: Double) -> (x: Double, y: Double) {
        (a * x + b * y + c, d * x + e * y + f)
    }

    /// How many units of the result one unit spans, on average: the square root of the determinant.
    public var scale: Double { abs(a * e - b * d).squareRoot() }
}

extension DICOMSlidePyramid {
    /// Where annotations lie on the largest level, in its pixels from the top left corner of its matrix:
    /// 2D coordinates from the image they reference, scaled to the largest level (and moved by the
    /// place of their frame, for FRAME); 3D coordinates of the slide's Frame of Reference through the
    /// Total Pixel Matrix Origin, Image Orientation (Slide) and Pixel Spacing of the largest level.
    ///
    /// - Parameter annotations: Annotations of the slide.
    /// - Returns: nil when they reference no image of the slide, or another Frame of Reference, or when
    ///   the largest level lacks what places 3D coordinates.
    public func placement(of annotations: DICOMBulkAnnotations) -> DICOMSlidePlacement? {
        guard let base = levels.first?.images.first else { return nil }
        let images = levels.flatMap(\.images)
        let referenced = annotations.referencedImage.flatMap { reference in images.first { $0.sopInstanceUID == reference.sopInstanceUID } }
        switch annotations.coordinateType {
        case .twoDimensional:
            guard let image = referenced else { return nil }
            let scaleX = Double(base.totalColumns) / Double(image.totalColumns)
            let scaleY = Double(base.totalRows) / Double(image.totalRows)
            var offset = (x: 0.0, y: 0.0)
            if annotations.pixelOrigin == .frame {
                let frame = (annotations.referencedImage?.frame ?? 1) - 1
                guard let tile = image.tiles.first(where: { $0.frame == frame }) else { return nil }
                offset = (Double(tile.column) * scaleX, Double(tile.row) * scaleY)
            }
            return DICOMSlidePlacement(scaleX: scaleX, scaleY: scaleY, offsetX: offset.x, offsetY: offset.y)
        case .threeDimensional:
            guard referenced != nil || (annotations.frameOfReferenceUID != nil && annotations.frameOfReferenceUID == base.frameOfReferenceUID),
                  let origin = base.totalPixelMatrixOrigin, let orientation = base.imageOrientation,
                  let spacing = pixelSpacing(of: 0) else { return nil }
            // Slide = origin + column·Δc·row direction + row·Δr·column direction, in X and Y (C.8.12.2.1.1).
            let m11 = orientation[0] * spacing.column, m12 = orientation[3] * spacing.row
            let m21 = orientation[1] * spacing.column, m22 = orientation[4] * spacing.row
            let determinant = m11 * m22 - m12 * m21
            guard abs(determinant) > 1e-18 else { return nil }
            let i11 = m22 / determinant, i12 = -m12 / determinant, i21 = -m21 / determinant, i22 = m11 / determinant
            return DICOMSlidePlacement(a: i11, b: i12, c: -(i11 * origin.x + i12 * origin.y),
                                       d: i21, e: i22, f: -(i21 * origin.x + i22 * origin.y))
        }
    }

    /// Whether annotations are of this slide: they reference one of its images, or share its Frame of Reference.
    ///
    /// - Parameter annotations: Annotations of the study.
    public func contains(_ annotations: DICOMBulkAnnotations) -> Bool {
        let images = levels.flatMap(\.images) + labels + overviews
        if let reference = annotations.referencedImage, images.contains(where: { $0.sopInstanceUID == reference.sopInstanceUID }) { return true }
        guard let frame = annotations.frameOfReferenceUID else { return false }
        return images.contains { $0.frameOfReferenceUID == frame }
    }
}
