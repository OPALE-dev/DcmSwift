import Foundation
import XCTest
@testable import DcmSwift

/// RT Structure Set, Dose, and Plan (PS3.3 A.18 to A.20).
final class DcmSwiftRTTests: XCTestCase {
    /// Builds Data Elements and Sequences in a data set.
    private struct Builder {
        let dataSet = DataSet()

        func element(_ name: String, _ value: Any, vr: VR.VR? = nil, in item: DataItem? = nil) {
            guard let element = DataElement(withTagName: name, dataset: dataSet, parent: item) else {
                XCTFail("unknown attribute \(name)")
                return
            }
            if let vr { element.vr = vr }
            if let data = value as? Data {
                element.data = data
                element.length = data.count
            } else {
                XCTAssertTrue(element.setValue(value), name)
            }
            if let item { item.elements.append(element) } else { dataSet.add(element: element) }
        }

        /// A Sequence with one Item per closure.
        func sequence(_ name: String, in parent: DataItem? = nil, items: [(DataItem) -> Void]) {
            let sequence = DataSequence(withTag: DicomSpec.shared.dataTag(forName: name)!, parent: parent)
            sequence.vr = .SQ
            sequence.length = -1
            for fill in items {
                let item = DataItem(withTag: DataTag(withGroup: "fffe", element: "e000"), parent: sequence)
                item.length = -1
                sequence.items.append(item)
                fill(item)
            }
            if let parent { parent.elements.append(sequence) } else { dataSet.add(element: sequence) }
        }
    }

    func testStructureSet() throws {
        let builder = Builder()
        builder.element("SOPClassUID", "1.2.840.10008.5.1.4.1.1.481.3")
        builder.element("StructureSetLabel", "Plan")
        builder.sequence("StructureSetROISequence", items: [
            { item in
                builder.element("ROINumber", "1", in: item)
                builder.element("ROIName", "PTV", in: item)
                builder.element("ROIGenerationAlgorithm", "MANUAL", in: item)
            },
        ])
        builder.sequence("ROIContourSequence", items: [
            { item in
                builder.element("ReferencedROINumber", "1", in: item)
                builder.element("ROIDisplayColor", "255\\0\\128", in: item)
                builder.sequence("ContourSequence", in: item, items: [
                    { contour in
                        builder.element("ContourGeometricType", "CLOSED_PLANAR", in: contour)
                        builder.element("NumberOfContourPoints", "3", in: contour)
                        builder.element("ContourData", "0\\0\\5\\10\\0\\5\\0\\10\\5", in: contour)
                    },
                ])
            },
        ])
        builder.sequence("RTROIObservationsSequence", items: [
            { item in
                builder.element("ObservationNumber", "1", in: item)
                builder.element("ReferencedROINumber", "1", in: item)
                builder.element("RTROIInterpretedType", "PTV", in: item)
            },
        ])
        let structures = try XCTUnwrap(DICOMRTStructureSet(dataSet: builder.dataSet))
        XCTAssertEqual(structures.label, "Plan")
        let roi = try XCTUnwrap(structures.rois.first)
        XCTAssertEqual(roi.name, "PTV")
        XCTAssertEqual(roi.interpretedType, "PTV")
        XCTAssertEqual(roi.color.map { [$0.red, $0.green, $0.blue] }, [255, 0, 128])
        XCTAssertEqual(roi.contours.first?.geometricType, "CLOSED_PLANAR")
        XCTAssertEqual(roi.contours.first?.points.map { [$0.x, $0.y, $0.z] }, [[0, 0, 5], [10, 0, 5], [0, 10, 5]])
        XCTAssertNil(DICOMRTDose(dataSet: builder.dataSet))
    }

