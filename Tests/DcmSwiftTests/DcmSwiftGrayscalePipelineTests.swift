//
//  DcmSwiftGrayscalePipelineTests.swift
//
//  The grayscale pipeline stage by stage (PS3.4 N.2.1), against pydicom
//  3.0.2 on synthetic files: grayscale-pydicom.json holds, per pixel, what
//  apply_modality_lut, apply_voi_lut and apply_presentation_lut return
//  (Scripts/crosscheck/grayscale_pipeline.py wrote both).
//

import XCTest
@testable import DcmSwift

final class DcmSwiftGrayscalePipelineTests: XCTestCase {
    private struct Reference: Decodable {
        let stored: [Double]
        let modality: [Double]
        let voi: [Double]
        let presentation: [Double]?
    }

    private func renderer(_ name: String) throws -> DICOMImageRenderer {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "dcm"))
        let file = try XCTUnwrap(DicomFile(forPath: url.path))
        return try DICOMImageRenderer(dataset: try XCTUnwrap(file.dataset))
    }

    private func references() throws -> [String: Reference] {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "grayscale-pydicom", withExtension: "json"))
        return try JSONDecoder().decode([String: Reference].self, from: Data(contentsOf: url))
    }

    func testEachStageMatchesPydicom() throws {
        let references = try references()
        XCTAssertEqual(references.count, 5)
        for (name, reference) in references.sorted(by: { $0.key < $1.key }) {
            let renderer = try renderer(name)
            let pipeline = try renderer.grayscalePipeline()
            let stored = try renderer.storedValues().map(Double.init)
            XCTAssertEqual(stored, reference.stored, name)
            let image = try renderer.render()
            for (index, value) in stored.enumerated() {
                let trace = pipeline.trace(value)
                XCTAssertEqual(trace.modality, reference.modality[index], accuracy: 1e-9, "\(name) modality \(index)")
                XCTAssertEqual(trace.voi, reference.voi[index], accuracy: 1e-9, "\(name) VOI \(index)")
                if let presentation = reference.presentation {
                    XCTAssertEqual(trace.presentation, presentation[index], accuracy: 1e-9, "\(name) presentation \(index)")
                }
                // The rendered image is the trace.
                XCTAssertEqual(image.pixels[index], trace.display, "\(name) display \(index)")
            }
        }
    }

    func testStagesAreDescribed() throws {
        let rescaled = try renderer("grayscale-rescale-window").grayscalePipeline()
        XCTAssertEqual(rescaled.modality, .rescale(slope: 2, intercept: -1024, type: "HU"))
        XCTAssertEqual(rescaled.modalityRange, -1024...7166)
        XCTAssertEqual(rescaled.voi, .window(DICOMWindow(center: 40, width: 400)))
        XCTAssertEqual(rescaled.presentation, .identity)

        let luts = try renderer("grayscale-luts").grayscalePipeline()
        guard case .lookupTable(let modality, let type) = luts.modality,
              case .lookupTable(0, let voi, let explanation) = luts.voi else {
            return XCTFail("\(luts)")
        }
        XCTAssertEqual(type, "OD")
        XCTAssertEqual([modality.firstValueMapped, modality.bitsPerEntry, modality.entries.count], [0, 16, 4096])
        XCTAssertEqual(explanation, "SQRT")
        XCTAssertEqual([voi.bitsPerEntry, voi.entries.count], [16, 4096])

        let sigmoid = try renderer("grayscale-monochrome1-sigmoid").grayscalePipeline()
        XCTAssertTrue(sigmoid.isMonochrome1)
        XCTAssertEqual(sigmoid.voi, .window(DICOMWindow(center: 0, width: 1000, function: .sigmoid)))
        XCTAssertEqual(try renderer("grayscale-shape-inverse").grayscalePipeline().presentation, .inverse)
        guard case .lookupTable(let presentation) = try renderer("grayscale-presentation-lut").grayscalePipeline().presentation else {
            return XCTFail("no Presentation LUT")
        }
        XCTAssertEqual(presentation.entries.count, 256)
    }

    func testStagesCanBeSkipped() throws {
        let renderer = try renderer("grayscale-rescale-window")
        let pipeline = try renderer.grayscalePipeline()
        // Stored 4095: HU 7166, above the window.
        XCTAssertEqual(pipeline.trace(4095).display, 255)
        // Without the rescale, 4095 is the input of the window too.
        XCTAssertEqual(pipeline.trace(4095, stages: [.voi]).modality, 4095)
        // Without the VOI, the possible range of the input is mapped linearly.
        let identity = pipeline.trace(2048, stages: [.modality])
        XCTAssertEqual(identity.voi, (3072 + 1024) / 8190, accuracy: 1e-9)
        let identityStored = pipeline.trace(2048, stages: [])
        XCTAssertEqual(identityStored.voi, 2048 / 4095, accuracy: 1e-9)
        // The rendering follows the stages of its options.
        let options = DICOMRenderingOptions(stages: [.modality])
        let image = try renderer.render(options: options)
        XCTAssertEqual(image.pixels, try renderer.storedValues().map { pipeline.trace(Double($0), stages: [.modality]).display })

        // MONOCHROME1 is inverted unless the polarity stage is skipped.
        let monochrome1 = try self.renderer("grayscale-monochrome1-sigmoid")
        let inverted = try monochrome1.grayscalePipeline()
        let low = inverted.trace(-2048)
        XCTAssertEqual(low.display, 255)
        XCTAssertEqual(low.presentation, 1 - low.voi, accuracy: 1e-12)
        XCTAssertEqual(inverted.trace(-2048, stages: [.modality, .voi, .presentation]).display, 0)
        XCTAssertEqual(try monochrome1.render(options: DICOMRenderingOptions(stages: [.modality, .voi])).pixels.first, 0)
    }

    func testInverseShapeOfAMonochrome1ImageInvertsOnce() throws {
        // PS3.3 C.8.11.6.1.2: a MONOCHROME1 image carries INVERSE.
        let pipeline = DICOMGrayscalePipeline(
            modality: .rescale(slope: 1, intercept: 0, type: nil), modalityRange: 0...255, storedRange: 0...255,
            voi: .identity(0...255), presentation: .inverse, isMonochrome1: true, inverts: false)
        XCTAssertEqual(pipeline.trace(0).display, 255)
        XCTAssertEqual(pipeline.trace(0, stages: [.modality, .voi, .polarity]).display, 255)
        XCTAssertEqual(pipeline.trace(0, stages: [.modality, .voi]).display, 0)
        XCTAssertEqual(DICOMGrayscalePipeline(
            modality: .rescale(slope: 1, intercept: 0, type: nil), modalityRange: 0...255, storedRange: 0...255,
            voi: .identity(0...255), presentation: .inverse, isMonochrome1: false, inverts: true).trace(0).display, 0)
    }
}
