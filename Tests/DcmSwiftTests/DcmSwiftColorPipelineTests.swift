//
//  DcmSwiftColorPipelineTests.swift
//
//  The color pipeline stage by stage, against pydicom 3.0.2 on synthetic
//  files: color-pydicom.json holds, per pixel, the stored samples
//  (pixel_array with as_rgb=False) and what convert_color_space or
//  apply_color_lut returns (Scripts/crosscheck/color_pipeline.py wrote both).
//

import XCTest
@testable import DcmSwift

final class DcmSwiftColorPipelineTests: XCTestCase {
    private struct Reference: Decodable {
        let stored: [[Int64]]
        let rgb: [[Int]]?
        let entries: [[Int]]?
    }

    private func dataSet(_ name: String) throws -> DataSet {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "dcm"))
        return try XCTUnwrap(DicomFile(forPath: url.path)?.dataset)
    }

    private func references() throws -> [String: Reference] {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "color-pydicom", withExtension: "json"))
        return try JSONDecoder().decode([String: Reference].self, from: Data(contentsOf: url))
    }

    func testEachStageMatchesPydicom() throws {
        let references = try references()
        XCTAssertEqual(references.count, 3)
        for (name, reference) in references.sorted(by: { $0.key < $1.key }) {
            let renderer = try DICOMImageRenderer(dataset: try dataSet(name))
            let pipeline = try renderer.colorPipeline()
            let samples = try renderer.storedValues()
            let image = try renderer.render()
            XCTAssertEqual(image.format, .rgb8)
            for pixel in reference.stored.indices {
                let trace = pipeline.trace(samples, pixel: pixel)
                XCTAssertEqual(trace.stored, reference.stored[pixel], "\(name) stored \(pixel)")
                XCTAssertEqual(Array(image.pixels[(pixel * 3)..<(pixel * 3 + 3)]), trace.display, "\(name) display \(pixel)")
                if let rgb = reference.rgb?[pixel] {
                    // pydicom computes in float32: the values before rounding
                    // are within half a level of its result, the bytes within one.
                    for channel in 0..<3 {
                        XCTAssertEqual(trace.rgb[channel] * 255, Double(rgb[channel]), accuracy: 0.5 + 1e-3, "\(name) rgb \(pixel)")
                        XCTAssertLessThanOrEqual(abs(Int(trace.display[channel]) - rgb[channel]), 1, "\(name) byte \(pixel)")
                    }
                }
                if let entries = reference.entries?[pixel] {
                    XCTAssertEqual(trace.entries, entries, "\(name) entries \(pixel)")
                    XCTAssertEqual(trace.display, entries.map { UInt8($0 >> 8) }, "\(name) display \(pixel)")
                }
            }
        }
    }

    func testStagesAreDescribed() throws {
        let planar = try DICOMImageRenderer(dataset: try dataSet("color-ybr-full")).colorPipeline()
        XCTAssertEqual(planar.conversion, .ybrFull)
        XCTAssertEqual(planar.planarConfiguration, 1)
        // 16 x 2 pixels: the planes one after the other.
        XCTAssertEqual(planar.cells(ofPixel: 5), [5, 37, 69])
        let pairs = try DICOMImageRenderer(dataset: try dataSet("color-ybr-full-422")).colorPipeline()
        XCTAssertEqual(pairs.cells(ofPixel: 5), [9, 10, 11])
        XCTAssertEqual(pairs.cells(ofPixel: 4), [8, 10, 11])
        let palette = try DICOMImageRenderer(dataset: try dataSet("color-palette-segmented")).colorPipeline()
        guard case .palette(let red, _, let blue, let segmented) = palette.conversion else {
            return XCTFail("\(palette.conversion)")
        }
        XCTAssertTrue(segmented)
        XCTAssertEqual([red.firstValueMapped, red.bitsPerEntry, red.entries.count], [0, 16, 256])
        XCTAssertEqual(blue.entries.first, 65535)
        XCTAssertEqual(palette.cells(ofPixel: 7), [7])
        XCTAssertNil(palette.iccProfile)
    }

    func testStagesCanBeSkippedAndChannelsShownAlone() throws {
        let renderer = try DICOMImageRenderer(dataset: try dataSet("color-ybr-full"))
        let samples = try renderer.storedValues()
        // Without the conversion, Y Cb Cr are shown as R G B.
        let raw = try renderer.render(options: DICOMRenderingOptions(colorStages: [.iccProfile]))
        XCTAssertEqual(raw.pixels.map(Int64.init), samples)
        // The Cr channel alone, as gray.
        let cr = try renderer.render(options: DICOMRenderingOptions(colorStages: [], channel: 2))
        XCTAssertEqual(cr.format, .gray8)
        XCTAssertEqual(cr.pixels.map(Int64.init), stride(from: 2, to: samples.count, by: 3).map { samples[$0] })
        let red = try renderer.render(options: DICOMRenderingOptions(channel: 0))
        let rgb = try renderer.render()
        XCTAssertEqual(red.pixels, stride(from: 0, to: rgb.pixels.count, by: 3).map { rgb.pixels[$0] })

        // A palette index without its palette: the index as gray.
        let palette = try DICOMImageRenderer(dataset: try dataSet("color-palette-segmented"))
        let indices = try palette.render(options: DICOMRenderingOptions(colorStages: []))
        XCTAssertEqual(indices.format, .gray8)
        XCTAssertEqual(indices.pixels.map(Int64.init), try palette.storedValues())
        let trace = try palette.colorPipeline().trace(try palette.storedValues(), pixel: 31, stages: [])
        XCTAssertNil(trace.entries)
        XCTAssertEqual(trace.display, [255])
    }

    func testICCProfileAndColorSpaceAreRead() throws {
        let dataSet = try dataSet("color-ybr-full")
        let profile = Data([0, 0, 1, 0x80] + Array(repeating: 0, count: 124))
        _ = dataSet.set(value: profile, forTagName: "ICCProfile")
        _ = dataSet.set(value: "SRGB", forTagName: "ColorSpace")
        let pipeline = try DICOMImageRenderer(dataset: dataSet).colorPipeline()
        XCTAssertEqual(pipeline.iccProfile, profile)
        XCTAssertEqual(pipeline.colorSpace, "SRGB")
    }
}