    func testDoseAndDVH() throws {
        let builder = Builder()
        builder.element("SOPClassUID", "1.2.840.10008.5.1.4.1.1.481.2")
        builder.element("DoseUnits", "GY")
        builder.element("DoseType", "PHYSICAL")
        builder.element("DoseSummationType", "PLAN")
        builder.element("DoseGridScaling", "0.001")
        builder.element("SamplesPerPixel", Data([1, 0]), vr: .US)
        builder.element("PhotometricInterpretation", "MONOCHROME2")
        builder.element("Rows", Data([1, 0]), vr: .US)
        builder.element("Columns", Data([2, 0]), vr: .US)
        builder.element("NumberOfFrames", "2")
        builder.element("BitsAllocated", Data([32, 0]), vr: .US)
        builder.element("BitsStored", Data([32, 0]), vr: .US)
        builder.element("HighBit", Data([31, 0]), vr: .US)
        builder.element("PixelRepresentation", Data([0, 0]), vr: .US)
        builder.element("GridFrameOffsetVector", "0\\2.5")
        let values: [UInt32] = [1000, 2000, 3000, 40000]
        builder.element("PixelData", values.withUnsafeBufferPointer { Data(buffer: $0) }, vr: .OW)
        builder.sequence("DVHSequence", items: [
            { item in
                builder.sequence("DVHReferencedROISequence", in: item, items: [
                    { reference in builder.element("ReferencedROINumber", "1", in: reference) },
                ])
                builder.element("DVHType", "CUMULATIVE", in: item)
                builder.element("DoseUnits", "GY", in: item)
                builder.element("DVHVolumeUnits", "CM3", in: item)
                builder.element("DVHDoseScaling", "0.5", in: item)
                builder.element("DVHNumberOfBins", "2", in: item)
                builder.element("DVHData", "2\\100\\2\\40", in: item)
            },
        ])
        let dose = try XCTUnwrap(DICOMRTDose(dataSet: builder.dataSet))
        XCTAssertEqual(dose.units, "GY")
        XCTAssertEqual([dose.rows, dose.columns, dose.frames], [1, 2, 2])
        XCTAssertEqual(dose.frameOffsets, [0, 2.5])
        XCTAssertEqual(try dose.dose(frame: 0), [1, 2])
        XCTAssertEqual(try dose.dose(frame: 1), [3, 40])
        XCTAssertEqual(try dose.maximumDose(), 40)
        let dvh = try XCTUnwrap(dose.dvhs.first)
        XCTAssertEqual(dvh.roiNumbers, [1])
        XCTAssertEqual(dvh.bins.map { [$0.width, $0.volume] }, [[1, 100], [1, 40]])
    }

    /// A grid of 2 × 3 voxels of 2 mm (rows of 2 mm too) on 2 frames 4 mm apart, from (10, 20, 30).
    private func doseGrid(offsets: String, orientation: String = "1\\0\\0\\0\\1\\0", frames: Int = 2) throws -> DICOMRTDoseGrid {
        let builder = Builder()
        builder.element("SOPClassUID", "1.2.840.10008.5.1.4.1.1.481.2")
        builder.element("DoseUnits", "GY")
        builder.element("DoseGridScaling", "0.5")
        builder.element("SamplesPerPixel", Data([1, 0]), vr: .US)
        builder.element("PhotometricInterpretation", "MONOCHROME2")
        builder.element("Rows", Data([2, 0]), vr: .US)
        builder.element("Columns", Data([3, 0]), vr: .US)
        builder.element("NumberOfFrames", String(frames))
        builder.element("BitsAllocated", Data([16, 0]), vr: .US)
        builder.element("BitsStored", Data([16, 0]), vr: .US)
        builder.element("HighBit", Data([15, 0]), vr: .US)
        builder.element("PixelRepresentation", Data([0, 0]), vr: .US)
        builder.element("ImagePositionPatient", "10\\20\\30")
        builder.element("ImageOrientationPatient", orientation)
        builder.element("PixelSpacing", "2\\2")
        builder.element("GridFrameOffsetVector", offsets)
        // Frame 0: 0 2 4 / 6 8 10; frame 1: the same plus 20.
        // A third frame, when asked: the same plus 60.
        let values: [UInt16] = (0..<frames).flatMap { frame in [0, 4, 8, 12, 16, 20].map { UInt16($0 + [0, 40, 120][frame]) } }
        builder.element("PixelData", values.withUnsafeBufferPointer { Data(buffer: $0) }, vr: .OW)
        return try XCTUnwrap(DICOMRTDose(dataSet: builder.dataSet)).grid()
    }

