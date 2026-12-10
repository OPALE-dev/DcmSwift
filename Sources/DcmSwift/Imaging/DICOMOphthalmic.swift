//
//  DICOMOphthalmic.swift
//  DcmSwift
//
//  Where the images of the eye lie on one another, and how far apart their
//  points are on the retina:
//  - the Ophthalmic Frame Location of a frame of an Ophthalmic Tomography
//    image (PS3.3 C.8.17.10.1): the line, the path or the rectangle it was
//    taken along, in the pixels of the photograph it references;
//  - the Ophthalmic Thickness Map (C.8.28.2): its thicknesses in µm by the
//    Real World Value Mapping, the localizer it references and where it lies
//    on it (Registration to Localizer Sequence);
//  - the Wide Field Ophthalmic Photography (C.8.17.11, C.8.17.12): a pixel
//    placed on the retina, by the stereographic projection of the image or
//    by its Two Dimensional to Three Dimensional Map, and the distances and
//    areas on it in millimeters.
//

import Foundation

// MARK: - Ophthalmic Frame Location (PS3.3 C.8.17.10.1)

/// Where a frame of an ophthalmic tomography was taken, on the image it references.
public struct DICOMOphthalmicFrameLocation: Sendable, Equatable {
    /// Ophthalmic Image Orientation (0022,0039).
    public enum Orientation: String, Sendable, Equatable {
        /// Along a line: two points, of the first and of the last column of the frame.
        case linear = "LINEAR"
        /// Along a path: one point a column of the frame.
        case nonlinear = "NONLINEAR"
        /// Across the depth: a rectangle given by two corners.
        case transverse = "TRANSVERSE"
    }

    /// A point of the image referenced, sub-pixel: 0\0 at the outer corner of its first pixel,
    /// Rows\Columns at the outer corner of its last (C.8.17.10.1.1).
    public struct Point: Sendable, Equatable {
        public var row: Double
        public var column: Double
        public init(row: Double, column: Double) {
            self.row = row
            self.column = column
        }
    }

    /// What departs from the macro; the location is still read as far as it goes.
    public enum Deviation: Sendable, Equatable {
        /// Reference Coordinates (0022,0032) holds an odd number of values: the last one is left out.
        case oddCoordinates(Int)
        /// Ophthalmic Image Orientation (0022,0039) missing, or not one of its enumerated values.
        case noOrientation
        case unknownOrientation(String)
        /// LINEAR or TRANSVERSE with other than two points.
        case notTwoPoints(Int)
        /// NONLINEAR with another number of points than the columns of the frame.
        case pointsAgainstColumns(points: Int, columns: Int)
        /// No Referenced SOP Instance UID (0008,1155).
        case noReferencedInstance
    }

    /// Referenced SOP Class UID (0008,1150) and Referenced SOP Instance UID (0008,1155).
    public let referencedSOPClassUID: String?
    public let referencedSOPInstanceUID: String?
    /// Referenced Frame Number (0008,1160), from 1, as written; empty for all.
    public let referencedFrames: [Int]
    /// Reference Coordinates (0022,0032), row\column pairs.
    public let points: [Point]
    public let orientation: Orientation?
    /// Depth of Transverse Image (0022,0041), in µm.
    public let depthOfTransverseImage: Double?
    /// Where the macro was read: the frame's Functional Group, the shared ones, or the top level.
    public let source: DICOMFunctionalGroups.Source
    public let deviations: [Deviation]

    public init(referencedSOPClassUID: String?, referencedSOPInstanceUID: String?, referencedFrames: [Int] = [], points: [Point],
                orientation: Orientation?, depthOfTransverseImage: Double? = nil, source: DICOMFunctionalGroups.Source,
                deviations: [Deviation] = []) {
        self.referencedSOPClassUID = referencedSOPClassUID
        self.referencedSOPInstanceUID = referencedSOPInstanceUID
        self.referencedFrames = referencedFrames
        self.points = points
        self.orientation = orientation
        self.depthOfTransverseImage = depthOfTransverseImage
        self.source = source
        self.deviations = deviations
    }

    /// Ophthalmic Tomography Image Storage (PS3.4 B.5).
    public static let tomographyClass = "1.2.840.10008.5.1.4.1.1.77.1.5.4"

