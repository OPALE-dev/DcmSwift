import Foundation
import XCTest
@testable import DcmSwift

/// MR Spectroscopy (PS3.3 C.8.14): synthetic instances written byte by byte, Explicit VR Little Endian.
final class DcmSwiftSpectroscopyTests: XCTestCase {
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

    /// The attributes of the MR Spectroscopy Data module, then the rest, as one data set.
    private func dataSet(rows: Int = 1, columns: Int = 1, frames: Int = 1, points: Int, representation: String = "COMPLEX",
                         domain: String = "FREQUENCY", data: [Float], extra: Data = Data()) throws -> DataSet {
        var body = text(0x0008, 0x0016, "UI", DICOMSpectroscopy.sopClassUID)
        body.append(doubles(0x0018, 0x9052, [2000]))
        body.append(doubles(0x0018, 0x9053, [4.7]))
        body.append(doubles(0x0018, 0x9098, [123.2]))
        body.append(text(0x0018, 0x9100, "CS", "1H"))
        body.append(element(0x0018, 0x9127, "UL", u32(points)))
        body.append(text(0x0020, 0x0052, "UI", "1.2.826.0.1.3680043.10.1561.336.1"))
        body.append(text(0x0028, 0x0008, "IS", "\(frames)"))
        body.append(element(0x0028, 0x0010, "US", u16(rows)) + element(0x0028, 0x0011, "US", u16(columns)))
        body.append(element(0x0028, 0x9001, "UL", u32(1)) + element(0x0028, 0x9002, "UL", u32(points)))
        body.append(text(0x0028, 0x9003, "CS", domain))
        body.append(text(0x0028, 0x9108, "CS", representation))
        body.append(extra)
        body.append(element(0x5600, 0x0020, "OF", floats(data)))
        return try XCTUnwrap(try DicomInputStream(data: body).readDataset(enforceVR: false))
    }

    /// A Lorentzian line of NAA at 2.01 ppm: 1 / (1 + ((f − f0) / w)²), at the offset 2.01 ppm lies from the transmitter.
    private let naa = (2.01 - 4.7) * 123.2

    func testFrequencyAxisPlacesAKnownPeak() throws {
        let points = 1024, step = 2000.0 / 1024
        var values: [Float] = []
        for point in 0..<points {
            let hertz = (Double(points / 2) - Double(point)) * step
            let x = (hertz - naa) / 3
            values += [Float(1 / (1 + x * x)), Float(-x / (1 + x * x))]
        }
        let spectroscopy = try DICOMSpectroscopy(dataSet: dataSet(points: points, data: values))
        XCTAssertEqual(spectroscopy.representation, .complex)
        XCTAssertEqual(spectroscopy.columnDomain, .frequency)
        XCTAssertEqual(spectroscopy.resonantNucleus, "1H")
        XCTAssertEqual(spectroscopy.transmitterFrequency, 123.2)
        XCTAssertEqual(spectroscopy.acquisitionDataColumns, 1024)
        XCTAssertTrue(spectroscopy.isComplete)
        let spectrum = try XCTUnwrap(spectroscopy.spectrum(frame: 0, row: 0, column: 0))
        XCTAssertEqual(spectrum.real.count, points)
        let peak = try XCTUnwrap(spectrum.real.indices.max { spectrum.real[$0] < spectrum.real[$1] })
        let ppm = try XCTUnwrap(spectroscopy.frequencyOffset(ofPoint: Double(peak)).flatMap(spectroscopy.chemicalShift(ofFrequencyOffset:)))
        XCTAssertEqual(ppm, 2.01, accuracy: step / 123.2)
        // The transmitter, at the middle point, is at the reference; ppm decrease from the first point.
        XCTAssertEqual(spectroscopy.frequencyOffset(ofPoint: 512), 0)
        XCTAssertEqual(try XCTUnwrap(spectroscopy.chemicalShift(ofFrequencyOffset: 0)), 4.7, accuracy: 1e-12)
        XCTAssertGreaterThan(try XCTUnwrap(spectroscopy.frequencyOffset(ofPoint: 0)), try XCTUnwrap(spectroscopy.frequencyOffset(ofPoint: 1)))
        XCTAssertEqual(try XCTUnwrap(spectroscopy.frequencyOffset(ofChemicalShift: 2.01)), naa, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(spectroscopy.point(atFrequencyOffset: naa)), 512 - naa / step, accuracy: 1e-9)
    }

