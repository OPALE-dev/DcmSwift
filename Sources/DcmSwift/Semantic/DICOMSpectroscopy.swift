//
//  DICOMSpectroscopy.swift
//  DcmSwift
//
//  MR Spectroscopy (PS3.3 A.36.3, C.8.14): the spectra of an MR
//  Spectroscopy instance, one a voxel, read from Spectroscopy Data
//  (5600,0020); their frequency axis in hertz and in ppm; time-domain data
//  as a free induction decay, or transformed to a spectrum; and where each
//  voxel lies in the patient.
//
//  Conventions, where the standard leaves a choice:
//  - Spectroscopy Data holds, frame after frame, the voxels left to right
//    then top to bottom, each a whole spectrum: its Data Point Columns, then
//    its next Data Point Row (C.8.14.4.1). A COMPLEX point is its real part,
//    then its imaginary part.
//  - The transmitter frequency is the middle of the spectrum: in the
//    frequency domain, points go from high to low frequencies
//    (C.8.14.4.1), and point k of N lies at (⌊N/2⌋ − k) × Spectral Width / N
//    hertz from the transmitter. Its chemical shift is Chemical Shift
//    Reference (0018,9053) (C.8.14.1), so ppm = reference + hertz /
//    Transmitter Frequency in MHz: the ppm decrease from the first point to
//    the last, drawn decreasing to the right as is customary.
//  - In the time domain, point k is sampled k / Spectral Width seconds after
//    the first. Positive frequencies turn from the real towards the
//    imaginary part (C.8.14.4.1): the transform is X(f) = Σ x(t) e^(−2πift),
//    its points put in the order of a spectrum, high frequencies first.
//    Radix 2 when the number of points is a power of two, else a direct
//    discrete transform. REAL, IMAGINARY and MAGNITUDE time data are
//    transformed as complex values with the missing part 0.
//  - A voxel is a box: Pixel Spacing in the plane of its frame, Slice
//    Thickness of Pixel Measures across it, centered on the plane.
//

import Foundation

/// The spectra of an MR Spectroscopy instance and their axes.
public struct DICOMSpectroscopy: Sendable {
    /// MR Spectroscopy Storage.
    public static let sopClassUID = "1.2.840.10008.5.1.4.1.1.4.2"

    /// Data Representation (0028,9108).
    public enum Representation: String, Sendable, CaseIterable {
        case complex = "COMPLEX", real = "REAL", imaginary = "IMAGINARY", magnitude = "MAGNITUDE"
    }

    /// Signal Domain Columns (0028,9003) and Rows (0028,9235).
    public enum Domain: String, Sendable {
        case frequency = "FREQUENCY", time = "TIME"
    }

    /// A slab of the Volume Localization Sequence (0018,9126): an RF excitation that selects tissue.
    public struct Slab: Sendable, Equatable {
        /// Slab Thickness (0018,9104), in mm.
        public let thickness: Double
        /// Slab Orientation (0018,9105): the normal of the slab, in the patient.
        public let orientation: [Double]
        /// Mid Slab Position (0018,9106), in mm.
        public let midPosition: [Double]
    }

    /// An image the instance references: Referenced Image Sequence (0008,1140), at the top level or in the
    /// Referenced Image functional group of a frame (C.7.6.16.2.5).
    public struct ReferencedImage: Sendable, Equatable {
        public let sopClassUID: String?
        public let sopInstanceUID: String
        /// Referenced Frame Number (0008,1160), from 1; empty for all frames.
        public let frames: [Int]
        /// The frame of the spectroscopy instance whose functional group references it, from 0; nil at the top level.
        public let spectroscopyFrame: Int?
    }

    /// A voxel in the patient: its center and the eight corners of its box, in mm.
    public struct Voxel: Sendable, Equatable {
        public let frame: Int
        public let row: Int
        public let column: Int
        public let center: [Double]
        public let corners: [[Double]]
    }

    /// The points of one spectrum or free induction decay.
    public struct Signal: Sendable, Equatable {
        /// The real part, or the single value of REAL and MAGNITUDE points; 0 for IMAGINARY points.
        public var real: [Double]
        /// The imaginary part, or the single value of IMAGINARY points; 0 for REAL and MAGNITUDE points.
        public var imaginary: [Double]

        public init(real: [Double], imaginary: [Double]) {
            self.real = real
            self.imaginary = imaginary
        }

