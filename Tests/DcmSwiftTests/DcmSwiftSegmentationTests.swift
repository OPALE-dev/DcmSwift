import Foundation
import XCTest
@testable import DcmSwift

/// Segmentations (PS3.3 A.51) and Parametric Maps (PS3.3 A.75).
final class DcmSwiftSegmentationTests: XCTestCase {
    /// Single-frame CT images of 3 × 3 pixels: 9 bits a frame, so packed
    /// frames cross byte boundaries.
    private func sources(_ count: Int) -> [DataSet] {
        (0..<count).map { index in
            let builder = DICOMDataSetBuilder()
            builder.set("SOPClassUID", "1.2.840.10008.5.1.4.1.1.2")
            builder.set("SOPInstanceUID", "1.2.826.0.1.3680043.10.2.\(index + 1)")
            builder.set("SeriesInstanceUID", "1.2.826.0.1.3680043.10.2")
            builder.set("StudyInstanceUID", "1.2.826.0.1.3680043.10.1")
            builder.set("FrameOfReferenceUID", "1.2.826.0.1.3680043.10.3")
            builder.set("PatientName", "Doe^Jane")
            builder.set("Rows", UInt16(3), vr: .US)
            builder.set("Columns", UInt16(3), vr: .US)
            builder.set("PixelSpacing", ["0.5", "0.5"])
            builder.set("ImageOrientationPatient", ["1", "0", "0", "0", "1", "0"])
            builder.set("ImagePositionPatient", ["0", "0", String(index * 2)])
            return builder.finish()
        }
    }

    func testBinaryRoundTrip() throws {
        let images = sources(3)
        let cross: [Bool] = [false, true, false, true, true, true, false, true, false]
        let corner: [Bool] = [true, false, false, false, false, false, false, false, true]
        let dataSet = try DICOMSegmentation.binary(
            sources: images,
            segments: [.init(label: "cross", category: DICOMCode("85756007", scheme: "SCT", meaning: "Tissue"),
                             type: DICOMCode("10200004", scheme: "SCT", meaning: "Liver"),
                             displayColor: DICOMCIELab(red: 1, green: 0.35, blue: 0.3)),
                       .init(label: "corner", category: DICOMCode("85756007", scheme: "SCT", meaning: "Tissue"),
                             type: DICOMCode("64033007", scheme: "SCT", meaning: "Kidney"))],
            masks: [[cross, nil, cross], [nil, corner, nil]])
        let findings = DICOMIODValidator().validate(dataSet).findings
        XCTAssertTrue(findings.isEmpty, findings.map(\.description).joined(separator: "\n"))

        let segmentation = try XCTUnwrap(DICOMSegmentation(dataSet: dataSet))
        XCTAssertEqual(segmentation.type, .binary)
        XCTAssertEqual(segmentation.segments.map(\.label), ["cross", "corner"])
        XCTAssertEqual(segmentation.segments.last?.type?.meaning, "Kidney")
        // The color given is the Recommended Display CIELab Value of its segment; none is written without one.
        let color = try XCTUnwrap(segmentation.segments.first?.displayCIELab).sRGB
        XCTAssertEqual(color.red, 1, accuracy: 0.002)
        XCTAssertEqual(color.green, 0.35, accuracy: 0.002)
        XCTAssertEqual(color.blue, 0.3, accuracy: 0.002)
        XCTAssertNil(segmentation.segments.last?.displayColor)
        XCTAssertEqual(segmentation.frames.map(\.segmentNumber), [1, 1, 2])
        XCTAssertEqual(segmentation.frames.map { $0.sourceImages.first?.sopInstanceUID },
                       ["1.2.826.0.1.3680043.10.2.1", "1.2.826.0.1.3680043.10.2.3", "1.2.826.0.1.3680043.10.2.2"])
        XCTAssertEqual(segmentation.frames.last?.position, [0, 0, 2])
        XCTAssertEqual(try segmentation.mask(frame: 0), cross.map { $0 ? 1 : 0 })
        XCTAssertEqual(try segmentation.mask(frame: 1), cross.map { $0 ? 1 : 0 })
        XCTAssertEqual(try segmentation.mask(frame: 2), corner.map { $0 ? 1 : 0 })

        XCTAssertThrowsError(try DICOMSegmentation.binary(sources: images, segments: [], masks: [[cross, cross, cross]]))
        XCTAssertThrowsError(try DICOMSegmentation.binary(
            sources: images, segments: [.init(label: "x", category: DICOMCode("1", scheme: "99", meaning: "x"),
                                              type: DICOMCode("1", scheme: "99", meaning: "x"))],
            masks: [[nil, nil, nil]]), "every mask absent")
    }

