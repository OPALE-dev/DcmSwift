//
//  DcmSwiftImageColorsTests.swift
//  DcmSwiftTests
//
//  The colors a grayscale image carries: its Supplemental Palette Color
//  Lookup Table under Pixel Presentation COLOR or MIXED (PS3.3 C.7.6.19,
//  C.8.16.2.1.1), and its Enhanced Palette Color Lookup Table (C.7.6.23).
//  Synthetic images of a single row.
//

import XCTest
@testable import DcmSwift

final class DcmSwiftImageColorsTests: XCTestCase {
    // MARK: Supplemental Palette

    func testMixedImageShowsGrayBelowThePaletteAndColorFromIt() throws {
        // Stored values 200 and up are colors; three entries, then the last one.
        let image = makeImage(frames: [[0, 100, 199, 200, 201, 202, 255]])
        image.set("PixelPresentation", ["MIXED"])
        addSupplementalPalette(to: image, first: 200)
        let dataSet = image.finish()

        let renderer = try DICOMImageRenderer(dataset: dataSet)
        let palette = try XCTUnwrap(try renderer.supplementalPalette())
        XCTAssertEqual(palette.firstValueMapped, 200)
        XCTAssertNil(palette.color(ofStored: 199))
        XCTAssertEqual(palette.color(ofStored: 255)?.red, 0x80)

        // Identity VOI over 8 bits: the gray of a value is the value.
        let rendered = try renderer.render(options: DICOMRenderingOptions(voi: .identity))
        XCTAssertEqual(rendered.format, .rgb8)
        XCTAssertEqual(rendered.pixels, [0, 0, 0, 100, 100, 100, 199, 199, 199,
                                         0x00, 0x12, 0xFF, 0xFF, 0x34, 0x00, 0x80, 0x56, 0x00, 0x80, 0x56, 0x00])

        // Gray when the caller asks, as COLOR allows.
        let gray = try renderer.render(options: DICOMRenderingOptions(voi: .identity, showsImageColors: false))
        XCTAssertEqual(gray.pixels, [0, 100, 199, 200, 201, 202, 255])
    }

    func testPixelPresentationOfEachFrame() throws {
        let image = makeImage(frames: [[10, 220], [10, 220]])
        image.set("PixelPresentation", ["MIXED"])
        addSupplementalPalette(to: image, first: 200)
        image.sequence("PerFrameFunctionalGroupsSequence", items: ["MONOCHROME", "COLOR"].map { value in { item in
            image.sequence("MRImageFrameTypeSequence", in: item, items: [{ type in image.set("PixelPresentation", [value], in: type) }])
        } })
        let dataSet = image.finish()
        XCTAssertEqual(DICOMPixelPresentation.of(dataSet, frame: 0), .monochrome)
        XCTAssertEqual(DICOMPixelPresentation.of(dataSet, frame: 1), .color)

        let renderer = try DICOMImageRenderer(dataset: dataSet)
        XCTAssertEqual(try renderer.render(frame: 0, options: DICOMRenderingOptions(voi: .identity)).pixels, [10, 220])
        XCTAssertEqual(try renderer.render(frame: 1, options: DICOMRenderingOptions(voi: .identity)).pixels, [10, 10, 10, 0x80, 0x56, 0x00])
    }

    func testMonochromeOrAbsentPresentationKeepsTheGray() throws {
        let monochrome = makeImage(frames: [[220]])
        monochrome.set("PixelPresentation", ["MONOCHROME"])
        addSupplementalPalette(to: monochrome, first: 200)
        XCTAssertEqual(try DICOMImageRenderer(dataset: monochrome.finish()).render(options: DICOMRenderingOptions(voi: .identity)).pixels, [220])

        let absent = makeImage(frames: [[220]])
        addSupplementalPalette(to: absent, first: 200)
        let renderer = try DICOMImageRenderer(dataset: absent.finish())
        XCTAssertNil(try renderer.supplementalPalette())
        XCTAssertEqual(DICOMPixelPresentation(rawValue: "TRUE_COLOR "), .trueColor)
    }