        /// The modulus of each point.
        public var magnitude: [Double] { zip(real, imaginary).map { ($0 * $0 + $1 * $1).squareRoot() } }

        /// The points turned by a zero-order phase, in radians: (re + i im) e^(iφ).
        public func phased(by angle: Double) -> Signal {
            guard angle != 0 else { return self }
            let c = cos(angle), s = sin(angle)
            return Signal(real: zip(real, imaginary).map { $0 * c - $1 * s }, imaginary: zip(real, imaginary).map { $0 * s + $1 * c })
        }
    }

    public struct DecodingError: Error, CustomStringConvertible {
        public let description: String
    }

    /// Rows (0028,0010) and Columns (0028,0011): the voxels of a frame.
    public let rows: Int
    public let columns: Int
    /// Number of Frames (0028,0008), 1 when absent.
    public let frames: Int
    /// Data Point Rows (0028,9001): 1 for a one-dimensional spectrum.
    public let dataPointRows: Int
    /// Data Point Columns (0028,9002): the points of a spectrum.
    public let dataPointColumns: Int
    /// Spectroscopy Acquisition Data Columns (0018,9127): the points acquired, before any zero filling.
    public let acquisitionDataColumns: Int?
    public let representation: Representation
    /// Signal Domain Columns (0028,9003).
    public let columnDomain: Domain
    /// Signal Domain Rows (0028,9235), for two-dimensional spectra.
    public let rowDomain: Domain?
    /// Transmitter Frequency (0018,9098) of the sampling axis, in MHz.
    public let transmitterFrequency: Double?
    /// Spectral Width (0018,9052) of the sampling axis, in Hz.
    public let spectralWidth: Double?
    /// Chemical Shift Reference (0018,9053) of the sampling axis: the chemical shift at the transmitter frequency,
    /// in ppm.
    public let chemicalShiftReference: Double?
    /// Resonant Nucleus (0018,9100) of the sampling axis, such as 1H or 31P.
    public let resonantNucleus: String?
    /// Volume Localization Technique (0018,9054).
    public let volumeLocalizationTechnique: String?
    /// Effective Echo Time (0018,9082) of the MR Echo functional group, else Echo Time (0018,0081), in ms.
    public let echoTime: Double?
    public let slabs: [Slab]
    public let referencedImages: [ReferencedImage]
    /// Frame of Reference UID (0020,0052).
    public let frameOfReferenceUID: String?
    /// The plane, voxel grid and spacing of each frame; nil where it lacks one.
    public let geometries: [DICOMImageGeometry?]
    /// Slice Thickness (0018,0050) of each frame, from Pixel Measures or the top level.
    public let thicknesses: [Double?]
    /// The values of Spectroscopy Data, as stored: two a point when COMPLEX.
    private let values: [Float]

    /// Whether a data set is an MR Spectroscopy instance, by its SOP Class.
    public static func isSpectroscopy(_ dataSet: DataSet) -> Bool {
        dataSet.string(forTag: "SOPClassUID")?.trimmingCharacters(in: CharacterSet(charactersIn: " \0")) == sopClassUID
    }