    func testSRGBToCIELabAndBack() {
        // White and black, and the red primary of sRGB under D50 (L* 54.29, a* 80.81, b* 69.89).
        XCTAssertEqual(DICOMCIELab(red: 1, green: 1, blue: 1).l, 100, accuracy: 0.01)
        XCTAssertEqual(DICOMCIELab(red: 1, green: 1, blue: 1).a, 0, accuracy: 0.05)
        XCTAssertEqual(DICOMCIELab(red: 0, green: 0, blue: 0).l, 0, accuracy: 0.01)
        let red = DICOMCIELab(red: 1, green: 0, blue: 0)
        XCTAssertEqual(red.l, 54.29, accuracy: 0.05)
        XCTAssertEqual(red.a, 80.81, accuracy: 0.1)
        XCTAssertEqual(red.b, 69.89, accuracy: 0.1)
        for (r, g, b) in [(0.2, 0.8, 0.4), (0.9, 0.1, 0.6), (0.5, 0.5, 0.5), (0.05, 0.3, 1)] {
            let back = DICOMCIELab(scaled: DICOMCIELab(red: r, green: g, blue: b).scaled)!.sRGB
            XCTAssertEqual(back.red, r, accuracy: 0.002)
            XCTAssertEqual(back.green, g, accuracy: 0.002)
            XCTAssertEqual(back.blue, b, accuracy: 0.002)
        }
    }

    func testTheCommonSegmentProperties() {
        XCTAssertEqual(Set(DICOMSegmentProperty.common.map(\.id)).count, DICOMSegmentProperty.common.count)
        XCTAssertEqual(DICOMSegmentProperty.common.first, .tissue)
        let lesion = DICOMSegmentProperty.common.first { $0.id == "lesion" }
        XCTAssertEqual(lesion?.category.value, "49755003")
        XCTAssertEqual(DICOMSegmentProperty.common(category: lesion?.category, type: lesion?.type)?.id, "lesion")
        XCTAssertNil(DICOMSegmentProperty.common(category: lesion?.category, type: DICOMCode("10200004", scheme: "SCT", meaning: "Liver")))
    }

    func testCIELabToSRGB() throws {
        // The D50 white of the PCS is sRGB white; black is black.
        let white = DICOMCIELab(l: 100, a: 0, b: 0).sRGB
        XCTAssertEqual(white.red, 1, accuracy: 0.002)
        XCTAssertEqual(white.green, 1, accuracy: 0.002)
        XCTAssertEqual(white.blue, 1, accuracy: 0.002)
        XCTAssertEqual(DICOMCIELab(l: 0, a: 0, b: 0).sRGB.red, 0, accuracy: 0.001)
        // sRGB red, green and blue in CIELab D50 (Bradford), as ICC tools give them.
        for (lab, rgb) in [((54.29, 80.81, 69.89), (1.0, 0.0, 0.0)), ((87.82, -79.29, 80.99), (0.0, 1.0, 0.0)),
                           ((29.57, 68.30, -112.03), (0.0, 0.0, 1.0))] {
            let color = DICOMCIELab(l: lab.0, a: lab.1, b: lab.2).sRGB
            XCTAssertEqual(color.red, rgb.0, accuracy: 0.01)
            XCTAssertEqual(color.green, rgb.1, accuracy: 0.01)
            XCTAssertEqual(color.blue, rgb.2, accuracy: 0.01)
        }
        // Scaled as stored, and back.
        let stored = try XCTUnwrap(DICOMCIELab(scaled: [65535, 32896, 32896]))
        XCTAssertEqual(stored.l, 100, accuracy: 0.001)
        XCTAssertEqual(stored.a, 0, accuracy: 0.01)
        XCTAssertEqual(stored.scaled, [65535, 32896, 32896])
        XCTAssertNil(DICOMCIELab(scaled: [1, 2]))
    }

