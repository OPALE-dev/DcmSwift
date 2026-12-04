//
//  DICOMSpatialObjects.swift
//  DcmSwift
//
//  Three objects that hold geometry in the patient's space rather than
//  pixels: Spatial Fiducials (PS3.3 A.40, C.21.2), Surface Segmentation
//  (A.57, C.8.23, C.27.1) and Tractography Results (A.78, C.8.33). Each is
//  read as far as it goes: what does not hold together is left out, and
//  said in `issues`.
//

import Foundation

/// A point of the patient's space, in millimeters (PS3.3 C.7.6.2.1.1).
public struct DICOMPoint3D: Sendable, Equatable {
    public var x: Double
    public var y: Double
    public var z: Double
    public init(x: Double, y: Double, z: Double) { self.x = x; self.y = y; self.z = z }
}

/// Reads shared by the three objects.
enum DICOMSpatialReading {
    static func trimmed(_ text: String?) -> String? {
        let value = text?.trimmingCharacters(in: CharacterSet(charactersIn: " \0"))
        return value?.isEmpty == false ? value : nil
    }

    static func text(_ item: DataItem, _ name: String) -> String? {
        trimmed(item.element(withName: name)?.decodedTexts?.first)
    }

    static func items(_ element: DataElement?) -> [DataItem] { (element as? DataSequence)?.items ?? [] }

    /// 32-bit floats of an OF value, in the byte order of its element.
    static func floats(_ element: DataElement?) -> [Float] {
        guard let element, let data = try? element.loadData(), data.count >= 4 else { return [] }
        let count = data.count / 4
        let big = element.byteOrder == .BigEndian && element.vr != .UN
        return data.withUnsafeBytes { raw in
            (0..<count).map { index in
                let bits = raw.loadUnaligned(fromByteOffset: index * 4, as: UInt32.self)
                return Float(bitPattern: big ? UInt32(bigEndian: bits) : UInt32(littleEndian: bits))
            }
        }
    }

    /// 64-bit floats of an OD value, in the byte order of its element, as 32-bit floats.
    static func doubles(_ element: DataElement?) -> [Float] {
        guard let element, let data = try? element.loadData(), data.count >= 8 else { return [] }
        let big = element.byteOrder == .BigEndian && element.vr != .UN
        return data.withUnsafeBytes { raw in
            (0..<data.count / 8).map { index in
                let bits = raw.loadUnaligned(fromByteOffset: index * 8, as: UInt64.self)
                return Float(Double(bitPattern: big ? UInt64(bigEndian: bits) : UInt64(littleEndian: bits)))
            }
        }
    }

    /// Unsigned integers of an OW (16 bits) or OL (32 bits) value.
    static func indices(_ element: DataElement?, width: Int) -> [UInt32] {
        guard let element, let data = try? element.loadData(), data.count >= width else { return [] }
        let count = data.count / width
        let big = element.byteOrder == .BigEndian && element.vr != .UN
        return data.withUnsafeBytes { raw in
            (0..<count).map { index in
                if width == 2 {
                    let bits = raw.loadUnaligned(fromByteOffset: index * 2, as: UInt16.self)
                    return UInt32(big ? UInt16(bigEndian: bits) : UInt16(littleEndian: bits))
                }
                let bits = raw.loadUnaligned(fromByteOffset: index * 4, as: UInt32.self)
                return big ? UInt32(bigEndian: bits) : UInt32(littleEndian: bits)
            }
        }
    }

    /// The first code of a Code Sequence, as its meaning or its value.
    static func code(_ item: DataItem, _ name: String) -> String? {
        guard let code = items(item.element(withName: name)).first else { return nil }
        return text(code, "CodeMeaning") ?? text(code, "CodeValue")
    }

    /// Recommended Display CIELab Value (0062,000D) as sRGB, each in 0...1.
    static func color(_ item: DataItem) -> (red: Double, green: Double, blue: Double)? {
        let scaled = item.element(withName: "RecommendedDisplayCIELabValue")?.decodedNumbers.map { Int($0) } ?? []
        return DICOMCIELab(scaled: scaled)?.sRGB
    }
}


// MARK: - Spatial Fiducials

/// A Spatial Fiducials object: sets of fiducials, each set in a Frame of
/// Reference or on images (PS3.3 C.21.2).
public struct DICOMSpatialFiducials: Sendable {
    public static let sopClassUID = "1.2.840.10008.5.1.4.1.1.66.2"

    /// Shape Type (0070,0306).
    public enum Shape: String, Sendable, CaseIterable {
        case point = "POINT", line = "LINE", plane = "PLANE", surface = "SURFACE", ruler = "RULER"
        case lShape = "L_SHAPE", tShape = "T_SHAPE", shape = "SHAPE"
    }