    func testTheDoseUnderAnROIOnTheVoxelsOfTheGrid() throws {
        let grid = try doseGrid(offsets: "0\\4")
        XCTAssertEqual(grid.geometry(frame: 1)?.plane.position, [10, 20, 34])
        XCTAssertNil(grid.geometry(frame: 2))
        // The two voxels on the right of the first row, on both frames: 2 and 4 Gy, then 22 and 24.
        func contour(_ z: Double) -> DICOMRTStructureSet.Contour {
            .init(geometricType: "CLOSED_PLANAR", points: [(11, 19, z), (15, 19, z), (15, 21, z), (11, 21, z)], referencedSOPInstanceUIDs: [])
        }
        let roi = DICOMRTStructureSet.ROI(number: 1, name: "PTV", description: nil, frameOfReferenceUID: nil, generationAlgorithm: nil,
                                          color: nil, interpretedType: nil, contours: [contour(30), contour(34)])
        let region = try roi.region(on: grid)
        XCTAssertEqual(region.voxelCount, 4)
        // Four voxels of 2 × 2 × 4 mm.
        XCTAssertEqual(region.volume, 0.064, accuracy: 1e-12)
        let statistics = grid.statistics(in: region)
        XCTAssertEqual(statistics.mean, 13, accuracy: 1e-6)
        XCTAssertEqual([statistics.minimum, statistics.maximum], [2, 24])
    }

    /// Axial CT slices of 8 × 6 pixels of 2 mm, 3 mm apart, from (10, 20, 30).
    private func slices(_ count: Int) -> [DataSet] {
        (0..<count).map { index in
            let builder = DICOMDataSetBuilder()
            builder.set("SOPClassUID", "1.2.840.10008.5.1.4.1.1.2")
            builder.set("SOPInstanceUID", "1.2.826.0.1.3680043.10.7.\(index + 1)")
            builder.set("SeriesInstanceUID", "1.2.826.0.1.3680043.10.7")
            builder.set("StudyInstanceUID", "1.2.826.0.1.3680043.10.6")
            builder.set("FrameOfReferenceUID", "1.2.826.0.1.3680043.10.8")
            builder.set("PatientName", "Doe^Jane")
            builder.set("Rows", UInt16(6), vr: .US)
            builder.set("Columns", UInt16(8), vr: .US)
            builder.set("PixelSpacing", ["2", "2"])
            builder.set("ImageOrientationPatient", ["1", "0", "0", "0", "1", "0"])
            builder.set("ImagePositionPatient", ["10", "20", String(30 + index * 3)])
            return builder.finish()
        }
    }

    /// An Enhanced CT of three frames 3 mm apart, placed by their functional groups only.
    private func enhanced() -> DataSet {
        let builder = DICOMDataSetBuilder()
        builder.set("SOPClassUID", "1.2.840.10008.5.1.4.1.1.2.1")
        builder.set("SOPInstanceUID", "1.2.826.0.1.3680043.10.7.9")
        builder.set("SeriesInstanceUID", "1.2.826.0.1.3680043.10.7")
        builder.set("StudyInstanceUID", "1.2.826.0.1.3680043.10.6")
        builder.set("FrameOfReferenceUID", "1.2.826.0.1.3680043.10.8")
        builder.set("PatientName", "Doe^Jane")
        builder.set("Rows", UInt16(6), vr: .US)
        builder.set("Columns", UInt16(8), vr: .US)
        builder.set("NumberOfFrames", "3")
        builder.sequence("SharedFunctionalGroupsSequence", items: [{ shared in
            builder.sequence("PixelMeasuresSequence", in: shared, items: [{ builder.set("PixelSpacing", ["2", "2"], in: $0)
                builder.set("SliceThickness", "3", in: $0) }])
            builder.sequence("PlaneOrientationSequence", in: shared, items: [{ builder.set("ImageOrientationPatient", ["1", "0", "0", "0", "1", "0"], in: $0) }])
        }])
        builder.sequence("PerFrameFunctionalGroupsSequence", items: (0..<3).map { index in
            { group in
                builder.sequence("PlanePositionSequence", in: group, items: [{ builder.set("ImagePositionPatient", ["10", "20", String(30 + index * 3)], in: $0) }])
            }
        })
        return builder.finish()
    }