    /// A map of frames 2 × 2 at the positions given, each frame worth 10 × its number, with a slope of 0.5.
    private func parametricMap(zs: [Double]) throws -> DICOMParametricMap {
        let builder = DICOMDataSetBuilder()
        builder.set("SOPClassUID", DICOMParametricMap.sopClassUID)
        builder.set("FrameOfReferenceUID", "1.2.3.4")
        builder.set("Rows", UInt16(2), vr: .US)
        builder.set("Columns", UInt16(2), vr: .US)
        builder.set("NumberOfFrames", String(zs.count))
        builder.sequence("SharedFunctionalGroupsSequence", items: [{ shared in
            builder.sequence("RealWorldValueMappingSequence", in: shared, items: [{ item in
                builder.set("RealWorldValueSlope", Data(withUnsafeBytes(of: (0.5).bitPattern.littleEndian) { Array($0) }), vr: .FD, in: item)
                builder.set("RealWorldValueIntercept", Data(withUnsafeBytes(of: (0.0).bitPattern.littleEndian) { Array($0) }), vr: .FD, in: item)
            }])
            builder.sequence("PixelMeasuresSequence", in: shared, items: [{ builder.set("PixelSpacing", ["2", "2"], in: $0) }])
            builder.sequence("PlaneOrientationSequence", in: shared, items: [{
                builder.set("ImageOrientationPatient", ["1", "0", "0", "0", "1", "0"], in: $0)
            }])
        }])
        builder.sequence("PerFrameFunctionalGroupsSequence", items: zs.map { z in
            { group in
                builder.sequence("PlanePositionSequence", in: group, items: [{
                    builder.set("ImagePositionPatient", ["0", "0", String(z)], in: $0)
                }])
            }
        })
        let floats: [Float] = zs.indices.flatMap { [Float](repeating: Float(10 * $0), count: 4) }
        builder.set("FloatPixelData", floats.withUnsafeBufferPointer { Data(buffer: $0) }, vr: .OF)
        return try XCTUnwrap(DICOMParametricMap(dataSet: builder.finish()))
    }

    /// What applies to a frame comes from its Per-Frame Item, else from the Shared one (PS3.3 C.7.6.16).
    func testFunctionalGroupsOfAFrameAndWhereTheyAreWritten() throws {
        let builder = DICOMDataSetBuilder()
        builder.set("NumberOfFrames", "2")
        builder.set("WindowCenter", "40")
        builder.sequence("SharedFunctionalGroupsSequence", items: [{ shared in
            builder.sequence("PixelMeasuresSequence", in: shared, items: [{ builder.set("PixelSpacing", ["2", "2"], in: $0) }])
            builder.sequence("PlanePositionSequence", in: shared, items: [{ builder.set("ImagePositionPatient", ["0", "0", "9"], in: $0) }])
        }])
        builder.sequence("PerFrameFunctionalGroupsSequence", items: [{ group in
            builder.sequence("PlanePositionSequence", in: group, items: [{ builder.set("ImagePositionPatient", ["0", "0", "1"], in: $0) }])
            builder.sequence("FrameContentSequence", in: group, items: [{
                builder.set("StackID", "1", in: $0)
                builder.set("FrameAcquisitionDateTime", "20260101100000", in: $0)
            }])
        }, { _ in }])
        let groups = DICOMFunctionalGroups(dataSet: builder.finish())
        XCTAssertTrue(groups.isPresent)
        XCTAssertEqual(groups.perFrameCount, 2)
        XCTAssertEqual(groups.macro("PlanePositionSequence", frame: 0)?.source, .perFrame)
        XCTAssertEqual(groups.numbers("ImagePositionPatient", in: "PlanePositionSequence", frame: 0)?.values, [0, 0, 1])
        XCTAssertEqual(groups.numbers("ImagePositionPatient", in: "PlanePositionSequence", frame: 1)?.values, [0, 0, 9])
        XCTAssertNil(groups.numbers("PixelSpacing", in: "PlanePositionSequence", frame: 0))
        // The second frame has no position of its own: the shared one applies.
        XCTAssertEqual(groups.macro("PlanePositionSequence", frame: 1)?.source, .shared)
        XCTAssertEqual(groups.macro("PixelMeasuresSequence", frame: 0)?.source, .shared)
        XCTAssertNil(groups.macro("FrameVOILUTSequence", frame: 0))
        XCTAssertNil(groups.macro("PlanePositionSequence", frame: 7)?.source == .perFrame ? 1 : nil)
        XCTAssertEqual(groups.source(of: "PixelSpacing", in: "PixelMeasuresSequence", frame: 1), .shared)
        XCTAssertEqual(groups.source(of: "WindowCenter", in: "FrameVOILUTSequence", frame: 0), .dataSet)
        XCTAssertNil(groups.source(of: "WindowWidth", in: "FrameVOILUTSequence", frame: 0))
        XCTAssertEqual(groups.frameContent(frame: 0)?.stackID, "1")
        XCTAssertEqual(groups.frameContent(frame: 0)?.acquisitionDateTime, "20260101100000")
        XCTAssertNil(groups.frameContent(frame: 1))
        XCTAssertFalse(DICOMFunctionalGroups(dataSet: DICOMDataSetBuilder().finish()).isPresent)
    }