    /// The spectra of a data set.
    ///
    /// - Parameter dataSet: an MR Spectroscopy instance, or any data set with the MR Spectroscopy Data module.
    /// - Throws: ``DecodingError`` without Data Point Columns or Spectroscopy Data. Data shorter than its voxels is
    ///   kept: the voxels it lacks have no signal (``isComplete``).
    public init(dataSet: DataSet) throws {
        let scope = DICOMAttributeScope(dataset: dataSet)
        let groups = DICOMFunctionalGroups(dataSet: dataSet)
        /// The numbers of an attribute: at the top level, else in a functional group of the first frame.
        func numbers(_ keyword: String) -> [Double]? {
            if let values = scope.element(keyword)?.decodedNumbers, !values.isEmpty { return values }
            guard let macro = groups.macro(holding: keyword, frame: 0),
                  let values = DICOMAttributeScope(item: macro.item).element(keyword)?.decodedNumbers, !values.isEmpty else { return nil }
            return values
        }
        func text(_ keyword: String) -> String? {
            var element = scope.element(keyword)
            if element == nil, let macro = groups.macro(holding: keyword, frame: 0) {
                element = DICOMAttributeScope(item: macro.item).element(keyword)
            }
            let value = element?.decodedTexts?.first?.trimmingCharacters(in: .whitespaces)
            return value?.isEmpty == false ? value : nil
        }
        func integer(_ keyword: String) -> Int? { numbers(keyword)?.first.flatMap { $0.isFinite ? Int($0) : nil } }

        guard let pointColumns = integer("DataPointColumns"), pointColumns > 0 else {
            throw DecodingError(description: "Data Point Columns (0028,9002) is missing or zero")
        }
        guard let data = scope.element("SpectroscopyData"), let bytes = try? data.loadData() else {
            throw DecodingError(description: "Spectroscopy Data (5600,0020) is missing")
        }
        dataPointColumns = pointColumns
        dataPointRows = max(1, integer("DataPointRows") ?? 1)
        rows = max(1, integer("Rows") ?? 1)
        columns = max(1, integer("Columns") ?? 1)
        frames = max(1, integer("NumberOfFrames") ?? 1)
        acquisitionDataColumns = integer("SpectroscopyAcquisitionDataColumns")
        representation = text("DataRepresentation").flatMap(Representation.init(rawValue:)) ?? .complex
        columnDomain = text("SignalDomainColumns").flatMap(Domain.init(rawValue:)) ?? .frequency
        rowDomain = text("SignalDomainRows").flatMap(Domain.init(rawValue:))
        transmitterFrequency = numbers("TransmitterFrequency")?.first
        spectralWidth = numbers("SpectralWidth")?.first
        chemicalShiftReference = numbers("ChemicalShiftReference")?.first
        resonantNucleus = text("ResonantNucleus")
        volumeLocalizationTechnique = text("VolumeLocalizationTechnique")
        echoTime = numbers("EffectiveEchoTime")?.first ?? numbers("EchoTime")?.first
        frameOfReferenceUID = scope.strings("FrameOfReferenceUID").first.flatMap { $0.isEmpty ? nil : $0 }

        // Float32, in the byte order of the element.
        let bigEndian = data.byteOrder == .BigEndian
        values = bytes.withUnsafeBytes { buffer in
            (0..<(buffer.count / 4)).map { index in
                var bits: UInt32 = 0
                for byte in 0..<4 {
                    bits |= UInt32(buffer[index * 4 + (bigEndian ? 3 - byte : byte)]) << UInt32(byte * 8)
                }
                return Float(bitPattern: bits)
            }
        }

        var slabs: [Slab] = []
        for item in scope.items("VolumeLocalizationSequence") {
            let slab = DICOMAttributeScope(item: item)
            guard let thickness = slab.element("SlabThickness")?.decodedNumbers.first,
                  let orientation = slab.element("SlabOrientation")?.decodedNumbers, orientation.count == 3,
                  let middle = slab.element("MidSlabPosition")?.decodedNumbers, middle.count == 3 else { continue }
            slabs.append(Slab(thickness: thickness, orientation: orientation, midPosition: middle))
        }
        self.slabs = slabs

        // The referenced images: at the top level, then in the shared and per-frame groups.
        func references(_ items: [DataItem], frame: Int?) -> [ReferencedImage] {
            items.compactMap { item in
                let reference = DICOMAttributeScope(item: item)
                guard let uid = reference.strings("ReferencedSOPInstanceUID").first, !uid.isEmpty else { return nil }
                let frames = reference.element("ReferencedFrameNumber")?.decodedNumbers.map { Int($0) } ?? []
                return ReferencedImage(sopClassUID: reference.strings("ReferencedSOPClassUID").first, sopInstanceUID: uid,
                                       frames: frames, spectroscopyFrame: frame)
            }
        }
        var referenced = references(scope.items("ReferencedImageSequence"), frame: nil)
        let shared = scope.items("SharedFunctionalGroupsSequence").first.map(DICOMAttributeScope.init(item:))
        referenced += references(shared?.items("ReferencedImageSequence") ?? [], frame: nil)
        for (index, item) in scope.items("PerFrameFunctionalGroupsSequence").enumerated() {
            referenced += references(DICOMAttributeScope(item: item).items("ReferencedImageSequence"), frame: index)
        }
        var seen: Set<String> = []
        referencedImages = referenced.filter { seen.insert("\($0.sopInstanceUID)#\($0.frames)#\($0.spectroscopyFrame ?? -1)").inserted }

        let frameCount = frames
        geometries = (0..<frameCount).map { DICOMImageGeometry(dataset: dataSet, frame: $0) }
        thicknesses = (0..<frameCount).map { frame in
            groups.numbers("SliceThickness", in: "PixelMeasuresSequence", frame: frame)?.values.first
                ?? scope.element("SliceThickness")?.decodedNumbers.first
        }
    }

