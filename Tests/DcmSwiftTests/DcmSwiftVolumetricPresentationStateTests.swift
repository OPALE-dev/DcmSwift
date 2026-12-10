import Foundation
import XCTest
@testable import DcmSwift

/// Volumetric Presentation States (PS3.3 A.80), written, validated against
/// their IOD, then read back.
final class DcmSwiftVolumetricPresentationStateTests: XCTestCase {
    private typealias VPS = DICOMVolumetricPresentationState
    private let ctClass = "1.2.840.10008.5.1.4.1.1.2"
    private let frame = "1.2.826.0.1.3680043.10.1078.331.1"
    private let series = "1.2.826.0.1.3680043.10.1078.331.2"

    /// A slice of the synthetic CT the states present: its patient and study.
    private func context() -> DataSet {
        let builder = DICOMDataSetBuilder()
        builder.set("SOPClassUID", ctClass)
        builder.set("SOPInstanceUID", "1.2.826.0.1.3680043.10.1078.331.3.1")
        builder.set("PatientName", "VOLUME^SYNTHETIC")
        builder.set("PatientID", "VPS-331")
        builder.set("PatientBirthDate", "")
        builder.set("PatientSex", "O")
        builder.set("StudyInstanceUID", "1.2.826.0.1.3680043.10.1078.331.4")
        builder.set("StudyDate", "20261205")
        builder.set("StudyTime", "101500")
        builder.set("ReferringPhysicianName", "")
        builder.set("StudyID", "331")
        builder.set("AccessionNumber", "")
        builder.set("SeriesInstanceUID", series)
        builder.set("FrameOfReferenceUID", frame)
        return builder.finish()
    }

    private var slices: [VPS.Reference] {
        (1...4).map { VPS.Reference(sopClassUID: ctClass, sopInstanceUID: "1.2.826.0.1.3680043.10.1078.331.3.\($0)") }
    }

    private func state(_ kind: VPS.Kind) -> VPS {
        let set = VPS.InputSet(uid: "1.2.826.0.1.3680043.10.1078.331.5", images: slices)
        var state = VPS(kind: kind, label: "VIEW", frameOfReferenceUID: frame, inputSets: [set],
                        inputs: [VPS.Input(inputSetUID: set.uid, window: VPS.Window(center: 40, width: 400))],
                        referencedSeries: [VPS.SeriesReference(seriesInstanceUID: series, instances: slices)])
        state.contentDescription = "Synthetic view"
        state.creator = "TESTS^DCMSWIFT"
        state.equipment = VPS.Equipment(manufacturer: "OPALE", modelName: "Tests", serialNumber: "0", softwareVersions: "1")
        return state
    }

    private func gradient() -> VPS.Classification {
        let ramp = (0..<256).map { UInt8($0) }
        return VPS.Classification(red: ramp, green: ramp.map { $0 / 2 }, blue: ramp.reversed(), alpha: ramp.map { $0 / 4 },
                                  transferDescription: "Bone")!
    }

    private func roundTrip(_ state: VPS, file: String) throws -> VPS {
        let dataSet = try state.dataSet(context: context(), seriesNumber: 900)
        // RGBA Transfer Function Description (0070,1A09) is written with every classification; PS3.3
        // lists it in the Render Display Module only, not in Table C.11.27-1 of the MPR states:
        // information since the Items of Sequences are looked into, not an error.
        let findings = DICOMIODValidator().validate(dataSet).findings
            .filter { !($0.severity == .information && $0.path == ["00701801", "00701A09"]) }
        XCTAssertTrue(findings.isEmpty, findings.map(\.description).joined(separator: "\n"))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(file)-\(UUID().uuidString).dcm")
        defer { try? FileManager.default.removeItem(at: url) }
        try dataSet.writePart10(to: url)
        let read = try XCTUnwrap(DicomFile(forPath: url.path))
        XCTAssertTrue(VPS.isVolumetricPresentationState(read.dataset))
        let back = try XCTUnwrap(VPS(dataSet: read.dataset))
        XCTAssertEqual(back.issues, [])
        XCTAssertEqual(read.dataset.string(forTag: "PatientID"), "VPS-331")
        XCTAssertEqual(read.dataset.string(forTag: "Modality"), "PR")
        return back
    }