    func testObjectsMadeOnTheFramesOfAMultiFrameImage() throws {
        let image = enhanced()
        func mask(_ inside: (Int, Int) -> Bool) -> [Bool] { (0..<48).map { inside($0 % 8, $0 / 8) } }
        let box = mask { (2...4).contains($0) && (1...2).contains($1) }
        // Its last two frames, each a source.
        let set = try XCTUnwrap(DICOMRTStructureSet(dataSet: try DICOMRTStructureSet.make(
            sources: [image, image], sourceFrames: [1, 2], rois: [.init(name: "Box", masks: [box, box])])))
        XCTAssertEqual(set.rois[0].contours.map { $0.points[0].z }.sorted(), [33, 36])
        XCTAssertThrowsError(try DICOMRTStructureSet.make(sources: [image], sourceFrames: [0, 1], rois: [.init(name: "x", masks: [box])]))

        let made = try DICOMSegmentation.binary(sources: [image, image], sourceFrames: [1, 2],
                                                segments: [.init(label: "Box", category: DICOMCode("T-D0050", scheme: "SRT", meaning: "Tissue"),
                                                                 type: DICOMCode("T-D0050", scheme: "SRT", meaning: "Tissue"))],
                                                masks: [[box, box]])
        let segmentation = try XCTUnwrap(DICOMSegmentation(dataSet: made))
        XCTAssertEqual(segmentation.frames.map { $0.position.last }, [33, 36])
        XCTAssertEqual(segmentation.frames.map { $0.sourceImages.first?.frames ?? [] }, [[2], [3]])
        XCTAssertEqual(segmentation.frames.map { $0.sourceImages.first?.sopInstanceUID }, ["1.2.826.0.1.3680043.10.7.9", "1.2.826.0.1.3680043.10.7.9"])
        let references = (made.element(forTagName: "ReferencedSeriesSequence") as? DataSequence)?.items.first?
            .element(withName: "ReferencedInstanceSequence") as? DataSequence
        XCTAssertEqual(references?.items.count, 1)
        let geometry = try XCTUnwrap(DICOMImageGeometry(dataset: made, frame: 1))
        XCTAssertEqual(geometry.plane.position, [10, 20, 36])
        XCTAssertEqual(geometry.rowSpacing, 2)
    }

    func testTheContoursOfAMask() {
        func mask(_ inside: (Int, Int) -> Bool) -> [Bool] { (0..<48).map { inside($0 % 8, $0 / 8) } }
        // A rectangle: its four corners, half a pixel around its pixels.
        let box = DICOMMaskContours.contours(of: mask { (2...4).contains($0) && (1...2).contains($1) }, columns: 8, rows: 6)
        XCTAssertEqual(box.count, 1)
        XCTAssertEqual(Set(box[0].map { "\($0.x),\($0.y)" }), ["1.5,0.5", "4.5,0.5", "4.5,2.5", "1.5,2.5"])
        // A ring: its outside and its hole; two pixels apart: two contours; none of an empty mask.
        XCTAssertEqual(DICOMMaskContours.contours(of: mask { (1...3).contains($0) && (1...3).contains($1) && !($0 == 2 && $1 == 2) },
                                                  columns: 8, rows: 6).map(\.count).sorted(), [4, 4])
        XCTAssertEqual(DICOMMaskContours.contours(of: mask { ($0 == 1 && $1 == 1) || ($0 == 5 && $1 == 4) }, columns: 8, rows: 6).count, 2)
        XCTAssertTrue(DICOMMaskContours.contours(of: mask { _, _ in false }, columns: 8, rows: 6).isEmpty)
        // An L: six corners, none along its straight edges.
        XCTAssertEqual(DICOMMaskContours.contours(of: mask { ($0 == 1 && (1...3).contains($1)) || ($1 == 3 && (1...3).contains($0)) },
                                                  columns: 8, rows: 6).map(\.count), [6])
    }

