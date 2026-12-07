//
//  DICOMSpectroscopyAnalysis.swift
//  DcmSwift
//
//  The processing and the measures of the spectra of an MR Spectroscopy
//  instance (PS3.3 C.8.14): apodization, zero filling and phases applied for
//  display, the peaks of a window of chemical shifts measured, their ratios,
//  and the maps of a peak over the voxels of a frame, placed on an image.
//
//  Conventions, where the standard leaves a choice (it describes the data,
//  not their processing):
//  - The frequency axis of n points spans the Spectral Width whatever n: a
//    spectrum zero filled to n points has points Spectral Width / n Hz
//    apart, point k at (⌊n/2⌋ − k) of them from the transmitter.
//  - Apodization is exponential: point k of the free induction decay is
//    multiplied by e^(−π LB k / Spectral Width), which widens a Lorentzian
//    line by LB hertz at half its height. Zero filling appends zeros to the
//    free induction decay. Data in the frequency domain are brought back to
//    the time domain by the inverse of ``DICOMSpectroscopy/transform(_:)``
//    first.
//  - The phase of point k of n is φ0 + φ1 (k − pivot) / n: φ1 is the phase
//    turned across the whole spectral width, null at the pivot.
//  - A peak is measured on the real part, in a window of chemical shifts:
//    its height is the highest value, its position that of a parabola
//    through the three highest points, its area the sum of the values times
//    the hertz between points, its full width at half maximum found by
//    linear interpolation on both sides of the top. The noise is the
//    standard deviation of the real part in the outer sixteenth of the
//    points at each end of the spectrum, each end's mean removed; the
//    signal-to-noise ratio is the height over it. All are relative values,
//    in the units of the data: no absolute quantification.
//

import Foundation

extension DICOMSpectroscopy {
    /// The frequency axis of a spectrum of a number of points over the Spectral Width.
    public struct SpectralAxis: Sendable, Equatable {
        /// The points of the spectrum.
        public let count: Int
        public let spectralWidth: Double?
        public let transmitterFrequency: Double?
        public let chemicalShiftReference: Double?

        public init(count: Int, spectralWidth: Double?, transmitterFrequency: Double?, chemicalShiftReference: Double?) {
            self.count = count
            self.spectralWidth = spectralWidth
            self.transmitterFrequency = transmitterFrequency
            self.chemicalShiftReference = chemicalShiftReference
        }

        /// The hertz between two points: Spectral Width / points.
        public var step: Double? {
            guard let spectralWidth, spectralWidth > 0, count > 0 else { return nil }
            return spectralWidth / Double(count)
        }

        /// The offset of a point from the transmitter frequency, in Hz.
        public func frequencyOffset(ofPoint point: Double) -> Double? {
            step.map { (Double(count / 2) - point) * $0 }
        }

        /// The point at an offset from the transmitter frequency, fractional.
        public func point(atFrequencyOffset hertz: Double) -> Double? {
            step.map { Double(count / 2) - hertz / $0 }
        }

        /// The chemical shift of a point, in ppm; nil without Transmitter Frequency.
        public func chemicalShift(ofPoint point: Double) -> Double? {
            guard let transmitterFrequency, transmitterFrequency > 0, let hertz = frequencyOffset(ofPoint: point) else { return nil }
            return (chemicalShiftReference ?? 0) + hertz / transmitterFrequency
        }

        /// The point of a chemical shift, fractional.
        public func point(atChemicalShift ppm: Double) -> Double? {
            guard let transmitterFrequency, transmitterFrequency > 0 else { return nil }
            return point(atFrequencyOffset: (ppm - (chemicalShiftReference ?? 0)) * transmitterFrequency)
        }

        /// The points whose chemical shift lies in a window, within the spectrum; nil when none does.
        ///
        /// - Parameter window: the chemical shifts, in ppm.
        public func points(in window: ClosedRange<Double>) -> ClosedRange<Int>? {
            guard let a = point(atChemicalShift: window.upperBound), let b = point(atChemicalShift: window.lowerBound) else { return nil }
            let first = max(0, Int(ceil(min(a, b) - 1e-9))), last = min(count - 1, Int(floor(max(a, b) + 1e-9)))
            return first <= last ? first...last : nil
        }

        /// The points the noise is measured on: the outer sixteenth of the spectrum at each end, at least two points each.
        public var noisePoints: [Range<Int>] {
            let width = max(2, count / 16)
            guard count >= width * 2 + 3 else { return [] }
            return [0..<width, (count - width)..<count]
        }
    }

