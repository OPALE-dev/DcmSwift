import Foundation

/// Reading attributes of Items and data sets, for the RT objects.
struct RTAttributes {
    let elements: [DataElement]

    init(_ elements: [DataElement]) { self.elements = elements }
    init(_ item: DataItem) { elements = item.elements }

    func element(_ name: String) -> DataElement? { elements.first { $0.name == name } }
    func text(_ name: String) -> String? {
        element(name)?.decodedTexts?.first.flatMap { $0.isEmpty ? nil : $0 }
    }
    func texts(_ name: String) -> [String] { element(name)?.decodedTexts ?? [] }
    func numbers(_ name: String) -> [Double] { element(name)?.decodedNumbers ?? [] }
    func number(_ name: String) -> Double? { numbers(name).first }
    func integer(_ name: String) -> Int? { number(name).map { Int($0) } }
    func items(_ name: String) -> [RTAttributes] { (element(name) as? DataSequence)?.items.map(RTAttributes.init) ?? [] }
    func code(_ name: String) -> DICOMCode? {
        (element(name) as? DataSequence)?.items.first.flatMap(DICOMCode.init(item:))
    }
}

/// An RT Structure Set (PS3.3 A.19): its ROIs and their contours.
public struct DICOMRTStructureSet: Sendable {
    public struct Contour: Sendable {
        /// Contour Geometric Type (3006,0042): POINT, OPEN_PLANAR,
        /// OPEN_NONPLANAR, or CLOSED_PLANAR.
        public let geometricType: String
        /// Contour Data (3006,0050), in millimeters in the patient
        /// coordinate system.
        public let points: [(x: Double, y: Double, z: Double)]
        /// The images the contour was drawn on.
        public let referencedSOPInstanceUIDs: [String]
    }

    public struct ROI: Sendable {
        /// ROI Number (3006,0022).
        public let number: Int
        public let name: String
        public let description: String?
        /// Referenced Frame of Reference UID (3006,0024).
        public let frameOfReferenceUID: String?
        /// ROI Generation Algorithm (3006,0036): AUTOMATIC, SEMIAUTOMATIC, MANUAL.
        public let generationAlgorithm: String?
        /// ROI Display Color (3006,002A), RGB.
        public let color: (red: Int, green: Int, blue: Int)?
        /// RT ROI Interpreted Type (3006,00A4), such as PTV or ORGAN.
        public let interpretedType: String?
        public let contours: [Contour]
    }

    /// Structure Set Label (3006,0002).
    public let label: String
    public let name: String?
    public let date: String?
    public let rois: [ROI]

    private static func contour(_ item: RTAttributes) -> Contour {
        let data = item.numbers("ContourData")
        var points: [(x: Double, y: Double, z: Double)] = []
        points.reserveCapacity(data.count / 3)
        var index = 0
        while index + 2 < data.count {
            points.append((x: data[index], y: data[index + 1], z: data[index + 2]))
            index += 3
        }
        let images: [String] = item.items("ContourImageSequence").compactMap { $0.text("ReferencedSOPInstanceUID") }
        return Contour(geometricType: item.text("ContourGeometricType") ?? "", points: points,
                       referencedSOPInstanceUIDs: images)
    }

    public init?(dataSet: DataSet) {
        let root = RTAttributes(dataSet.datasetElements)
        guard root.text("SOPClassUID") == "1.2.840.10008.5.1.4.1.1.481.3" else { return nil }
        label = root.text("StructureSetLabel") ?? ""
        name = root.text("StructureSetName")
        date = root.text("StructureSetDate")
        var contours: [Int: (color: (Int, Int, Int)?, contours: [Contour])] = [:]
        for item in root.items("ROIContourSequence") {
            guard let number = item.integer("ReferencedROINumber") else { continue }
            let rgb = item.numbers("ROIDisplayColor").map(Int.init)
            let shapes = item.items("ContourSequence").map(Self.contour)
            contours[number] = (rgb.count == 3 ? (rgb[0], rgb[1], rgb[2]) : nil, shapes)
        }
        var types: [Int: String] = [:]
        for observation in root.items("RTROIObservationsSequence") {
            if let number = observation.integer("ReferencedROINumber"), let type = observation.text("RTROIInterpretedType") {
                types[number] = type
            }
        }
        rois = root.items("StructureSetROISequence").compactMap { item in
            guard let number = item.integer("ROINumber") else { return nil }
            let color = contours[number]?.color.map { (red: $0.0, green: $0.1, blue: $0.2) }
            return ROI(number: number, name: item.text("ROIName") ?? "", description: item.text("ROIDescription"),
                       frameOfReferenceUID: item.text("ReferencedFrameOfReferenceUID"),
                       generationAlgorithm: item.text("ROIGenerationAlgorithm"), color: color,
                       interpretedType: types[number], contours: contours[number]?.contours ?? [])
        }
    }
}