    func testAStructureSetMadeFromMasks() throws {
        let images = slices(3)
        func mask(_ inside: (Int, Int) -> Bool) -> [Bool] { (0..<48).map { inside($0 % 8, $0 / 8) } }
        let ring = mask { (1...5).contains($0) && (1...4).contains($1) && !((3...3).contains($0) && (2...3).contains($1)) }
        let dot = mask { $0 == 6 && $1 == 0 }
        let dataSet = try DICOMRTStructureSet.make(
            sources: images,
            rois: [.init(name: "Ring", color: (255, 64, 32), generationAlgorithm: "SEMIAUTOMATIC", interpretedType: "GTV", masks: [ring, ring, nil]),
                   .init(name: "Dot", masks: [nil, nil, dot])],
            label: "Drawn")
        let findings = DICOMIODValidator().validate(dataSet).findings
        XCTAssertTrue(findings.isEmpty, findings.map(\.description).joined(separator: "\n"))

        let set = try XCTUnwrap(DICOMRTStructureSet(dataSet: dataSet))
        XCTAssertEqual(set.label, "Drawn")
        XCTAssertEqual(set.rois.map(\.name), ["Ring", "Dot"])
        XCTAssertEqual(set.rois.map(\.number), [1, 2])
        XCTAssertEqual(set.rois[0].generationAlgorithm, "SEMIAUTOMATIC")
        XCTAssertEqual(set.rois[0].interpretedType, "GTV")
        XCTAssertEqual(set.rois[0].color.map { [$0.red, $0.green, $0.blue] }, [255, 64, 32])
        XCTAssertEqual(set.rois[0].frameOfReferenceUID, "1.2.826.0.1.3680043.10.8")
        // The ring on two images: its outside and its hole on each, drawn on that image.
        XCTAssertEqual(set.rois[0].contours.count, 4)
        XCTAssertTrue(set.rois[0].contours.allSatisfy { $0.geometricType == "CLOSED_PLANAR" })
        XCTAssertEqual(Set(set.rois[0].contours.flatMap(\.referencedSOPInstanceUIDs)),
                       ["1.2.826.0.1.3680043.10.7.1", "1.2.826.0.1.3680043.10.7.2"])
        XCTAssertEqual(Set(set.rois[0].contours.map { $0.points[0].z }), [30, 33])
        // Filled again on the images, the contours give the pixels of the masks back.
        let geometries = try images.map { try XCTUnwrap(DICOMImageGeometry(dataset: $0)) }
        let region = try set.rois[0].region(on: geometries, thickness: 3)
        XCTAssertEqual(region.planes.count, 2)
        for plane in region.planes { XCTAssertEqual(plane.pixels, ring.indices.filter { ring[$0] }) }
        let single = try set.rois[1].region(on: geometries, thickness: 3)
        XCTAssertEqual(single.planes.map(\.pixels), [[6]])
        XCTAssertEqual(single.planes.first?.geometry.plane.position, [10, 20, 36])

        XCTAssertThrowsError(try DICOMRTStructureSet.make(sources: images, rois: [.init(name: "x", masks: [nil, nil, nil])]), "every mask empty")
        XCTAssertThrowsError(try DICOMRTStructureSet.make(sources: images, rois: [.init(name: "x", masks: [ring])]), "a mask per image")
        XCTAssertThrowsError(try DICOMRTStructureSet.make(sources: [], rois: []))
    }

    func testTheDoseGridAsAVolume() throws {
        // Two frames 4 mm apart: the volume has their values, in their place.
        let grid = try doseGrid(offsets: "0\\4")
        let volume = try XCTUnwrap(grid.volume())
        XCTAssertEqual([volume.columns, volume.rows, volume.depth], [3, 2, 2])
        XCTAssertEqual(volume.sliceSpacing, 4)
        XCTAssertEqual(volume.first.plane.position, [10, 20, 30])
        XCTAssertEqual(volume.values, grid.values.map { Float($0) })
        for point in [[10.0, 20, 30], [14, 22, 30], [12, 20, 34], [11, 21, 32]] {
            XCTAssertEqual(Double(try XCTUnwrap(volume.value(at: point))), try XCTUnwrap(grid.dose(at: point)), accuracy: 1e-5)
        }
        // Offsets that go down: the frames in the order of the normal, the first of the volume the lowest.
        let descending = try XCTUnwrap(try doseGrid(offsets: "0\\-4").volume())
        XCTAssertEqual(descending.first.plane.position, [10, 20, 26])
        XCTAssertEqual(Array(descending.values.prefix(6)), [20, 22, 24, 26, 28, 30])
        XCTAssertEqual(Array(descending.values.suffix(6)), [0, 2, 4, 6, 8, 10])
        // Frames at 0, 2 and 8 mm: slices every 2 mm, the dose interpolated between the last two.
        let uneven = try doseGrid(offsets: "0\\2\\8", frames: 3)
        let resampled = try XCTUnwrap(uneven.volume())
        XCTAssertEqual([resampled.depth, Int(resampled.sliceSpacing)], [5, 2])
        // The first voxel: 0, 20, then from 20 to 60 by thirds.
        let firsts = (0..<5).map { Double(resampled.values[$0 * 6]) }
        for (found, expected) in zip(firsts, [0, 20, 20 + 40.0 / 3, 20 + 80.0 / 3, 60]) { XCTAssertEqual(found, expected, accuracy: 1e-4) }
        XCTAssertEqual(Double(try XCTUnwrap(resampled.value(at: [10, 20, 35]))), try XCTUnwrap(uneven.dose(at: [10, 20, 35])), accuracy: 1e-4)
        // One frame is no volume.
        XCTAssertNil(try doseGrid(offsets: "0", frames: 1).volume())
    }