    func testFreeInductionDecayTransformsToItsPeak() throws {
        for points in [1024, 600] {
            var values: [Float] = []
            for point in 0..<points {
                let t = Double(point) / 2000
                let decay = exp(-t / 0.08)
                values += [Float(decay * cos(2 * .pi * naa * t)), Float(decay * sin(2 * .pi * naa * t))]
            }
            let spectroscopy = try DICOMSpectroscopy(dataSet: dataSet(points: points, domain: "TIME", data: values))
            XCTAssertEqual(try XCTUnwrap(spectroscopy.time(ofPoint: 2)), 0.001, accuracy: 1e-12)
            let fid = try XCTUnwrap(spectroscopy.signal(frame: 0, row: 0, column: 0))
            XCTAssertEqual(fid.real.first ?? 0, 1, accuracy: 1e-6)
            let magnitude = try XCTUnwrap(spectroscopy.spectrum(frame: 0, row: 0, column: 0)).magnitude
            let peak = try XCTUnwrap(magnitude.indices.max { magnitude[$0] < magnitude[$1] })
            let ppm = try XCTUnwrap(spectroscopy.frequencyOffset(ofPoint: Double(peak)).flatMap(spectroscopy.chemicalShift(ofFrequencyOffset:)))
            XCTAssertEqual(ppm, 2.01, accuracy: 2000 / Double(points) / 123.2, "\(points) points")
        }
    }

    func testRadixTwoAndDirectTransformsAgree() {
        // A unit impulse at n = 1: X[m] = e^(−2πim/N).
        for count in [8, 6] {
            var real = [Double](repeating: 0, count: count), imaginary = real
            real[1] = 1
            let (re, im) = DICOMSpectroscopy.dft(real, imaginary)
            for m in 0..<count {
                XCTAssertEqual(re[m], cos(-2 * .pi * Double(m) / Double(count)), accuracy: 1e-12)
                XCTAssertEqual(im[m], sin(-2 * .pi * Double(m) / Double(count)), accuracy: 1e-12)
            }
        }
        // A constant: everything at the transmitter, the middle point.
        let spectrum = DICOMSpectroscopy.transform(.init(real: [1, 1, 1, 1], imaginary: [0, 0, 0, 0]))
        XCTAssertEqual(spectrum.real, [0, 0, 4, 0])
    }