    func testPlanarMPRGrayscaleRoundTrip() throws {
        var state = state(.planarMPR)
        state.mpr = VPS.MPRGeometry(topLeft: [-100, -80.5, 30], widthDirection: [1, 0, 0], heightDirection: [0, 0.6, -0.8],
                                    width: 200, height: 160, slabThickness: 10)
        state.inputs[0].renderingMethod = .average
        state.presentationShape = "INVERSE"
        state.animation = VPS.Animation(style: .inputSequence, rate: 10)
        state.inputs[0].sequencePosition = 1
        let back = try roundTrip(state, file: "mpr")
        XCTAssertEqual(back.kind, .planarMPR)
        XCTAssertEqual(back.mpr, state.mpr)
        XCTAssertEqual(back.mpr?.center ?? [], [0, -32.5, -34], accuracy: 1e-9)
        XCTAssertEqual(back.inputs, state.inputs)
        XCTAssertEqual(back.inputSets, state.inputSets)
        XCTAssertEqual(back.presentationShape, "INVERSE")
        XCTAssertEqual(back.pixelPresentation, "MONOCHROME")
        XCTAssertEqual(back.label, "VIEW")
        XCTAssertEqual(back.contentDescription, "Synthetic view")
        XCTAssertEqual(back.frameOfReferenceUID, frame)
        XCTAssertEqual(back.referencedSeries, state.referencedSeries)
        XCTAssertEqual(back.animation, state.animation)
        XCTAssertEqual(back.equipment, state.equipment)
        XCTAssertTrue(back.references(slices[2].sopInstanceUID))

        // A thin plane: no slab, no rendering method.
        state.mpr?.slabThickness = nil
        state.inputs[0].renderingMethod = nil
        let thin = try roundTrip(state, file: "mpr-thin")
        XCTAssertNil(thin.mpr?.slabThickness)
        XCTAssertNil(thin.inputs[0].renderingMethod)
    }

    func testVolumeRenderingRoundTrip() throws {
        var state = state(.volumeRendering)
        state.render = VPS.RenderGeometry(projection: .perspective, viewpoint: [0, -800, 0], lookAt: [0, 0, 0], up: [0, 0, 1],
                                          fieldOfView: [-150, 150, 150, -150, 600, 1000], renderingMethod: .volumeRendered,
                                          samplingStepSize: 0.5)
        state.shading = VPS.Shading(style: .doubleSided, ambient: 0.3, diffuse: 0.7, specular: 0.25, lightDirection: [0, 1, 0])
        state.streams = [VPS.VolumeStream(inputSetUID: state.inputSets[0].uid, classifications: [gradient()])]
        state.iccProfile = Data(repeating: 7, count: 128)
        state.colorSpace = "SRGB"
        state.croppings = [VPS.Cropping(number: 1, method: .boundingBox([-50, -60, -70, 50, 60, 70])),
                           VPS.Cropping(number: 2, method: .obliquePlanes([.init(plane: [0, -1, 0, -20], normal: [0, -1, 0])]))]
        state.globalCrop = true
        state.globalCroppingIndices = [1, 2]
        state.animation = VPS.Animation(style: .swivel, rate: 30, swivelRange: 90)
        let back = try roundTrip(state, file: "vr")
        XCTAssertEqual(back.kind, .volumeRendering)
        XCTAssertEqual(back.render, state.render)
        XCTAssertEqual(back.render?.forward ?? [], [0, 1, 0], accuracy: 1e-12)
        XCTAssertEqual(back.shading, state.shading)
        XCTAssertEqual(back.streams, state.streams)
        XCTAssertEqual(back.croppings, state.croppings)
        XCTAssertEqual(back.croppings(of: back.inputs[0]).count, 2)
        XCTAssertEqual(back.iccProfile, state.iccProfile)
        XCTAssertEqual(back.animation, state.animation)
        let classification = try XCTUnwrap(back.streams.first?.classifications.first)
        XCTAssertEqual(VPS.Classification.bytes(of: classification.alpha)?[200], 50)
        XCTAssertEqual(VPS.Classification.bytes(of: classification.blue)?[0], 255)
        XCTAssertEqual(classification.transferDescription, "Bone")
    }