    /// The points of a fiducial on an image, in its pixels (PS3.3 C.10.5: column then row, from the top left corner).
    public struct ImagePoints: Sendable, Equatable {
        public let sopInstanceUID: String
        /// Referenced Frame Number, from 1; empty for every frame.
        public let frames: [Int]
        public let points: [(column: Double, row: Double)]

        public static func == (a: ImagePoints, b: ImagePoints) -> Bool {
            a.sopInstanceUID == b.sopInstanceUID && a.frames == b.frames
                && a.points.map(\.column) == b.points.map(\.column) && a.points.map(\.row) == b.points.map(\.row)
        }
    }

    public struct Fiducial: Sendable {
        /// Fiducial Identifier (0070,0310), or the meaning of its code.
        public let identifier: String
        public let uid: String?
        public let description: String?
        /// The shape as written, and as one of the defined terms when it is one.
        public let shapeType: String
        public let shape: Shape?
        /// Contour Data (3006,0050): its points in the Frame of Reference of the set.
        public let points: [DICOMPoint3D]
        /// Contour Uncertainty Radius (0070,0312), in millimeters.
        public let uncertaintyRadius: Double?
        /// Graphic Coordinates Data Sequence (0070,0318): its points on images.
        public let imagePoints: [ImagePoints]
    }

    public struct FiducialSet: Sendable {
        /// The Frame of Reference of the points of its fiducials; nil when the set is on images only.
        public let frameOfReferenceUID: String?
        /// The SOP Instance UIDs of its Referenced Image Sequence.
        public let referencedSOPInstanceUIDs: [String]
        public let fiducials: [Fiducial]
    }

    public let contentLabel: String?
    public let contentDescription: String?
    public let sets: [FiducialSet]
    /// What was left out, and why.
    public let issues: [String]

    /// A Spatial Fiducials object; nil unless the Data Set is one, by its SOP Class.
    /// - Parameter dataSet: the Data Set of the object.
    public init?(dataSet: DataSet) {
        typealias R = DICOMSpatialReading
        guard R.trimmed(dataSet.string(forTag: "SOPClassUID")) == Self.sopClassUID else { return nil }
        contentLabel = R.trimmed(dataSet.string(forTag: "ContentLabel"))
        contentDescription = R.trimmed(dataSet.string(forTag: "ContentDescription"))
        var sets: [FiducialSet] = []
        var issues: [String] = []
        for (setIndex, set) in R.items(dataSet.element(forTagName: "FiducialSetSequence")).enumerated() {
            var fiducials: [Fiducial] = []
            for (index, item) in R.items(set.element(withName: "FiducialSequence")).enumerated() {
                let name = R.text(item, "FiducialIdentifier") ?? R.code(item, "FiducialIdentifierCodeSequence") ?? "\(index + 1)"
                let shapeType = R.text(item, "ShapeType") ?? ""
                let values = item.element(withName: "ContourData")?.decodedNumbers ?? []
                var points: [DICOMPoint3D] = []
                if !values.isEmpty {
                    if values.count.isMultiple(of: 3) {
                        points = stride(from: 0, to: values.count, by: 3).map { DICOMPoint3D(x: values[$0], y: values[$0 + 1], z: values[$0 + 2]) }
                        if let declared = item.element(withName: "NumberOfContourPoints")?.decodedNumbers.first.map({ Int($0) }),
                           declared != points.count {
                            issues.append("Fiducial \(name) of set \(setIndex + 1): Number of Contour Points is \(declared), Contour Data holds \(points.count)")
                        }
                    } else {
                        issues.append("Fiducial \(name) of set \(setIndex + 1): Contour Data holds \(values.count) values, not triplets")
                    }
                }
                var imagePoints: [ImagePoints] = []
                for graphic in R.items(item.element(withName: "GraphicCoordinatesDataSequence")) {
                    let data = graphic.element(withName: "GraphicData")?.decodedNumbers ?? []
                    guard data.count >= 2, data.count.isMultiple(of: 2) else {
                        issues.append("Fiducial \(name) of set \(setIndex + 1): Graphic Data holds \(data.count) values, not pairs")
                        continue
                    }
                    let pairs = stride(from: 0, to: data.count, by: 2).map { (column: data[$0], row: data[$0 + 1]) }
                    for image in R.items(graphic.element(withName: "ReferencedImageSequence")) {
                        guard let uid = R.text(image, "ReferencedSOPInstanceUID") else { continue }
                        let frames = image.element(withName: "ReferencedFrameNumber")?.decodedNumbers.map { Int($0) } ?? []
                        imagePoints.append(ImagePoints(sopInstanceUID: uid, frames: frames, points: pairs))
                    }
                }
                if points.isEmpty, imagePoints.isEmpty {
                    issues.append("Fiducial \(name) of set \(setIndex + 1) has no point")
                    continue
                }
                fiducials.append(Fiducial(identifier: name, uid: R.text(item, "FiducialUID"), description: R.text(item, "FiducialDescription"),
                                          shapeType: shapeType, shape: Shape(rawValue: shapeType), points: points,
                                          uncertaintyRadius: item.element(withName: "ContourUncertaintyRadius")?.decodedNumbers.first,
                                          imagePoints: imagePoints))
            }
            let images = R.items(set.element(withName: "ReferencedImageSequence")).compactMap { R.text($0, "ReferencedSOPInstanceUID") }
            sets.append(FiducialSet(frameOfReferenceUID: R.text(set, "FrameOfReferenceUID"), referencedSOPInstanceUIDs: images,
                                    fiducials: fiducials))
        }
        if sets.isEmpty { issues.append("Fiducial Set Sequence (0070,031C) is missing or empty") }
        self.sets = sets
        self.issues = issues
    }
}