    /// The axis of the spectra, of their points or of another number of them, such as after zero filling.
    ///
    /// - Parameter count: the points of the spectrum; nil for Data Point Columns.
    public func axis(count: Int? = nil) -> SpectralAxis {
        SpectralAxis(count: count ?? dataPointColumns, spectralWidth: spectralWidth, transmitterFrequency: transmitterFrequency,
                     chemicalShiftReference: chemicalShiftReference)
    }

    /// What is done to a spectrum before it is shown or measured: nothing written to the file.
    public struct Processing: Sendable, Equatable, Hashable {
        /// Exponential line broadening, in Hz; 0 for none.
        public var lineBroadening: Double
        /// The points of the free induction decay multiplied by this power of two with zeros; 1 for none.
        public var zeroFilling: Int
        /// Zero-order phase, in degrees.
        public var zeroOrderPhase: Double
        /// First-order phase, in degrees across the spectral width.
        public var firstOrderPhase: Double
        /// The chemical shift where the first-order phase is null, in ppm; nil for the transmitter frequency.
        public var pivot: Double?
        /// A value taken from the real part of every point.
        public var baselineOffset: Double

        public init(lineBroadening: Double = 0, zeroFilling: Int = 1, zeroOrderPhase: Double = 0, firstOrderPhase: Double = 0,
                    pivot: Double? = nil, baselineOffset: Double = 0) {
            self.lineBroadening = lineBroadening
            self.zeroFilling = zeroFilling
            self.zeroOrderPhase = zeroOrderPhase
            self.firstOrderPhase = firstOrderPhase
            self.pivot = pivot
            self.baselineOffset = baselineOffset
        }

        /// The factor of zero filling actually applied: a power of two from 1 to 16.
        public var zeroFillingFactor: Int {
            var factor = 1
            while factor * 2 <= min(16, max(1, zeroFilling)) { factor *= 2 }
            return factor
        }

        /// Whether the free induction decay is changed: apodization or zero filling.
        public var changesTimeDomain: Bool { lineBroadening != 0 || zeroFillingFactor > 1 }
    }

    // MARK: - Time domain

    /// A free induction decay multiplied by e^(−π LB t): its lines widened by LB hertz at half height.
    ///
    /// - Parameters:
    ///   - fid: the free induction decay, point k at k / Spectral Width s.
    ///   - lineBroadening: LB, in Hz; negative narrows the lines.
    ///   - spectralWidth: the Spectral Width, in Hz.
    public static func apodized(_ fid: Signal, lineBroadening: Double, spectralWidth: Double) -> Signal {
        guard lineBroadening != 0, spectralWidth > 0 else { return fid }
        let factors = (0..<fid.real.count).map { exp(-Double.pi * lineBroadening * Double($0) / spectralWidth) }
        return Signal(real: zip(fid.real, factors).map(*), imaginary: zip(fid.imaginary, factors).map(*))
    }

    /// A free induction decay followed by zeros up to a number of points; unchanged when it has as many already.
    ///
    /// - Parameters:
    ///   - fid: the free induction decay.
    ///   - count: the points wanted.
    public static func zeroFilled(_ fid: Signal, to count: Int) -> Signal {
        let missing = count - fid.real.count
        guard missing > 0 else { return fid }
        let zeros = [Double](repeating: 0, count: missing)
        return Signal(real: fid.real + zeros, imaginary: fid.imaginary + zeros)
    }

    /// The free induction decay of a spectrum: the inverse of ``transform(_:)``, x(t) = (1/N) Σ X(f) e^(2πift).
    ///
    /// - Parameter spectrum: points in the order of a spectrum, high frequencies first.
    public static func inverseTransform(_ spectrum: Signal) -> Signal {
        let count = min(spectrum.real.count, spectrum.imaginary.count)
        guard count > 0 else { return Signal(real: [], imaginary: []) }
        // Back into bins: bin m holds point (⌊N/2⌋ − m) mod N.
        var real = [Double](repeating: 0, count: count), imaginary = real
        for bin in 0..<count {
            let point = ((count / 2 - bin) % count + count) % count
            real[bin] = spectrum.real[point]
            // Conjugated: the forward transform of the conjugate, conjugated, is N times the inverse.
            imaginary[bin] = -spectrum.imaginary[point]
        }
        let (re, im) = dft(real, imaginary)
        let scale = 1 / Double(count)
        return Signal(real: re.map { $0 * scale }, imaginary: im.map { -$0 * scale })
    }

    // MARK: - Phase