    /// Frames by phase (PS3.3 C.7.6.17): 2 positions × 3 times, the time a dimension, written time by time.
    func testFramesByPhaseOfTheirDimensions() throws {
        func image(dimensions: Bool, temporal: Bool = true) -> DataSet {
            let builder = DICOMDataSetBuilder()
            builder.set("NumberOfFrames", "6")
            if dimensions {
                builder.sequence("DimensionIndexSequence", items: [("00209128", "00209111", "Time"), ("00200032", "00209113", nil)].map { pointer, group, label in
                    { item in
                        builder.set("DimensionIndexPointer", [DataTag(withGroup: String(pointer.prefix(4)), element: String(pointer.suffix(4)))], vr: .AT, in: item)
                        builder.set("FunctionalGroupPointer", [DataTag(withGroup: String(group.prefix(4)), element: String(group.suffix(4)))], vr: .AT, in: item)
                        if let label { builder.set("DimensionDescriptionLabel", label, in: item) }
                    }
                })
            }
            builder.sequence("PerFrameFunctionalGroupsSequence", items: (0..<6).map { frame in
                { group in
                    let time = frame / 2 + 1, position = frame % 2
                    builder.sequence("PlanePositionSequence", in: group, items: [{ builder.set("ImagePositionPatient", ["0", "0", String(position * 5)], in: $0) }])
                    builder.sequence("FrameContentSequence", in: group, items: [{ content in
                        if dimensions {
                            builder.set("DimensionIndexValues", Data([UInt32(time), UInt32(position + 1)].flatMap { value in
                                (0..<4).map { UInt8(truncatingIfNeeded: value >> UInt32($0 * 8)) } }), vr: .UL, in: content)
                        }
                        if temporal { builder.set("TemporalPositionIndex", Data([UInt8(time), 0, 0, 0]), vr: .UL, in: content) }
                    }])
                }
            })
            return builder.finish()
        }
        let groups = DICOMFunctionalGroups(dataSet: image(dimensions: true))
        XCTAssertEqual(groups.dimensions.map(\.pointer), ["00209128", "00200032"])
        XCTAssertEqual(groups.dimensions.map(\.isSpatial), [false, true])
        XCTAssertEqual(groups.dimensions.first?.label, "Time")
        XCTAssertEqual(groups.dimensions.first?.keyword, "TemporalPositionIndex")
        let phases = groups.phases(frames: 6)
        XCTAssertEqual(phases.map(\.values), [[1], [2], [3]])
        XCTAssertEqual(phases.map(\.frames), [[0, 1], [2, 3], [4, 5]])
        // Without dimensions: by Temporal Position Index.
        XCTAssertEqual(DICOMFunctionalGroups(dataSet: image(dimensions: false)).phases(frames: 6).map(\.frames), [[0, 1], [2, 3], [4, 5]])
        // Without anything to tell them apart: each position again makes another phase.
        let unindexed = DICOMFunctionalGroups(dataSet: image(dimensions: false, temporal: false)).phases(frames: 6)
        XCTAssertEqual(unindexed.map(\.frames), [[0, 1], [2, 3], [4, 5]])
        XCTAssertEqual(unindexed.map(\.values), [[1, 0, 1], [1, 0, 2], [1, 0, 3]])
    }