    func testTheDoseGridIsCarriedIntoAnotherFrameOfReference() throws {
        let grid = try doseGrid(offsets: "0\\4")
        // Carried 5 mm along x: the same doses 5 mm further.
        let moved = try XCTUnwrap(grid.resampled(carried: { [$0[0] + 5, $0[1], $0[2]] }, back: { [$0[0] - 5, $0[1], $0[2]] }))
        // Its smallest spacing, 2 mm, along each axis: the frames 4 mm apart sampled every 2.
        XCTAssertEqual([moved.columns, moved.rows, moved.frames], [3, 2, 3])
        XCTAssertEqual(moved.position, [15, 20, 30])
        XCTAssertEqual(moved.frameDistances, [0, 2, 4])
        for point in [[10.0, 20, 30], [14, 22, 30], [11, 21, 32]] {
            XCTAssertEqual(try XCTUnwrap(moved.dose(at: [point[0] + 5, point[1], point[2]])), try XCTUnwrap(grid.dose(at: point)), accuracy: 1e-9)
        }
        // A sagittal grid carried as it is: along the axes, its doses at the same points.
        let sagittal = try doseGrid(offsets: "0\\4", orientation: "0\\1\\0\\0\\0\\-1")
        let axial = try XCTUnwrap(sagittal.resampled(carried: { $0 }, back: { $0 }))
        XCTAssertEqual(axial.normal, [0, 0, 1])
        XCTAssertEqual(try XCTUnwrap(axial.dose(at: [10, 24, 28])), 10, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(axial.dose(at: [6, 22, 30])), 22, accuracy: 1e-9)
        // Where the point comes from nowhere, no dose: 0.
        let none = try XCTUnwrap(grid.resampled(carried: { $0 }, back: { _ in nil }))
        XCTAssertEqual(none.maximum, 0)
        XCTAssertNil(grid.resampled(carried: { _ in nil }, back: { $0 }))
    }

    func testDoseGridIsSampledInThePatient() throws {
        let grid = try doseGrid(offsets: "0\\4")
        XCTAssertEqual(grid.frameDistances, [0, 4])
        XCTAssertEqual(grid.maximum, 30)
        // At voxel centres.
        XCTAssertEqual(grid.dose(at: [10, 20, 30]), 0)
        XCTAssertEqual(grid.dose(at: [14, 22, 30]), 10)
        XCTAssertEqual(grid.dose(at: [12, 20, 34]), 22)
        // Between them, in the plane and between frames.
        XCTAssertEqual(try XCTUnwrap(grid.dose(at: [11, 21, 30])), 4, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(grid.dose(at: [12, 22, 31])), 13, accuracy: 1e-9)
        // Outside.
        XCTAssertNil(grid.dose(at: [9, 20, 30]))
        XCTAssertNil(grid.dose(at: [10, 23, 30]))
        XCTAssertNil(grid.dose(at: [10, 20, 35]))
        // Absolute offsets are the z of the frames.
        let absolute = try doseGrid(offsets: "30\\34")
        XCTAssertEqual(absolute.frameDistances, [0, 4])
        XCTAssertEqual(absolute.dose(at: [12, 20, 34]), 22)
        // A sagittal grid: rows along y, columns along -z, frames along x.
        let sagittal = try doseGrid(offsets: "0\\4", orientation: "0\\1\\0\\0\\0\\-1")
        XCTAssertEqual(sagittal.normal, [-1, 0, 0])
        XCTAssertEqual(sagittal.dose(at: [10, 24, 28]), 10)
        XCTAssertEqual(sagittal.dose(at: [6, 22, 30]), 22)
    }