    // MARK: - Points

    /// The values a point holds: 2 when COMPLEX, else 1.
    public var valuesPerPoint: Int { representation == .complex ? 2 : 1 }

    /// The points of a voxel: Data Point Rows × Data Point Columns.
    public var pointsPerVoxel: Int { dataPointRows * dataPointColumns }

    /// The voxels of the instance.
    public var voxelCount: Int { frames * rows * columns }

    /// Whether Spectroscopy Data holds every voxel.
    public var isComplete: Bool { values.count >= voxelCount * pointsPerVoxel * valuesPerPoint }

    /// The voxels Spectroscopy Data holds whole.
    public var completeVoxelCount: Int { min(voxelCount, values.count / max(1, pointsPerVoxel * valuesPerPoint)) }

    /// A row of points of a voxel, as stored: a spectrum, or a free induction decay in the time domain.
    ///
    /// - Parameters:
    ///   - frame: the frame, from 0.
    ///   - row: the row of voxels, from 0.
    ///   - column: the column of voxels, from 0.
    ///   - pointRow: the row of data points, from 0; 0 for a one-dimensional spectrum.
    /// - Returns: nil outside the voxels, or where the data stops short.
    public func signal(frame: Int, row: Int, column: Int, pointRow: Int = 0) -> Signal? {
        guard (0..<frames).contains(frame), (0..<rows).contains(row), (0..<columns).contains(column),
              (0..<dataPointRows).contains(pointRow) else { return nil }
        let voxel = (frame * rows + row) * columns + column
        let first = (voxel * pointsPerVoxel + pointRow * dataPointColumns) * valuesPerPoint
        let count = dataPointColumns * valuesPerPoint
        guard first + count <= values.count else { return nil }
        let slice = values[first..<(first + count)].map(Double.init)
        let zeros = [Double](repeating: 0, count: dataPointColumns)
        switch representation {
        case .complex:
            return Signal(real: stride(from: 0, to: count, by: 2).map { slice[$0] },
                          imaginary: stride(from: 1, to: count, by: 2).map { slice[$0] })
        case .real, .magnitude: return Signal(real: slice, imaginary: zeros)
        case .imaginary: return Signal(real: zeros, imaginary: slice)
        }
    }

    /// The spectrum of a voxel: its points in the frequency domain, high frequencies first; a time-domain signal
    /// transformed by ``transform(_:)``.
    public func spectrum(frame: Int, row: Int, column: Int, pointRow: Int = 0) -> Signal? {
        guard let signal = signal(frame: frame, row: row, column: column, pointRow: pointRow) else { return nil }
        return columnDomain == .time ? Self.transform(signal) : signal
    }

    // MARK: - Axes

    /// The hertz between two points of a spectrum: Spectral Width / Data Point Columns.
    public var frequencyStep: Double? {
        guard let spectralWidth, spectralWidth > 0 else { return nil }
        return spectralWidth / Double(dataPointColumns)
    }

    /// The offset of a point of a spectrum from the transmitter frequency, in Hz: (⌊N/2⌋ − k) × step.
    ///
    /// - Parameter point: the point, from 0, high frequencies first.
    public func frequencyOffset(ofPoint point: Double) -> Double? {
        frequencyStep.map { (Double(dataPointColumns / 2) - point) * $0 }
    }

    /// The point of a spectrum at an offset from the transmitter frequency, in Hz; fractional between points.
    public func point(atFrequencyOffset hertz: Double) -> Double? {
        frequencyStep.map { Double(dataPointColumns / 2) - hertz / $0 }
    }

    /// The chemical shift of an offset from the transmitter frequency: reference + Hz / MHz, in ppm. Without
    /// Chemical Shift Reference, the shift from the transmitter.
    public func chemicalShift(ofFrequencyOffset hertz: Double) -> Double? {
        guard let transmitterFrequency, transmitterFrequency > 0 else { return nil }
        return (chemicalShiftReference ?? 0) + hertz / transmitterFrequency
    }

    /// The offset from the transmitter frequency of a chemical shift, in Hz.
    public func frequencyOffset(ofChemicalShift ppm: Double) -> Double? {
        guard let transmitterFrequency, transmitterFrequency > 0 else { return nil }
        return (ppm - (chemicalShiftReference ?? 0)) * transmitterFrequency
    }