extension DICOMRTStructureSet.Contour {
    /// The area a CLOSED_PLANAR contour encloses, in mm², from the normal of
    /// its plane (Newell's method); nil for other geometric types or fewer
    /// than three points.
    public var area: Double? {
        guard geometricType == "CLOSED_PLANAR", points.count >= 3 else { return nil }
        let normal = Self.normal(points)
        return (normal.x * normal.x + normal.y * normal.y + normal.z * normal.z).squareRoot() / 2
    }

    /// Whether the contour lies in an axial plane: its normal along z.
    var isAxial: Bool {
        let n = Self.normal(points)
        let length = (n.x * n.x + n.y * n.y + n.z * n.z).squareRoot()
        return length > 0 && abs(n.z) / length > 0.999
    }

    /// Whether a point of the same axial plane is inside the contour (even-odd rule).
    func contains(x: Double, y: Double) -> Bool {
        var inside = false
        var j = points.count - 1
        for i in points.indices {
            let a = points[i], b = points[j]
            if (a.y > y) != (b.y > y), x < (b.x - a.x) * (y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            j = i
        }
        return inside
    }

    private static func normal(_ points: [(x: Double, y: Double, z: Double)]) -> (x: Double, y: Double, z: Double) {
        var n = (x: 0.0, y: 0.0, z: 0.0)
        for i in points.indices {
            let a = points[i], b = points[(i + 1) % points.count]
            n.x += (a.y - b.y) * (a.z + b.z)
            n.y += (a.z - b.z) * (a.x + b.x)
            n.z += (a.x - b.x) * (a.y + b.y)
        }
        return n
    }
}

extension DICOMRTStructureSet.ROI {
    /// The number of points of all its contours.
    public var pointCount: Int { contours.reduce(0) { $0 + $1.points.count } }

    /// The smallest box holding its contours, in mm in the patient
    /// coordinate system; nil without points.
    public var bounds: (minimum: (x: Double, y: Double, z: Double), maximum: (x: Double, y: Double, z: Double))? {
        let all = contours.flatMap(\.points)
        guard let first = all.first else { return nil }
        var low = first, high = first
        for p in all {
            low = (min(low.x, p.x), min(low.y, p.y), min(low.z, p.z))
            high = (max(high.x, p.x), max(high.y, p.y), max(high.z, p.z))
        }
        return (low, high)
    }

    /// The positions of its axial contour planes along z, in mm, in order.
    public var planes: [Double] {
        Array(Set(contours.filter { $0.isAxial && !$0.points.isEmpty }.map { Self.plane($0.points[0].z) })).sorted()
    }

    /// The volume its CLOSED_PLANAR axial contours enclose, in cm³, as
    /// dicompyler-core computes it: each plane is as thick as the smallest
    /// gap between two planes, the first and last planes count for half, and
    /// a contour inside another of its plane is a hole; the planes are in
    /// the order of their positions. Nil when the ROI has
    /// no such contour, or contours that are not axial.
    public var volume: Double? {
        let closed = contours.filter { $0.geometricType == "CLOSED_PLANAR" && $0.points.count >= 3 }
        guard !closed.isEmpty, closed.allSatisfy(\.isAxial) else { return nil }
        let byPlane = Dictionary(grouping: closed) { Self.plane($0.points[0].z) }
        let positions = byPlane.keys.sorted()
        let thickness = zip(positions, positions.dropFirst()).map { $1 - $0 }.min() ?? 0
        var total = 0.0
        for (index, position) in positions.enumerated() {
            let shapes = byPlane[position]!.sorted { ($0.area ?? 0) > ($1.area ?? 0) }
            let weight = positions.count > 1 && (index == 0 || index == positions.count - 1) ? 0.5 : 1
            for (rank, shape) in shapes.enumerated() {
                let area = (shape.area ?? 0) * weight
                // A hole: inside the largest contour of its plane.
                let isHole = rank > 0 && shapes[0].contains(x: shape.points[0].x, y: shape.points[0].y)
                total += isHole ? -area : area
            }
        }
        return total * thickness / 1000
    }