// MARK: - Surface Segmentation

/// A Surface Segmentation: segments, each made of surfaces of the Surface
/// Mesh Module (PS3.3 C.27.1), in the Frame of Reference of the object.
public struct DICOMSurfaceSegmentation: Sendable {
    public static let sopClassUID = "1.2.840.10008.5.1.4.1.1.66.5"

    /// A surface: its points and its primitives, as triangles and lines over the points.
    public struct Surface: Sendable {
        /// Surface Number (0066,0003).
        public let number: Int
        public let comments: String?
        /// Point Coordinates Data (0066,0016), or Double Point Coordinates Data (0066,0022) kept in
        /// single precision: x, y, z of each point, in millimeters.
        public let coordinates: [Float]
        /// Indices of points from 0, three a triangle: the triangles, and the strips, the fans and the facets taken apart.
        public let triangles: [UInt32]
        /// Indices of points from 0, two a segment: the edges and the lines taken apart.
        public let edges: [UInt32]
        /// Indices of the points drawn alone.
        public let vertices: [UInt32]
        /// Vector Coordinate Data of the normals, three a point; empty when the surface gives none.
        public let normals: [Float]
        /// Recommended Display CIELab Value as sRGB, each in 0...1.
        public let color: (red: Double, green: Double, blue: Double)?
        /// Recommended Presentation Opacity (0066,000C), 0...1.
        public let opacity: Double?
        /// SURFACE, WIREFRAME or POINTS.
        public let presentationType: String?
        /// Finite Volume (0066,000E) and Manifold (0066,0010): YES, NO or UNKNOWN.
        public let finiteVolume: String?
        public let manifold: String?

        public var pointCount: Int { coordinates.count / 3 }
        public var triangleCount: Int { triangles.count / 3 }

        /// A point of the surface.
        /// - Parameter index: its index, from 0.
        public func point(_ index: Int) -> DICOMPoint3D {
            DICOMPoint3D(x: Double(coordinates[index * 3]), y: Double(coordinates[index * 3 + 1]), z: Double(coordinates[index * 3 + 2]))
        }
    }

    public struct Segment: Sendable {
        public let number: Int
        public let label: String
        public let description: String?
        /// The meaning of Segmented Property Type Code Sequence.
        public let propertyType: String?
        /// Referenced Surface Number of each Item of Referenced Surface Sequence.
        public let surfaceNumbers: [Int]
    }

    public let frameOfReferenceUID: String?
    public let contentLabel: String?
    public let contentDescription: String?
    public let segments: [Segment]
    public let surfaces: [Surface]
    public let issues: [String]

    /// The surfaces of a segment.
    /// - Parameter segment: a segment of the object.
    public func surfaces(of segment: Segment) -> [Surface] {
        segment.surfaceNumbers.compactMap { number in surfaces.first { $0.number == number } }
    }