    /// What is drawn on the image referenced: the segment, the path, or the rectangle closed.
    public var path: [Point] {
        if orientation == .transverse, points.count == 2 {
            let (a, b) = (points[0], points[1])
            return [a, Point(row: a.row, column: b.column), b, Point(row: b.row, column: a.column), a]
        }
        return points
    }

    /// The shortest distance from a point to the path, in pixels of the image referenced; infinite without a path.
    /// A single point is a path too.
    public func distance(to point: Point) -> Double {
        let path = self.path
        guard let first = path.first else { return .infinity }
        guard path.count > 1 else { return hypot(point.row - first.row, point.column - first.column) }
        var best = Double.infinity
        for index in 1..<path.count {
            best = min(best, Self.distance(point, path[index - 1], path[index]))
        }
        return best
    }

    private static func distance(_ p: Point, _ a: Point, _ b: Point) -> Double {
        let (dr, dc) = (b.row - a.row, b.column - a.column)
        let length = dr * dr + dc * dc
        let t = length > 0 ? min(max(((p.row - a.row) * dr + (p.column - a.column) * dc) / length, 0), 1) : 0
        return hypot(p.row - (a.row + t * dr), p.column - (a.column + t * dc))
    }

    /// The locations of a frame: the Items of its Ophthalmic Frame Location Sequence (0022,0031), from the
    /// frame's Per-Frame Functional Group, else the shared ones, else the top level of the Data Set (an en face
    /// image holds it there). Empty when it gives none.
    /// - Parameters:
    ///   - dataSet: the image.
    ///   - frame: the frame, from 0.
    public static func of(_ dataSet: DataSet, frame: Int = 0) -> [DICOMOphthalmicFrameLocation] {
        let groups = DICOMFrameGroups(dataSet)
        let name = "OphthalmicFrameLocationSequence"
        let columns = DICOMAttributeScope(dataset: dataSet).integer("Columns")
        let found: ([DataItem], DICOMFunctionalGroups.Source)?
        if frame >= 0, frame < groups.perFrame.count, let sequence = groups.perFrame[frame].element(withName: name) as? DataSequence {
            found = (sequence.items, .perFrame)
        } else if let sequence = groups.shared?.element(withName: name) as? DataSequence {
            found = (sequence.items, .shared)
        } else if let sequence = dataSet.element(forTagName: name) as? DataSequence {
            found = (sequence.items, .dataSet)
        } else {
            found = nil
        }
        guard let (items, source) = found else { return [] }
        return items.map { location(of: $0, source: source, columns: columns) }
    }

    /// The locations of every frame of an image.
    public static func all(in dataSet: DataSet, frames: Int) -> [[DICOMOphthalmicFrameLocation]] {
        (0..<max(0, frames)).map { of(dataSet, frame: $0) }
    }

    private static func location(of item: DataItem, source: DICOMFunctionalGroups.Source, columns: Int?) -> DICOMOphthalmicFrameLocation {
        func text(_ name: String) -> String? {
            let value = item.element(withName: name)?.decodedTexts?.first?.trimmingCharacters(in: CharacterSet(charactersIn: " \0"))
            return value?.isEmpty == false ? value : nil
        }
        var deviations: [Deviation] = []
        let values = item.element(withName: "ReferenceCoordinates")?.decodedNumbers ?? []
        if !values.count.isMultiple(of: 2) { deviations.append(.oddCoordinates(values.count)) }
        let points = stride(from: 0, to: values.count - 1, by: 2).map { Point(row: values[$0], column: values[$0 + 1]) }
        let written = text("OphthalmicImageOrientation")
        let orientation = written.flatMap { Orientation(rawValue: $0.uppercased()) }
        if let written, orientation == nil { deviations.append(.unknownOrientation(written)) }
        if written == nil { deviations.append(.noOrientation) }
        switch orientation {
        case .linear, .transverse:
            if points.count != 2 { deviations.append(.notTwoPoints(points.count)) }
        case .nonlinear:
            if let columns, points.count != columns { deviations.append(.pointsAgainstColumns(points: points.count, columns: columns)) }
        case nil:
            break
        }
        let instance = text("ReferencedSOPInstanceUID")
        if instance == nil { deviations.append(.noReferencedInstance) }
        let frames = (item.element(withName: "ReferencedFrameNumber")?.decodedNumbers ?? []).map { Int($0) }
        return DICOMOphthalmicFrameLocation(referencedSOPClassUID: text("ReferencedSOPClassUID"), referencedSOPInstanceUID: instance,
                                            referencedFrames: frames, points: points, orientation: orientation,
                                            depthOfTransverseImage: item.element(withName: "DepthOfTransverseImage")?.decodedNumbers.first,
                                            source: source, deviations: deviations)
    }
}