    /// A plane position, rounded to a hundredth of a millimeter.
    private static func plane(_ z: Double) -> Double { (z * 100).rounded() / 100 }
}

/// An RT Dose (PS3.3 A.18): the dose grid, and its dose-volume histograms.
public struct DICOMRTDose: Sendable {
    public struct DVH: Sendable {
        /// Referenced ROI Number of the DVH Referenced ROI Sequence.
        public let roiNumbers: [Int]
        /// DVH Type (3004,0001): DIFFERENTIAL, CUMULATIVE, or NATURAL.
        public let type: String
        /// Dose Units (3004,0002): GY or RELATIVE.
        public let doseUnits: String
        /// DVH Volume Units (3004,0054): CM3, PERCENT, or PER_U.
        public let volumeUnits: String
        /// The bins: width in dose units (after DVH Dose Scaling), and volume.
        public let bins: [(width: Double, volume: Double)]
        public let minimumDose: Double?
        public let maximumDose: Double?
        public let meanDose: Double?
    }

    /// Dose Units (3004,0002): GY or RELATIVE.
    public let units: String
    /// Dose Type (3004,0004): PHYSICAL, EFFECTIVE, or ERROR.
    public let type: String
    /// Dose Summation Type (3004,000A), such as PLAN or BEAM.
    public let summationType: String
    public let rows: Int
    public let columns: Int
    public let frames: Int
    /// Dose Grid Scaling (3004,000E): the dose of one unit of a sample.
    public let gridScaling: Double
    public let imagePosition: [Double]
    public let imageOrientation: [Double]
    /// Pixel Spacing (0028,0030): row spacing, column spacing.
    public let pixelSpacing: [Double]
    /// Grid Frame Offset Vector (3004,000C): the offset of each frame.
    public let frameOffsets: [Double]
    public let dvhs: [DVH]
    private let dataSet: DataSet

    public init?(dataSet: DataSet) {
        let root = RTAttributes(dataSet.datasetElements)
        guard root.text("SOPClassUID") == "1.2.840.10008.5.1.4.1.1.481.2" else { return nil }
        self.dataSet = dataSet
        units = root.text("DoseUnits") ?? ""
        type = root.text("DoseType") ?? ""
        summationType = root.text("DoseSummationType") ?? ""
        rows = root.integer("Rows") ?? 0
        columns = root.integer("Columns") ?? 0
        frames = root.integer("NumberOfFrames") ?? (rows > 0 ? 1 : 0)
        gridScaling = root.number("DoseGridScaling") ?? 1
        imagePosition = root.numbers("ImagePositionPatient")
        imageOrientation = root.numbers("ImageOrientationPatient")
        pixelSpacing = root.numbers("PixelSpacing")
        frameOffsets = root.numbers("GridFrameOffsetVector")
        dvhs = root.items("DVHSequence").map { item in
            let scaling = item.number("DVHDoseScaling") ?? 1
            let data = item.numbers("DVHData")
            var bins: [(width: Double, volume: Double)] = []
            var index = 0
            while index + 1 < data.count {
                bins.append((width: data[index] * scaling, volume: data[index + 1]))
                index += 2
            }
            return DVH(roiNumbers: item.items("DVHReferencedROISequence").compactMap { $0.integer("ReferencedROINumber") },
                       type: item.text("DVHType") ?? "", doseUnits: item.text("DoseUnits") ?? "",
                       volumeUnits: item.text("DVHVolumeUnits") ?? "", bins: bins,
                       minimumDose: item.number("DVHMinimumDose"), maximumDose: item.number("DVHMaximumDose"),
                       meanDose: item.number("DVHMeanDose"))
        }
    }

    /// The dose of each voxel of a frame, row by row, in Dose Units: the
    /// stored values times Dose Grid Scaling.
    public func dose(frame: Int) throws -> [Double] {
        try DICOMImageRenderer(dataset: dataSet).storedValues(frame: frame).map { Double($0) * gridScaling }
    }

    /// The highest dose of the grid: the extreme stored value of all the
    /// frames, read once, times Dose Grid Scaling.
    public func maximumDose() throws -> Double {
        guard frames > 0 else { return 0 }
        let renderer = try DICOMImageRenderer(dataset: dataSet)
        var highest = Int64.min
        var lowest = Int64.max
        for frame in 0..<frames {
            for value in try renderer.storedValues(frame: frame) {
                if value > highest { highest = value }
                if value < lowest { lowest = value }
            }
        }
        guard highest >= lowest else { return 0 }
        // A negative scaling, not allowed but met, turns the lowest stored value into the highest dose.
        return max(Double(highest) * gridScaling, Double(lowest) * gridScaling)
    }
}

extension DICOMRTDose {
    /// The dose grid read once, to sample it at points of the patient.
    public func grid() throws -> DICOMRTDoseGrid {
        try DICOMRTDoseGrid(dose: self, values: (0..<frames).flatMap { try dose(frame: $0) })
    }
}

/// The dose grid of an RT Dose in the patient coordinate system (PS3.3
/// C.8.8.3.2): frames of Rows × Columns voxels at Image Position (Patient),
/// along Image Orientation (Patient), and Grid Frame Offset Vector along the
/// normal: relative to the position when its first value is 0, else the
/// z of each frame, as only an axial grid may give it.
public struct DICOMRTDoseGrid: Sendable {
    public let columns: Int
    public let rows: Int
    public let frames: Int
    /// Dose Units: GY or RELATIVE.
    public let units: String
    public let position: [Double]
    /// Direction cosines of a row (along the columns) and of a column.
    public let rowDirection: [Double]
    public let columnDirection: [Double]
    public let normal: [Double]
    public let rowSpacing: Double
    public let columnSpacing: Double
    /// The distance of each frame from the position, along the normal.
    public let frameDistances: [Double]
    /// The doses, frame after frame, row by row, in Dose Units.
    public let values: [Double]