    /// A Surface Segmentation; nil unless the Data Set is one, by its SOP Class.
    /// - Parameter dataSet: the Data Set of the object.
    public init?(dataSet: DataSet) {
        typealias R = DICOMSpatialReading
        guard R.trimmed(dataSet.string(forTag: "SOPClassUID")) == Self.sopClassUID else { return nil }
        frameOfReferenceUID = R.trimmed(dataSet.string(forTag: "FrameOfReferenceUID"))
        contentLabel = R.trimmed(dataSet.string(forTag: "ContentLabel"))
        contentDescription = R.trimmed(dataSet.string(forTag: "ContentDescription"))
        var issues: [String] = []
        var surfaces: [Surface] = []
        for (index, item) in R.items(dataSet.element(forTagName: "SurfaceSequence")).enumerated() {
            let number = item.element(withName: "SurfaceNumber")?.decodedNumbers.first.map { Int($0) } ?? index + 1
            guard let points = R.items(item.element(withName: "SurfacePointsSequence")).first else {
                issues.append("Surface \(number) has no Surface Points Sequence")
                continue
            }
            var coordinates = R.floats(points.element(withName: "PointCoordinatesData"))
            if coordinates.isEmpty { coordinates = R.doubles(points.element(withName: "DoublePointCoordinatesData")) }
            if !coordinates.count.isMultiple(of: 3) {
                issues.append("Surface \(number): Point Coordinates Data holds \(coordinates.count) values, not triplets")
                coordinates.removeLast(coordinates.count % 3)
            }
            let count = coordinates.count / 3
            if let declared = points.element(withName: "NumberOfSurfacePoints")?.decodedNumbers.first.map({ Int($0) }), declared != count {
                issues.append("Surface \(number): Number of Surface Points is \(declared), Point Coordinates Data holds \(count)")
            }
            guard count > 0 else {
                issues.append("Surface \(number) has no point")
                continue
            }

            var triangles: [UInt32] = [], edges: [UInt32] = [], vertices: [UInt32] = []
            var outOfRange = 0
            // The indices count from 1 (PS3.3 C.27.4): those outside the points are left out.
            func list(_ container: DataItem, long: String, short: String) -> [UInt32] {
                var values = R.indices(container.element(withName: long), width: 4)
                if values.isEmpty { values = R.indices(container.element(withName: short), width: 2) }
                return values
            }
            func valid(_ group: [UInt32]) -> [UInt32]? {
                guard group.allSatisfy({ $0 >= 1 && Int($0) <= count }) else { outOfRange += 1; return nil }
                return group.map { $0 - 1 }
            }
            if let primitives = R.items(item.element(withName: "SurfaceMeshPrimitivesSequence")).first {
                let direct = list(primitives, long: "LongTrianglePointIndexList", short: "TrianglePointIndexList")
                for start in stride(from: 0, to: direct.count - direct.count % 3, by: 3) {
                    if let triangle = valid(Array(direct[start..<start + 3])) { triangles += triangle }
                }
                for strip in R.items(primitives.element(withName: "TriangleStripSequence")) {
                    let points = list(strip, long: "LongPrimitivePointIndexList", short: "PrimitivePointIndexList")
                    guard points.count >= 3 else { continue }
                    for index in 0..<points.count - 2 {
                        // Every other triangle of a strip turns the other way.
                        let group = index.isMultiple(of: 2) ? [points[index], points[index + 1], points[index + 2]]
                                                             : [points[index + 1], points[index], points[index + 2]]
                        if let triangle = valid(group) { triangles += triangle }
                    }
                }
                for fan in R.items(primitives.element(withName: "TriangleFanSequence")) {
                    let points = list(fan, long: "LongPrimitivePointIndexList", short: "PrimitivePointIndexList")
                    guard points.count >= 3 else { continue }
                    for index in 1..<points.count - 1 {
                        if let triangle = valid([points[0], points[index], points[index + 1]]) { triangles += triangle }
                    }
                }
                for facet in R.items(primitives.element(withName: "FacetSequence")) {
                    // A facet is a convex polygon: a fan from its first point.
                    let points = list(facet, long: "LongPrimitivePointIndexList", short: "PrimitivePointIndexList")
                    guard points.count >= 3 else { continue }
                    for index in 1..<points.count - 1 {
                        if let triangle = valid([points[0], points[index], points[index + 1]]) { triangles += triangle }
                    }
                }
                let pairs = list(primitives, long: "LongEdgePointIndexList", short: "EdgePointIndexList")
                for start in stride(from: 0, to: pairs.count - pairs.count % 2, by: 2) {
                    if let edge = valid(Array(pairs[start..<start + 2])) { edges += edge }
                }
                for line in R.items(primitives.element(withName: "LineSequence")) {
                    let points = list(line, long: "LongPrimitivePointIndexList", short: "PrimitivePointIndexList")
                    guard points.count >= 2 else { continue }
                    for index in 0..<points.count - 1 {
                        if let edge = valid([points[index], points[index + 1]]) { edges += edge }
                    }
                }
                for vertex in list(primitives, long: "LongVertexPointIndexList", short: "VertexPointIndexList") {
                    if let point = valid([vertex]) { vertices += point }
                }
            } else {
                issues.append("Surface \(number) has no Surface Mesh Primitives Sequence")
            }
            if outOfRange > 0 { issues.append("Surface \(number): \(outOfRange) primitives point outside its \(count) points") }

            var normals: [Float] = []
            if let vectors = R.items(item.element(withName: "SurfacePointsNormalsSequence")).first {
                let data = R.floats(vectors.element(withName: "VectorCoordinateData"))
                if data.count == count * 3 { normals = data } else {
                    issues.append("Surface \(number): \(data.count / 3) normals for \(count) points")
                }
            }
            surfaces.append(Surface(number: number, comments: R.text(item, "SurfaceComments"), coordinates: coordinates,
                                    triangles: triangles, edges: edges, vertices: vertices, normals: normals,
                                    color: R.color(item),
                                    opacity: item.element(withName: "RecommendedPresentationOpacity")?.decodedNumbers.first,
                                    presentationType: R.text(item, "RecommendedPresentationType"),
                                    finiteVolume: R.text(item, "FiniteVolume"), manifold: R.text(item, "Manifold")))
        }
        if let declared = dataSet.element(forTagName: "NumberOfSurfaces")?.decodedNumbers.first.map({ Int($0) }), declared != surfaces.count {
            issues.append("Number of Surfaces is \(declared), \(surfaces.count) were read")
        }

        var segments: [Segment] = []
        for (index, item) in R.items(dataSet.element(forTagName: "SegmentSequence")).enumerated() {
            let number = item.element(withName: "SegmentNumber")?.decodedNumbers.first.map { Int($0) } ?? index + 1
            let numbers = R.items(item.element(withName: "ReferencedSurfaceSequence")).compactMap {
                $0.element(withName: "ReferencedSurfaceNumber")?.decodedNumbers.first.map { Int($0) }
            }
            for missing in numbers where !surfaces.contains(where: { $0.number == missing }) {
                issues.append("Segment \(number) refers to surface \(missing), which the object does not hold")
            }
            segments.append(Segment(number: number, label: R.text(item, "SegmentLabel") ?? "Segment \(number)",
                                    description: R.text(item, "SegmentDescription"),
                                    propertyType: R.code(item, "SegmentedPropertyTypeCodeSequence"), surfaceNumbers: numbers))
        }
        if surfaces.isEmpty { issues.append("Surface Sequence (0066,0002) is missing or empty") }
        self.surfaces = surfaces
        self.segments = segments
        self.issues = issues
    }
}