    func testParametricMapAsAVolumeInTheOrderOfItsPositions() throws {
        // Frames given out of order: 0 at z = 6, 1 at z = 0, 2 at z = 3.
        let map = try parametricMap(zs: [6, 0, 3])
        XCTAssertEqual(map.frameOfReferenceUID, "1.2.3.4")
        XCTAssertEqual(map.geometry(frame: 2)?.plane.position, [0, 0, 3])
        let volume = try map.volume()
        XCTAssertEqual([volume.columns, volume.rows, volume.depth], [2, 2, 3])
        XCTAssertEqual(volume.sliceSpacing, 3, accuracy: 1e-9)
        // Real-world values, slope applied: z = 0 is frame 1 (5), z = 3 frame 2 (10), z = 6 frame 0 (0).
        XCTAssertEqual((0..<3).map { volume.value(column: 0, row: 0, slice: $0) }, [5, 10, 0])
        XCTAssertEqual(try XCTUnwrap(volume.value(at: [1, 1, 1.5])), 7.5, accuracy: 1e-5)
        // One frame: a volume of one slice, read on its plane only.
        let single = try parametricMap(zs: [4]).volume()
        XCTAssertEqual(single.depth, 1)
        XCTAssertEqual(single.value(at: [2, 2, 4]), 0)
        XCTAssertNil(single.value(at: [2, 2, 5]))
        // Two frames at one position are not a stack.
        XCTAssertThrowsError(try parametricMap(zs: [0, 0, 3]).volume()) { XCTAssertTrue($0 is DICOMVolume.Refusal) }
    }

    func testParametricMap() throws {
        let builder = DICOMDataSetBuilder()
        builder.set("SOPClassUID", "1.2.840.10008.5.1.4.1.1.30")
        builder.set("Rows", UInt16(1), vr: .US)
        builder.set("Columns", UInt16(2), vr: .US)
        builder.set("NumberOfFrames", "2")
        builder.sequence("SharedFunctionalGroupsSequence", items: [{ shared in
            builder.sequence("RealWorldValueMappingSequence", in: shared, items: [{ item in
                builder.set("LUTLabel", "ADC", in: item)
                builder.set("RealWorldValueSlope", Data(withUnsafeBytes(of: (2.0).bitPattern.littleEndian) { Array($0) }),
                            vr: .FD, in: item)
                builder.set("RealWorldValueIntercept", Data(withUnsafeBytes(of: (0.5).bitPattern.littleEndian) { Array($0) }),
                            vr: .FD, in: item)
                builder.code("MeasurementUnitsCodeSequence", DICOMCode("mm2/s", scheme: "UCUM", meaning: "mm2/s"), in: item)
            }])
        }])
        let floats: [Float] = [1, -2.5, 3.25, 1e-3]
        builder.set("FloatPixelData", floats.withUnsafeBufferPointer { Data(buffer: $0) }, vr: .OF)
        let map = try XCTUnwrap(DICOMParametricMap(dataSet: builder.finish()))
        XCTAssertEqual(map.mapping(frame: 0)?.label, "ADC")
        XCTAssertEqual(map.mapping(frame: 1)?.units?.value, "mm2/s")
        XCTAssertEqual(try map.values(frame: 0), [2.5, -4.5])
        XCTAssertEqual(try map.values(frame: 1).first, 7)
        XCTAssertEqual(try map.values(frame: 1).last ?? 0, 0.502, accuracy: 1e-6)
    }

    // MARK: Making FRACTIONAL and LABELMAP Segmentations and Parametric Maps (#393)

    private static let tissue = DICOMCode("85756007", scheme: "SCT", meaning: "Tissue")