// MARK: - Ophthalmic Thickness Map (PS3.3 C.8.28.2)

/// An Ophthalmic Thickness Map: what its values stand for, and the photograph it lies on.
public struct DICOMOphthalmicThicknessMap: Sendable, Equatable {
    /// Ophthalmic Thickness Map Storage (PS3.4 B.5).
    public static let sopClass = "1.2.840.10008.5.1.4.1.1.81.1"

    /// An Item of Referenced Instance Sequence (0008,114A).
    public struct Reference: Sendable, Equatable {
        public let sopClassUID: String?
        public let sopInstanceUID: String
        /// Purpose of Reference Code Sequence (0040,A170), of CID 4264.
        public let purpose: DICOMCode?

        /// (121311, DCM, "Localizer").
        public var isLocalizer: Bool { purpose?.value == "121311" && purpose?.scheme == "DCM" }
    }

    /// Where the map lies on its localizer, in its pixels: 0\0 at the outer corner of its first pixel (C.10.5,
    /// Bounding Box Annotation Units PIXEL).
    public struct Registration: Sendable, Equatable {
        /// Registered Localizer Top Left Hand Corner (0022,1467) and Bottom Right Hand Corner (0022,1468),
        /// column\row.
        public let topLeft: (column: Double, row: Double)
        public let bottomRight: (column: Double, row: Double)
        /// Registered Localizer Units (0022,1466).
        public let units: String?

        public static func == (a: Registration, b: Registration) -> Bool {
            a.topLeft == b.topLeft && a.bottomRight == b.bottomRight && a.units == b.units
        }

        /// A point of the map, sub-pixel from the outer corner of its first pixel, on the localizer.
        public func localizerPoint(column: Double, row: Double, columns: Int, rows: Int) -> (column: Double, row: Double) {
            let x = columns > 0 ? column / Double(columns) : 0, y = rows > 0 ? row / Double(rows) : 0
            return (topLeft.column + x * (bottomRight.column - topLeft.column), topLeft.row + y * (bottomRight.row - topLeft.row))
        }
    }

    /// What departs from the module; the map is still read as far as it goes.
    public enum Deviation: Sendable, Equatable {
        /// No Real World Value Mapping: the stored values are shown as they are.
        case noMapping
        /// A mapping in another unit than µm (polarimetry maps give their own, C.8.28.2.1.3).
        case unitNotMicrometers(String?)
        /// Registered Localizer Units other than PIXEL: the corners are left aside.
        case registrationUnits(String)
        /// A Registration to Localizer Sequence without its two corners.
        case incompleteRegistration
    }

    /// Ophthalmic Thickness Map Type Code Sequence (0022,1436), of CID 4263.
    public let mapType: DICOMCode?
    /// Ophthalmic Mapping Device Type (0022,1415).
    public let deviceType: String?
    /// Image Laterality (0020,0062).
    public let laterality: String?
    /// The Real World Value Mapping of the thicknesses.
    public let mapping: DICOMRealWorldValueMapping?
    public let references: [Reference]
    public let registration: Registration?
    public let deviations: [Deviation]

    /// The photograph the map lies on: the Item of purpose Localizer, else the only one referenced.
    public var localizer: Reference? {
        references.first(where: \.isLocalizer) ?? (references.count == 1 ? references.first : nil)
    }

    /// The thickness of a stored value, in the unit of the mapping (µm); the value itself without a mapping.
    public func thickness(ofStored stored: Double) -> Double? {
        guard let mapping else { return stored }
        return mapping.value(ofStored: stored)
    }

    /// Whether a Data Set is an Ophthalmic Thickness Map: by its SOP Class, else by its map type.
    public static func isThicknessMap(_ dataSet: DataSet) -> Bool {
        let sopClass = dataSet.string(forTag: "SOPClassUID")?.trimmingCharacters(in: CharacterSet(charactersIn: " \0"))
        return sopClass == Self.sopClass || dataSet.element(forTagName: "OphthalmicThicknessMapTypeCodeSequence") != nil
    }