    /// The time of a point of a free induction decay from the first, in seconds: k / Spectral Width.
    public func time(ofPoint point: Int) -> Double? {
        guard let spectralWidth, spectralWidth > 0 else { return nil }
        return Double(point) / spectralWidth
    }

    // MARK: - Transform

    /// The spectrum of a free induction decay: X(f) = Σ x(t) e^(−2πift), in the order of a spectrum, high
    /// frequencies first, point k at (⌊N/2⌋ − k) steps from the transmitter.
    public static func transform(_ signal: Signal) -> Signal {
        let count = min(signal.real.count, signal.imaginary.count)
        guard count > 0 else { return Signal(real: [], imaginary: []) }
        let (real, imaginary) = dft(Array(signal.real.prefix(count)), Array(signal.imaginary.prefix(count)))
        // Bin m is at m steps (m < N/2), else m − N: point k of the spectrum is bin (⌊N/2⌋ − k) mod N.
        var outReal = [Double](repeating: 0, count: count), outImaginary = outReal
        for point in 0..<count {
            let bin = ((count / 2 - point) % count + count) % count
            outReal[point] = real[bin]
            outImaginary[point] = imaginary[bin]
        }
        return Signal(real: outReal, imaginary: outImaginary)
    }

    /// The forward discrete Fourier transform, e^(−2πimn/N): radix 2 for a power of two, else direct.
    static func dft(_ real: [Double], _ imaginary: [Double]) -> ([Double], [Double]) {
        let count = real.count
        guard count > 1 else { return (real, imaginary) }
        if count & (count - 1) == 0 {
            var re = real, im = imaginary
            // Bit reversal.
            var j = 0
            for i in 1..<count {
                var bit = count >> 1
                while j & bit != 0 { j ^= bit; bit >>= 1 }
                j |= bit
                if i < j { re.swapAt(i, j); im.swapAt(i, j) }
            }
            var length = 2
            while length <= count {
                let angle = -2 * Double.pi / Double(length)
                for start in stride(from: 0, to: count, by: length) {
                    for k in 0..<(length / 2) {
                        let wr = cos(angle * Double(k)), wi = sin(angle * Double(k))
                        let a = start + k, b = a + length / 2
                        let tr = re[b] * wr - im[b] * wi, ti = re[b] * wi + im[b] * wr
                        re[b] = re[a] - tr; im[b] = im[a] - ti
                        re[a] += tr; im[a] += ti
                    }
                }
                length <<= 1
            }
            return (re, im)
        }
        var re = [Double](repeating: 0, count: count), im = re
        for m in 0..<count {
            var sr = 0.0, si = 0.0
            for n in 0..<count {
                let angle = -2 * Double.pi * Double((m * n) % count) / Double(count)
                let c = cos(angle), s = sin(angle)
                sr += real[n] * c - imaginary[n] * s
                si += real[n] * s + imaginary[n] * c
            }
            re[m] = sr
            im[m] = si
        }
        return (re, im)
    }

    // MARK: - Voxels in the patient

    /// Where a voxel lies: its center on the plane of its frame, its box Pixel Spacing wide in the plane and
    /// Slice Thickness across, centered on the plane; a flat box without Slice Thickness.
    public func voxel(frame: Int, row: Int, column: Int) -> Voxel? {
        guard geometries.indices.contains(frame), let geometry = geometries[frame],
              (0..<rows).contains(row), (0..<columns).contains(column) else { return nil }
        let center = geometry.patientPosition(of: .init(column: Double(column), row: Double(row)))
        let plane = geometry.plane
        let across = (thicknesses[frame] ?? 0) / 2
        var corners: [[Double]] = []
        for a in [-0.5, 0.5] {
            for b in [-0.5, 0.5] {
                for c in [-across, across] {
                    let x = geometry.columnSpacing * a, y = geometry.rowSpacing * b
                    corners.append((0..<3).map { axis -> Double in
                        let inPlane: Double = plane.row[axis] * x + plane.column[axis] * y
                        return center[axis] + inPlane + plane.normal[axis] * c
                    })
                }
            }
        }
        return Voxel(frame: frame, row: row, column: column, center: center, corners: corners)
    }
}