// MARK: - Tractography Results

/// Tractography Results: sets of tracks, each track a line of points in
/// the Frame of Reference of the object (PS3.3 C.8.33).
public struct DICOMTractographyResults: Sendable {
    public static let sopClassUID = "1.2.840.10008.5.1.4.1.1.66.6"

    /// An Item of the Track Statistics Sequence: one value for each track.
    public struct TrackStatistic: Sendable, Equatable {
        public let name: String
        public let modifier: String?
        public let units: String?
        /// Floating Point Values (0066,0125), by track: those of the tracks read.
        public let values: [Float]

        /// The mean, lowest and highest value over the tracks.
        public var summary: (mean: Double, minimum: Double, maximum: Double)? {
            let finite = values.filter(\.isFinite)
            guard let low = finite.min(), let high = finite.max() else { return nil }
            return (finite.reduce(0) { $0 + Double($1) } / Double(finite.count), Double(low), Double(high))
        }
    }

    /// An Item of the Measurements Sequence: values along each track.
    public struct Measurement: Sendable, Equatable {
        public let name: String
        public let units: String?
        /// For each track read, its values (Floating Point Values), and the points they belong to (Track Point
        /// Index List, from 0 within the track), or nil when there is a value at each point.
        public let values: [[Float]]
        public let pointIndices: [[UInt32]?]

        /// The mean, lowest and highest value over every point.
        public var summary: (mean: Double, minimum: Double, maximum: Double)? {
            let finite = values.flatMap { $0 }.filter(\.isFinite)
            guard let low = finite.min(), let high = finite.max() else { return nil }
            return (finite.reduce(0) { $0 + Double($1) } / Double(finite.count), Double(low), Double(high))
        }
    }

    /// A value of a Track Set Statistics or Track Statistics Sequence.
    public struct Statistic: Sendable, Equatable {
        /// The meaning of its Concept Name Code Sequence (`Fractional Anisotropy`…).
        public let name: String
        /// The meaning of Modifier Code Sequence (`Mean`, `Maximum`…), when it has one.
        public let modifier: String?
        public let value: Double
        /// The code of Measurement Units Code Sequence.
        public let units: String?
    }