    func testVoxelsOrderAndGeometry() throws {
        let rows = 2, columns = 3, points = 4
        // Voxel v holds the points 10 v + k.
        let values = (0..<(rows * columns)).flatMap { voxel in (0..<points).map { Float(voxel * 10 + $0) } }
        let measures = element(0x0028, 0x9110, "SQ", item(text(0x0018, 0x0050, "DS", "10") + text(0x0028, 0x0030, "DS", "10\\10")))
        let position = element(0x0020, 0x9113, "SQ", item(text(0x0020, 0x0032, "DS", "0\\0\\0")))
        let orientation = element(0x0020, 0x9116, "SQ", item(text(0x0020, 0x0037, "DS", "1\\0\\0\\0\\1\\0")))
        let reference = element(0x0008, 0x1140, "SQ", item(text(0x0008, 0x1150, "UI", "1.2.840.10008.5.1.4.1.1.4")
                                                            + text(0x0008, 0x1155, "UI", "1.2.826.0.1.3680043.10.1561.336.2")))
        let shared = element(0x5200, 0x9229, "SQ", item(reference + position + orientation + measures))
        let slab = doubles(0x0018, 0x9104, [20]) + doubles(0x0018, 0x9105, [0, 0, 1]) + doubles(0x0018, 0x9106, [10, 5, 0])
        let localization = element(0x0018, 0x9126, "SQ", item(slab))
        let spectroscopy = try DICOMSpectroscopy(dataSet: dataSet(rows: rows, columns: columns, points: points, representation: "REAL",
                                                                  data: values, extra: localization + shared))
        XCTAssertEqual(spectroscopy.rows, 2)
        XCTAssertEqual(spectroscopy.columns, 3)
        XCTAssertEqual(spectroscopy.voxelCount, 6)
        XCTAssertEqual(spectroscopy.signal(frame: 0, row: 1, column: 2)?.real, [50, 51, 52, 53])
        XCTAssertEqual(spectroscopy.signal(frame: 0, row: 0, column: 1)?.imaginary, [0, 0, 0, 0])
        XCTAssertNil(spectroscopy.signal(frame: 0, row: 2, column: 0))
        XCTAssertEqual(spectroscopy.slabs, [.init(thickness: 20, orientation: [0, 0, 1], midPosition: [10, 5, 0])])
        XCTAssertEqual(spectroscopy.referencedImages.map(\.sopInstanceUID), ["1.2.826.0.1.3680043.10.1561.336.2"])
        XCTAssertEqual(spectroscopy.frameOfReferenceUID, "1.2.826.0.1.3680043.10.1561.336.1")
        XCTAssertEqual(spectroscopy.thicknesses, [10])

        let voxel = try XCTUnwrap(spectroscopy.voxel(frame: 0, row: 1, column: 2))
        XCTAssertEqual(voxel.center, [20, 10, 0])
        XCTAssertEqual(voxel.corners.first, [15, 5, -5])
        XCTAssertEqual(voxel.corners.last, [25, 15, 5])

        // An axial image, 1 mm pixels from (−50, −50, 2): the voxel is a 10 mm square there.
        let plane = try XCTUnwrap(DICOMImagePlane(position: [-50, -50, 2], orientation: [1, 0, 0, 0, 1, 0]))
        let axial = try XCTUnwrap(DICOMImageGeometry(plane: plane, columns: 100, rows: 100, rowSpacing: 1, columnSpacing: 1))
        let square = try XCTUnwrap(axial.section(ofBox: voxel.corners))
        XCTAssertEqual(square.count, 4)
        XCTAssertEqual(square.map(\.column).min() ?? 0, 65, accuracy: 1e-9)
        XCTAssertEqual(square.map(\.column).max() ?? 0, 75, accuracy: 1e-9)
        XCTAssertEqual(square.map(\.row).min() ?? 0, 55, accuracy: 1e-9)
        // A sagittal image through x = 20: the voxel's y and z extent.
        let sagittalPlane = try XCTUnwrap(DICOMImagePlane(position: [20, -50, 50], orientation: [0, 1, 0, 0, 0, -1]))
        let sagittal = try XCTUnwrap(DICOMImageGeometry(plane: sagittalPlane, columns: 100, rows: 100, rowSpacing: 1, columnSpacing: 1))
        let side = try XCTUnwrap(sagittal.section(ofBox: voxel.corners))
        XCTAssertEqual(side.map(\.column).min() ?? 0, 55, accuracy: 1e-9)
        XCTAssertEqual(side.map(\.row).max() ?? 0, 55, accuracy: 1e-9)
        // An axial image above the box misses it.
        let above = try XCTUnwrap(DICOMImagePlane(position: [-50, -50, 8], orientation: [1, 0, 0, 0, 1, 0]))
        XCTAssertNil(try XCTUnwrap(DICOMImageGeometry(plane: above, columns: 100, rows: 100, rowSpacing: 1, columnSpacing: 1))
            .section(ofBox: voxel.corners))

        // The slab's faces on the sagittal image: horizontal lines at z = ±10.
        let face = try XCTUnwrap(sagittal.line(ofPlaneThrough: [10, 5, 10], normal: [0, 0, 1]))
        XCTAssertEqual(face.start.row, 40, accuracy: 1e-9)
        XCTAssertEqual(face.end.row, 40, accuracy: 1e-9)
        XCTAssertEqual(abs(face.end.column - face.start.column), 100, accuracy: 1e-9)
        XCTAssertNil(axial.line(ofPlaneThrough: [0, 0, 10], normal: [0, 0, 1]))
    }

    func testShortDataKeepsTheVoxelsItHolds() throws {
        let spectroscopy = try DICOMSpectroscopy(dataSet: dataSet(columns: 2, points: 4, representation: "MAGNITUDE",
                                                                  data: [1, 2, 3, 4, 5, 6]))
        XCTAssertFalse(spectroscopy.isComplete)
        XCTAssertEqual(spectroscopy.completeVoxelCount, 1)
        XCTAssertEqual(spectroscopy.signal(frame: 0, row: 0, column: 0)?.real, [1, 2, 3, 4])
        XCTAssertNil(spectroscopy.signal(frame: 0, row: 0, column: 1))
    }

    func testMissingDataIsRefused() throws {
        let body = element(0x0028, 0x9002, "UL", u32(4))
        let dataSet = try XCTUnwrap(try DicomInputStream(data: body).readDataset(enforceVR: false))
        XCTAssertThrowsError(try DICOMSpectroscopy(dataSet: dataSet))
    }

    func testPhase() {
        let signal = DICOMSpectroscopy.Signal(real: [1], imaginary: [0]).phased(by: .pi / 2)
        XCTAssertEqual(signal.real[0], 0, accuracy: 1e-12)
        XCTAssertEqual(signal.imaginary[0], 1, accuracy: 1e-12)
        XCTAssertEqual(signal.magnitude[0], 1, accuracy: 1e-12)
    }
}