    /// Written to a file and read again, as a receiver would; also kept in
    /// DCMSWIFT_SEG_EXPORT when it is set, for Scripts/crosscheck/seg_made_highdicom.py.
    private func writtenAndRead(_ dataSet: DataSet, name: String) throws -> DataSet {
        dataSet.transferSyntax = TransferSyntax(TransferSyntax.explicitVRLittleEndian)
        dataSet.hasPreamble = true
        let folder = ProcessInfo.processInfo.environment["DCMSWIFT_SEG_EXPORT"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("dcmswift-made-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name + ".dcm")
        XCTAssertTrue(try DicomOutputStream(url: url).write(dataset: dataSet))
        let read = try XCTUnwrap(DicomFile(forPath: url.path)?.dataset)
        if ProcessInfo.processInfo.environment["DCMSWIFT_SEG_EXPORT"] == nil { try? FileManager.default.removeItem(at: folder) }
        return read
    }

    private func assertConforms(_ dataSet: DataSet, file: StaticString = #filePath, line: UInt = #line) {
        let findings = DICOMIODValidator().validate(dataSet).findings
        XCTAssertTrue(findings.isEmpty, findings.map(\.description).joined(separator: "\n"), file: file, line: line)
    }

    func testFractionalRoundTrip() throws {
        let images = sources(3)
        let ramp: [Float] = (0..<9).map { Float($0) / 8 }
        let half = [Float](repeating: 0.5, count: 9)
        let made = try DICOMSegmentation.fractional(
            sources: images,
            segments: [.init(label: "ramp", category: Self.tissue, type: DICOMCode("10200004", scheme: "SCT", meaning: "Liver"),
                             algorithmType: "AUTOMATIC", algorithmName: "Ramp"),
                       .init(label: "half", category: Self.tissue, type: DICOMCode("64033007", scheme: "SCT", meaning: "Kidney"))],
            values: [[ramp, nil, ramp], [nil, half, nil]], fractionalType: .occupancy, maximumFractionalValue: 200)
        assertConforms(made)
        let dataSet = try writtenAndRead(made, name: "fractional")
        assertConforms(dataSet)
        let segmentation = try XCTUnwrap(DICOMSegmentation(dataSet: dataSet))
        XCTAssertEqual(segmentation.type, .fractional)
        XCTAssertEqual(segmentation.fractionalType, "OCCUPANCY")
        XCTAssertEqual(segmentation.maximumFractionalValue, 200)
        XCTAssertEqual(segmentation.segments.first?.algorithmName, "Ramp")
        XCTAssertEqual(segmentation.frames.map(\.segmentNumber), [1, 1, 2])
        XCTAssertEqual(segmentation.frames.last?.position, [0, 0, 2])
        XCTAssertEqual(try segmentation.mask(frame: 0), ramp.map { Int((Double($0) * 200).rounded()) })
        XCTAssertEqual(try segmentation.mask(frame: 2), [Int](repeating: 100, count: 9))
        XCTAssertEqual(dataSet.element(forTagName: "BitsAllocated")?.decodedNumbers.first, 8)

        // What the IOD requires and is missing is refused, with its reason.
        let liver = DICOMSegmentation.SegmentDescription(label: "x", category: Self.tissue, type: Self.tissue)
        XCTAssertThrowsError(try DICOMSegmentation.fractional(sources: images, segments: [liver], values: [[[Float](repeating: 1.5, count: 9), nil, nil]]))
        XCTAssertThrowsError(try DICOMSegmentation.fractional(sources: images, segments: [liver], values: [[half, nil, nil]],
                                                               maximumFractionalValue: 256))
        XCTAssertThrowsError(try DICOMSegmentation.fractional(
            sources: images, segments: [.init(label: "x", category: Self.tissue, type: Self.tissue, algorithmType: "AUTOMATIC")],
            values: [[half, nil, nil]])) { XCTAssertTrue(String(describing: $0).contains("Segment Algorithm Name")) }
        XCTAssertThrowsError(try DICOMSegmentation.fractional(sources: images, segments: [liver], values: [[[0.5], nil, nil]]))
    }

    func testLabelMapRoundTrip() throws {
        let images = sources(3)
        let labels = [[0, 1, 0, 1, 1, 1, 0, 1, 0], [2, 0, 0, 0, 0, 0, 0, 0, 2], [0, 0, 0, 0, 0, 0, 0, 0, 0]]
        let segments: [DICOMSegmentation.SegmentDescription] = [
            .init(label: "cross", category: Self.tissue, type: DICOMCode("10200004", scheme: "SCT", meaning: "Liver"),
                  displayColor: DICOMCIELab(red: 1, green: 0, blue: 0)),
            .init(label: "corner", category: Self.tissue, type: DICOMCode("64033007", scheme: "SCT", meaning: "Kidney"),
                  displayColor: DICOMCIELab(red: 0, green: 0, blue: 1))]
        let made = try DICOMSegmentation.labelMap(sources: images, segments: segments, labels: labels)
        assertConforms(made)
        let dataSet = try writtenAndRead(made, name: "labelmap")
        assertConforms(dataSet)
        XCTAssertEqual(dataSet.string(forTag: "SOPClassUID"), DICOMSegmentation.labelMapSOPClassUID)
        let segmentation = try XCTUnwrap(DICOMSegmentation(dataSet: dataSet))
        XCTAssertEqual(segmentation.type, .labelMap)
        XCTAssertEqual(segmentation.segments.map(\.label), ["cross", "corner"])
        // One frame per source image, in its order, each with all its labels.
        XCTAssertEqual(segmentation.frames.count, 3)
        XCTAssertEqual(segmentation.frames.map(\.segmentNumber), [nil, nil, nil])
        XCTAssertEqual(segmentation.frames.map { $0.sourceImages.first?.sopInstanceUID }, images.map { $0.string(forTag: "SOPInstanceUID") })
        XCTAssertEqual(try (0..<3).map { try segmentation.mask(frame: $0) }, labels)
        XCTAssertEqual(dataSet.string(forTag: "SegmentsOverlap"), "NO")

        // Colored by a palette: entry 0 black, then each segment in its color.
        let profile = Data((0..<128).map { UInt8($0) })
        let colored = try DICOMSegmentation.labelMap(sources: images, segments: segments, labels: labels, palette: .init(iccProfile: profile))
        assertConforms(colored)
        let read = try writtenAndRead(colored, name: "labelmap-palette")
        assertConforms(read)
        XCTAssertEqual(read.string(forTag: "PhotometricInterpretation"), "PALETTE COLOR")
        let palette = try XCTUnwrap(DICOMColorPalette(supplementalIn: read))
        XCTAssertEqual(palette.red.prefix(3).map { Int($0) }, [0, 255, 0])
        XCTAssertEqual(palette.blue.prefix(3).map { Int($0) }, [0, 0, 255])
        XCTAssertEqual(try XCTUnwrap(DICOMSegmentation(dataSet: read)).mask(frame: 1), labels[1])

        // More than 255 segments: on 16 bits.
        let many = (1...300).map { DICOMSegmentation.SegmentDescription(label: "s\($0)", category: Self.tissue, type: Self.tissue) }
        let wide = try DICOMSegmentation.labelMap(sources: images, segments: many,
                                                  labels: [[0, 1, 2, 255, 256, 299, 300, 0, 0], labels[1], labels[2]])
        assertConforms(wide)
        let wideRead = try writtenAndRead(wide, name: "labelmap-16")
        XCTAssertEqual(wideRead.element(forTagName: "BitsAllocated")?.decodedNumbers.first, 16)
        XCTAssertEqual(try XCTUnwrap(DICOMSegmentation(dataSet: wideRead)).mask(frame: 0), [0, 1, 2, 255, 256, 299, 300, 0, 0])

        XCTAssertThrowsError(try DICOMSegmentation.labelMap(sources: images, segments: segments, labels: [labels[0], labels[1], [3, 0, 0, 0, 0, 0, 0, 0, 0]]))
        XCTAssertThrowsError(try DICOMSegmentation.labelMap(sources: images, segments: segments, labels: [labels[0]]))
        XCTAssertThrowsError(try DICOMSegmentation.labelMap(
            sources: images, segments: [.init(label: "x", category: Self.tissue, type: Self.tissue)], labels: labels.map { $0.map { min($0, 1) } },
            palette: .init(iccProfile: profile))) { XCTAssertTrue(String(describing: $0).contains("display color")) }
    }

    /// PET-like sources of 3 × 3 pixels with a Modality.
    private func petSources(_ count: Int) -> [DataSet] {
        sources(count).map { source in
            _ = source.set(value: "PT", forTagName: "Modality")
            _ = source.set(value: "1.2.840.10008.5.1.4.1.1.128", forTagName: "SOPClassUID")
            return source
        }
    }

    func testParametricMapFloatRoundTrip() throws {
        let images = petSources(3)
        // Typed step by step: the one-line expression exceeds the type checker's time on CI runners.
        let values: [[Double]] = (0..<3).map { (slice: Int) -> [Double] in
            let base = Double(slice) * 10 - 1
            return (0..<9).map { (index: Int) -> Double in base + Double(index) * 0.25 }
        }
        for (encoding, name) in [(DICOMParametricMap.Encoding.float, "map-float"), (.double, "map-double")] {
            let made = try DICOMParametricMap.make(sources: images, values: values, quantity: .suvBodyWeight,
                                                   derivation: DICOMCode("113053", scheme: "DCM", meaning: "Pixel by pixel multiplication"),
                                                   encoding: encoding, contentLabel: "SUV", contentDescription: "SUVbw")
            assertConforms(made)
            let dataSet = try writtenAndRead(made, name: name)
            assertConforms(dataSet)
            let map = try XCTUnwrap(DICOMParametricMap(dataSet: dataSet))
            XCTAssertEqual(map.frameCount, 3)
            XCTAssertEqual(map.mapping(frame: 2)?.label, "SUVbw")
            XCTAssertEqual(map.mapping(frame: 0)?.units?.value, "g/ml{SUVbw}")
            for frame in 0..<3 {
                XCTAssertEqual(try map.values(frame: frame), values[frame])
            }
            XCTAssertEqual(dataSet.string(forTag: "Modality"), "PT")
            XCTAssertEqual(map.frameOfReferenceUID, "1.2.826.0.1.3680043.10.3")
            let volume = try map.volume()
            XCTAssertEqual(volume.depth, 3)
            XCTAssertEqual(Double(volume.value(column: 2, row: 0, slice: 1)), values[1][2], accuracy: 1e-6)
        }
    }

    func testParametricMapIntegerRoundTrip() throws {
        let images = petSources(2)
        let values: [[Double]] = [(0..<9).map { Double($0) * 0.5 }, (0..<9).map { 2 - Double($0) * 0.125 }]
        let made = try DICOMParametricMap.make(
            sources: images, values: values,
            quantity: .init(label: "BQML", explanation: "Activity concentration", units: DICOMCode("Bq/ml", scheme: "UCUM", meaning: "Becquerels/milliliter")),
            derivation: DICOMCode("113085", scheme: "DCM", meaning: "Spatial resampling"), encoding: .integer)
        assertConforms(made)
        let dataSet = try writtenAndRead(made, name: "map-integer")
        assertConforms(dataSet)
        XCTAssertNil(dataSet.element(forTagName: "FloatPixelData"))
        let map = try XCTUnwrap(DICOMParametricMap(dataSet: dataSet))
        let step = (4 - -0.0) / 65535
        for frame in 0..<2 {
            for (value, expected) in zip(try map.values(frame: frame), values[frame]) { XCTAssertEqual(value, expected, accuracy: step) }
        }

        // What the IOD requires and is missing is refused, with its reason.
        let derivation = DICOMCode("113053", scheme: "DCM", meaning: "Pixel by pixel multiplication")
        let unplaced = petSources(2)
        _ = unplaced[1].remove(dataElement: try XCTUnwrap(unplaced[1].element(forTagName: "ImagePositionPatient")))
        XCTAssertThrowsError(try DICOMParametricMap.make(sources: unplaced, values: values, quantity: .suvBodyWeight, derivation: derivation)) {
            XCTAssertTrue(String(describing: $0).contains("ImagePositionPatient"))
        }
        let unreferenced = petSources(2)
        _ = unreferenced[0].remove(dataElement: try XCTUnwrap(unreferenced[0].element(forTagName: "FrameOfReferenceUID")))
        XCTAssertThrowsError(try DICOMParametricMap.make(sources: unreferenced, values: values, quantity: .suvBodyWeight, derivation: derivation)) {
            XCTAssertTrue(String(describing: $0).contains("Frame of Reference"))
        }
        XCTAssertThrowsError(try DICOMParametricMap.make(sources: images, values: [values[0], [.nan] + values[1].dropFirst()],
                                                         quantity: .suvBodyWeight, derivation: derivation))
        XCTAssertThrowsError(try DICOMParametricMap.make(sources: images, values: [values[0]], quantity: .suvBodyWeight, derivation: derivation))
    }
}
