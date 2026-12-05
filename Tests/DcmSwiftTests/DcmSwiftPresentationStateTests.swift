//
//  DcmSwiftPresentationStateTests.swift
//  DcmSwiftTests
//
//  Grayscale Softcopy Presentation States (PS3.3 A.33.1): a synthetic state
//  with every part, a deviant one, and one made by DCMTK (dcmpsmk 3.7.0)
//  from the synthetic CT of the corpus.
//

import XCTest
@testable import DcmSwift

final class DcmSwiftPresentationStateTests: XCTestCase {
    private let image = "2.25.655178111145169422700362812127741999"

    private func state(_ name: String) throws -> DICOMPresentationState {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "dcm"))
        let file = try XCTUnwrap(DicomFile(forPath: url.path))
        return try XCTUnwrap(DICOMPresentationState(dataSet: XCTUnwrap(file.dataset)))
    }

    func testEveryPartOfAStateIsRead() throws {
        let state = try state("presentation-state")
        XCTAssertEqual(state.issues, [])
        XCTAssertEqual(state.label, "SYNTHETIC")
        XCTAssertEqual(state.created, "20260101 120000")
        XCTAssertEqual(state.creator, "SYNTHETIC^AUTHOR")
        XCTAssertTrue(state.applies(to: image))
        XCTAssertFalse(state.applies(to: "2.25.1"))
        XCTAssertEqual(state.layers.map(\.name), ["MARKS", "FRAME"])
        XCTAssertEqual(state.layers.first?.grayscale, 65535)

        // In the order of the layers: FRAME (1) under MARKS (2).
        let annotations = state.annotations(for: image)
        XCTAssertEqual(annotations.map(\.layer), ["FRAME", "MARKS"])
        let circle = try XCTUnwrap(annotations[0].graphics.first)
        XCTAssertEqual(circle.kind, .circle)
        XCTAssertEqual(circle.units, .display)
        XCTAssertEqual(circle.points, [.init(x: 0.5, y: 0.5), .init(x: 0.5, y: 0.75)])
        XCTAssertEqual(annotations[1].graphics.map(\.kind), [.polyline, .ellipse])
        XCTAssertEqual(annotations[1].graphics[0].points.count, 4)
        let text = try XCTUnwrap(annotations[1].texts.first)
        XCTAssertEqual(text.text, "Lesion")
        XCTAssertEqual(text.topLeft, .init(x: 34, y: 12))
        XCTAssertEqual(text.bottomRight, .init(x: 58, y: 20))
        XCTAssertEqual(text.anchor, .init(x: 30, y: 30))
        XCTAssertTrue(text.anchorIsVisible)

        let shutter = try XCTUnwrap(state.shutter)
        XCTAssertEqual(shutter.circle, .init(centerRow: 32, centerColumn: 32, radius: 28))
        XCTAssertEqual(shutter.presentationValue, 0)
        // The center is shown, the corners are masked, the edge of the circle is shown.
        XCTAssertFalse(shutter.masks(row: 31, column: 31))
        XCTAssertTrue(shutter.masks(row: 0, column: 0))
        XCTAssertTrue(shutter.masks(row: 63, column: 63))
        XCTAssertFalse(shutter.masks(row: 31, column: 59))
        XCTAssertTrue(shutter.masks(row: 31, column: 60))

        let area = try XCTUnwrap(state.area(for: image))
        XCTAssertEqual([area.left, area.top, area.right, area.bottom], [9, 9, 56, 56])
        XCTAssertEqual(area.sizeMode, "SCALE TO FIT")
        XCTAssertEqual(state.rotation, 90)
        XCTAssertFalse(state.isFlipped)
        let window = try XCTUnwrap(state.window(for: image))
        XCTAssertEqual(window.center, 50)
        XCTAssertEqual(window.width, 350)
        XCTAssertEqual(window.explanation, "Soft tissue")
        XCTAssertEqual(state.rescale?.intercept, -1024)
        XCTAssertEqual(state.presentationShape, "IDENTITY")
    }

    func testADeviantStateIsReadAsFarAsItGoes() throws {
        let state = try state("presentation-state-deviant")
        XCTAssertEqual(state.issues, [
            .imageNotReferenced(part: "GraphicAnnotationSequence", sopInstanceUID: "2.25.999"),
            .layerNotDefined("NOWHERE"),
            .graphicUnreadable(type: "POLYLINE", points: 1),
            .textWithoutPlace("Lost"),
            .shutterIncomplete("RECTANGULAR"),
            .rotation(45),
            .noPresentationLUT,
        ])
        // The annotation of the other image is not drawn on this one; the one for every image is.
        let annotations = state.annotations(for: image)
        XCTAssertEqual(annotations.count, 1)
        XCTAssertEqual(annotations[0].graphics.first?.points.last, .init(x: 90, y: 90))
        XCTAssertEqual(state.rotation, 0)
        XCTAssertTrue(state.isFlipped)
        XCTAssertNil(state.shutter?.rectangle)
    }

    func testAStateOfDCMTKIsRead() throws {
        let state = try state("presentation-state-dcmtk")
        XCTAssertEqual(state.issues, [])
        XCTAssertTrue(state.applies(to: image))
        let area = try XCTUnwrap(state.area(for: image))
        XCTAssertEqual([area.left, area.top, area.right, area.bottom], [1, 1, 64, 64])
        XCTAssertEqual(state.window(for: image)?.center, 40)
        XCTAssertEqual(state.window(for: image)?.width, 400)
        XCTAssertEqual(state.presentationShape, "IDENTITY")
        XCTAssertNil(state.rotation)
        XCTAssertNil(state.shutter)
    }

    func testAnImageIsNotAState() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "grayscale-rescale-window", withExtension: "dcm"))
        let file = try XCTUnwrap(DicomFile(forPath: url.path))
        XCTAssertNil(DICOMPresentationState(dataSet: try XCTUnwrap(file.dataset)))
    }

    func testAPolygonalAndARectangularShutter() {
        let rectangle = DICOMPresentationState.Shutter(rectangle: .init(left: 3, right: 6, upper: 2, lower: 4), circle: nil,
                                                       polygon: [], bitmapGroup: nil, presentationValue: nil)
        XCTAssertFalse(rectangle.masks(row: 1, column: 2))
        XCTAssertFalse(rectangle.masks(row: 3, column: 5))
        XCTAssertTrue(rectangle.masks(row: 0, column: 2))
        XCTAssertTrue(rectangle.masks(row: 1, column: 6))
        let triangle = DICOMPresentationState.Shutter(rectangle: nil, circle: nil,
                                                      polygon: [(1, 1), (1, 9), (9, 1)], bitmapGroup: nil, presentationValue: nil)
        XCTAssertFalse(triangle.masks(row: 1, column: 1))
        XCTAssertTrue(triangle.masks(row: 7, column: 7))
    }

    /// The shutter an image carries (PS3.3 C.7.6.11), and that of each frame of a multi-frame one (C.7.6.16.2.11).
    func testTheShutterOfAnImageAndOfItsFrames() throws {
        let image = DICOMDataSetBuilder()
        image.set("SOPClassUID", "1.2.840.10008.5.1.4.1.1.1.1")
        image.set("ShutterShape", ["CIRCULAR", "RECTANGULAR"])
        image.set("CenterOfCircularShutter", ["50", "60"])
        image.set("RadiusOfCircularShutter", "40")
        image.set("ShutterLeftVerticalEdge", "20")
        image.set("ShutterRightVerticalEdge", "100")
        image.set("ShutterUpperHorizontalEdge", "15")
        image.set("ShutterLowerHorizontalEdge", "90")
        image.set("ShutterPresentationValue", UInt16(65535), vr: .US)
        image.set("ShutterPresentationColorCIELabValue", words([65535, 32896, 32896]), vr: .US)
        let shutter = try XCTUnwrap(DICOMPresentationState.Shutter.ofImage(image.finish()))
        XCTAssertEqual(shutter.circle, .init(centerRow: 50, centerColumn: 60, radius: 40))
        XCTAssertEqual(shutter.rectangle, .init(left: 20, right: 100, upper: 15, lower: 90))
        XCTAssertEqual(shutter.presentationValue, 65535)
        XCTAssertEqual(shutter.color?.scaled, [65535, 32896, 32896])
        XCTAssertFalse(shutter.isEmpty)
        XCTAssertFalse(shutter.masks(row: 49, column: 59))
        XCTAssertTrue(shutter.masks(row: 49, column: 5))
        XCTAssertNil(DICOMPresentationState.Shutter.ofImage(DICOMDataSetBuilder().finish()))

        // A multi-frame image: the second frame has its own shutter, the first the shared one.
        let frames = DICOMDataSetBuilder()
        frames.set("NumberOfFrames", "2")
        frames.sequence("SharedFunctionalGroupsSequence", items: [{ shared in
            frames.sequence("FrameDisplayShutterSequence", in: shared, items: [{ item in
                frames.set("ShutterShape", "RECTANGULAR", in: item)
                frames.set("ShutterLeftVerticalEdge", "1", in: item)
                frames.set("ShutterRightVerticalEdge", "10", in: item)
                frames.set("ShutterUpperHorizontalEdge", "1", in: item)
                frames.set("ShutterLowerHorizontalEdge", "10", in: item)
            }])
        }])
        frames.sequence("PerFrameFunctionalGroupsSequence", items: [{ _ in }, { group in
            frames.sequence("FrameDisplayShutterSequence", in: group, items: [{ item in
                frames.set("ShutterShape", "CIRCULAR", in: item)
                frames.set("CenterOfCircularShutter", ["5", "5"], in: item)
                frames.set("RadiusOfCircularShutter", "3", in: item)
            }])
        }])
        let dataSet = frames.finish()
        XCTAssertEqual(DICOMPresentationState.Shutter.ofImage(dataSet, frame: 0)?.rectangle?.right, 10)
        XCTAssertEqual(DICOMPresentationState.Shutter.ofImage(dataSet, frame: 1)?.circle?.radius, 3)
        XCTAssertNil(DICOMPresentationState.Shutter.ofImage(dataSet, frame: 1)?.rectangle)
    }

    // MARK: Color, Pseudo-Color and Blending (PS3.3 A.33.2 to A.33.4)

    private func words(_ values: [UInt16]) -> Data {
        var data = Data()
        for value in values { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        return data
    }

    /// A state of a class, referencing an image of a series, with a Presentation LUT Shape.
    private func builder(sopClass: String, references: Bool = true) -> DICOMDataSetBuilder {
        let builder = DICOMDataSetBuilder()
        builder.set("SOPClassUID", sopClass)
        builder.set("SOPInstanceUID", "2.25.322")
        builder.set("Modality", "PR")
        builder.set("ContentLabel", "SYNTHETIC")
        builder.set("PresentationLUTShape", "IDENTITY")
        if references { series(builder, "2.25.322.1", image: image, in: nil) }
        return builder
    }

    private func series(_ builder: DICOMDataSetBuilder, _ uid: String, image: String, in parent: DataItem?) {
        builder.sequence("ReferencedSeriesSequence", in: parent, items: [{ (series: DataItem) in
            builder.set("SeriesInstanceUID", uid, in: series)
            builder.sequence("ReferencedImageSequence", in: series, items: [{ (reference: DataItem) in
                builder.set("ReferencedSOPClassUID", "1.2.840.10008.5.1.4.1.1.2", in: reference)
                builder.set("ReferencedSOPInstanceUID", image, in: reference)
            }])
        }])
    }

    /// A palette of 256 entries of 16 bits: red rises, green falls, blue stays at half.
    private func palette(_ builder: DICOMDataSetBuilder) {
        let entries: [(String, (Int) -> UInt16)] = [("Red", { UInt16($0) << 8 }), ("Green", { UInt16(255 - $0) << 8 }), ("Blue", { _ in 128 << 8 })]
        for (color, entry) in entries {
            builder.set("\(color)PaletteColorLookupTableDescriptor", words([256, 0, 16]), vr: .US)
            builder.set("\(color)PaletteColorLookupTableData", words((0..<256).map(entry)), vr: .OW)
        }
    }

    func testAPseudoColorStateGivesItsPalette() throws {
        let builder = builder(sopClass: DICOMPresentationState.Kind.pseudoColor.rawValue)
        palette(builder)
        let state = try XCTUnwrap(DICOMPresentationState(dataSet: builder.finish()))
        XCTAssertEqual(state.kind, .pseudoColor)
        XCTAssertEqual(state.issues, [])
        XCTAssertTrue(state.applies(to: image))
        let palette = try XCTUnwrap(state.palette)
        XCTAssertEqual(palette.red[0], 0)
        XCTAssertEqual(palette.red[200], 200)
        XCTAssertEqual(palette.green[200], 55)
        XCTAssertEqual(palette.blue[17], 128)
        XCTAssertNil(state.blending)

        // A well-known palette named by its UID alone.
        let named = self.builder(sopClass: DICOMPresentationState.Kind.pseudoColor.rawValue)
        named.set("PaletteColorLookupTableUID", DICOMColorPalette.WellKnown.hotIron.rawValue)
        XCTAssertEqual(try XCTUnwrap(DICOMPresentationState(dataSet: named.finish())).palette, DICOMColorPalette(.hotIron))

        // Without a palette, the state says so.
        let bare = try XCTUnwrap(DICOMPresentationState(dataSet: self.builder(sopClass: DICOMPresentationState.Kind.pseudoColor.rawValue).finish()))
        XCTAssertNil(bare.palette)
        XCTAssertEqual(bare.issues, [.noPalette])
    }

    func testAColorStateGivesItsICCProfile() throws {
        let builder = builder(sopClass: DICOMPresentationState.Kind.color.rawValue)
        let profile = Data((0..<128).map { UInt8($0) })
        builder.set("ICCProfile", profile, vr: .OB)
        let state = try XCTUnwrap(DICOMPresentationState(dataSet: builder.finish()))
        XCTAssertEqual(state.kind, .color)
        XCTAssertEqual(state.iccProfile, profile)
        XCTAssertNil(state.palette)
        XCTAssertEqual(state.issues, [])
    }

    func testABlendingStateGivesItsTwoSetsAndTheirOpacity() throws {
        let builder = builder(sopClass: DICOMPresentationState.Kind.blending.rawValue, references: false)
        palette(builder)
        builder.set("RelativeOpacity", "0.4")
        builder.sequence("BlendingSequence", items: [
            { (set: DataItem) in
                builder.set("BlendingPosition", "SUPERIMPOSED", in: set)
                builder.set("StudyInstanceUID", "2.25.322.9", in: set)
                self.series(builder, "2.25.322.2", image: "2.25.322.20", in: set)
            },
            { (set: DataItem) in
                builder.set("BlendingPosition", "UNDERLYING", in: set)
                builder.set("StudyInstanceUID", "2.25.322.9", in: set)
                self.series(builder, "2.25.322.1", image: self.image, in: set)
                builder.sequence("SoftcopyVOILUTSequence", in: set, items: [{ (voi: DataItem) in
                    builder.set("WindowCenter", "40", in: voi)
                    builder.set("WindowWidth", "400", in: voi)
                }])
            },
        ])
        let state = try XCTUnwrap(DICOMPresentationState(dataSet: builder.finish()))
        XCTAssertEqual(state.kind, .blending)
        XCTAssertEqual(state.issues, [])
        let blending = try XCTUnwrap(state.blending)
        XCTAssertEqual(blending.relativeOpacity, 0.4, accuracy: 1e-6)
        XCTAssertEqual(blending.underlying.seriesInstanceUIDs, ["2.25.322.1"])
        XCTAssertEqual(blending.underlying.window?.center, 40)
        XCTAssertEqual(blending.underlying.window?.width, 400)
        XCTAssertEqual(blending.superimposed.seriesInstanceUIDs, ["2.25.322.2"])
        XCTAssertEqual(blending.superimposed.references.map(\.sopInstanceUID), ["2.25.322.20"])
        XCTAssertNil(blending.superimposed.window)
        XCTAssertNotNil(state.palette)
        // The state applies to the images shown in gray: the underlying ones.
        XCTAssertTrue(state.applies(to: image))
        XCTAssertFalse(state.applies(to: "2.25.322.20"))

        // One set alone does not blend.
        let half = self.builder(sopClass: DICOMPresentationState.Kind.blending.rawValue, references: false)
        palette(half)
        half.set("RelativeOpacity", "0.4")
        half.sequence("BlendingSequence", items: [{ (set: DataItem) in
            half.set("BlendingPosition", "UNDERLYING", in: set)
            self.series(half, "2.25.322.1", image: self.image, in: set)
        }])
        let broken = try XCTUnwrap(DICOMPresentationState(dataSet: half.finish()))
        XCTAssertNil(broken.blending)
        XCTAssertTrue(broken.issues.contains(.blendingIncomplete))
    }

    func testAnotherClassSaysItsOwnContentIsNotRead() throws {
        // Grayscale Planar MPR Volumetric Presentation State, read in full by DICOMVolumetricPresentationState (#331);
        // XA/XRF Grayscale is read since #363, Advanced Blending since #332.
        let uid = "1.2.840.10008.5.1.4.1.1.11.6"
        let state = try XCTUnwrap(DICOMPresentationState(dataSet: builder(sopClass: uid).finish()))
        XCTAssertEqual(state.kind, .other)
        XCTAssertEqual(state.issues, [.otherSOPClass(uid)])
        XCTAssertTrue(state.applies(to: image))
        let xa = try XCTUnwrap(DICOMPresentationState(dataSet: builder(sopClass: "1.2.840.10008.5.1.4.1.1.11.5").finish()))
        XCTAssertEqual(xa.kind, .xaxrfGrayscale)
        XCTAssertEqual(xa.issues, [])
        XCTAssertNil(xa.mask)
    }

    // MARK: Advanced Blending (PS3.3 A.33.7, PS3.4 N.2.6)

    private typealias AB = DICOMPresentationState.AdvancedBlending
    private typealias RGB = DICOMPresentationState.RGB

    /// An Advanced Blending state of two inputs: a CT in gray through its window, a PET through a palette and a
    /// threshold, the PET over the CT at 30 %.
    private func advancedBlending(mode: String = "FOREGROUND", opacity: String? = "0.3") -> DICOMDataSetBuilder {
        let builder = DICOMDataSetBuilder()
        builder.set("SOPClassUID", DICOMPresentationState.advancedBlendingSOPClassUID)
        builder.set("SOPInstanceUID", "2.25.332")
        builder.set("Modality", "PR")
        builder.set("ContentLabel", "SYNTHETIC")
        builder.sequence("AdvancedBlendingSequence", items: [
            { (input: DataItem) in
                builder.set("BlendingInputNumber", UInt16(1), in: input)
                builder.set("StudyInstanceUID", "2.25.332.9", in: input)
                builder.set("SeriesInstanceUID", "2.25.332.2", in: input)
                builder.sequence("ThresholdSequence", in: input, items: [{ (threshold: DataItem) in
                    builder.set("ThresholdType", "GREATER_THAN", in: threshold)
                    builder.sequence("ThresholdValueSequence", in: threshold, items: [{ (value: DataItem) in
                        builder.set("ThresholdValue", withUnsafeBytes(of: (100.0).bitPattern.littleEndian) { Data($0) }, vr: .FD, in: value)
                    }])
                }])
                builder.sequence("PaletteColorLookupTableSequence", in: input, items: [{ (table: DataItem) in
                    for (color, entry) in [("Red", { (i: Int) in UInt16(i) << 8 }), ("Green", { (i: Int) in UInt16(255 - i) << 8 }), ("Blue", { (_: Int) in UInt16(128) << 8 })] {
                        builder.set("\(color)PaletteColorLookupTableDescriptor", self.words([256, 0, 16]), vr: .US, in: table)
                        builder.set("\(color)PaletteColorLookupTableData", self.words((0..<256).map(entry)), vr: .OW, in: table)
                    }
                }])
            },
            { (input: DataItem) in
                builder.set("BlendingInputNumber", UInt16(2), in: input)
                builder.set("StudyInstanceUID", "2.25.332.9", in: input)
                builder.set("SeriesInstanceUID", "2.25.332.1", in: input)
                builder.sequence("ReferencedImageSequence", in: input, items: [{ (reference: DataItem) in
                    builder.set("ReferencedSOPClassUID", "1.2.840.10008.5.1.4.1.1.2", in: reference)
                    builder.set("ReferencedSOPInstanceUID", self.image, in: reference)
                }])
                builder.sequence("SoftcopyVOILUTSequence", in: input, items: [{ (voi: DataItem) in
                    builder.set("WindowCenter", "40", in: voi)
                    builder.set("WindowWidth", "400", in: voi)
                }])
            },
        ])
        builder.set("PixelPresentation", "TRUE_COLOR")
        builder.sequence("BlendingDisplaySequence", items: [{ (step: DataItem) in
            builder.set("BlendingMode", mode, in: step)
            builder.sequence("BlendingDisplayInputSequence", in: step, items: [1, 2].map { number in
                { (item: DataItem) in builder.set("BlendingInputNumber", UInt16(number), in: item) }
            })
            if let opacity { builder.set("RelativeOpacity", opacity == "x" ? Data([1]) : withUnsafeBytes(of: Float(opacity)!.bitPattern.littleEndian) { Data($0) }, vr: .FL, in: step) }
        }])
        return builder
    }

    func testAnAdvancedBlendingStateGivesItsInputsAndSteps() throws {
        let state = try XCTUnwrap(DICOMPresentationState(dataSet: advancedBlending().finish()))
        XCTAssertEqual(state.kind, .advancedBlending)
        XCTAssertEqual(state.issues, [])
        let blending = try XCTUnwrap(state.advancedBlending)
        XCTAssertEqual(blending.inputs.map(\.seriesInstanceUID), ["2.25.332.2", "2.25.332.1"])
        let pet = blending.inputs[0], ct = blending.inputs[1]
        XCTAssertEqual(pet.thresholds, [try XCTUnwrap(AB.Threshold(kind: .greaterThan, values: [100]))])
        XCTAssertEqual(pet.palette?.red[200], 200)
        XCTAssertNil(pet.window)
        XCTAssertEqual(ct.window?.center, 40)
        XCTAssertNil(ct.palette)
        XCTAssertEqual(blending.steps.count, 1)
        XCTAssertEqual(blending.steps[0].mode, .foreground)
        XCTAssertEqual(try XCTUnwrap(blending.steps[0].relativeOpacity), 0.3, accuracy: 1e-6)
        // It applies to the image of the CT, and to every image of the PET series, named by none.
        XCTAssertTrue(state.applies(to: image))
        XCTAssertFalse(state.applies(to: "2.25.332.20"))
        XCTAssertTrue(state.applies(to: "2.25.332.20", seriesInstanceUID: "2.25.332.2"))
        XCTAssertFalse(state.applies(to: "2.25.332.20", seriesInstanceUID: "2.25.332.3"))

        // A pixel: the PET at 600 (over its threshold), the CT at 240 (the top of its window).
        let petRange = pet.range(minimum: 0, maximum: 1100), ctRange = ct.range(minimum: -1000, maximum: 3000)
        XCTAssertEqual(petRange.lowerBound, 100)
        XCTAssertEqual(petRange.upperBound, 1100)
        XCTAssertEqual(ctRange.lowerBound, -160, accuracy: 1e-9)
        let hot = try XCTUnwrap(pet.color(of: 600, range: petRange)), white = try XCTUnwrap(ct.color(of: 240, range: ctRange))
        XCTAssertEqual(hot, RGB(red: 128, green: 127, blue: 128))
        XCTAssertEqual(white, RGB(gray: 255))
        let shown = try XCTUnwrap(blending.blend([hot, white]))
        // Relative Opacity is FL: 0.3 to the precision of a float.
        XCTAssertEqual(shown.red, 0.3 * 128 + 0.7 * 255, accuracy: 1e-4)
        XCTAssertEqual(shown.green, 0.3 * 127 + 0.7 * 255, accuracy: 1e-4)
        // Under its threshold the PET is padding: the CT alone.
        XCTAssertNil(pet.color(of: 50, range: petRange))
        XCTAssertEqual(blending.blend([nil, white]), white)
        XCTAssertNil(blending.blend([nil, nil]))
    }

    func testTheBlendingOfPS34N26() throws {
        let red = RGB(red: 255, green: 0, blue: 0), blue = RGB(red: 0, green: 0, blue: 255), gray = RGB(gray: 90)
        // EQUAL: each input not padding weighs the same.
        let equal = try XCTUnwrap(AB.Step(mode: .equal, inputs: [1, 2, 3]))
        XCTAssertEqual(equal.blend([red, blue, gray]), RGB(red: 115, green: 30, blue: 115))
        XCTAssertEqual(equal.blend([red, nil, blue]), RGB(red: 127.5, green: 0, blue: 127.5))
        XCTAssertNil(equal.blend([nil, nil, nil]))
        // FOREGROUND needs two inputs and an opacity.
        XCTAssertNil(AB.Step(mode: .foreground, inputs: [1, 2]))
        XCTAssertNil(AB.Step(mode: .foreground, inputs: [1], relativeOpacity: 0.5))
        XCTAssertNil(AB.Step(mode: .foreground, inputs: [1, 2], relativeOpacity: 1.5))
        // Steps chained: 1 and 2 at equal weight make 4, laid over 3 at 25 %; the order of the Items does not matter.
        let inputs = (1...3).map { AB.Input(number: $0, studyInstanceUID: "2.25.1", seriesInstanceUID: "2.25.1.\($0)") }
        let last = try XCTUnwrap(AB.Step(mode: .foreground, inputs: [4, 3], relativeOpacity: 0.25))
        let first = try XCTUnwrap(AB.Step(mode: .equal, inputs: [1, 2], output: 4))
        let chained = try XCTUnwrap(AB(inputs: inputs, steps: [last, first]))
        XCTAssertEqual(chained.steps, [first, last])
        let shown = try XCTUnwrap(chained.blend([red, blue, gray]))
        XCTAssertEqual(shown.red, 0.25 * 127.5 + 0.75 * 90, accuracy: 1e-9)
        XCTAssertEqual(shown.green, 0.75 * 90, accuracy: 1e-9)
        // Not a single output: none, two, or a step that waits for itself.
        XCTAssertNil(AB(inputs: inputs, steps: [first]))
        XCTAssertNil(AB(inputs: inputs, steps: [last, try XCTUnwrap(AB.Step(mode: .equal, inputs: [1]))]))
        XCTAssertNil(AB(inputs: inputs, steps: [try XCTUnwrap(AB.Step(mode: .equal, inputs: [1, 5], output: 4)), last]))
        // Thresholds: a range, a pixel shown when any threshold shows it.
        let inside = try XCTUnwrap(AB.Threshold(kind: .rangeInclusive, values: [10, 20]))
        XCTAssertTrue(inside.shows(10)); XCTAssertTrue(inside.shows(20)); XCTAssertFalse(inside.shows(21))
        let outside = try XCTUnwrap(AB.Threshold(kind: .rangeExclusive, values: [10, 20]))
        XCTAssertFalse(outside.shows(10)); XCTAssertTrue(outside.shows(9))
        XCTAssertNil(AB.Threshold(kind: .rangeInclusive, values: [20, 10]))
        XCTAssertNil(AB.Threshold(kind: .lessThan, values: [1, 2]))
        let input = AB.Input(number: 1, studyInstanceUID: "", seriesInstanceUID: "",
                             thresholds: [try XCTUnwrap(AB.Threshold(kind: .lessThan, values: [0])), inside])
        XCTAssertTrue(input.shows(-5)); XCTAssertTrue(input.shows(15)); XCTAssertFalse(input.shows(5))
    }

    func testADeviantAdvancedBlendingStateSaysWhatIsWrong() throws {
        // An unknown mode: no step, so no output.
        let unknown = try XCTUnwrap(DICOMPresentationState(dataSet: advancedBlending(mode: "MAXIMUM").finish()))
        XCTAssertNil(unknown.advancedBlending)
        XCTAssertEqual(unknown.issues, [.blendingModeUnknown("MAXIMUM"), .blendingWithoutOutput])
        // FOREGROUND without its opacity.
        let bare = try XCTUnwrap(DICOMPresentationState(dataSet: advancedBlending(opacity: nil).finish()))
        XCTAssertEqual(bare.issues, [.blendingStepUnreadable(step: 1), .blendingWithoutOutput])
        // No input at all.
        let empty = DICOMDataSetBuilder()
        empty.set("SOPClassUID", DICOMPresentationState.advancedBlendingSOPClassUID)
        empty.set("Modality", "PR")
        XCTAssertEqual(try XCTUnwrap(DICOMPresentationState(dataSet: empty.finish())).issues, [.advancedBlendingWithoutInput])
        // A threshold without its values is left out, and said.
        let builder = advancedBlending()
        let state = try XCTUnwrap(DICOMPresentationState(dataSet: builder.finish()))
        XCTAssertEqual(state.issues, [])
        let lone = DICOMDataSetBuilder()
        lone.set("SOPClassUID", DICOMPresentationState.advancedBlendingSOPClassUID)
        lone.set("Modality", "PR")
        lone.sequence("AdvancedBlendingSequence", items: [{ (input: DataItem) in
            lone.set("BlendingInputNumber", UInt16(2), in: input)
            lone.set("SeriesInstanceUID", "2.25.332.1", in: input)
            lone.sequence("ThresholdSequence", in: input, items: [{ (threshold: DataItem) in lone.set("ThresholdType", "RANGE_INCL", in: threshold) }])
        }])
        lone.sequence("BlendingDisplaySequence", items: [{ (step: DataItem) in
            lone.set("BlendingMode", "EQUAL", in: step)
            lone.sequence("BlendingDisplayInputSequence", in: step, items: [{ (item: DataItem) in lone.set("BlendingInputNumber", UInt16(2), in: item) }])
        }])
        let deviant = try XCTUnwrap(DICOMPresentationState(dataSet: lone.finish()))
        XCTAssertEqual(deviant.issues, [.thresholdUnreadable(input: 2, type: "RANGE_INCL", values: 0), .blendingInputNumbers([2])])
        XCTAssertEqual(deviant.advancedBlending?.inputs.first?.thresholds, [])
    }

    func testAnAdvancedBlendingStateIsWrittenValidAndReadBack() throws {
        let study = DICOMDataSetBuilder()
        study.set("PatientName", "SYNTHETIC^BLENDING")
        study.set("PatientID", "332")
        study.set("StudyInstanceUID", "2.25.332.9")
        study.set("StudyDate", "20261205")
        study.set("StudyTime", "120000")
        study.set("StudyID", "1")
        let ct = (1...2).map { DICOMPresentationState.ImageReference(sopClassUID: "1.2.840.10008.5.1.4.1.1.2", sopInstanceUID: "2.25.332.1.\($0)", frames: []) }
        let pet = [DICOMPresentationState.ImageReference(sopClassUID: "1.2.840.10008.5.1.4.1.1.128", sopInstanceUID: "2.25.332.2.1", frames: [])]
        let blending = try XCTUnwrap(AB(inputs: [
            AB.Input(number: 1, studyInstanceUID: "2.25.332.9", seriesInstanceUID: "2.25.332.1", references: ct, window: (40, 400)),
            AB.Input(number: 2, studyInstanceUID: "2.25.332.9", seriesInstanceUID: "2.25.332.2", references: pet,
                     thresholds: [try XCTUnwrap(AB.Threshold(kind: .rangeInclusive, values: [1000, 20000]))], palette: DICOMColorPalette(.hotIron)),
            AB.Input(number: 3, studyInstanceUID: "2.25.332.8", seriesInstanceUID: "2.25.332.3", references: pet, palette: DICOMColorPalette(.pet)),
        ], steps: [
            try XCTUnwrap(AB.Step(mode: .equal, inputs: [2, 3], output: 4)),
            try XCTUnwrap(AB.Step(mode: .foreground, inputs: [4, 1], relativeOpacity: 0.5)),
        ]))
        let dataSet = DICOMPresentationState.advancedBlendingDataSet(blending, study: study.finish(), frameOfReferenceUID: "2.25.332.7",
                                                                     iccProfile: Data(repeating: 7, count: 132), label: "Fused PET", creator: "SYNTHETIC")
        let findings = DICOMIODValidator().validate(dataSet).findings
        XCTAssertTrue(findings.isEmpty, findings.map(\.description).joined(separator: "\n"))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("advanced-blending-\(UUID().uuidString).dcm")
        defer { try? FileManager.default.removeItem(at: url) }
        try dataSet.writePart10(to: url)
        let read = try XCTUnwrap(DICOMPresentationState(dataSet: XCTUnwrap(DicomFile(forPath: url.path)?.dataset)))
        XCTAssertEqual(read.kind, .advancedBlending)
        XCTAssertEqual(read.issues, [])
        XCTAssertEqual(read.label, "FUSED_PET")
        XCTAssertEqual(read.advancedBlending?.inputs.map(\.references), blending.inputs.map(\.references))
        XCTAssertEqual(read.advancedBlending?.inputs[1].palette?.red, DICOMColorPalette(.hotIron).red)
        XCTAssertEqual(read.advancedBlending?.inputs[1].palette?.source, .wellKnown(.hotIron))
        XCTAssertEqual(read.advancedBlending?.inputs[1].thresholds, blending.inputs[1].thresholds)
        XCTAssertEqual(read.advancedBlending?.inputs[0].window?.width, 400)
        XCTAssertEqual(read.advancedBlending?.steps, blending.steps)
        XCTAssertNotNil(read.iccProfile)
    }
}