    func testIncompleteSupplementalPaletteIsReported() throws {
        let image = makeImage(frames: [[0]])
        image.set("PixelPresentation", ["COLOR"])
        image.set("RedPaletteColorLookupTableDescriptor", Data([3, 0, 200, 0, 16, 0]), vr: .US)
        XCTAssertThrowsError(try DICOMImageRenderer(dataset: image.finish()).render())
    }

    // MARK: Enhanced Palette

    func testTwoPathsAreBlendedByTheirWeights() throws {
        // Frame 0 is tissue on the primary path, gray; frame 1 is flow on
        // the secondary path, through a red-to-blue table; half and half.
        let image = makeImage(frames: [[0, 255, 100], [0, 255, 60]])
        image.sequence("PerFrameFunctionalGroupsSequence", items: ["TISSUE_INTENSITY", "FLOW_VELOCITY"].map { value in { item in
            image.sequence("USImageDescriptionSequence", in: item, items: [{ type in image.set("DataType", [value], in: type) }])
        } })
        image.sequence("DataFrameAssignmentSequence", items: [
            { item in
                image.set("DataType", ["TISSUE_INTENSITY"], in: item)
                image.set("DataPathAssignment", ["PRIMARY_SINGLE"], in: item)
            },
            { item in
                image.set("DataType", ["FLOW_VELOCITY"], in: item)
                image.set("DataPathAssignment", ["SECONDARY_SINGLE"], in: item)
            }])
        image.sequence("EnhancedPaletteColorLookupTableSequence", items: [
            { item in
                image.set("DataPathID", ["PRIMARY"], in: item)
                image.set("RGBLUTTransferFunction", ["EQUAL_RGB"], in: item)
                image.set("AlphaLUTTransferFunction", ["IDENTITY"], in: item)
            },
            { item in
                image.set("DataPathID", ["SECONDARY"], in: item)
                image.set("RGBLUTTransferFunction", ["TABLE"], in: item)
                image.set("AlphaLUTTransferFunction", ["NONE"], in: item)
                let tables: [(String, [UInt8])] = [("Red", (0..<256).map { UInt8($0) }), ("Green", [UInt8](repeating: 0, count: 256)),
                                                   ("Blue", (0..<256).map { UInt8(max(0, 254 - $0)) })]
                for (color, entries) in tables {
                    image.set("\(color)PaletteColorLookupTableDescriptor", Data([0, 1, 0, 0, 8, 0]), vr: .US, in: item)
                    image.set("\(color)PaletteColorLookupTableData", Data(entries), vr: .OW, in: item)
                }
            }])
        image.sequence("BlendingLUT1Sequence", items: [{ item in
            image.set("BlendingLUT1TransferFunction", ["CONSTANT"], in: item)
            image.set("BlendingWeightConstant", withUnsafeBytes(of: (0.5).bitPattern.littleEndian) { Data($0) }, vr: .FD, in: item)
        }])
        image.sequence("BlendingLUT2Sequence", items: [{ item in
            image.set("BlendingLUT2TransferFunction", ["ONE_MINUS"], in: item)
        }])
        let renderer = try DICOMImageRenderer(dataset: image.finish())

        let palette = try XCTUnwrap(try renderer.enhancedPalette())
        XCTAssertEqual(palette.assignments.map(\.path), [.primarySingle, .secondarySingle])
        XCTAssertEqual(palette.weight1, .constant(0.5))
        XCTAssertEqual(palette.weight2, .oneMinus)
        XCTAssertEqual(try renderer.blendedFrames(with: 1), [.primarySingle: 0, .secondarySingle: 1])

        // 0.5 × gray + 0.5 × the table: (0,0,0)+(0,0,254), (255,255,255)+(255,0,0), (100,100,100)+(60,0,194).
        let expected: [UInt8] = [0, 0, 127, 255, 128, 128, 80, 50, 147]
        XCTAssertEqual(try renderer.render(frame: 0).pixels, expected)
        XCTAssertEqual(try renderer.render(frame: 1).pixels, expected)
        XCTAssertEqual(try renderer.render(frame: 0, options: DICOMRenderingOptions(showsImageColors: false)).format, .gray8)
    }