extension DICOMImageGeometry {
    /// Where a box of the patient crosses the image: the polygon, in pixel positions, of the section of the box
    /// by the plane of the image, its vertices in turn. A box flat in the plane of the image gives its outline.
    ///
    /// - Parameter corners: the eight corners of the box, as ``DICOMSpectroscopy/Voxel/corners`` orders them: the
    ///   index's bits 2, 1 and 0 pick the ends of its three edges.
    /// - Parameter tolerance: the distance from the plane, in mm, under which a corner lies on it.
    /// - Returns: nil unless the section has an area.
    public func section(ofBox corners: [[Double]], tolerance: Double = 1e-6) -> [Point]? {
        guard corners.count == 8, corners.allSatisfy({ $0.count == 3 }) else { return nil }
        let projected = corners.map { pixelPosition(of: $0) }
        var points: [Point] = []
        for corner in projected where abs(corner.distance) <= tolerance { points.append(corner.point) }
        for a in 0..<8 {
            for bit in [1, 2, 4] where a & bit == 0 {
                let b = a | bit
                let da = projected[a].distance, db = projected[b].distance
                guard abs(da) > tolerance, abs(db) > tolerance, (da < 0) != (db < 0) else { continue }
                let t = da / (da - db)
                let pa = projected[a].point, pb = projected[b].point
                points.append(Point(column: pa.column + (pb.column - pa.column) * t, row: pa.row + (pb.row - pa.row) * t))
            }
        }
        // Distinct points, in turn around their middle.
        var distinct: [Point] = []
        for point in points where !distinct.contains(where: { abs($0.column - point.column) < 1e-9 && abs($0.row - point.row) < 1e-9 }) {
            distinct.append(point)
        }
        guard distinct.count >= 3 else { return nil }
        let middleColumn = distinct.map(\.column).reduce(0, +) / Double(distinct.count)
        let middleRow = distinct.map(\.row).reduce(0, +) / Double(distinct.count)
        let ordered = distinct.sorted { atan2($0.row - middleRow, $0.column - middleColumn) < atan2($1.row - middleRow, $1.column - middleColumn) }
        // The section of a box is convex: in turn around its middle, it has an area unless it is a segment.
        var area = 0.0
        for index in ordered.indices {
            let p = ordered[index], q = ordered[(index + 1) % ordered.count]
            area += p.column * q.row - q.column * p.row
        }
        return abs(area) > 1e-9 ? ordered : nil
    }

    /// Where a plane of the patient crosses the image: the segment of their common line within the image, in
    /// pixel positions, to the outer edges of its outer pixels.
    ///
    /// - Parameter point: a point of the plane, in mm.
    /// - Parameter normal: the normal of the plane.
    /// - Returns: nil when the planes are parallel, or when the line misses the image.
    public func line(ofPlaneThrough point: [Double], normal: [Double]) -> (start: Point, end: Point)? {
        guard point.count == 3, normal.count == 3 else { return nil }
        let length = normal.map { $0 * $0 }.reduce(0, +).squareRoot()
        guard length > 0 else { return nil }
        let n = normal.map { $0 / length }
        // n · (S + u X + v Y − P) = 0, X and Y the steps of a column and a row.
        func dot(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).map { $0 * $1 }.reduce(0, +) }
        let a = dot(n, plane.row) * columnSpacing, b = dot(n, plane.column) * rowSpacing
        let c = dot(n, zip(point, plane.position).map { $0 - $1 })
        guard abs(a) > 1e-9 || abs(b) > 1e-9 else { return nil }
        let left = -0.5, right = Double(columns) - 0.5, top = -0.5, bottom = Double(rows) - 0.5
        var ends: [Point] = []
        if abs(b) > 1e-9 {
            for u in [left, right] {
                let v = (c - a * u) / b
                if v >= top - 1e-9, v <= bottom + 1e-9 { ends.append(Point(column: u, row: v)) }
            }
        }
        if abs(a) > 1e-9 {
            for v in [top, bottom] {
                let u = (c - b * v) / a
                if u >= left - 1e-9, u <= right + 1e-9 { ends.append(Point(column: u, row: v)) }
            }
        }
        guard let first = ends.first,
              let last = ends.max(by: { hypot($0.column - first.column, $0.row - first.row) < hypot($1.column - first.column, $1.row - first.row) }),
              hypot(last.column - first.column, last.row - first.row) > 1e-9 else { return nil }
        return (first, last)
    }
}