    public struct TrackSet: Sendable {
        /// Track Set Number (0066,0105).
        public let number: Int
        public let label: String
        public let description: String?
        /// The meaning of Track Set Anatomical Type Code Sequence.
        public let anatomy: String?
        /// The points of every track, x, y, z in millimeters, one track after the other.
        public let coordinates: [Float]
        /// Where each track starts in `coordinates`, in points, and one more entry: the number of points.
        public let trackStarts: [Int]
        /// Recommended Display CIELab Value of the set as sRGB, each in 0...1.
        public let color: (red: Double, green: Double, blue: Double)?
        /// The color of each track that recommends one of its own (Recommended Display CIELab Value of
        /// its Item, or the first of its Recommended Display CIELab Value List), by track; nil for the color of the set.
        public let trackColors: [Int: (red: Double, green: Double, blue: Double)]
        /// The color of each point, sRGB in 0...1, three a point, from the Recommended Display CIELab Value List
        /// (0066,0103) of its track; nan for the points of a track without one. Empty when no track has a list.
        public let pointColors: [Float]
        /// Track Set Statistics Sequence (0066,0124): figures of the whole set.
        public let statistics: [Statistic]
        /// Track Statistics Sequence (0066,0130): a value for each track.
        public let trackStatistics: [TrackStatistic]
        /// Measurements Sequence (0066,0121): values along the tracks.
        public let measurements: [Measurement]
        /// The meanings of Diffusion Acquisition Code Sequence (0066,0133) and Diffusion Model Code Sequence (0066,0134).
        public let diffusionAcquisition: String?
        public let diffusionModel: String?
        /// Tracking Algorithm Identification Sequence (0066,0104): name, version and family of each algorithm.
        public let algorithms: [String]

        /// The color of a point, when its track gives one point by point.
        /// - Parameter index: the point, from 0, among all those of the set.
        public func color(ofPoint index: Int) -> (red: Double, green: Double, blue: Double)? {
            guard pointColors.count >= (index + 1) * 3, !pointColors[index * 3].isNaN else { return nil }
            return (Double(pointColors[index * 3]), Double(pointColors[index * 3 + 1]), Double(pointColors[index * 3 + 2]))
        }

        public var trackCount: Int { max(trackStarts.count - 1, 0) }
        public var pointCount: Int { coordinates.count / 3 }

        /// The points of a track.
        /// - Parameter index: the track, from 0.
        public func points(ofTrack index: Int) -> Range<Int> { trackStarts[index]..<trackStarts[index + 1] }

        /// The length of every track added up, in millimeters.
        public var totalLength: Double {
            var length = 0.0
            for track in 0..<trackCount {
                let range = points(ofTrack: track)
                guard range.count > 1 else { continue }
                for point in range.dropFirst() {
                    let a = (point - 1) * 3, b = point * 3
                    let dx = Double(coordinates[b] - coordinates[a]), dy = Double(coordinates[b + 1] - coordinates[a + 1])
                    let dz = Double(coordinates[b + 2] - coordinates[a + 2])
                    length += (dx * dx + dy * dy + dz * dz).squareRoot()
                }
            }
            return length
        }
    }

    public let frameOfReferenceUID: String?
    public let contentLabel: String?
    public let contentDescription: String?
    public let trackSets: [TrackSet]
    public let issues: [String]