    /// PS3.3 C.7.6.23: each frame goes through the VOI of its Data Type before the palettes.
    func testTheWindowOfADataTypeAppliesBeforeItsPath() throws {
        func rendered(_ voi: @escaping (DataItem, DICOMDataSetBuilder) -> Void) throws -> [UInt8] {
            let image = makeImage(frames: [[0, 100, 200]])
            image.set("DataType", ["TISSUE_INTENSITY"])
            image.sequence("DataFrameAssignmentSequence", items: [{ item in
                image.set("DataType", ["TISSUE_INTENSITY"], in: item)
                image.set("DataPathAssignment", ["PRIMARY_SINGLE"], in: item)
                voi(item, image)
            }])
            image.sequence("EnhancedPaletteColorLookupTableSequence", items: [{ item in
                image.set("DataPathID", ["PRIMARY"], in: item)
                image.set("RGBLUTTransferFunction", ["EQUAL_RGB"], in: item)
                image.set("AlphaLUTTransferFunction", ["NONE"], in: item)
            }])
            let pixels = try DICOMImageRenderer(dataset: image.finish()).render(frame: 0).pixels
            return stride(from: 0, to: pixels.count, by: 3).map { pixels[$0] }
        }
        XCTAssertEqual(try rendered { _, _ in }, [0, 100, 200])
        // The whole range: nothing changes.
        XCTAssertEqual(try rendered { item, image in
            image.set("WindowCenter", ["128"], in: item)
            image.set("WindowWidth", ["256"], in: item)
        }, [0, 100, 200])
        // 50 to 150: (100 - 50) / 100 of 255.
        XCTAssertEqual(try rendered { item, image in
            image.set("WindowCenter", ["100"], in: item)
            image.set("WindowWidth", ["100"], in: item)
            image.set("VOILUTFunction", ["LINEAR_EXACT"], in: item)
        }, [0, 128, 255])
        // A window that cannot be used leaves the frames as they are, and says why.
        for (center, width) in [("100", "0"), ("nan", "256"), ("inf", "inf"), ("100\\50", "20")] {
            XCTAssertEqual(try rendered { item, image in
                image.set("WindowCenter", center.components(separatedBy: "\\"), in: item)
                image.set("WindowWidth", [width], in: item)
            }, [0, 100, 200], "\(center), \(width)")
        }
        let wrong = makeImage(frames: [[0]])
        wrong.sequence("DataFrameAssignmentSequence", items: [{ item in
            wrong.set("DataType", ["TISSUE_INTENSITY"], in: item)
            wrong.set("DataPathAssignment", ["PRIMARY_SINGLE"], in: item)
            wrong.set("WindowCenter", ["100"], in: item)
            wrong.set("WindowWidth", ["0"], in: item)
        }])
        let palette = try XCTUnwrap(try DICOMEnhancedPalette(in: wrong.finish()))
        XCTAssertEqual(palette.assignments.first?.voi, .identity)
        XCTAssertNotNil(palette.assignments.first?.voiProblem)
    }

    func testAMeasuringImageWithoutAWindowSpansItsValues() throws {
        func window(_ modality: String, center: String? = nil) throws -> DICOMWindow? {
            let image = makeImage(frames: [[20, 30, 60]])
            image.set("Modality", [modality])
            if let center {
                image.set("WindowCenter", center.components(separatedBy: "\\"))
                image.set("WindowWidth", ["10"])
            }
            return try DICOMImageRenderer(dataset: image.finish()).measuredWindow()
        }
        XCTAssertEqual(try window("OPM"), DICOMWindow(center: 40, width: 40, function: .linearExact))
        XCTAssertEqual(try window("PT")?.width, 40)
        XCTAssertNil(try window("CT"))
        XCTAssertNil(try window("OPM", center: "30"))
        XCTAssertNotNil(try window("OPM", center: "nan"), "no window")
        XCTAssertNotNil(try window("PT", center: "100\\50"), "two centers for a width")
    }