    /// Planes across the grid, as dose(at:) samples them point by point.
    func testDosesOnAPlaneAsAtEachPoint() throws {
        func check(_ grid: DICOMRTDoseGrid, _ geometry: DICOMImageGeometry, step: Int, file: StaticString = #filePath, line: UInt = #line) {
            let sampled = grid.doses(on: geometry, step: step)
            XCTAssertEqual(sampled.columns, (geometry.columns + step - 1) / step, file: file, line: line)
            XCTAssertEqual(sampled.rows, (geometry.rows + step - 1) / step, file: file, line: line)
            var inside = 0
            for row in 0..<sampled.rows {
                for column in 0..<sampled.columns {
                    let point = geometry.patientPosition(of: .init(column: Double(column * step), row: Double(row * step)))
                    let value = sampled.values[row * sampled.columns + column]
                    if let expected = grid.dose(at: point) {
                        inside += 1
                        XCTAssertEqual(value, expected, accuracy: 1e-9, "(\(column), \(row))", file: file, line: line)
                    } else {
                        XCTAssertTrue(value.isNaN, "(\(column), \(row)) outside", file: file, line: line)
                    }
                }
            }
            XCTAssertGreaterThan(inside, 0, file: file, line: line)
        }
        func geometry(_ position: [Double], _ orientation: [Double], spacing: Double = 0.5, size: Int = 16) throws -> DICOMImageGeometry {
            try XCTUnwrap(DICOMImageGeometry(plane: XCTUnwrap(DICOMImagePlane(position: position, orientation: orientation)),
                                             columns: size, rows: size, rowSpacing: spacing, columnSpacing: spacing))
        }
        // Axial between the frames, coronal and oblique through them; frames
        // relative, absolute, and absolute in descending order.
        for offsets in ["0\\4", "30\\34", "34\\30"] {
            let grid = try doseGrid(offsets: offsets)
            check(grid, try geometry([9, 19, 31.5], [1, 0, 0, 0, 1, 0]), step: 1)
            check(grid, try geometry([9, 19, 31.5], [1, 0, 0, 0, 1, 0]), step: 3)
            check(grid, try geometry([9, 21, 35], [1, 0, 0, 0, 0, -1], spacing: 0.4), step: 1)
            let s = 1 / 2.0.squareRoot()
            check(grid, try geometry([9, 19, 29], [1, 0, 0, 0, s, s], spacing: 0.3), step: 2)
        }
        // The sagittal grid.
        let sagittal = try doseGrid(offsets: "0\\4", orientation: "0\\1\\0\\0\\0\\-1")
        check(sagittal, try geometry([5, 19, 29], [1, 0, 0, 0, 1, 0], spacing: 0.4), step: 1)
    }

    func testPlan() throws {
        let builder = Builder()
        builder.element("SOPClassUID", "1.2.840.10008.5.1.4.1.1.481.5")
        builder.element("RTPlanLabel", "Prostate")
        builder.element("RTPlanGeometry", "PATIENT")
        builder.sequence("DoseReferenceSequence", items: [
            { item in
                builder.element("DoseReferenceNumber", "1", in: item)
                builder.element("TargetPrescriptionDose", "78", in: item)
            },
        ])
        builder.sequence("FractionGroupSequence", items: [
            { item in
                builder.element("FractionGroupNumber", "1", in: item)
                builder.element("NumberOfFractionsPlanned", "39", in: item)
                builder.sequence("ReferencedBeamSequence", in: item, items: [
                    { beam in
                        builder.element("ReferencedBeamNumber", "1", in: beam)
                        builder.element("BeamMeterset", "212.5", in: beam)
                    },
                ])
            },
        ])
        builder.sequence("BeamSequence", items: [
            { beam in
                builder.element("BeamNumber", "1", in: beam)
                builder.element("BeamName", "AP", in: beam)
                builder.element("RadiationType", "PHOTON", in: beam)
                builder.sequence("ControlPointSequence", in: beam, items: [
                    { point in
                        builder.element("ControlPointIndex", "0", in: point)
                        builder.element("GantryAngle", "180", in: point)
                        builder.element("NominalBeamEnergy", "6", in: point)
                        builder.element("IsocenterPosition", "0\\-10\\5", in: point)
                    },
                    { point in
                        builder.element("ControlPointIndex", "1", in: point)
                        builder.element("CumulativeMetersetWeight", "1", in: point)
                    },
                ])
            },
        ])
        let plan = try XCTUnwrap(DICOMRTPlan(dataSet: builder.dataSet))
        XCTAssertEqual(plan.label, "Prostate")
        XCTAssertEqual(plan.prescriptionDose, 78)
        XCTAssertEqual(plan.fractionGroups.first?.fractionsPlanned, 39)
        let beam = try XCTUnwrap(plan.beams.first)
        XCTAssertEqual(beam.meterset, 212.5)
        // The second control point keeps the values it does not change.
        XCTAssertEqual(beam.controlPoints.map(\.gantryAngle), [180, 180])
        XCTAssertEqual(beam.controlPoints.last?.isocenter, [0, -10, 5])
        XCTAssertEqual(beam.controlPoints.last?.cumulativeMetersetWeight, 1)
    }