    /// A spectrum turned by a zero-order phase and a first-order phase: point k of n by φ0 + φ1 (k − pivot) / n.
    ///
    /// - Parameters:
    ///   - spectrum: points in the order of a spectrum.
    ///   - zeroOrder: φ0, in radians.
    ///   - firstOrder: φ1, in radians across the spectral width.
    ///   - pivot: the point where the first-order phase is null, fractional.
    public static func phased(_ spectrum: Signal, zeroOrder: Double, firstOrder: Double, pivot: Double) -> Signal {
        let count = min(spectrum.real.count, spectrum.imaginary.count)
        guard count > 0, zeroOrder != 0 || firstOrder != 0 else { return spectrum }
        var real = [Double](repeating: 0, count: count), imaginary = real
        for point in 0..<count {
            let angle = zeroOrder + firstOrder * (Double(point) - pivot) / Double(count)
            let c = cos(angle), s = sin(angle)
            let re = spectrum.real[point], im = spectrum.imaginary[point]
            real[point] = re * c - im * s
            imaginary[point] = re * s + im * c
        }
        return Signal(real: real, imaginary: imaginary)
    }

    // MARK: - Processed spectra

    /// Whether the points hold a phase: complex values, or time-domain data transformed.
    public var holdsPhase: Bool { representation == .complex || columnDomain == .time }

    /// The spectrum of a voxel processed: apodized and zero filled in the time domain, transformed, phased, its
    /// baseline offset taken away. Frequency-domain COMPLEX data go back to the time domain for apodization and
    /// zero filling; REAL, IMAGINARY and MAGNITUDE spectra take the baseline offset only.
    ///
    /// - Parameters:
    ///   - frame: the frame, from 0.
    ///   - row: the row of voxels, from 0.
    ///   - column: the column of voxels, from 0.
    ///   - processing: what to apply.
    /// - Returns: nil outside the voxels, or where the data stop short. Its points are those of
    ///   ``axis(count:)`` for their number.
    public func processedSpectrum(frame: Int, row: Int, column: Int, processing: Processing) -> Signal? {
        guard let stored = signal(frame: frame, row: row, column: column) else { return nil }
        return process(stored, processing: processing)
    }

    /// A row of points as stored, processed as ``processedSpectrum(frame:row:column:processing:)`` does.
    ///
    /// - Parameters:
    ///   - stored: points as ``signal(frame:row:column:pointRow:)`` gives them.
    ///   - processing: what to apply.
    public func process(_ stored: Signal, processing: Processing) -> Signal {
        var spectrum: Signal
        let width = spectralWidth ?? 0
        if columnDomain == .time || (representation == .complex && processing.changesTimeDomain) {
            var fid = columnDomain == .time ? stored : Self.inverseTransform(stored)
            fid = Self.apodized(fid, lineBroadening: processing.lineBroadening, spectralWidth: width)
            fid = Self.zeroFilled(fid, to: fid.real.count * processing.zeroFillingFactor)
            spectrum = Self.transform(fid)
        } else {
            spectrum = stored
        }
        if holdsPhase {
            let axis = axis(count: spectrum.real.count)
            let pivot = processing.pivot.flatMap(axis.point(atChemicalShift:)) ?? Double(spectrum.real.count / 2)
            spectrum = Self.phased(spectrum, zeroOrder: processing.zeroOrderPhase * .pi / 180,
                                   firstOrder: processing.firstOrderPhase * .pi / 180, pivot: pivot)
        }
        if processing.baselineOffset != 0 {
            spectrum.real = spectrum.real.map { $0 - processing.baselineOffset }
        }
        return spectrum
    }

    // MARK: - Peaks

    /// A peak measured in a window of chemical shifts, on the real part. Relative values, in the units of the data.
    public struct PeakMeasurement: Sendable, Equatable {
        /// The window, in ppm.
        public let window: ClosedRange<Double>
        /// The top, as a fractional point and in ppm.
        public let point: Double
        public let position: Double
        /// The highest value.
        public let height: Double
        /// The sum of the values times the hertz between points.
        public let area: Double
        /// The full width at half maximum, in Hz; nil when the line does not fall to half on both sides.
        public let fullWidthAtHalfMaximum: Double?
        /// The height over the standard deviation of the noise; nil without noise measured.
        public let signalToNoise: Double?

        /// The full width at half maximum in ppm, for a transmitter frequency in MHz.
        public func fullWidthAtHalfMaximum(ppmAt transmitterFrequency: Double) -> Double? {
            guard transmitterFrequency > 0 else { return nil }
            return fullWidthAtHalfMaximum.map { $0 / transmitterFrequency }
        }
    }