    public struct GridError: Error, CustomStringConvertible {
        public let description: String
    }

    init(dose: DICOMRTDose, values: [Double]) throws {
        guard dose.imagePosition.count == 3, dose.imageOrientation.count == 6, dose.pixelSpacing.count == 2,
              dose.rows > 0, dose.columns > 0, dose.frames > 0, values.count == dose.rows * dose.columns * dose.frames
        else { throw GridError(description: "the dose grid lacks its position, orientation, spacing, or values") }
        columns = dose.columns
        rows = dose.rows
        frames = dose.frames
        units = dose.units
        position = dose.imagePosition
        rowDirection = Array(dose.imageOrientation[0..<3])
        columnDirection = Array(dose.imageOrientation[3..<6])
        let normal = [rowDirection[1] * columnDirection[2] - rowDirection[2] * columnDirection[1],
                  rowDirection[2] * columnDirection[0] - rowDirection[0] * columnDirection[2],
                  rowDirection[0] * columnDirection[1] - rowDirection[1] * columnDirection[0]]
        self.normal = normal
        rowSpacing = dose.pixelSpacing[0]
        columnSpacing = dose.pixelSpacing[1]
        let offsets = dose.frameOffsets.count == dose.frames ? dose.frameOffsets
            : (dose.frames == 1 ? [0] : [])
        guard offsets.count == dose.frames else {
            throw GridError(description: "Grid Frame Offset Vector has \(dose.frameOffsets.count) values for \(dose.frames) frames")
        }
        // Absolute offsets are z positions; the normal of an axial grid is z.
        frameDistances = offsets.first == 0 ? offsets : offsets.map { ($0 - dose.imagePosition[2]) * (normal[2] < 0 ? -1 : 1) }
        self.values = values
    }

    /// The dose of a voxel.
    public func value(column: Int, row: Int, frame: Int) -> Double {
        values[(frame * rows + row) * columns + column]
    }

    /// The dose at a point of the patient, in millimeters, interpolated
    /// between the eight voxels around it (trilinear); nil outside the grid.
    /// A grid of one frame is sampled in its plane, up to half a voxel's
    /// smaller spacing away from it.
    public func dose(at point: [Double]) -> Double? {
        guard point.count == 3 else { return nil }
        let offset = (0..<3).map { point[$0] - position[$0] }
        func dot(_ a: [Double], _ b: [Double]) -> Double { a[0] * b[0] + a[1] * b[1] + a[2] * b[2] }
        let column = dot(offset, rowDirection) / columnSpacing
        let row = dot(offset, columnDirection) / rowSpacing
        let distance = dot(offset, normal)
        let tolerance = 1e-6
        guard column >= -tolerance, column <= Double(columns - 1) + tolerance,
              row >= -tolerance, row <= Double(rows - 1) + tolerance else { return nil }
        // The two frames around the point, the distances in either order.
        let frame: (Int, Int, Double)
        if frames == 1 {
            guard abs(distance - frameDistances[0]) <= min(rowSpacing, columnSpacing) / 2 else { return nil }
            frame = (0, 0, 0)
        } else {
            var found: (Int, Int, Double)?
            for index in 0..<(frames - 1) {
                let a = frameDistances[index], b = frameDistances[index + 1]
                let low = min(a, b), high = max(a, b)
                if distance >= low - tolerance && distance <= high + tolerance, high > low {
                    found = (index, index + 1, min(1, max(0, (distance - a) / (b - a))))
                    break
                }
            }
            guard let found else { return nil }
            frame = found
        }
        let c0 = min(max(Int(column.rounded(.down)), 0), columns - 1), r0 = min(max(Int(row.rounded(.down)), 0), rows - 1)
        let c1 = min(c0 + 1, columns - 1), r1 = min(r0 + 1, rows - 1)
        let fc = min(1, max(0, column - Double(c0))), fr = min(1, max(0, row - Double(r0)))
        func plane(_ f: Int) -> Double {
            let top = value(column: c0, row: r0, frame: f) * (1 - fc) + value(column: c1, row: r0, frame: f) * fc
            let bottom = value(column: c0, row: r1, frame: f) * (1 - fc) + value(column: c1, row: r1, frame: f) * fc
            return top * (1 - fr) + bottom * fr
        }
        return plane(frame.0) * (1 - frame.2) + plane(frame.1) * frame.2
    }