    /// Tractography Results; nil unless the Data Set is one, by its SOP Class.
    /// - Parameter dataSet: the Data Set of the object.
    public init?(dataSet: DataSet) {
        typealias R = DICOMSpatialReading
        guard R.trimmed(dataSet.string(forTag: "SOPClassUID")) == Self.sopClassUID else { return nil }
        frameOfReferenceUID = R.trimmed(dataSet.string(forTag: "FrameOfReferenceUID"))
        contentLabel = R.trimmed(dataSet.string(forTag: "ContentLabel"))
        contentDescription = R.trimmed(dataSet.string(forTag: "ContentDescription"))
        var issues: [String] = []
        var sets: [TrackSet] = []
        for (index, item) in R.items(dataSet.element(forTagName: "TrackSetSequence")).enumerated() {
            let number = item.element(withName: "TrackSetNumber")?.decodedNumbers.first.map { Int($0) } ?? index + 1
            var coordinates: [Float] = []
            var starts: [Int] = [0]
            var broken = 0
            var trackColors: [Int: (red: Double, green: Double, blue: Double)] = [:]
            var pointColors: [Float] = []
            var hasPointColors = false
            // The Items of the tracks read, among all: values given track by track follow them.
            var kept: [Int] = []
            for (position, track) in R.items(item.element(withName: "TrackSequence")).enumerated() {
                let points = R.floats(track.element(withName: "PointCoordinatesData"))
                guard points.count >= 3, points.count.isMultiple(of: 3) else { broken += 1; continue }
                kept.append(position)
                // A color for the track, or one a point: the first one colors the track; each point its own.
                let list = R.indices(track.element(withName: "RecommendedDisplayCIELabValueList"), width: 2).map { Int($0) }
                if let color = R.color(track) ?? DICOMCIELab(scaled: Array(list.prefix(3)))?.sRGB { trackColors[starts.count - 1] = color }
                let count = points.count / 3
                if list.count >= count * 3 {
                    if !hasPointColors { pointColors = [Float](repeating: .nan, count: coordinates.count); hasPointColors = true }
                    for point in 0..<count {
                        let rgb = DICOMCIELab(scaled: Array(list[point * 3..<point * 3 + 3]))?.sRGB
                        pointColors += rgb.map { [Float($0.red), Float($0.green), Float($0.blue)] } ?? [.nan, .nan, .nan]
                    }
                } else if hasPointColors {
                    pointColors += [Float](repeating: .nan, count: points.count)
                }
                coordinates += points
                starts.append(coordinates.count / 3)
            }
            if broken > 0 { issues.append("Track set \(number): \(broken) tracks without points, or whose data is not triplets") }
            func units(_ item: DataItem) -> String? {
                R.items(item.element(withName: "MeasurementUnitsCodeSequence")).first.flatMap { R.text($0, "CodeValue") }
            }
            let trackStatistics = R.items(item.element(withName: "TrackStatisticsSequence")).compactMap { statistic -> TrackStatistic? in
                guard let name = R.code(statistic, "ConceptNameCodeSequence") else { return nil }
                let all = R.floats(statistic.element(withName: "FloatingPointValues"))
                if all.count != kept.count + broken {
                    issues.append("Track set \(number): \(name) has \(all.count) values for \(kept.count + broken) tracks")
                }
                return TrackStatistic(name: name, modifier: R.code(statistic, "ModifierCodeSequence"), units: units(statistic),
                                      values: kept.map { all.indices.contains($0) ? all[$0] : .nan })
            }
            let measurements = R.items(item.element(withName: "MeasurementsSequence")).compactMap { measurement -> Measurement? in
                guard let name = R.code(measurement, "ConceptNameCodeSequence") else { return nil }
                let byTrack = R.items(measurement.element(withName: "MeasurementValuesSequence"))
                if byTrack.count != kept.count + broken {
                    issues.append("Track set \(number): \(name) has values for \(byTrack.count) tracks of \(kept.count + broken)")
                }
                let read = kept.map { byTrack.indices.contains($0) ? byTrack[$0] : nil }
                return Measurement(name: name, units: units(measurement),
                                   values: read.map { $0.map { R.floats($0.element(withName: "FloatingPointValues")) } ?? [] },
                                   pointIndices: read.map { item in
                                       item.flatMap { R.indices($0.element(withName: "TrackPointIndexList"), width: 4) }.flatMap { $0.isEmpty ? nil : $0 }
                                   })
            }
            let algorithms = R.items(item.element(withName: "TrackingAlgorithmIdentificationSequence")).compactMap { algorithm -> String? in
                let parts = [R.text(algorithm, "AlgorithmName"), R.text(algorithm, "AlgorithmVersion"),
                             R.code(algorithm, "AlgorithmFamilyCodeSequence").map { "(\($0))" }].compactMap { $0 }
                return parts.isEmpty ? nil : parts.joined(separator: " ")
            }
            let statistics = R.items(item.element(withName: "TrackSetStatisticsSequence")).compactMap { statistic -> Statistic? in
                guard let name = R.code(statistic, "ConceptNameCodeSequence"),
                      let value = statistic.element(withName: "FloatingPointValue")?.decodedNumbers.first else { return nil }
                let units = R.items(statistic.element(withName: "MeasurementUnitsCodeSequence")).first.flatMap { R.text($0, "CodeValue") }
                return Statistic(name: name, modifier: R.code(statistic, "ModifierCodeSequence"), value: value, units: units)
            }
            sets.append(TrackSet(number: number, label: R.text(item, "TrackSetLabel") ?? "Track set \(number)",
                                 description: R.text(item, "TrackSetDescription"),
                                 anatomy: R.code(item, "TrackSetAnatomicalTypeCodeSequence"),
                                 coordinates: coordinates, trackStarts: starts, color: R.color(item), trackColors: trackColors,
                                 pointColors: pointColors, statistics: statistics, trackStatistics: trackStatistics,
                                 measurements: measurements,
                                 diffusionAcquisition: R.code(item, "DiffusionAcquisitionCodeSequence"),
                                 diffusionModel: R.code(item, "DiffusionModelCodeSequence"), algorithms: algorithms))
        }
        if sets.isEmpty { issues.append("Track Set Sequence (0066,0101) is missing or empty") }
        trackSets = sets
        self.issues = issues
    }
}