    /// The map of a Data Set; nil when it is not one.
    public init?(dataSet: DataSet) {
        guard Self.isThicknessMap(dataSet) else { return nil }
        func text(_ name: String, in item: DataItem? = nil) -> String? {
            let element = item?.element(withName: name) ?? (item == nil ? dataSet.element(forTagName: name) : nil)
            let value = element?.decodedTexts?.first?.trimmingCharacters(in: CharacterSet(charactersIn: " \0"))
            return value?.isEmpty == false ? value : nil
        }
        var deviations: [Deviation] = []
        mapType = (dataSet.element(forTagName: "OphthalmicThicknessMapTypeCodeSequence") as? DataSequence)?.items.first
            .flatMap(DICOMCode.init(item:))
        deviceType = text("OphthalmicMappingDeviceType")
        laterality = text("ImageLaterality")
        let mappings = DICOMRealWorldValueMapping.mappings(of: dataSet)
        let micrometers = mappings.first { $0.units?.value == "um" || $0.units?.value == "µm" }
        mapping = micrometers ?? mappings.first
        if mappings.isEmpty {
            deviations.append(.noMapping)
        } else if micrometers == nil {
            deviations.append(.unitNotMicrometers(mappings.first?.unitText))
        }
        references = ((dataSet.element(forTagName: "ReferencedInstanceSequence") as? DataSequence)?.items ?? []).compactMap { item in
            guard let instance = text("ReferencedSOPInstanceUID", in: item) else { return nil }
            let purpose = (item.element(withName: "PurposeOfReferenceCodeSequence") as? DataSequence)?.items.first.flatMap(DICOMCode.init(item:))
            return Reference(sopClassUID: text("ReferencedSOPClassUID", in: item), sopInstanceUID: instance, purpose: purpose)
        }
        if let item = (dataSet.element(forTagName: "RegistrationToLocalizerSequence") as? DataSequence)?.items.first {
            let units = text("RegisteredLocalizerUnits", in: item)
            let a = item.element(withName: "RegisteredLocalizerTopLeftHandCorner")?.decodedNumbers ?? []
            let b = item.element(withName: "RegisteredLocalizerBottomRightHandCorner")?.decodedNumbers ?? []
            if let units, units.uppercased() != "PIXEL" {
                deviations.append(.registrationUnits(units))
                registration = nil
            } else if a.count >= 2, b.count >= 2 {
                registration = Registration(topLeft: (a[0], a[1]), bottomRight: (b[0], b[1]), units: units)
            } else {
                deviations.append(.incompleteRegistration)
                registration = nil
            }
        } else {
            registration = nil
        }
        self.deviations = deviations
    }
}


// MARK: - Wide Field Ophthalmic Photography (PS3.3 C.8.17.11, C.8.17.12)

/// How the pixels of a wide field photograph lie on the retina, and the distances and areas on it.
///
/// A stereographic projection (C.8.17.11) gives the angle the center pixel covers, seen from the center of the
/// eye, across and down. The eye is a sphere of the diameter of the Ophthalmic Axial Length (0022,1019); the
/// image is its stereographic projection, centered on the image. A stereographic projection of scale `k` puts a
/// point at the angle `θ` from the center of the image at `2k·tan(θ/2)` from it; at the center a pixel covers
/// `1/k` radians: a pixel at `(u, v)` from the center, in center pixel angles, lies at `θ = 2·atan(r/2)` with
/// `r = √(u² + v²)`, in the direction `atan2(v, u)`. Distances are along the great circle between two points,
/// areas those of the spherical polygon the outline encloses, its sides cut in short steps.
///
/// A Two Dimensional to Three Dimensional Map (C.8.17.12) gives the position in millimeters of some pixels; the
/// others are interpolated from the four nearest by the inverse of their distance. With a spherical projection
/// (111791, DCM) the points lie on the sphere of the axial length: the distance is along its great circle,
/// from the chord. With a surface contour mapping it is along the line drawn on the image, cut in short steps.
/// No area is given from a map.
public struct DICOMWideFieldProjection: Sendable, Equatable {
    public static let stereographicClass = "1.2.840.10008.5.1.4.1.1.77.1.5.5"
    public static let coordinatesClass = "1.2.840.10008.5.1.4.1.1.77.1.5.6"