    /// The doses at the centers of the pixels of an image plane, every
    /// `step` pixels along its rows and its columns, row by row; nan outside
    /// the grid. Each is the dose `dose(at:)` gives at that point, without
    /// its cost: the grid coordinates move linearly across the plane, and the
    /// frames around a point are found by a binary search when their
    /// distances are in order (else by `dose(at:)`, point by point).
    public func doses(on geometry: DICOMImageGeometry, step: Int = 1) -> (values: [Double], columns: Int, rows: Int) {
        let step = max(1, step)
        let outColumns = (geometry.columns + step - 1) / step, outRows = (geometry.rows + step - 1) / step
        var out = [Double](repeating: .nan, count: outColumns * outRows)
        func dot(_ a: [Double], _ b: [Double]) -> Double { a[0] * b[0] + a[1] * b[1] + a[2] * b[2] }
        // The grid coordinates of the first pixel, and their change from pixel to pixel sampled.
        let origin = geometry.patientPosition(of: .init(column: 0, row: 0))
        let offset = (0..<3).map { origin[$0] - position[$0] }
        let alongRow = geometry.plane.row.map { $0 * geometry.columnSpacing * Double(step) }
        let alongColumn = geometry.plane.column.map { $0 * geometry.rowSpacing * Double(step) }
        let base = (dot(offset, rowDirection) / columnSpacing, dot(offset, columnDirection) / rowSpacing, dot(offset, normal))
        let perColumn = (dot(alongRow, rowDirection) / columnSpacing, dot(alongRow, columnDirection) / rowSpacing, dot(alongRow, normal))
        let perRow = (dot(alongColumn, rowDirection) / columnSpacing, dot(alongColumn, columnDirection) / rowSpacing, dot(alongColumn, normal))
        let ascending = zip(frameDistances, frameDistances.dropFirst()).allSatisfy { $0 < $1 }
        let descending = zip(frameDistances, frameDistances.dropFirst()).allSatisfy { $0 > $1 }
        guard frames == 1 || ascending || descending else {
            for row in 0..<outRows {
                for column in 0..<outColumns {
                    let point = geometry.patientPosition(of: .init(column: Double(column * step), row: Double(row * step)))
                    if let value = dose(at: point) { out[row * outColumns + column] = value }
                }
            }
            return (out, outColumns, outRows)
        }
        // The distances ascending, with the frame of each.
        let sorted = ascending || frames == 1 ? frameDistances : frameDistances.reversed()
        let sortedFrames = ascending || frames == 1 ? Array(0..<frames) : Array((0..<frames).reversed())
        let tolerance = 1e-6
        let lastColumn = Double(columns - 1), lastRow = Double(rows - 1)
        let slab = min(rowSpacing, columnSpacing) / 2
        values.withUnsafeBufferPointer { grid in
            func plane(_ f: Int, _ c0: Int, _ c1: Int, _ r0: Int, _ r1: Int, _ fc: Double, _ fr: Double) -> Double {
                let top = grid[(f * rows + r0) * columns + c0] * (1 - fc) + grid[(f * rows + r0) * columns + c1] * fc
                let bottom = grid[(f * rows + r1) * columns + c0] * (1 - fc) + grid[(f * rows + r1) * columns + c1] * fc
                return top * (1 - fr) + bottom * fr
            }
            for row in 0..<outRows {
                for column in 0..<outColumns {
                    let x = Double(column), y = Double(row)
                    let c = base.0 + perColumn.0 * x + perRow.0 * y
                    let r = base.1 + perColumn.1 * x + perRow.1 * y
                    let d = base.2 + perColumn.2 * x + perRow.2 * y
                    guard c >= -tolerance, c <= lastColumn + tolerance, r >= -tolerance, r <= lastRow + tolerance else { continue }
                    let f0: Int, f1: Int, t: Double
                    if frames == 1 {
                        guard abs(d - frameDistances[0]) <= slab else { continue }
                        (f0, f1, t) = (0, 0, 0)
                    } else {
                        guard d >= sorted[0] - tolerance, d <= sorted[frames - 1] + tolerance else { continue }
                        // The last distance at or below d, short of the last.
                        var low = 0, high = frames - 1
                        while high - low > 1 {
                            let middle = (low + high) / 2
                            if sorted[middle] <= d { low = middle } else { high = middle }
                        }
                        // As dose(at:): from the frame first in the file's order.
                        let (first, second) = ascending ? (low, low + 1) : (low + 1, low)
                        let da = sorted[first], db = sorted[second]
                        (f0, f1, t) = (sortedFrames[first], sortedFrames[second], min(1, max(0, (d - da) / (db - da))))
                    }
                    let c0 = min(max(Int(c.rounded(.down)), 0), columns - 1), r0 = min(max(Int(r.rounded(.down)), 0), rows - 1)
                    let c1 = min(c0 + 1, columns - 1), r1 = min(r0 + 1, rows - 1)
                    let fc = min(1, max(0, c - Double(c0))), fr = min(1, max(0, r - Double(r0)))
                    let first = plane(f0, c0, c1, r0, r1, fc, fr)
                    out[row * outColumns + column] = t == 0 ? first : first * (1 - t) + plane(f1, c0, c1, r0, r1, fc, fr) * t
                }
            }
        }
        return (out, outColumns, outRows)
    }