    /// ROI volumes equal to those of dicompyler-core 0.5.6
    /// (`DicomParser.CalculateStructureVolume`, pydicom 2.4, shapely) on the
    /// synthetic corpus and the pydicom RT Structure Set. dicompyler-core
    /// floors the half area of the end planes: the gap stays below 0.01 cm³.
    /// It also sorts the planes by their position as text, so that its end
    /// planes of External are -10.0 and 7.5 (5868.2876 cm³): the reference
    /// below is its result with the positions as numbers.
    func testROIVolumesMatchDicompylerCore() throws {
        func rois(_ path: String) throws -> [String: DICOMRTStructureSet.ROI] {
            let url = Bundle.module.url(forResource: path, withExtension: nil)
                ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(path)
            let file = try XCTUnwrap(DicomFile(forPath: url.path))
            let set = try XCTUnwrap(DICOMRTStructureSet(dataSet: try XCTUnwrap(file.dataset)))
            return Dictionary(set.rois.map { ($0.name, $0) }) { a, _ in a }
        }
        let synthetic = try rois("Corpus/RT_StructureSet.dcm")
        XCTAssertEqual(try XCTUnwrap(synthetic["EXTERNAL"]?.volume), 54.000247, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(synthetic["PTV"]?.volume), 6.000085, accuracy: 0.01)
        XCTAssertEqual(synthetic["PTV"]?.planes.count, 3)
        // The pydicom file is in Resources/, which git ignores: present in a full working copy, absent on CI.
        let pydicomPath = "Resources/RT/rt_RTSTRUCT.2.16.840.1.113669.2.931128.509887832.20120106104805.776010.dcm"
        let pydicomURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(pydicomPath)
        guard Bundle.module.url(forResource: pydicomPath, withExtension: nil) != nil
                || FileManager.default.fileExists(atPath: pydicomURL.path) else {
            throw XCTSkip("the pydicom RT Structure Set is not in this working copy (Tests/DcmSwiftTests/Resources is not versioned)")
        }
        let pydicom = try rois(pydicomPath)
        XCTAssertEqual(try XCTUnwrap(pydicom["External"]?.volume), 5868.9570, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(pydicom["GTV"]?.volume), 40.4452, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(pydicom["OAR"]?.volume), 26.3642, accuracy: 0.01)
        XCTAssertEqual(pydicom["GTV"]?.planes.count, 12)
        // POINT contours enclose nothing.
        XCTAssertNil(pydicom["Isocentre"]?.volume)
        XCTAssertEqual(pydicom["Isocentre"]?.pointCount, 1)
        let bounds = try XCTUnwrap(pydicom["GTV"]?.bounds)
        XCTAssertLessThan(bounds.minimum.z, bounds.maximum.z)
    }

    /// A square of 10 mm with a hole of 4 mm on three planes 2 mm apart.
    func testAHoleIsSubtractedAndEndPlanesCountForHalf() {
        func square(_ side: Double, z: Double) -> DICOMRTStructureSet.Contour {
            let h = side / 2
            return DICOMRTStructureSet.Contour(geometricType: "CLOSED_PLANAR",
                                               points: [(-h, -h, z), (h, -h, z), (h, h, z), (-h, h, z)], referencedSOPInstanceUIDs: [])
        }
        XCTAssertEqual(square(10, z: 0).area, 100)
        let contours = [0.0, 2, 4].flatMap { [square(4, z: $0), square(10, z: $0)] }
        let roi = DICOMRTStructureSet.ROI(number: 1, name: "RING", description: nil, frameOfReferenceUID: nil,
                                          generationAlgorithm: nil, color: nil, interpretedType: nil, contours: contours)
        // (0.5 + 1 + 0.5) × (100 − 16) mm² × 2 mm = 336 mm³.
        XCTAssertEqual(try XCTUnwrap(roi.volume), 0.336, accuracy: 1e-9)
        XCTAssertEqual(roi.planes, [0, 2, 4])
    }
}