    func testHighAndLowBitsMakeOneIndexAndTablesWeigh() throws {
        // Two bits of the high frame, two of the low one: index 0b1101 = 13.
        XCTAssertEqual(DICOMEnhancedPalette.input(0b1100_0000, bitsStored: 8, bitsMapped: 2), 0b11)
        XCTAssertEqual(DICOMEnhancedPalette.input(0b0100_0000, bitsStored: 8, bitsMapped: 2), 0b01)
        XCTAssertEqual(DICOMEnhancedPalette.input(77, bitsStored: 8, bitsMapped: nil), 77)

        let image = makeImage(frames: [[0]])
        image.sequence("DataFrameAssignmentSequence", items: [{ item in
            image.set("DataType", ["FLOW_VELOCITY"], in: item)
            image.set("DataPathAssignment", ["SECONDARY_HIGH"], in: item)
        }])
        image.sequence("EnhancedPaletteColorLookupTableSequence", items: [{ item in
            image.set("DataPathID", ["SECONDARY"], in: item)
            image.set("RGBLUTTransferFunction", ["EQUAL_RGB"], in: item)
            image.set("AlphaLUTTransferFunction", ["TABLE"], in: item)
            image.set("AlphaPaletteColorLookupTableDescriptor", Data([16, 0, 0, 0, 8, 0]), vr: .US, in: item)
            image.set("AlphaPaletteColorLookupTableData", Data((0..<16).map { UInt8($0 * 17) }), vr: .OW, in: item)
        }])
        image.sequence("BlendingLUT2Sequence", items: [{ item in
            image.set("BlendingLUT2TransferFunction", ["ALPHA_2"], in: item)
        }])
        let palette = try XCTUnwrap(try DICOMEnhancedPalette(in: image.finish()))
        // Equal RGB 13/15, weighed by its alpha 13 × 17 / 255 = 13/15.
        let color = palette.color(primary: nil, secondary: (13, 4))
        let expected = UInt8((13.0 / 15 * 13.0 / 15 * 255).rounded())
        XCTAssertEqual(color.red, expected)
        XCTAssertEqual(color.blue, expected)

        let wrong = makeImage(frames: [[0]])
        wrong.sequence("DataFrameAssignmentSequence", items: [{ item in
            wrong.set("DataType", ["TISSUE_INTENSITY"], in: item)
            wrong.set("DataPathAssignment", ["SIDEWAYS"], in: item)
        }])
        XCTAssertThrowsError(try DICOMEnhancedPalette(in: wrong.finish()))
        XCTAssertNil(try DICOMEnhancedPalette(in: makeImage(frames: [[0]]).finish()))
    }

    // MARK: Fixtures

    /// An 8-bit MONOCHROME2 image of a row per frame.
    private func makeImage(frames: [[UInt8]]) -> DICOMDataSetBuilder {
        let builder = DICOMDataSetBuilder()
        builder.set("Rows", UInt16(1))
        builder.set("Columns", UInt16(frames[0].count))
        builder.set("SamplesPerPixel", UInt16(1))
        builder.set("PhotometricInterpretation", ["MONOCHROME2"])
        builder.set("BitsAllocated", UInt16(8))
        builder.set("BitsStored", UInt16(8))
        builder.set("HighBit", UInt16(7))
        builder.set("PixelRepresentation", UInt16(0))
        if frames.count > 1 { builder.set("NumberOfFrames", ["\(frames.count)"]) }
        builder.set("PixelData", Data(frames.flatMap { $0 }), vr: .OB)
        return builder
    }

    /// Three entries of 16 bits from a first value mapped.
    private func addSupplementalPalette(to image: DICOMDataSetBuilder, first: UInt16) {
        for (color, entries) in [("Red", [0x0000, 0xFFFF, 0x8000]), ("Green", [0x1200, 0x3400, 0x5600]), ("Blue", [0xFF00, 0x0000, 0x00FF])] {
            image.set("\(color)PaletteColorLookupTableDescriptor", Data([3, 0, UInt8(first & 0xFF), UInt8(first >> 8), 16, 0]), vr: .US)
            image.set("\(color)PaletteColorLookupTableData",
                      entries.reduce(into: Data()) { $0.append(contentsOf: [UInt8($1 & 0xFF), UInt8($1 >> 8)]) }, vr: .OW)
        }
    }
}