    func testOtherClassesValidate() throws {
        // Compositing MPR: two inputs, classified and composited.
        var compositing = state(.compositingPlanarMPR)
        compositing.inputs.append(VPS.Input(number: 2, inputSetUID: compositing.inputSets[0].uid, window: VPS.Window(center: 300, width: 1500)))
        compositing.mpr = VPS.MPRGeometry(topLeft: [0, 0, 0], widthDirection: [1, 0, 0], heightDirection: [0, 1, 0], width: 100, height: 100)
        var second = gradient()
        second.inputs = [2]
        compositing.classifications = [gradient(), second]
        compositing.compositors = [[[UInt16](repeating: 128, count: 256), [UInt16](repeating: 127, count: 256)]]
        compositing.iccProfile = Data(repeating: 1, count: 16)
        let readCompositing = try roundTrip(compositing, file: "cmpr")
        XCTAssertEqual(readCompositing.classifications, compositing.classifications)
        XCTAssertEqual(readCompositing.compositors, compositing.compositors)

        // Segmented: the volume cropped by a segmentation.
        var segmented = state(.segmentedVolumeRendering)
        segmented.render = VPS.RenderGeometry(projection: .orthographic, viewpoint: [0, -500, 0], lookAt: [0, 0, 0], up: [0, 0, 1],
                                              fieldOfView: [-100, 100, 100, -100, 400, 600], renderingMethod: .maximum)
        segmented.streams = [VPS.VolumeStream(inputSetUID: segmented.inputSets[0].uid, classifications: [gradient()])]
        segmented.iccProfile = Data(repeating: 1, count: 16)
        let mask = VPS.Reference(sopClassUID: "1.2.840.10008.5.1.4.1.1.66.4", sopInstanceUID: "1.2.826.0.1.3680043.10.1078.331.6", segments: [1])
        segmented.croppings = [VPS.Cropping(number: 1, method: .includeSegmentation([mask]))]
        segmented.inputs[0].crop = true
        segmented.inputs[0].croppingIndices = [1]
        segmented.referencedSeries.append(VPS.SeriesReference(seriesInstanceUID: "1.2.826.0.1.3680043.10.1078.331.7", instances: [mask]))
        XCTAssertEqual(try roundTrip(segmented, file: "svr").croppings, segmented.croppings)

        // Multiple: two volumes, one compositor.
        var multiple = segmented
        multiple.kind = .multipleVolumeRendering
        multiple.croppings = []
        multiple.inputs[0].crop = false
        multiple.inputs[0].croppingIndices = []
        let other = VPS.InputSet(uid: "1.2.826.0.1.3680043.10.1078.331.8", images: [slices[0]])
        multiple.inputSets.append(other)
        multiple.inputs.append(VPS.Input(number: 2, inputSetUID: other.uid, window: VPS.Window(center: 0, width: 100)))
        multiple.streams.append(VPS.VolumeStream(inputSetUID: other.uid, classifications: [second]))
        multiple.compositors = compositing.compositors
        XCTAssertEqual(try roundTrip(multiple, file: "mvr").streams.count, 2)
    }

