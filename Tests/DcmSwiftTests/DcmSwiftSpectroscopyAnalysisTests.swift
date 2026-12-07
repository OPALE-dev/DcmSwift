import Foundation
import XCTest
@testable import DcmSwift

/// The processing and the measures of MR spectra (PS3.3 C.8.14): synthetic Lorentzian lines of known height, width
/// and area, written byte by byte, Explicit VR Little Endian.
final class DcmSwiftSpectroscopyAnalysisTests: XCTestCase {
    private func u16(_ value: Int) -> Data { Data([UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)]) }
    private func u32(_ value: Int) -> Data { Data((0..<4).map { UInt8((value >> ($0 * 8)) & 0xFF) }) }
    private func element(_ group: Int, _ tag: Int, _ vr: String, _ value: Data) -> Data {
        var value = value
        if value.count % 2 == 1 { value.append(vr == "UI" ? 0 : 0x20) }
        var data = u16(group) + u16(tag) + Data(vr.utf8)
        if ["OB", "OF", "OW", "SQ", "UT"].contains(vr) { data.append(u16(0) + u32(value.count)) } else { data.append(u16(value.count)) }
        return data + value
    }
    private func text(_ group: Int, _ tag: Int, _ vr: String, _ value: String) -> Data { element(group, tag, vr, Data(value.utf8)) }
    private func doubles(_ group: Int, _ tag: Int, _ values: [Double]) -> Data {
        element(group, tag, "FD", values.reduce(Data()) { $0 + withUnsafeBytes(of: $1.bitPattern.littleEndian) { Data($0) } })
    }
    private func floats(_ values: [Float]) -> Data {
        values.reduce(Data()) { $0 + withUnsafeBytes(of: $1.bitPattern.littleEndian) { Data($0) } }
    }
    private func item(_ content: Data) -> Data { u16(0xFFFE) + u16(0xE000) + u32(content.count) + content }

    private let transmitter = 123.2, width = 2000.0

    /// Voxels of 10 mm from (0, 0, 0), axial, with an echo time of 144 ms in the MR Echo functional group.
    private func spectroscopy(rows: Int = 1, columns: Int = 1, points: Int, domain: String = "FREQUENCY",
                              data: [Float]) throws -> DICOMSpectroscopy {
        var body = text(0x0008, 0x0016, "UI", DICOMSpectroscopy.sopClassUID)
        body.append(doubles(0x0018, 0x9052, [width]))
        body.append(doubles(0x0018, 0x9053, [4.7]))
        body.append(doubles(0x0018, 0x9098, [transmitter]))
        body.append(text(0x0020, 0x0052, "UI", "1.2.826.0.1.3680043.10.1561.414.1"))
        body.append(text(0x0028, 0x0008, "IS", "1"))
        body.append(element(0x0028, 0x0010, "US", u16(rows)) + element(0x0028, 0x0011, "US", u16(columns)))
        body.append(element(0x0028, 0x9001, "UL", u32(1)) + element(0x0028, 0x9002, "UL", u32(points)))
        body.append(text(0x0028, 0x9003, "CS", domain))
        body.append(text(0x0028, 0x9108, "CS", "COMPLEX"))
        let echo = element(0x0018, 0x9114, "SQ", item(doubles(0x0018, 0x9082, [144])))
        let measures = element(0x0028, 0x9110, "SQ", item(text(0x0018, 0x0050, "DS", "10") + text(0x0028, 0x0030, "DS", "10\\10")))
        let position = element(0x0020, 0x9113, "SQ", item(text(0x0020, 0x0032, "DS", "0\\0\\0")))
        let orientation = element(0x0020, 0x9116, "SQ", item(text(0x0020, 0x0037, "DS", "1\\0\\0\\0\\1\\0")))
        body.append(element(0x5200, 0x9229, "SQ", item(echo + position + orientation + measures)))
        body.append(element(0x5600, 0x0020, "OF", floats(data)))
        let dataSet = try XCTUnwrap(try DicomInputStream(data: body).readDataset(enforceVR: false))
        return try DICOMSpectroscopy(dataSet: dataSet)
    }

    /// Lorentzian lines A / (1 + ((f − f0) / w)²) in absorption, their dispersion in the imaginary part, high
    /// frequencies first: (ppm, A) each, w the half width at half height in Hz.
    private func lines(_ peaks: [(ppm: Double, amplitude: Double)], points: Int, halfWidth: Double = 3) -> [Float] {
        let step = width / Double(points)
        var values: [Float] = []
        for point in 0..<points {
            let hertz = (Double(points / 2) - Double(point)) * step
            var real = 0.0, imaginary = 0.0
            for peak in peaks {
                let x = (hertz - (peak.ppm - 4.7) * transmitter) / halfWidth
                real += peak.amplitude / (1 + x * x)
                imaginary -= peak.amplitude * x / (1 + x * x)
            }
            values += [Float(real), Float(imaginary)]
        }
        return values
    }

    /// The free induction decay of lines of a decay time: their full width at half height is 1 / (π T2*).
    private func decays(_ peaks: [(ppm: Double, amplitude: Double)], points: Int, decay: Double = 0.08) -> [Float] {
        var values: [Float] = []
        for point in 0..<points {
            let t = Double(point) / width
            var real = 0.0, imaginary = 0.0
            for peak in peaks {
                let hertz = (peak.ppm - 4.7) * transmitter
                real += peak.amplitude * exp(-t / decay) * cos(2 * .pi * hertz * t)
                imaginary += peak.amplitude * exp(-t / decay) * sin(2 * .pi * hertz * t)
            }
            values += [Float(real), Float(imaginary)]
        }
        return values
    }

    func testEchoTimeIsRead() throws {
        let spectroscopy = try spectroscopy(points: 16, data: lines([(2.01, 1)], points: 16))
        XCTAssertEqual(spectroscopy.echoTime, 144)
    }

    func testAxisOfZeroFilledSpectrum() throws {
        let spectroscopy = try spectroscopy(points: 1024, data: lines([(2.01, 1)], points: 1024))
        let axis = spectroscopy.axis(count: 4096)
        XCTAssertEqual(try XCTUnwrap(axis.step), width / 4096, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(axis.chemicalShift(ofPoint: 2048)), 4.7, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(axis.chemicalShift(ofPoint: try XCTUnwrap(axis.point(atChemicalShift: 2.01)))), 2.01, accuracy: 1e-12)
        // The points of a window, the high shifts first.
        let window = try XCTUnwrap(spectroscopy.axis().points(in: 1.9...2.1))
        XCTAssertLessThan(try XCTUnwrap(spectroscopy.axis().chemicalShift(ofPoint: Double(window.upperBound))), 1.9 + 0.02)
        XCTAssertNil(spectroscopy.axis().points(in: 40...50))
        XCTAssertEqual(axis.noisePoints, [0..<256, 3840..<4096])
    }

    func testPeakIntegrationOfALorentzian() throws {
        let points = 4096, halfWidth = 3.0
        let spectroscopy = try spectroscopy(points: points, data: lines([(2.01, 1)], points: points, halfWidth: halfWidth))
        let spectrum = try XCTUnwrap(spectroscopy.spectrum(frame: 0, row: 0, column: 0))
        let window = 1.91...2.11
        let peak = try XCTUnwrap(DICOMSpectroscopy.measurePeak(in: spectrum.real, axis: spectroscopy.axis(), window: window))
        XCTAssertEqual(peak.position, 2.01, accuracy: 0.001)
        XCTAssertEqual(peak.height, 1, accuracy: 0.01)
        // FWHM 2w; the area within ±Δ is 2 A w atan(Δ / w).
        XCTAssertEqual(try XCTUnwrap(peak.fullWidthAtHalfMaximum), 2 * halfWidth, accuracy: 0.05)
        XCTAssertEqual(try XCTUnwrap(peak.fullWidthAtHalfMaximum(ppmAt: transmitter)), 2 * halfWidth / transmitter, accuracy: 0.001)
        let reach = 0.1 * transmitter
        XCTAssertEqual(peak.area, 2 * halfWidth * atan(reach / halfWidth), accuracy: 0.02 * peak.area)
        XCTAssertNil(peak.signalToNoise)
        // Noise of a known deviation at both ends: alternate ±σ.
        var noisy = spectrum.real
        for range in spectroscopy.axis().noisePoints { for k in range { noisy[k] += k % 2 == 0 ? 0.01 : -0.01 } }
        let noise = try XCTUnwrap(DICOMSpectroscopy.noiseDeviation(of: noisy, axis: spectroscopy.axis()))
        XCTAssertEqual(noise, 0.01, accuracy: 0.001)
        let measured = try XCTUnwrap(DICOMSpectroscopy.measurePeak(in: noisy, axis: spectroscopy.axis(), window: window, noise: noise))
        XCTAssertEqual(try XCTUnwrap(measured.signalToNoise), measured.height / noise, accuracy: 1e-9)
    }

    func testRatiosOfAreas() throws {
        let points = 2048
        let spectroscopy = try spectroscopy(points: points, data: lines([(2.01, 1.5), (3.03, 1.0), (3.22, 0.75)], points: points))
        let real = try XCTUnwrap(spectroscopy.spectrum(frame: 0, row: 0, column: 0)).real
        let axis = spectroscopy.axis()
        let naa = try XCTUnwrap(DICOMSpectroscopy.measurePeak(in: real, axis: axis, window: 1.93...2.09))
        let cr = try XCTUnwrap(DICOMSpectroscopy.measurePeak(in: real, axis: axis, window: 2.95...3.11))
        let cho = try XCTUnwrap(DICOMSpectroscopy.measurePeak(in: real, axis: axis, window: 3.14...3.30))
        // The tails of the neighbours fall into each window: a few percent.
        XCTAssertEqual(try XCTUnwrap(DICOMSpectroscopy.ratio(naa.area, cr.area)), 1.5, accuracy: 0.08)
        XCTAssertEqual(try XCTUnwrap(DICOMSpectroscopy.ratio(cho.area, cr.area)), 0.75, accuracy: 0.08)
        XCTAssertEqual(try XCTUnwrap(DICOMSpectroscopy.ratio(cho.height, naa.height)), 0.5, accuracy: 0.03)
        XCTAssertNil(DICOMSpectroscopy.ratio(1, 0))
        XCTAssertNil(DICOMSpectroscopy.ratio(1, -2))
        XCTAssertNil(DICOMSpectroscopy.ratio(nil, 2))
    }

    func testApodizationWidensTheLineByItsBroadening() throws {
        let points = 1024, decay = 0.08
        let spectroscopy = try spectroscopy(points: points, domain: "TIME", data: decays([(2.01, 1)], points: points, decay: decay))
        func width(_ processing: DICOMSpectroscopy.Processing) throws -> Double {
            let spectrum = try XCTUnwrap(spectroscopy.processedSpectrum(frame: 0, row: 0, column: 0, processing: processing))
            let axis = spectroscopy.axis(count: spectrum.real.count)
            let peak = try XCTUnwrap(DICOMSpectroscopy.measurePeak(in: spectrum.real, axis: axis, window: 1.8...2.2))
            XCTAssertEqual(peak.position, 2.01, accuracy: 0.005)
            return try XCTUnwrap(peak.fullWidthAtHalfMaximum)
        }
        let natural = 1 / (.pi * decay)
        XCTAssertEqual(try width(.init(zeroFilling: 8)), natural, accuracy: 0.3)
        XCTAssertEqual(try width(.init(lineBroadening: 5, zeroFilling: 8)), natural + 5, accuracy: 0.3)
        // The factor of zero filling is a power of two up to 16.
        XCTAssertEqual(DICOMSpectroscopy.Processing(zeroFilling: 6).zeroFillingFactor, 4)
        XCTAssertEqual(DICOMSpectroscopy.Processing(zeroFilling: 64).zeroFillingFactor, 16)
        XCTAssertEqual(DICOMSpectroscopy.Processing(zeroFilling: 0).zeroFillingFactor, 1)
    }

    func testZeroFillingKeepsPositionAndArea() throws {
        let points = 1024
        let spectroscopy = try spectroscopy(points: points, data: lines([(2.01, 1)], points: points, halfWidth: 4))
        let plain = try XCTUnwrap(spectroscopy.processedSpectrum(frame: 0, row: 0, column: 0, processing: .init()))
        XCTAssertEqual(plain, spectroscopy.spectrum(frame: 0, row: 0, column: 0))
        let filled = try XCTUnwrap(spectroscopy.processedSpectrum(frame: 0, row: 0, column: 0, processing: .init(zeroFilling: 4)))
        XCTAssertEqual(filled.real.count, 4096)
        let a = try XCTUnwrap(DICOMSpectroscopy.measurePeak(in: plain.real, axis: spectroscopy.axis(), window: 1.8...2.2))
        let b = try XCTUnwrap(DICOMSpectroscopy.measurePeak(in: filled.real, axis: spectroscopy.axis(count: 4096), window: 1.8...2.2))
        XCTAssertEqual(a.position, b.position, accuracy: 0.003)
        XCTAssertEqual(a.area, b.area, accuracy: 0.05 * a.area)
    }

    func testInverseTransformUndoesTheTransform() {
        for count in [8, 6] {
            let fid = DICOMSpectroscopy.Signal(real: (0..<count).map { Double($0) - 2 }, imaginary: (0..<count).map { Double($0 * $0) / 5 })
            let back = DICOMSpectroscopy.inverseTransform(DICOMSpectroscopy.transform(fid))
            for k in 0..<count {
                XCTAssertEqual(back.real[k], fid.real[k], accuracy: 1e-9)
                XCTAssertEqual(back.imaginary[k], fid.imaginary[k], accuracy: 1e-9)
            }
        }
        let fid = DICOMSpectroscopy.Signal(real: [1, 1], imaginary: [0, 0])
        XCTAssertEqual(DICOMSpectroscopy.zeroFilled(fid, to: 4).real, [1, 1, 0, 0])
        XCTAssertEqual(DICOMSpectroscopy.zeroFilled(fid, to: 1), fid)
        let apodized = DICOMSpectroscopy.apodized(fid, lineBroadening: 10, spectralWidth: 100)
        XCTAssertEqual(apodized.real[1], exp(-Double.pi * 10 / 100), accuracy: 1e-12)
    }

    func testFirstOrderPhaseIsNullAtThePivot() {
        let count = 8
        let spectrum = DICOMSpectroscopy.Signal(real: [Double](repeating: 1, count: count), imaginary: [Double](repeating: 0, count: count))
        let turned = DICOMSpectroscopy.phased(spectrum, zeroOrder: 0, firstOrder: 2 * .pi, pivot: 4)
        XCTAssertEqual(turned.real[4], 1, accuracy: 1e-12)
        // A quarter of the width from the pivot: a quarter turn.
        XCTAssertEqual(turned.real[6], 0, accuracy: 1e-12)
        XCTAssertEqual(turned.imaginary[6], 1, accuracy: 1e-12)
        XCTAssertEqual(turned.imaginary[2], -1, accuracy: 1e-12)
        // Zero order with the first order: added.
        let both = DICOMSpectroscopy.phased(spectrum, zeroOrder: .pi / 2, firstOrder: 2 * .pi, pivot: 4)
        XCTAssertEqual(both.real[6], -1, accuracy: 1e-12)
    }

    func testProcessedPhaseAndBaseline() throws {
        let points = 512
        let spectroscopy = try spectroscopy(points: points, data: lines([(2.01, 1)], points: points))
        let raw = try XCTUnwrap(spectroscopy.spectrum(frame: 0, row: 0, column: 0))
        let processing = DICOMSpectroscopy.Processing(zeroOrderPhase: 90, firstOrderPhase: 0, baselineOffset: 0.25)
        let processed = try XCTUnwrap(spectroscopy.processedSpectrum(frame: 0, row: 0, column: 0, processing: processing))
        let top = try XCTUnwrap(raw.real.indices.max { raw.real[$0] < raw.real[$1] })
        XCTAssertEqual(processed.imaginary[top], raw.real[top], accuracy: 1e-6)
        XCTAssertEqual(processed.real[top], -raw.imaginary[top] - 0.25, accuracy: 1e-6)
        // A first-order phase pivoting on the peak leaves it in absorption.
        let pivoted = try XCTUnwrap(spectroscopy.processedSpectrum(frame: 0, row: 0, column: 0,
                                                                   processing: .init(firstOrderPhase: 180, pivot: 2.01)))
        let pivot = try XCTUnwrap(spectroscopy.axis().point(atChemicalShift: 2.01))
        XCTAssertLessThan(abs(Double(top) - pivot), 1)
        XCTAssertEqual(pivoted.real[top], raw.real[top], accuracy: 0.02)
    }

    func testMapsAndGridOnAnImage() throws {
        // 2 × 3 voxels; voxel v holds NAA (v + 1) times and creatine twice.
        let rows = 2, columns = 3, points = 1024
        var data: [Float] = []
        for voxel in 0..<(rows * columns) { data += lines([(2.01, Double(voxel + 1)), (3.03, 2)], points: points) }
        let spectroscopy = try spectroscopy(rows: rows, columns: columns, points: points, data: data)
        let naa = spectroscopy.peakMap(frame: 0, window: 1.9...2.12)
        let cr = spectroscopy.peakMap(frame: 0, window: 2.92...3.14)
        XCTAssertEqual(naa.values.count, 6)
        let first = try XCTUnwrap(naa.value(row: 0, column: 0))
        XCTAssertEqual(try XCTUnwrap(naa.value(row: 1, column: 2)) / first, 6, accuracy: 0.05)
        XCTAssertEqual(try XCTUnwrap(naa.value(row: 1, column: 0)) / first, 4, accuracy: 0.05)
        XCTAssertNil(naa.value(row: 2, column: 0))
        let heights = spectroscopy.peakMap(frame: 0, window: 1.9...2.12, quantity: .height)
        // The highest sampled point: the top falls between points.
        XCTAssertEqual(try XCTUnwrap(heights.value(row: 0, column: 1)), 2, accuracy: 0.1)
        let ratio = try XCTUnwrap(DICOMSpectroscopy.VoxelMap.ratio(naa, cr))
        XCTAssertEqual(try XCTUnwrap(ratio.value(row: 0, column: 1)), 1, accuracy: 0.06)
        let range = try XCTUnwrap(ratio.range)
        XCTAssertEqual(range.upperBound / range.lowerBound, 6, accuracy: 0.2)
        XCTAssertNil(DICOMSpectroscopy.VoxelMap.ratio(naa, .init(frame: 0, rows: 1, columns: 1, values: [1])))

        // An axial image of 1 mm pixels from (−20, −20, 1): the voxels are 10 mm squares there, row after row.
        let plane = try XCTUnwrap(DICOMImagePlane(position: [-20, -20, 1], orientation: [1, 0, 0, 0, 1, 0]))
        let image = try XCTUnwrap(DICOMImageGeometry(plane: plane, columns: 80, rows: 80, rowSpacing: 1, columnSpacing: 1))
        let sections = spectroscopy.sections(frame: 0, on: image)
        XCTAssertEqual(sections.map { [$0.row, $0.column] }, [[0, 0], [0, 1], [0, 2], [1, 0], [1, 1], [1, 2]])
        // Voxel (1, 2) is centered at (20, 10): pixel (40, 30), spanning 35 to 45.
        let voxel = try XCTUnwrap(sections.last)
        XCTAssertEqual(voxel.polygon.map(\.column).min() ?? 0, 35, accuracy: 1e-9)
        XCTAssertEqual(voxel.polygon.map(\.row).max() ?? 0, 35, accuracy: 1e-9)
        XCTAssertTrue(voxel.contains(.init(column: 40, row: 30)))
        XCTAssertFalse(voxel.contains(.init(column: 30, row: 30)))
        XCTAssertEqual(sections.filter { $0.contains(.init(column: 30, row: 30)) }.map(\.column), [1])
        XCTAssertEqual(spectroscopy.frame(crossing: image), 0)
        let away = try XCTUnwrap(DICOMImagePlane(position: [-20, -20, 30], orientation: [1, 0, 0, 0, 1, 0]))
        XCTAssertNil(spectroscopy.frame(crossing: try XCTUnwrap(DICOMImageGeometry(plane: away, columns: 80, rows: 80,
                                                                                         rowSpacing: 1, columnSpacing: 1))))
        XCTAssertTrue(spectroscopy.slabFaces(on: image).isEmpty)
    }
}
