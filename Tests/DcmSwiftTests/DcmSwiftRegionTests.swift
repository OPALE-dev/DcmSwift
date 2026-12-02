import Foundation
import XCTest
@testable import DcmSwift

/// Regions of the patient and the values under them: segments (PS3.3
/// C.8.20) and ROIs filled slice by slice (PS3.3 C.8.8.6).
final class DcmSwiftRegionTests: XCTestCase {
    func testStatisticsOfThePopulation() {
        let even = DICOMRegionStatistics([4, 1, 3, 2], outside: 2)
        XCTAssertEqual(even.count, 4)
        XCTAssertEqual(even.outside, 2)
        XCTAssertEqual(even.mean, 2.5)
        XCTAssertEqual(even.standardDeviation, (1.25).squareRoot(), accuracy: 1e-12)
        XCTAssertEqual([even.minimum, even.maximum, even.median], [1, 4, 2.5])
        XCTAssertEqual(DICOMRegionStatistics([7, 1, 100]).median, 7)
        let none = DICOMRegionStatistics([])
        XCTAssertEqual(none.count, 0)
        XCTAssertTrue(none.mean.isNaN && none.median.isNaN)
    }

    private func square(_ low: Double, _ high: Double, z: Double) -> DICOMRTStructureSet.Contour {
        .init(geometricType: "CLOSED_PLANAR", points: [(low, low, z), (high, low, z), (high, high, z), (low, high, z)],
              referencedSOPInstanceUIDs: [])
    }

    private func roi(_ contours: [DICOMRTStructureSet.Contour]) -> DICOMRTStructureSet.ROI {
        .init(number: 1, name: "Box", description: nil, frameOfReferenceUID: nil, generationAlgorithm: nil, color: nil,
              interpretedType: nil, contours: contours)
    }

    /// 40 × 40 voxels of 1 mm on slices 2 mm apart from the origin, each worth its x plus 100 times its slice.
    private func volume(depth: Int = 3) throws -> DICOMVolume {
        let first = try XCTUnwrap(DICOMImageGeometry(plane: XCTUnwrap(DICOMImagePlane(position: [0, 0, 0], orientation: [1, 0, 0, 0, 1, 0])),
                                                     columns: 40, rows: 40, rowSpacing: 1, columnSpacing: 1))
        var values: [Float] = []
        for slice in 0..<depth { for _ in 0..<40 { for column in 0..<40 { values.append(Float(column + 100 * slice)) } } }
        return DICOMVolume(first: first, depth: depth, sliceSpacing: 2, values: values)
    }

    func testAnROIFilledOnTheSlicesOfAVolume() throws {
        let volume = try volume()
        // A box from 9.5 to 29.5 mm on three planes: the voxels 10 to 29, 400 a slice.
        let box = roi([0, 2, 4].map { square(9.5, 29.5, z: $0) })
        let region = try box.region(on: volume)
        XCTAssertEqual(region.planes.count, 3)
        XCTAssertEqual(region.voxelCount, 1200)
        XCTAssertEqual(region.thicknessSource, .grid)
        XCTAssertEqual(region.volume, 2.4, accuracy: 1e-9)
        XCTAssertEqual(region.planes[0].pixels.first, 10 * 40 + 10)
        XCTAssertTrue(volume.holds(region.planes[1].geometry))
        let statistics = volume.statistics(in: region)
        XCTAssertEqual(statistics.count, 1200)
        XCTAssertEqual(statistics.outside, 0)
        XCTAssertEqual(statistics.mean, 19.5 + 100, accuracy: 1e-6)
        XCTAssertEqual([statistics.minimum, statistics.maximum], [10, 229])
        XCTAssertEqual(statistics.median, 119.5, accuracy: 1e-6)

        // A contour within another is a hole: 5 × 5 voxels less on each plane.
        let hollow = roi([0, 2, 4].flatMap { [square(9.5, 29.5, z: $0), square(14.5, 19.5, z: $0)] })
        XCTAssertEqual(try hollow.region(on: volume).voxelCount, 1200 - 75)

        // Contours every 4 mm: the slice between two takes the nearest, none beyond half their distance.
        let sparse = roi([0, 4].map { square(9.5, 29.5, z: $0) })
        XCTAssertEqual(try sparse.region(on: try self.volume(depth: 6)).planes.map { $0.geometry.plane.position[2] }, [0, 2, 4, 6])

        // Contours beside the grid, on any side, or far beyond it: no voxel, and no fault.
        for (low, high) in [(100.0, 120.0), (-50.0, -20.0), (1e12, 2e12)] {
            XCTAssertEqual(try roi([0, 2, 4].map { square(low, high, z: $0) }).region(on: volume).voxelCount, 0)
        }
        // Contours across the edge of the grid: the voxels inside both.
        XCTAssertEqual(try roi([square(29.5, 80, z: 0)]).region(on: volume).voxelCount, 100)

        // One plane of contours on a thicker grid: the slices within half the thickness of the grid.
        XCTAssertEqual(try roi([square(9.5, 29.5, z: 2)]).region(on: volume).planes.map { $0.geometry.plane.position[2] }, [2])
    }