    /// The highest dose of the grid.
    public var maximum: Double { values.max() ?? 0 }

    /// The grid carried into another Frame of Reference, as a Spatial
    /// Registration or a Deformable Spatial Registration relates them
    /// (PS3.3 C.20.2, C.20.3): a grid along the axes of the patient that
    /// holds the corners of this one where they are carried, its smallest
    /// spacing along each axis, and the dose of each of its voxels read here at the point
    /// it comes from; 0 where that point is outside this grid or nowhere.
    ///
    /// - Parameters:
    ///   - carried: where a point of this grid lies in the other Frame of
    ///     Reference; nil where it is carried nowhere.
    ///   - back: the point of this grid a point of the other comes from.
    /// - Returns: nil when no corner is carried, or for more than 2048
    ///   voxels along a side.
    public func resampled(carried: ([Double]) -> [Double]?, back: ([Double]) -> [Double]?) -> DICOMRTDoseGrid? {
        guard columns > 0, rows > 0, frames > 0, let nearest = frameDistances.min(), let furthest = frameDistances.max() else { return nil }
        // The corners of the grid, and its center for a grid whose corners are carried nowhere.
        var points: [[Double]] = []
        for column in [0.0, Double(columns - 1)] {
            for row in [0.0, Double(rows - 1)] {
                for distance in [nearest, furthest] {
                    let along = column * columnSpacing, across = row * rowSpacing
                    points.append((0..<3).map { axis -> Double in
                        let inPlane: Double = rowDirection[axis] * along + columnDirection[axis] * across
                        return position[axis] + inPlane + normal[axis] * distance
                    })
                }
            }
        }
        points.append((0..<3).map { (points[0][$0] + points[7][$0]) / 2 })
        let placed = points.compactMap(carried)
        guard !placed.isEmpty else { return nil }
        let gaps = zip(frameDistances.sorted().dropFirst(), frameDistances.sorted()).map { $0 - $1 }.filter { $0 > 1e-6 }
        // Its axes are not those of this grid: the smallest spacing along each.
        let step = min(columnSpacing, rowSpacing, gaps.min() ?? .infinity)
        let spacing = [step, step, step]
        let low = (0..<3).map { axis in placed.map { $0[axis] }.min()! }
        let high = (0..<3).map { axis in placed.map { $0[axis] }.max()! }
        let counts = (0..<3).map { Int(((high[$0] - low[$0]) / spacing[$0]).rounded(.up)) + 1 }
        guard counts.allSatisfy({ $0 <= 2048 }) else { return nil }
        var values = [Double](repeating: 0, count: counts[0] * counts[1] * counts[2])
        for frame in 0..<counts[2] {
            for row in 0..<counts[1] {
                for column in 0..<counts[0] {
                    let point = [low[0] + Double(column) * spacing[0], low[1] + Double(row) * spacing[1], low[2] + Double(frame) * spacing[2]]
                    guard let source = back(point), let value = dose(at: source) else { continue }
                    values[(frame * counts[1] + row) * counts[0] + column] = value
                }
            }
        }
        return DICOMRTDoseGrid(columns: counts[0], rows: counts[1], frames: counts[2], units: units, position: low,
                               rowDirection: [1, 0, 0], columnDirection: [0, 1, 0], normal: [0, 0, 1],
                               rowSpacing: spacing[1], columnSpacing: spacing[0],
                               frameDistances: (0..<counts[2]).map { Double($0) * spacing[2] }, values: values)
    }