    /// The standard deviation of the noise of a spectrum: of the real part in ``SpectralAxis/noisePoints``, the
    /// mean of each end removed; nil for a spectrum too short.
    ///
    /// - Parameters:
    ///   - values: the real part of a spectrum.
    ///   - axis: its axis.
    public static func noiseDeviation(of values: [Double], axis: SpectralAxis) -> Double? {
        var squares = 0.0, count = 0
        for range in axis.noisePoints where range.upperBound <= values.count {
            let part = values[range]
            let mean = part.reduce(0, +) / Double(part.count)
            squares += part.reduce(0) { $0 + ($1 - mean) * ($1 - mean) }
            count += part.count
        }
        guard count > 1 else { return nil }
        return (squares / Double(count - 1)).squareRoot()
    }

    /// The peak of a window of chemical shifts in a spectrum.
    ///
    /// - Parameters:
    ///   - values: the real part of the spectrum.
    ///   - axis: its axis, with a Transmitter Frequency for ppm.
    ///   - window: the chemical shifts, in ppm.
    ///   - noise: the standard deviation of the noise, for the signal-to-noise ratio; nil for none.
    /// - Returns: nil when the window holds no point.
    public static func measurePeak(in values: [Double], axis: SpectralAxis, window: ClosedRange<Double>,
                                   noise: Double? = nil) -> PeakMeasurement? {
        guard values.count == axis.count, let points = axis.points(in: window), let step = axis.step,
              let top = points.max(by: { values[$0] < values[$1] }) else { return nil }
        let height = values[top]
        // A parabola through the top and its neighbours, within the window.
        var point = Double(top)
        if top > points.lowerBound, top < points.upperBound {
            let a = values[top - 1], b = values[top], c = values[top + 1]
            let denominator = a - 2 * b + c
            if denominator < 0 { point += min(0.5, max(-0.5, 0.5 * (a - c) / denominator)) }
        }
        let area = points.reduce(0) { $0 + values[$1] } * step
        // Half height on each side, within four widths of the window.
        var width: Double?
        if height > 0 {
            let half = height / 2, reach = max(4, points.count * 4)
            var left: Double?, right: Double?
            var k = top
            while k > max(0, top - reach) {
                if values[k - 1] <= half { left = Double(k - 1) + (values[k - 1] == values[k] ? 0 : (half - values[k - 1]) / (values[k] - values[k - 1])); break }
                k -= 1
            }
            k = top
            while k < min(values.count - 1, top + reach) {
                if values[k + 1] <= half { right = Double(k) + (values[k] == values[k + 1] ? 1 : (values[k] - half) / (values[k] - values[k + 1])); break }
                k += 1
            }
            if let left, let right { width = (right - left) * step }
        }
        let snr = noise.flatMap { $0 > 0 ? height / $0 : nil }
        return PeakMeasurement(window: window, point: point, position: axis.chemicalShift(ofPoint: point) ?? .nan, height: height,
                               area: area, fullWidthAtHalfMaximum: width, signalToNoise: snr)
    }

    /// A ratio of two values, such as two areas; nil without either, or when the denominator is not positive.
    ///
    /// - Parameters:
    ///   - numerator: the value above.
    ///   - denominator: the value below.
    public static func ratio(_ numerator: Double?, _ denominator: Double?) -> Double? {
        guard let numerator, let denominator, denominator > 0, numerator.isFinite, denominator.isFinite else { return nil }
        return numerator / denominator
    }

    // MARK: - Maps

    /// What a map holds of a peak.
    public enum PeakQuantity: String, Sendable, CaseIterable {
        case area, height
    }

    /// A value for each voxel of a frame, row after row; nil where a voxel has none.
    public struct VoxelMap: Sendable, Equatable {
        public let frame: Int
        public let rows: Int
        public let columns: Int
        public let values: [Double?]

        public init(frame: Int, rows: Int, columns: Int, values: [Double?]) {
            self.frame = frame
            self.rows = rows
            self.columns = columns
            self.values = values
        }

        /// The value of a voxel; nil outside the map.
        public func value(row: Int, column: Int) -> Double? {
            guard (0..<rows).contains(row), (0..<columns).contains(column), values.count == rows * columns else { return nil }
            return values[row * columns + column]
        }

        /// The lowest and highest finite values; nil when there is none.
        public var range: ClosedRange<Double>? {
            let finite = values.compactMap { $0 }.filter(\.isFinite)
            guard let low = finite.min(), let high = finite.max() else { return nil }
            return low...high
        }