    /// A point of the map: a pixel of the image, sub-pixel from the outer corner of its first pixel, in the 3D
    /// Corneal Coordinate System, in millimeters.
    public struct MapPoint: Sendable, Equatable {
        public let column: Double
        public let row: Double
        public let position: SIMD3<Double>
    }

    public enum Method: Sendable, Equatable {
        /// X and Y Coordinates Center Pixel View Angle (0022,1528), (0022,1529), in degrees.
        case stereographic(horizontal: Double, vertical: Double)
        /// Two Dimensional to Three Dimensional Map Sequence (0022,1518); spherical when its Transformation
        /// Method Code Sequence (0022,1512) says spherical projection.
        case map(points: [MapPoint], spherical: Bool)
    }

    public let method: Method
    /// Ophthalmic Axial Length (0022,1019), in millimeters.
    public let axialLength: Double?
    /// Ophthalmic Axial Length Method (0022,1515): MEASURED, ESTIMATED, POPULATION.
    public let axialLengthMethod: String?
    public let columns: Int
    public let rows: Int

    public init(method: Method, axialLength: Double?, axialLengthMethod: String? = nil, columns: Int, rows: Int) {
        self.method = method
        self.axialLength = axialLength
        self.axialLengthMethod = axialLengthMethod
        self.columns = columns
        self.rows = rows
    }

    /// The radius of the eye, in millimeters.
    public var radius: Double? { axialLength.flatMap { $0 > 0 ? $0 / 2 : nil } }

    /// The projection of a wide field photograph; nil for another image, or one without what it needs.
    public init?(dataSet: DataSet) {
        let scope = DICOMAttributeScope(dataset: dataSet)
        func number(_ name: String) -> Double? { dataSet.element(forTagName: name)?.decodedNumbers.first }
        let columns = scope.integer("Columns") ?? 0, rows = scope.integer("Rows") ?? 0
        let method: Method
        if let sequence = dataSet.element(forTagName: "TwoDimensionalToThreeDimensionalMapSequence") as? DataSequence,
           let item = sequence.items.first {
            let values = item.element(withName: "TwoDimensionalToThreeDimensionalMapData")?.decodedNumbers ?? []
            let points = stride(from: 0, to: values.count - 4, by: 5).map { index in
                MapPoint(column: values[index], row: values[index + 1],
                         position: SIMD3(values[index + 2], values[index + 3], values[index + 4]))
            }
            guard !points.isEmpty else { return nil }
            let code = (dataSet.element(forTagName: "TransformationMethodCodeSequence") as? DataSequence)?.items.first
                .flatMap(DICOMCode.init(item:))
            method = .map(points: points, spherical: code?.value == "111791")
        } else if let horizontal = number("XCoordinatesCenterPixelViewAngle"), let vertical = number("YCoordinatesCenterPixelViewAngle"),
                  horizontal > 0, vertical > 0 {
            method = .stereographic(horizontal: horizontal, vertical: vertical)
        } else {
            return nil
        }
        let lengthMethod = dataSet.element(forTagName: "OphthalmicAxialLengthMethod")?.decodedTexts?.first?
            .trimmingCharacters(in: CharacterSet(charactersIn: " \0"))
        self.init(method: method, axialLength: number("OphthalmicAxialLength"), axialLengthMethod: lengthMethod,
                  columns: columns, rows: rows)
    }

    /// The direction from the center of the eye of a point of a stereographic image, sub-pixel from the outer
    /// corner of its first pixel.
    func direction(column: Double, row: Double) -> SIMD3<Double>? {
        guard case .stereographic(let horizontal, let vertical) = method else { return nil }
        let u = (column - Double(columns) / 2) * horizontal * .pi / 180
        let v = (row - Double(rows) / 2) * vertical * .pi / 180
        let r = (u * u + v * v).squareRoot()
        let theta = 2 * atan(r / 2)
        let azimuth = atan2(v, u)
        return SIMD3(sin(theta) * cos(azimuth), sin(theta) * sin(azimuth), cos(theta))
    }