    private init(columns: Int, rows: Int, frames: Int, units: String, position: [Double], rowDirection: [Double],
                 columnDirection: [Double], normal: [Double], rowSpacing: Double, columnSpacing: Double,
                 frameDistances: [Double], values: [Double]) {
        self.columns = columns
        self.rows = rows
        self.frames = frames
        self.units = units
        self.position = position
        self.rowDirection = rowDirection
        self.columnDirection = columnDirection
        self.normal = normal
        self.rowSpacing = rowSpacing
        self.columnSpacing = columnSpacing
        self.frameDistances = frameDistances
        self.values = values
    }

    /// The grid as a volume: its frames in the order of their distances
    /// along its normal (Grid Frame Offset Vector, C.8.8.3.2), the first at
    /// the lowest, and evenly apart by the smallest gap between two of
    /// them. Between frames further apart than that, the dose is
    /// interpolated linearly, as `dose(at:)` does.
    ///
    /// - Returns: nil for a grid of one frame, for frames at one distance,
    ///   or for more than 2048 slices.
    public func volume() -> DICOMVolume? {
        let plane = columns * rows
        guard frames > 1, plane > 0, values.count == plane * frames, frameDistances.count == frames,
              position.count == 3, normal.count == 3 else { return nil }
        let order = frameDistances.indices.sorted { frameDistances[$0] < frameDistances[$1] }
        let distances = order.map { frameDistances[$0] }
        let gaps = zip(distances.dropFirst(), distances).map { $0 - $1 }.filter { $0 > 1e-6 }
        guard let spacing = gaps.min(), let first = distances.first, let last = distances.last else { return nil }
        let depth = Int(((last - first) / spacing).rounded()) + 1
        guard depth > 1, depth <= 2048,
              let origin = DICOMImagePlane(position: (0..<3).map { position[$0] + normal[$0] * first },
                                           orientation: rowDirection + columnDirection),
              let geometry = DICOMImageGeometry(plane: origin, columns: columns, rows: rows, rowSpacing: rowSpacing,
                                                columnSpacing: columnSpacing)
        else { return nil }
        var out = [Float](repeating: 0, count: plane * depth)
        var below = 0
        for slice in 0..<depth {
            let at = min(first + Double(slice) * spacing, last)
            while below + 2 < distances.count, distances[below + 1] <= at { below += 1 }
            let span = distances[below + 1] - distances[below]
            let weight = span > 1e-9 ? min(max((at - distances[below]) / span, 0), 1) : 0
            let lower = order[below] * plane, upper = order[below + 1] * plane, base = slice * plane
            for index in 0..<plane {
                out[base + index] = Float(values[lower + index] * (1 - weight) + values[upper + index] * weight)
            }
        }
        return DICOMVolume(first: geometry, depth: depth, sliceSpacing: spacing, values: out)
    }
}

/// An RT Plan (PS3.3 A.20): prescription, fractions, and beams.
public struct DICOMRTPlan: Sendable {
    public struct ControlPoint: Sendable {
        public let index: Int
        /// Cumulative Meterset Weight (300A,0134).
        public let cumulativeMetersetWeight: Double?
        public let gantryAngle: Double?
        public let collimatorAngle: Double?
        public let couchAngle: Double?
        /// Nominal Beam Energy (300A,0114), in MeV.
        public let nominalEnergy: Double?
        /// Isocenter Position (300A,012C), in millimeters.
        public let isocenter: [Double]
    }

    public struct Beam: Sendable {
        public let number: Int
        public let name: String?
        /// Beam Type (300A,00C4): STATIC or DYNAMIC.
        public let type: String?
        /// Radiation Type (300A,00C6), such as PHOTON or ELECTRON.
        public let radiationType: String?
        public let treatmentMachine: String?
        /// Final Cumulative Meterset Weight (300A,010E).
        public let finalCumulativeMetersetWeight: Double?
        public let controlPoints: [ControlPoint]
        /// Beam Meterset (300A,0086) of the first Fraction Group referencing it.
        public let meterset: Double?
        /// Source-Axis Distance (300A,00B4), in millimeters.
        public var sourceAxisDistance: Double? = nil
        /// Patient Position (0018,5100) of the Patient Setup the beam references
        /// (300C,006A), such as HFS.
        public var patientPosition: String? = nil
    }

    public struct FractionGroup: Sendable {
        public let number: Int
        public let fractionsPlanned: Int?
        public let beamNumbers: [Int]
    }