    func testTolerantReading() throws {
        var state = state(.volumeRendering)
        state.render = VPS.RenderGeometry(projection: .orthographic, viewpoint: [0, -500, 0], lookAt: [0, 0, 0], up: [0, 0, 1],
                                          fieldOfView: [-100, 100, 100, -100, 400, 600], renderingMethod: .maximum)
        state.streams = [VPS.VolumeStream(inputSetUID: state.inputSets[0].uid, classifications: [gradient()])]
        state.iccProfile = Data(repeating: 1, count: 16)
        let dataSet = try state.dataSet(context: context())
        _ = dataSet.set(value: "SPLAT", forTagName: "RenderingMethod")
        _ = dataSet.remove(elementForTagName: "ContentLabel")
        XCTAssertFalse(DICOMIODValidator().validate(dataSet).findings.isEmpty)
        let read = try XCTUnwrap(VPS(dataSet: dataSet))
        XCTAssertNil(read.render)
        XCTAssertTrue(read.issues.contains(.invalid("RenderingMethod", value: "SPLAT", in: "")))
        XCTAssertTrue(read.issues.contains(.missing("ContentLabel", in: "")))
        XCTAssertEqual(read.streams.count, 1)

        // A grayscale MPR with two inputs, one of an unknown set.
        var mpr = self.state(.planarMPR)
        mpr.mpr = VPS.MPRGeometry(topLeft: [0, 0, 0], widthDirection: [1, 0, 0], heightDirection: [0, 1, 0], width: 10, height: 10)
        let mprSet = try mpr.dataSet(context: context())
        let inputs = try XCTUnwrap(mprSet.element(forTagName: "VolumetricPresentationStateInputSequence") as? DataSequence)
        let copy = DataItem(withTag: DataTag(withGroup: "fffe", element: "e000"), parent: inputs)
        for element in inputs.items[0].elements { copy.elements.append(element) }
        inputs.items.append(copy)
        _ = mprSet.remove(elementForTagName: "MPRViewWidth")
        let readMPR = try XCTUnwrap(VPS(dataSet: mprSet))
        XCTAssertNil(readMPR.mpr)
        XCTAssertTrue(readMPR.issues.contains(.tooManyInputs(2)))
        XCTAssertTrue(readMPR.issues.contains(.missing("MPRViewWidth", in: "")))

        // Another object is not a volumetric state.
        XCTAssertNil(VPS(dataSet: context()))
    }

    func testWritingRefusesWhatTheIODRequires() {
        var state = state(.volumeRendering)
        XCTAssertThrowsError(try state.dataSet()) // no viewpoint
        state.render = VPS.RenderGeometry(projection: .orthographic, viewpoint: [0, -500, 0], lookAt: [0, 0, 0], up: [0, 0, 1],
                                          fieldOfView: [-100, 100, 100, -100, 400, 600], renderingMethod: .maximum)
        state.streams = [VPS.VolumeStream(inputSetUID: state.inputSets[0].uid, classifications: [gradient()])]
        XCTAssertThrowsError(try state.dataSet()) // no ICC Profile
        state.iccProfile = Data(repeating: 1, count: 16)
        XCTAssertNoThrow(try state.dataSet())
        state.inputs[0].crop = true
        state.inputs[0].croppingIndices = [4]
        XCTAssertThrowsError(try state.dataSet()) // cropping 4 undefined

        var mpr = self.state(.planarMPR)
        XCTAssertThrowsError(try mpr.dataSet()) // no plane
        mpr.mpr = VPS.MPRGeometry(topLeft: [0, 0, 0], widthDirection: [1, 0, 0], heightDirection: [0, 1, 0], width: 10, height: 10,
                                  slabThickness: 0)
        XCTAssertThrowsError(try mpr.dataSet()) // slab of no thickness
    }
}

private func XCTAssertEqual(_ a: [Double], _ b: [Double], accuracy: Double, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(a.count, b.count, file: file, line: line)
    for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: accuracy, file: file, line: line) }
}