    /// The position of a point of the image in millimeters: on the sphere of the eye from its center for a
    /// stereographic image, in the 3D Corneal Coordinate System for a map; nil without an axial length for a
    /// stereographic image.
    public func position(column: Double, row: Double) -> SIMD3<Double>? {
        switch method {
        case .stereographic:
            guard let radius, let direction = direction(column: column, row: row) else { return nil }
            return direction * radius
        case .map(let points, _):
            return Self.interpolate(points, column: column, row: row)
        }
    }

    /// The four map points nearest, weighted by the inverse of their distance; the point itself when it is one.
    static func interpolate(_ points: [MapPoint], column: Double, row: Double) -> SIMD3<Double>? {
        var nearest: [(distance: Double, point: MapPoint)] = []
        for point in points {
            let distance = hypot(point.column - column, point.row - row)
            if distance < 1e-9 { return point.position }
            if nearest.count < 4 {
                nearest.append((distance, point))
                nearest.sort { $0.distance < $1.distance }
            } else if distance < nearest[3].distance {
                nearest[3] = (distance, point)
                nearest.sort { $0.distance < $1.distance }
            }
        }
        guard !nearest.isEmpty else { return nil }
        var sum = SIMD3<Double>(0, 0, 0), weights = 0.0
        for (distance, point) in nearest {
            let weight = 1 / (distance * distance)
            sum += point.position * weight
            weights += weight
        }
        return sum / weights
    }

    /// The distance on the retina between two points of the image, in millimeters; nil when it cannot be told.
    public func distance(from a: (column: Double, row: Double), to b: (column: Double, row: Double)) -> Double? {
        switch method {
        case .stereographic:
            guard let radius, let p = direction(column: a.column, row: a.row), let q = direction(column: b.column, row: b.row) else { return nil }
            return radius * Self.angle(p, q)
        case .map(_, let spherical):
            if spherical, let radius, let p = position(column: a.column, row: a.row), let q = position(column: b.column, row: b.row) {
                let chord = Self.length(p - q)
                return 2 * radius * asin(min(chord / (2 * radius), 1))
            }
            // Along the line drawn, in short steps.
            let steps = 64
            var total = 0.0
            var last = position(column: a.column, row: a.row)
            for step in 1...steps {
                let t = Double(step) / Double(steps)
                let next = position(column: a.column + t * (b.column - a.column), row: a.row + t * (b.row - a.row))
                guard let from = last, let to = next else { return nil }
                total += Self.length(to - from)
                last = next
            }
            return total
        }
    }

    /// The area on the retina of a polygon drawn on the image, closed, in square millimeters; nil for a map, or
    /// without an axial length.
    public func area(of polygon: [(column: Double, row: Double)]) -> Double? {
        guard case .stereographic = method, let radius, polygon.count >= 3 else { return nil }
        // Its sides cut in short steps: a straight side of the image is no great circle of the eye.
        var points: [SIMD3<Double>] = []
        for index in polygon.indices {
            let (a, b) = (polygon[index], polygon[(index + 1) % polygon.count])
            let steps = 16
            for step in 0..<steps {
                let t = Double(step) / Double(steps)
                guard let direction = direction(column: a.column + t * (b.column - a.column), row: a.row + t * (b.row - a.row)) else { return nil }
                points.append(direction)
            }
        }
        // The solid angle of the fan of triangles from the first point (Van Oosterom and Strackee), signed.
        var solid = 0.0
        for index in 1..<(points.count - 1) {
            let (p, q, r) = (points[0], points[index], points[index + 1])
            let numerator = Self.dot(p, Self.cross(q, r))
            let denominator = 1 + Self.dot(p, q) + Self.dot(q, r) + Self.dot(r, p)
            solid += 2 * atan2(numerator, denominator)
        }
        return abs(solid) * radius * radius
    }

    /// The angle between two unit vectors, in radians.
    static func angle(_ p: SIMD3<Double>, _ q: SIMD3<Double>) -> Double {
        atan2(Self.length(Self.cross(p, q)), Self.dot(p, q))
    }

    // The vector arithmetic of the standard library: the simd module exists only on Apple platforms.
    static func dot(_ p: SIMD3<Double>, _ q: SIMD3<Double>) -> Double { (p * q).sum() }

    static func cross(_ p: SIMD3<Double>, _ q: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(p.y * q.z - p.z * q.y, p.z * q.x - p.x * q.z, p.x * q.y - p.y * q.x)
    }

    static func length(_ p: SIMD3<Double>) -> Double { dot(p, p).squareRoot() }
}