    func testAnROIIsRefusedWithItsReason() throws {
        let volume = try volume()
        let open = DICOMRTStructureSet.Contour(geometricType: "OPEN_PLANAR", points: [(0, 0, 0), (1, 0, 0), (1, 1, 0)], referencedSOPInstanceUIDs: [])
        XCTAssertThrowsError(try roi([open]).region(on: volume)) { XCTAssertEqual($0 as? DICOMRegion.Refusal, .noClosedContour) }
        let tilted = DICOMRTStructureSet.Contour(geometricType: "CLOSED_PLANAR", points: [(0, 0, 0), (10, 0, 5), (10, 10, 5), (0, 10, 0)],
                                                 referencedSOPInstanceUIDs: [])
        XCTAssertThrowsError(try roi([tilted]).region(on: volume)) { XCTAssertEqual($0 as? DICOMRegion.Refusal, .contourNotAxial) }
        let coronal = try XCTUnwrap(DICOMImageGeometry(plane: XCTUnwrap(DICOMImagePlane(position: [0, 0, 0], orientation: [1, 0, 0, 0, 0, -1])),
                                                       columns: 8, rows: 8, rowSpacing: 1, columnSpacing: 1))
        XCTAssertThrowsError(try roi([square(1, 5, z: 0)]).region(on: [coronal], thickness: 1)) {
            XCTAssertEqual($0 as? DICOMRegion.Refusal, .gridNotAxial)
        }
        XCTAssertFalse(volume.holds(try XCTUnwrap(DICOMImageGeometry(
            plane: XCTUnwrap(DICOMImagePlane(position: [0.5, 0, 0], orientation: [1, 0, 0, 0, 1, 0])),
            columns: 8, rows: 8, rowSpacing: 1, columnSpacing: 1))))
    }

    func testASegmentOnItsFramesAndTheValuesUnderIt() throws {
        // Three slices of 3 × 3 pixels of 0.5 mm, 2 mm apart.
        let images: [DataSet] = (0..<3).map { index in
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
        let cross: [Bool] = [false, true, false, true, true, true, false, true, false]
        let corner: [Bool] = [true, false, false, false, false, false, false, false, true]
        let code = DICOMCode("85756007", scheme: "SCT", meaning: "Tissue")
        let dataSet = try DICOMSegmentation.binary(sources: images,
                                                   segments: [.init(label: "cross", category: code, type: code),
                                                              .init(label: "corner", category: code, type: code)],
                                                   masks: [[cross, nil, cross], [nil, corner, nil]])
        let segmentation = try XCTUnwrap(DICOMSegmentation(dataSet: dataSet))
        let region = try segmentation.region(segment: 1)
        XCTAssertEqual(region.planes.map { $0.geometry.plane.position[2] }, [0, 4])
        XCTAssertEqual(region.planes[0].pixels, [1, 3, 4, 5, 7])
        XCTAssertEqual(region.voxelCount, 10)
        // 10 voxels of 0.5 × 0.5 × 2 mm.
        XCTAssertEqual(region.thickness, 2)
        XCTAssertEqual(region.volume, 0.005, accuracy: 1e-12)
        XCTAssertEqual(try segmentation.region(segment: 2).voxelCount, 2)
        XCTAssertThrowsError(try segmentation.region(segment: 3)) { XCTAssertEqual($0 as? DICOMRegion.Refusal, .unknownSegment(3)) }

        // The series under it: each voxel worth its index in its slice plus 10 times the slice.
        let first = try XCTUnwrap(DICOMImageGeometry(dataset: images[0]))
        let volume = DICOMVolume(first: first, depth: 3, sliceSpacing: 2,
                                 values: (0..<3).flatMap { slice in (0..<9).map { Float($0 + 10 * slice) } })
        XCTAssertTrue(volume.holds(region.planes[1].geometry))
        let statistics = volume.statistics(in: region)
        XCTAssertEqual(statistics.count, 10)
        XCTAssertEqual(statistics.mean, 14, accuracy: 1e-6)
        XCTAssertEqual([statistics.minimum, statistics.maximum], [1, 27])
        // A volume of the first two slices only: the frame at z = 4 is outside.
        let short = DICOMVolume(first: first, depth: 2, sliceSpacing: 2, values: [Float](repeating: 1, count: 18))
        XCTAssertEqual(short.statistics(in: region).outside, 5)
    }
}