// MARK: - On the plane of an image

extension DICOMImageGeometry {
    /// The signed distance of each point of a list (x, y, z each) from the plane, in millimeters.
    func distances(of coordinates: [Float]) -> [Double] {
        let normal = plane.normal, origin = plane.position
        return (0..<coordinates.count / 3).map { index in
            (Double(coordinates[index * 3]) - origin[0]) * normal[0] + (Double(coordinates[index * 3 + 1]) - origin[1]) * normal[1]
                + (Double(coordinates[index * 3 + 2]) - origin[2]) * normal[2]
        }
    }
}

extension DICOMSurfaceSegmentation.Surface {
    /// Where the triangles of the surface cut the plane of an image:
    /// segments, in pixel positions of the image. A triangle that lies in
    /// the plane gives nothing: its neighbours give its edges.
    /// - Parameter geometry: the plane of the image.
    public func intersection(with geometry: DICOMImageGeometry) -> [(DICOMImageGeometry.Point, DICOMImageGeometry.Point)] {
        let distances = geometry.distances(of: coordinates)
        var segments: [(DICOMImageGeometry.Point, DICOMImageGeometry.Point)] = []
        func crossing(_ a: Int, _ b: Int) -> DICOMImageGeometry.Point {
            let da = distances[a], db = distances[b]
            let t = da / (da - db)
            let pa = point(a), pb = point(b)
            return geometry.pixelPosition(of: [pa.x + (pb.x - pa.x) * t, pa.y + (pb.y - pa.y) * t, pa.z + (pb.z - pa.z) * t]).point
        }
        for start in stride(from: 0, to: triangles.count - triangles.count % 3, by: 3) {
            let corners = [Int(triangles[start]), Int(triangles[start + 1]), Int(triangles[start + 2])]
            // A point on the plane counts as above it: a triangle is cut once.
            let above = corners.map { distances[$0] >= 0 }
            guard above.contains(true), above.contains(false) else { continue }
            var ends: [DICOMImageGeometry.Point] = []
            for (a, b) in [(0, 1), (1, 2), (2, 0)] where above[a] != above[b] { ends.append(crossing(corners[a], corners[b])) }
            if ends.count == 2 { segments.append((ends[0], ends[1])) }
        }
        return segments
    }
}

extension DICOMTractographyResults.TrackSet {
    /// The parts of the tracks within a distance of the plane of an image:
    /// segments, in pixel positions of the image, each cut where it leaves
    /// the slab.
    /// - Parameters:
    ///   - geometry: the plane of the image.
    ///   - tolerance: half the thickness of the slab, in millimeters.
    public func segments(on geometry: DICOMImageGeometry, tolerance: Double) -> [(DICOMImageGeometry.Point, DICOMImageGeometry.Point)] {
        pieces(on: geometry, tolerance: tolerance).map { ($0.from, $0.to) }
    }

    /// The same parts, each with the track it belongs to, from 0, and the point it ends at, among all those of the set.
    /// - Parameters:
    ///   - geometry: the plane of the image.
    ///   - tolerance: half the thickness of the slab, in millimeters.
    public func pieces(on geometry: DICOMImageGeometry, tolerance: Double)
        -> [(track: Int, point: Int, from: DICOMImageGeometry.Point, to: DICOMImageGeometry.Point)] {
        let distances = geometry.distances(of: coordinates)
        var segments: [(track: Int, point: Int, from: DICOMImageGeometry.Point, to: DICOMImageGeometry.Point)] = []
        func position(_ index: Int, _ other: Int, _ t: Double) -> DICOMImageGeometry.Point {
            let a = index * 3, b = other * 3
            return geometry.pixelPosition(of: (0..<3).map { Double(coordinates[a + $0]) + Double(coordinates[b + $0] - coordinates[a + $0]) * t }).point
        }
        for track in 0..<trackCount {
            let range = points(ofTrack: track)
            guard range.count > 1 else { continue }
            for index in range.dropFirst() {
                let da = distances[index - 1], db = distances[index]
                guard min(da, db) <= tolerance, max(da, db) >= -tolerance else { continue }
                // The part of the segment between the two faces of the slab.
                var from = 0.0, to = 1.0
                if da != db {
                    let enter = (-tolerance - da) / (db - da), leave = (tolerance - da) / (db - da)
                    from = max(0, min(enter, leave))
                    to = min(1, max(enter, leave))
                }
                guard from <= to else { continue }
                segments.append((track, index, position(index - 1, index, from), position(index - 1, index, to)))
            }
        }
        return segments
    }
}
