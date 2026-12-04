import XCTest
@testable import DcmSwift

/// Spatial Fiducials, Surface Segmentation and Tractography Results, on
/// synthetic objects (PS3.3 C.21.2, C.27.1, C.8.33).
final class DcmSwiftSpatialObjectsTests: XCTestCase {
    private func floats(_ values: [Float]) -> Data {
        var data = Data()
        for value in values { withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) } }
        return data
    }

    private func doubles(_ values: [Double]) -> Data {
        var data = Data()
        for value in values { withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) } }
        return data
    }

    private func words(_ values: [UInt16]) -> Data {
        var data = Data()
        for value in values { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        return data
    }

    private func longs(_ values: [UInt32]) -> Data {
        var data = Data()
        for value in values { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        return data
    }

    // MARK: Spatial Fiducials

    func testFiducialsAreReadInTheirFrameOfReferenceAndOnImages() throws {
        let builder = DICOMDataSetBuilder()
        builder.set("SOPClassUID", DICOMSpatialFiducials.sopClassUID)
        builder.set("ContentLabel", "FID")
        builder.sequence("FiducialSetSequence", items: [{ set in
            builder.set("FrameOfReferenceUID", "1.2.3", in: set)
            builder.sequence("FiducialSequence", in: set, items: [
                { item in
                    builder.set("FiducialIdentifier", "AC", in: item)
                    builder.set("FiducialDescription", "Anterior commissure", in: item)
                    builder.set("ShapeType", "POINT", in: item)
                    builder.set("NumberOfContourPoints", "1", in: item)
                    builder.set("ContourData", ["1.5", "-2", "30"], in: item)
                    builder.set("ContourUncertaintyRadius", self.doubles([0.75]), in: item)
                },
                { item in
                    builder.set("FiducialIdentifier", "AXIS", in: item)
                    builder.set("ShapeType", "LINE", in: item)
                    builder.set("NumberOfContourPoints", "3", in: item)
                    builder.set("ContourData", ["0", "0", "0", "0", "0", "10"], in: item)
                },
                { item in
                    builder.set("FiducialIdentifier", "BROKEN", in: item)
                    builder.set("ShapeType", "POINT", in: item)
                    builder.set("ContourData", ["1", "2"], in: item)
                },
            ])
        }, { set in
            builder.sequence("ReferencedImageSequence", in: set, items: [{ image in
                builder.set("ReferencedSOPInstanceUID", "1.2.9", in: image)
            }])
            builder.sequence("FiducialSequence", in: set, items: [{ item in
                builder.set("FiducialIdentifier", "MARK", in: item)
                builder.set("ShapeType", "ODD_SHAPE", in: item)
                builder.sequence("GraphicCoordinatesDataSequence", in: item, items: [{ graphic in
                    builder.set("GraphicData", self.floats([12.5, 40, 13.5, 41]), in: graphic)
                    builder.sequence("ReferencedImageSequence", in: graphic, items: [{ image in
                        builder.set("ReferencedSOPInstanceUID", "1.2.9", in: image)
                        builder.set("ReferencedFrameNumber", ["2", "3"], in: image)
                    }])
                }])
            }])
        }])
        let object = try XCTUnwrap(DICOMSpatialFiducials(dataSet: builder.finish()))
        XCTAssertEqual(object.contentLabel, "FID")
        XCTAssertEqual(object.sets.count, 2)

        let first = object.sets[0]
        XCTAssertEqual(first.frameOfReferenceUID, "1.2.3")
        XCTAssertEqual(first.fiducials.map(\.identifier), ["AC", "AXIS"])
        XCTAssertEqual(first.fiducials[0].shape, .point)
        XCTAssertEqual(first.fiducials[0].points, [DICOMPoint3D(x: 1.5, y: -2, z: 30)])
        XCTAssertEqual(first.fiducials[0].uncertaintyRadius, 0.75)
        XCTAssertEqual(first.fiducials[0].description, "Anterior commissure")
        XCTAssertEqual(first.fiducials[1].points.count, 2)

        let second = object.sets[1]
        XCTAssertNil(second.frameOfReferenceUID)
        XCTAssertEqual(second.referencedSOPInstanceUIDs, ["1.2.9"])
        let mark = try XCTUnwrap(second.fiducials.first)
        XCTAssertNil(mark.shape)
        XCTAssertEqual(mark.shapeType, "ODD_SHAPE")
        XCTAssertEqual(mark.imagePoints.count, 1)
        XCTAssertEqual(mark.imagePoints[0].sopInstanceUID, "1.2.9")
        XCTAssertEqual(mark.imagePoints[0].frames, [2, 3])
        XCTAssertEqual(mark.imagePoints[0].points.map(\.column), [12.5, 13.5])
        XCTAssertEqual(mark.imagePoints[0].points.map(\.row), [40, 41])

        // What does not hold together is said, not hidden.
        XCTAssertEqual(object.issues.count, 3)
        XCTAssertTrue(object.issues.contains { $0.contains("AXIS") && $0.contains("Number of Contour Points") })
        XCTAssertTrue(object.issues.contains { $0.contains("BROKEN") && $0.contains("not triplets") })
        XCTAssertTrue(object.issues.contains { $0.contains("BROKEN") && $0.contains("no point") })
    }

    func testAnotherObjectIsNotSpatialFiducials() {
        let builder = DICOMDataSetBuilder()
        builder.set("SOPClassUID", "1.2.840.10008.5.1.4.1.1.2")
        let dataSet = builder.finish()
        XCTAssertNil(DICOMSpatialFiducials(dataSet: dataSet))
        XCTAssertNil(DICOMSurfaceSegmentation(dataSet: dataSet))
        XCTAssertNil(DICOMTractographyResults(dataSet: dataSet))
    }

    // MARK: Surface Segmentation

    /// A square of four points, z = 0.
    private let square: [Float] = [0, 0, 0, 10, 0, 0, 10, 10, 0, 0, 10, 0]

    private func surfaceSegmentation(_ surfaces: [(DICOMDataSetBuilder, DataItem) -> Void], declared: UInt32? = nil,
                                     segments: [(label: String, surfaces: [UInt32])] = []) -> DataSet {
        let builder = DICOMDataSetBuilder()
        builder.set("SOPClassUID", DICOMSurfaceSegmentation.sopClassUID)
        builder.set("FrameOfReferenceUID", "1.2.3")
        builder.set("NumberOfSurfaces", declared ?? UInt32(surfaces.count))
        builder.sequence("SurfaceSequence", items: surfaces.map { fill in { item in fill(builder, item) } })
        builder.sequence("SegmentSequence", items: segments.enumerated().map { index, segment in { (item: DataItem) in
            builder.set("SegmentNumber", UInt16(index + 1), in: item)
            builder.set("SegmentLabel", segment.label, in: item)
            builder.code("SegmentedPropertyTypeCodeSequence", DICOMCode("10200004", scheme: "SCT", meaning: "Liver"), in: item)
            builder.sequence("ReferencedSurfaceSequence", in: item, items: segment.surfaces.map { number in { (reference: DataItem) in
                builder.set("ReferencedSurfaceNumber", number, in: reference)
            } })
        } })
        return builder.finish()
    }

    private func points(_ builder: DICOMDataSetBuilder, _ item: DataItem, _ coordinates: [Float]) {
        builder.sequence("SurfacePointsSequence", in: item, items: [{ points in
            builder.set("NumberOfSurfacePoints", UInt32(coordinates.count / 3), in: points)
            builder.set("PointCoordinatesData", self.floats(coordinates), in: points)
        }])
    }

    func testASurfaceIsReadWithItsTrianglesItsColorAndItsSegment() throws {
        let dataSet = surfaceSegmentation([{ builder, item in
            builder.set("SurfaceNumber", UInt32(7), in: item)
            builder.set("SurfaceComments", "Synthetic", in: item)
            builder.set("RecommendedDisplayCIELabValue", self.words([65535, 32896, 32896]), in: item)
            builder.set("RecommendedPresentationOpacity", self.floats([0.5]), in: item)
            builder.set("RecommendedPresentationType", "SURFACE", in: item)
            builder.set("FiniteVolume", "NO", in: item)
            builder.set("Manifold", "YES", in: item)
            self.points(builder, item, self.square)
            builder.sequence("SurfacePointsNormalsSequence", in: item, items: [{ normals in
                builder.set("NumberOfVectors", UInt32(4), in: normals)
                builder.set("VectorDimensionality", UInt16(3), in: normals)
                builder.set("VectorCoordinateData", self.floats([0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1]), in: normals)
            }])
            builder.sequence("SurfaceMeshPrimitivesSequence", in: item, items: [{ primitives in
                builder.set("LongTrianglePointIndexList", self.longs([1, 2, 3, 1, 3, 4]), in: primitives)
            }])
        }], segments: [("Liver", [7])])
        let object = try XCTUnwrap(DICOMSurfaceSegmentation(dataSet: dataSet))
        XCTAssertEqual(object.frameOfReferenceUID, "1.2.3")
        XCTAssertEqual(object.issues, [])
        let surface = try XCTUnwrap(object.surfaces.first)
        XCTAssertEqual(surface.number, 7)
        XCTAssertEqual(surface.comments, "Synthetic")
        XCTAssertEqual(surface.pointCount, 4)
        XCTAssertEqual(surface.point(2), DICOMPoint3D(x: 10, y: 10, z: 0))
        // The indices of the file count from 1, those read from 0.
        XCTAssertEqual(surface.triangles, [0, 1, 2, 0, 2, 3])
        XCTAssertEqual(surface.triangleCount, 2)
        XCTAssertEqual(surface.normals.count, 12)
        XCTAssertEqual(surface.opacity, 0.5)
        XCTAssertEqual(surface.presentationType, "SURFACE")
        XCTAssertEqual(surface.finiteVolume, "NO")
        XCTAssertEqual(surface.manifold, "YES")
        let color = try XCTUnwrap(surface.color)
        XCTAssertEqual(color.red, 1, accuracy: 0.01)
        XCTAssertEqual(color.green, 1, accuracy: 0.01)
        XCTAssertEqual(color.blue, 1, accuracy: 0.01)

        let segment = try XCTUnwrap(object.segments.first)
        XCTAssertEqual(segment.label, "Liver")
        XCTAssertEqual(segment.propertyType, "Liver")
        XCTAssertEqual(object.surfaces(of: segment).map(\.number), [7])
    }

    func testStripsFansFacetsLinesAndShortIndicesAreTakenApart() throws {
        let dataSet = surfaceSegmentation([{ builder, item in
            builder.set("SurfaceNumber", UInt32(1), in: item)
            self.points(builder, item, self.square)
            builder.sequence("SurfaceMeshPrimitivesSequence", in: item, items: [{ primitives in
                builder.sequence("TriangleStripSequence", in: primitives, items: [{ strip in
                    builder.set("LongPrimitivePointIndexList", self.longs([1, 2, 4, 3]), in: strip)
                }])
                builder.sequence("TriangleFanSequence", in: primitives, items: [{ fan in
                    builder.set("PrimitivePointIndexList", self.words([1, 2, 3, 4]), in: fan)
                }])
                builder.sequence("FacetSequence", in: primitives, items: [{ facet in
                    builder.set("LongPrimitivePointIndexList", self.longs([4, 3, 2, 1]), in: facet)
                }])
                builder.sequence("LineSequence", in: primitives, items: [{ line in
                    builder.set("LongPrimitivePointIndexList", self.longs([1, 2, 3]), in: line)
                }])
                builder.set("EdgePointIndexList", self.words([3, 4]), in: primitives)
                builder.set("LongVertexPointIndexList", self.longs([2]), in: primitives)
            }])
        }])
        let surface = try XCTUnwrap(DICOMSurfaceSegmentation(dataSet: dataSet)?.surfaces.first)
        XCTAssertEqual(surface.triangles, [
            0, 1, 3, 3, 1, 2,   // the strip: its second triangle turned back
            0, 1, 2, 0, 2, 3,   // the fan
            3, 2, 1, 3, 1, 0,   // the facet
        ])
        XCTAssertEqual(surface.edges, [2, 3, 0, 1, 1, 2])
        XCTAssertEqual(surface.vertices, [1])
    }

    func testPointsInDoublePrecisionAreRead() throws {
        var data = Data()
        for value in self.square { withUnsafeBytes(of: Double(value).bitPattern.littleEndian) { data.append(contentsOf: $0) } }
        let dataSet = surfaceSegmentation([{ builder, item in
            builder.set("SurfaceNumber", UInt32(1), in: item)
            builder.sequence("SurfacePointsSequence", in: item, items: [{ (points: DataItem) in
                builder.set("NumberOfSurfacePoints", UInt32(4), in: points)
                builder.set("DoublePointCoordinatesData", data, in: points)
            }])
            builder.sequence("SurfaceMeshPrimitivesSequence", in: item, items: [{ (primitives: DataItem) in
                builder.set("LongTrianglePointIndexList", self.longs([1, 2, 3]), in: primitives)
            }])
        }])
        let object = try XCTUnwrap(DICOMSurfaceSegmentation(dataSet: dataSet))
        XCTAssertEqual(object.issues, [])
        XCTAssertEqual(object.surfaces.first?.coordinates, square)
    }

    func testWhatASurfaceLacksIsSaid() throws {
        let dataSet = surfaceSegmentation([
            { builder, item in
                builder.set("SurfaceNumber", UInt32(1), in: item)
                self.points(builder, item, self.square)
                builder.sequence("SurfaceMeshPrimitivesSequence", in: item, items: [{ primitives in
                    // The second triangle names a fifth point: there are four.
                    builder.set("LongTrianglePointIndexList", self.longs([1, 2, 3, 1, 3, 5]), in: primitives)
                }])
            },
            { builder, item in
                builder.set("SurfaceNumber", UInt32(2), in: item)
            },
        ], declared: 3, segments: [("Liver", [1, 9])])
        let object = try XCTUnwrap(DICOMSurfaceSegmentation(dataSet: dataSet))
        XCTAssertEqual(object.surfaces.map(\.number), [1])
        XCTAssertEqual(object.surfaces[0].triangles, [0, 1, 2])
        XCTAssertTrue(object.issues.contains { $0.contains("Surface 1") && $0.contains("outside its 4 points") })
        XCTAssertTrue(object.issues.contains { $0.contains("Surface 2 has no Surface Points Sequence") })
        XCTAssertTrue(object.issues.contains { $0.contains("Number of Surfaces is 3") })
        XCTAssertTrue(object.issues.contains { $0.contains("Segment 1 refers to surface 9") })
    }

    // MARK: Tractography Results

    func testTrackSetsAreReadWithTheirTracksAndStatistics() throws {
        let builder = DICOMDataSetBuilder()
        builder.set("SOPClassUID", DICOMTractographyResults.sopClassUID)
        builder.set("FrameOfReferenceUID", "1.2.3")
        builder.set("ContentLabel", "TRACTS")
        builder.sequence("TrackSetSequence", items: [{ (set: DataItem) in
            builder.set("TrackSetNumber", UInt32(1), in: set)
            builder.set("TrackSetLabel", "CST left", in: set)
            builder.set("TrackSetDescription", "Corticospinal tract", in: set)
            builder.set("RecommendedDisplayCIELabValue", self.words([65535, 32896, 32896]), in: set)
            builder.code("TrackSetAnatomicalTypeCodeSequence", DICOMCode("T-A7093", scheme: "SRT", meaning: "Corticospinal tract"), in: set)
            builder.sequence("TrackSequence", in: set, items: [
                { (track: DataItem) in builder.set("PointCoordinatesData", self.floats([0, 0, 0, 0, 0, 3, 0, 4, 3]), in: track) },
                { (track: DataItem) in
                    builder.set("PointCoordinatesData", self.floats([1, 1, 1, 2, 1, 1]), in: track)
                    // A color of its own: black.
                    builder.set("RecommendedDisplayCIELabValue", self.words([0, 32896, 32896]), in: track)
                },
                { (track: DataItem) in builder.set("PointCoordinatesData", self.floats([1, 1]), in: track) },
            ])
            builder.sequence("TrackSetStatisticsSequence", in: set, items: [{ statistic in
                builder.code("ConceptNameCodeSequence", DICOMCode("110808", scheme: "DCM", meaning: "Fractional Anisotropy"), in: statistic)
                builder.code("ModifierCodeSequence", DICOMCode("R-00317", scheme: "SRT", meaning: "Mean"), in: statistic)
                builder.code("MeasurementUnitsCodeSequence", DICOMCode("1", scheme: "UCUM", meaning: "no units"), in: statistic)
                builder.set("FloatingPointValue", self.doubles([0.42]), in: statistic)
            }])
        }])
        let object = try XCTUnwrap(DICOMTractographyResults(dataSet: builder.finish()))
        XCTAssertEqual(object.frameOfReferenceUID, "1.2.3")
        XCTAssertEqual(object.contentLabel, "TRACTS")
        let set = try XCTUnwrap(object.trackSets.first)
        XCTAssertEqual(set.label, "CST left")
        XCTAssertEqual(set.anatomy, "Corticospinal tract")
        XCTAssertEqual(set.trackCount, 2)
        XCTAssertEqual(set.pointCount, 5)
        XCTAssertEqual(set.points(ofTrack: 0), 0..<3)
        XCTAssertEqual(set.points(ofTrack: 1), 3..<5)
        // 3 mm, then 4 mm, then 1 mm.
        XCTAssertEqual(set.totalLength, 8, accuracy: 1e-6)
        XCTAssertNotNil(set.color)
        XCTAssertNil(set.trackColors[0])
        XCTAssertEqual(try XCTUnwrap(set.trackColors[1]).red, 0, accuracy: 0.01)
        XCTAssertEqual(set.statistics, [.init(name: "Fractional Anisotropy", modifier: "Mean", value: 0.42, units: "1")])
        XCTAssertEqual(object.issues.count, 1)
        XCTAssertTrue(object.issues[0].contains("1 tracks"))
    }

    // MARK: On the plane of an image

    /// An axial image of 1 mm pixels at z, its first pixel centred on the origin.
    private func axial(z: Double) throws -> DICOMImageGeometry {
        let plane = try XCTUnwrap(DICOMImagePlane(position: [0, 0, z], orientation: [1, 0, 0, 0, 1, 0]))
        return try XCTUnwrap(DICOMImageGeometry(plane: plane, columns: 32, rows: 32, rowSpacing: 1, columnSpacing: 1,
                                                frameOfReferenceUID: "1.2.3"))
    }

    func testASurfaceCutsThePlaneOfAnImageAlongSegments() throws {
        // A tetrahedron: its base at z = 0, its apex at z = 10.
        let dataSet = surfaceSegmentation([{ builder, item in
            builder.set("SurfaceNumber", UInt32(1), in: item)
            self.points(builder, item, [0, 0, 0, 10, 0, 0, 0, 10, 0, 0, 0, 10])
            builder.sequence("SurfaceMeshPrimitivesSequence", in: item, items: [{ primitives in
                builder.set("LongTrianglePointIndexList", self.longs([1, 2, 3, 1, 2, 4, 2, 3, 4, 3, 1, 4]), in: primitives)
            }])
        }])
        let surface = try XCTUnwrap(DICOMSurfaceSegmentation(dataSet: dataSet)?.surfaces.first)
        // Halfway up, the three sides are cut: a triangle of half the size.
        let cut = surface.intersection(with: try axial(z: 5))
        XCTAssertEqual(cut.count, 3)
        let ends = cut.flatMap { [$0.0, $0.1] }.map { "\(Int($0.column.rounded())),\(Int($0.row.rounded()))" }
        XCTAssertEqual(Set(ends), ["0,0", "5,0", "0,5"])
        // Above the apex, nothing.
        XCTAssertTrue(surface.intersection(with: try axial(z: 11)).isEmpty)
    }

    func testTracksGiveTheirValuesTrackByTrackAndPointByPoint() throws {
        let builder = DICOMDataSetBuilder()
        builder.set("SOPClassUID", DICOMTractographyResults.sopClassUID)
        builder.sequence("TrackSetSequence", items: [{ (set: DataItem) in
            builder.sequence("TrackSequence", in: set, items: [
                { (track: DataItem) in
                    builder.set("PointCoordinatesData", self.floats([0, 0, 0, 0, 0, 3]), in: track)
                    // A color a point: white, then black.
                    builder.set("RecommendedDisplayCIELabValueList", self.words([65535, 32896, 32896, 0, 32896, 32896]), in: track)
                },
                // No points: not read, its values left out.
                { (track: DataItem) in builder.set("PointCoordinatesData", self.floats([1, 1]), in: track) },
                { (track: DataItem) in builder.set("PointCoordinatesData", self.floats([1, 1, 1, 2, 1, 1, 3, 1, 1]), in: track) },
            ])
            builder.sequence("TrackingAlgorithmIdentificationSequence", in: set, items: [{ (algorithm: DataItem) in
                builder.code("AlgorithmFamilyCodeSequence", DICOMCode("113228", scheme: "DCM", meaning: "Deterministic"), in: algorithm)
                builder.set("AlgorithmVersion", "2.1", in: algorithm)
                builder.set("AlgorithmName", "Synthetic tracker", in: algorithm)
            }])
            builder.sequence("MeasurementsSequence", in: set, items: [{ (measurement: DataItem) in
                builder.code("ConceptNameCodeSequence", DICOMCode("110808", scheme: "DCM", meaning: "Fractional Anisotropy"), in: measurement)
                builder.sequence("MeasurementValuesSequence", in: measurement, items: [
                    { (values: DataItem) in builder.set("FloatingPointValues", self.floats([0.2, 0.4]), in: values) },
                    { (values: DataItem) in builder.set("FloatingPointValues", self.floats([0.9]), in: values) },
                    { (values: DataItem) in
                        builder.set("FloatingPointValues", self.floats([0.6]), in: values)
                        builder.set("TrackPointIndexList", self.longs([2]), in: values)
                    },
                ])
            }])
            builder.sequence("TrackStatisticsSequence", in: set, items: [{ (statistic: DataItem) in
                builder.code("ConceptNameCodeSequence", DICOMCode("110808", scheme: "DCM", meaning: "Fractional Anisotropy"), in: statistic)
                builder.code("ModifierCodeSequence", DICOMCode("R-00317", scheme: "SRT", meaning: "Mean"), in: statistic)
                builder.set("FloatingPointValues", self.floats([0.3, 0.9, 0.6]), in: statistic)
            }])
            builder.code("DiffusionAcquisitionCodeSequence", DICOMCode("113231", scheme: "DCM", meaning: "Single Shell"), in: set)
            builder.code("DiffusionModelCodeSequence", DICOMCode("113232", scheme: "DCM", meaning: "DTI"), in: set)
        }])
        let object = try XCTUnwrap(DICOMTractographyResults(dataSet: builder.finish()))
        let set = try XCTUnwrap(object.trackSets.first)
        XCTAssertEqual(set.trackCount, 2)
        // Point by point on the first track; none on the other.
        XCTAssertEqual(try XCTUnwrap(set.color(ofPoint: 0)).red, 1, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(set.color(ofPoint: 1)).red, 0, accuracy: 0.01)
        XCTAssertNil(set.color(ofPoint: 2))
        XCTAssertEqual(set.pointColors.count, set.pointCount * 3)
        // The values of the track without points are left out.
        XCTAssertEqual(set.trackStatistics.first?.values, [0.3, 0.6])
        XCTAssertEqual(set.trackStatistics.first?.modifier, "Mean")
        XCTAssertEqual(try XCTUnwrap(set.trackStatistics.first?.summary).mean, 0.45, accuracy: 1e-6)
        let measurement = try XCTUnwrap(set.measurements.first)
        XCTAssertEqual(measurement.name, "Fractional Anisotropy")
        XCTAssertEqual(measurement.values, [[0.2, 0.4], [0.6]])
        XCTAssertNil(measurement.pointIndices[0])
        XCTAssertEqual(measurement.pointIndices[1], [2])
        XCTAssertEqual(try XCTUnwrap(measurement.summary).maximum, 0.6, accuracy: 1e-6)
        XCTAssertEqual(set.diffusionAcquisition, "Single Shell")
        XCTAssertEqual(set.diffusionModel, "DTI")
        XCTAssertEqual(set.algorithms, ["Synthetic tracker 2.1 (Deterministic)"])
        XCTAssertEqual(object.issues, ["Track set 1: 1 tracks without points, or whose data is not triplets"])
        // Each part on a plane says the point it ends at: the first track crosses it too.
        XCTAssertEqual(set.pieces(on: try axial(z: 1), tolerance: 0.5).map(\.point), [1, 3, 4])
    }

    func testTracksShowWhereTheyCrossTheSlabOfAnImage() throws {
        let builder = DICOMDataSetBuilder()
        builder.set("SOPClassUID", DICOMTractographyResults.sopClassUID)
        builder.sequence("TrackSetSequence", items: [{ (set: DataItem) in
            builder.sequence("TrackSequence", in: set, items: [
                // Straight up through the plane, from z = -10 to z = 10.
                { (track: DataItem) in builder.set("PointCoordinatesData", self.floats([4, 6, -10, 4, 6, 10]), in: track) },
                // In the plane.
                { (track: DataItem) in builder.set("PointCoordinatesData", self.floats([1, 1, 0, 9, 1, 0]), in: track) },
                // Far above.
                { (track: DataItem) in builder.set("PointCoordinatesData", self.floats([1, 1, 20, 9, 1, 20]), in: track) },
            ])
        }])
        let set = try XCTUnwrap(DICOMTractographyResults(dataSet: builder.finish())?.trackSets.first)
        let parts = set.segments(on: try axial(z: 0), tolerance: 1)
        XCTAssertEqual(parts.count, 2)
        XCTAssertEqual(set.pieces(on: try axial(z: 0), tolerance: 1).map(\.track), [0, 1])
        // The first is cut to the slab: a point of the image, seen end on.
        XCTAssertEqual(parts[0].0.column, 4, accuracy: 1e-6)
        XCTAssertEqual(parts[0].1.row, 6, accuracy: 1e-6)
        XCTAssertEqual(parts[1].0.column, 1, accuracy: 1e-6)
        XCTAssertEqual(parts[1].1.column, 9, accuracy: 1e-6)
    }
}