    /// RT Plan Label (300A,0002).
    public let label: String
    public let name: String?
    public let date: String?
    /// RT Plan Geometry (300A,000C): PATIENT or TREATMENT_DEVICE.
    public let geometry: String?
    /// Target Prescription Dose (300A,0026) of the Dose Reference Sequence,
    /// in Gy, the highest when several are given.
    public let prescriptionDose: Double?
    public let fractionGroups: [FractionGroup]
    public let beams: [Beam]
    /// Frame of Reference UID (0020,0052), when the plan has the module.
    public var frameOfReferenceUID: String? = nil
    /// The RT Structure Set the plan is based on (Referenced Structure Set Sequence, 300C,0060).
    public var referencedStructureSetUID: String? = nil
    /// Brachy Treatment Type (300A,0202): the plan is a brachytherapy plan,
    /// read by ``DICOMRTBrachyPlan``, when it is given.
    public var brachyTreatmentType: String? = nil

    /// The RT Plan Storage SOP Class.
    public static let sopClassUID = "1.2.840.10008.5.1.4.1.1.481.5"

    public init?(dataSet: DataSet) {
        let root = RTAttributes(dataSet.datasetElements)
        guard root.text("SOPClassUID") == Self.sopClassUID else { return nil }
        label = root.text("RTPlanLabel") ?? ""
        name = root.text("RTPlanName")
        date = root.text("RTPlanDate")
        geometry = root.text("RTPlanGeometry")
        frameOfReferenceUID = root.text("FrameOfReferenceUID")
        referencedStructureSetUID = root.items("ReferencedStructureSetSequence").first?.text("ReferencedSOPInstanceUID")
        brachyTreatmentType = root.text("BrachyTreatmentType")
        prescriptionDose = Self.prescription(root)
        let read = Self.fractionGroups(root)
        fractionGroups = read.groups
        let metersets = read.metersets
        let positions = Self.patientPositions(root)
        beams = root.items("BeamSequence").compactMap { beam in
            guard let number = beam.integer("BeamNumber") else { return nil }
            // Control points inherit unchanged values from the previous one.
            var gantry: Double?, collimator: Double?, couch: Double?, energy: Double?, isocenter: [Double] = []
            let points = beam.items("ControlPointSequence").enumerated().map { offset, point -> ControlPoint in
                gantry = point.number("GantryAngle") ?? gantry
                collimator = point.number("BeamLimitingDeviceAngle") ?? collimator
                couch = point.number("PatientSupportAngle") ?? couch
                energy = point.number("NominalBeamEnergy") ?? energy
                let position = point.numbers("IsocenterPosition")
                if !position.isEmpty { isocenter = position }
                return ControlPoint(index: point.integer("ControlPointIndex") ?? offset,
                                    cumulativeMetersetWeight: point.number("CumulativeMetersetWeight"),
                                    gantryAngle: gantry, collimatorAngle: collimator, couchAngle: couch,
                                    nominalEnergy: energy, isocenter: isocenter)
            }
            return Beam(number: number, name: beam.text("BeamName"), type: beam.text("BeamType"),
                        radiationType: beam.text("RadiationType"), treatmentMachine: beam.text("TreatmentMachineName"),
                        finalCumulativeMetersetWeight: beam.number("FinalCumulativeMetersetWeight"),
                        controlPoints: points, meterset: metersets[number],
                        sourceAxisDistance: beam.number("SourceAxisDistance"),
                        patientPosition: beam.integer("ReferencedPatientSetupNumber").flatMap { positions[$0] })
        }
    }

    /// The highest Target Prescription Dose of the Dose Reference Sequence.
    static func prescription(_ root: RTAttributes) -> Double? {
        root.items("DoseReferenceSequence").compactMap { $0.number("TargetPrescriptionDose") }.max()
    }

    /// The Fraction Groups, and the Beam Meterset of each beam in the first group that references it.
    static func fractionGroups(_ root: RTAttributes) -> (groups: [FractionGroup], metersets: [Int: Double]) {
        var metersets: [Int: Double] = [:]
        let groups = root.items("FractionGroupSequence").map { group in
            let references = group.items("ReferencedBeamSequence")
            for reference in references {
                if let beam = reference.integer("ReferencedBeamNumber"), metersets[beam] == nil {
                    metersets[beam] = reference.number("BeamMeterset")
                }
            }
            return FractionGroup(number: group.integer("FractionGroupNumber") ?? 0,
                                 fractionsPlanned: group.integer("NumberOfFractionsPlanned"),
                                 beamNumbers: references.compactMap { $0.integer("ReferencedBeamNumber") })
        }
        return (groups, metersets)
    }

    /// The Patient Position of each Patient Setup, by its number (PS3.3 C.8.8.12).
    static func patientPositions(_ root: RTAttributes) -> [Int: String] {
        var positions: [Int: String] = [:]
        for setup in root.items("PatientSetupSequence") {
            if let number = setup.integer("PatientSetupNumber"), let position = setup.text("PatientPosition") {
                positions[number] = position
            }
        }
        return positions
    }
}