        /// The ratio of two maps of the same voxels, voxel by voxel, as ``DICOMSpectroscopy/ratio(_:_:)``.
        ///
        /// - Parameters:
        ///   - numerator: the map above.
        ///   - denominator: the map below.
        /// - Returns: nil when the maps differ in their voxels.
        public static func ratio(_ numerator: VoxelMap, _ denominator: VoxelMap) -> VoxelMap? {
            guard numerator.rows == denominator.rows, numerator.columns == denominator.columns,
                  numerator.values.count == denominator.values.count else { return nil }
            return VoxelMap(frame: numerator.frame, rows: numerator.rows, columns: numerator.columns,
                            values: zip(numerator.values, denominator.values).map { DICOMSpectroscopy.ratio($0, $1) })
        }
    }

    /// The peaks of a window over the voxels of a frame, each spectrum processed alike.
    ///
    /// - Parameters:
    ///   - frame: the frame, from 0.
    ///   - window: the chemical shifts, in ppm.
    ///   - quantity: the area or the height of the peak.
    ///   - processing: what is applied to each spectrum first.
    /// - Returns: a value for each voxel, nil where its data stop short or without a ppm axis.
    public func peakMap(frame: Int, window: ClosedRange<Double>, quantity: PeakQuantity = .area,
                        processing: Processing = Processing()) -> VoxelMap {
        var values: [Double?] = []
        values.reserveCapacity(rows * columns)
        for row in 0..<rows {
            for column in 0..<columns {
                guard let spectrum = processedSpectrum(frame: frame, row: row, column: column, processing: processing),
                      let peak = Self.measurePeak(in: spectrum.real, axis: axis(count: spectrum.real.count), window: window) else {
                    values.append(nil)
                    continue
                }
                values.append(quantity == .area ? peak.area : peak.height)
            }
        }
        return VoxelMap(frame: frame, rows: rows, columns: columns, values: values)
    }

    // MARK: - Voxels on an image

    /// A voxel where it crosses the plane of an image.
    public struct VoxelSection: Sendable, Equatable {
        public let frame: Int
        public let row: Int
        public let column: Int
        /// The section of its box, in the pixel positions of the image, in turn.
        public let polygon: [DICOMImageGeometry.Point]

        /// Whether a pixel position of the image lies inside the section.
        public func contains(_ point: DICOMImageGeometry.Point) -> Bool {
            var inside = false
            var j = polygon.count - 1
            for i in polygon.indices {
                let a = polygon[i], b = polygon[j]
                if (a.row > point.row) != (b.row > point.row),
                   point.column < (b.column - a.column) * (point.row - a.row) / (b.row - a.row) + a.column {
                    inside.toggle()
                }
                j = i
            }
            return inside
        }
    }

    /// The voxels of a frame where they cross an image, in their order: row after row.
    ///
    /// - Parameters:
    ///   - frame: the frame, from 0.
    ///   - geometry: the image, of the same Frame of Reference.
    public func sections(frame: Int, on geometry: DICOMImageGeometry) -> [VoxelSection] {
        var sections: [VoxelSection] = []
        for row in 0..<rows {
            for column in 0..<columns {
                guard let voxel = voxel(frame: frame, row: row, column: column),
                      let polygon = geometry.section(ofBox: voxel.corners) else { continue }
                sections.append(VoxelSection(frame: frame, row: row, column: column, polygon: polygon))
            }
        }
        return sections
    }

    /// The frame whose voxels an image crosses nearest their middle; nil when no frame's voxels cross it.
    ///
    /// - Parameter geometry: the image, of the same Frame of Reference.
    public func frame(crossing geometry: DICOMImageGeometry) -> Int? {
        var best: (frame: Int, distance: Double)?
        for frame in 0..<frames {
            guard let middle = voxel(frame: frame, row: (rows - 1) / 2, column: (columns - 1) / 2),
                  !sections(frame: frame, on: geometry).isEmpty else { continue }
            let distance = abs(geometry.pixelPosition(of: middle.center).distance)
            if distance < best?.distance ?? .infinity { best = (frame, distance) }
        }
        return best?.frame
    }

    /// The faces of the localization slabs where they cross an image, in its pixel positions.
    ///
    /// - Parameter geometry: the image, of the same Frame of Reference.
    public func slabFaces(on geometry: DICOMImageGeometry) -> [(start: DICOMImageGeometry.Point, end: DICOMImageGeometry.Point)] {
        slabs.flatMap { slab -> [(start: DICOMImageGeometry.Point, end: DICOMImageGeometry.Point)] in
            let length = slab.orientation.map { $0 * $0 }.reduce(0, +).squareRoot()
            guard length > 0 else { return [] }
            return [-0.5, 0.5].compactMap { side in
                let point = (0..<3).map { slab.midPosition[$0] + slab.orientation[$0] / length * slab.thickness * side }
                return geometry.line(ofPlaneThrough: point, normal: slab.orientation)
            }
        }
    }
}
