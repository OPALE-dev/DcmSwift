import XCTest
@testable import DcmSwift

/// Microscopy Bulk Simple Annotations (PS3.3 A.87, C.37.1.2): synthetic
/// objects written here, ten thousand polygons among them, read back.
final class DcmSwiftBulkAnnotationsTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("dcmswift-ann-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private static func bytes<T: FixedWidthInteger>(_ values: [T]) -> Data {
        var data = Data(capacity: values.count * MemoryLayout<T>.size)
        for value in values { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        return data
    }
    private static func of(_ values: [Float]) -> Data { bytes(values.map(\.bitPattern)) }
    private static func od(_ values: [Double]) -> Data { bytes(values.map(\.bitPattern)) }
    private static func ol(_ values: [Int]) -> Data { bytes(values.map { UInt32($0) }) }

    /// A group of the Annotation Group Sequence.
    private struct GroupSpec {
        var number = 1
        var label = "Nuclei"
        var graphicType: String? = "POLYGON"
        var count: Int?
        var coordinates: Data?
        var double = false
        var indices: [Int]?
        var color: [UInt16]?
        var commonZ: [Double]?
        var measurements: [(name: String, unit: String, values: [Float], indices: [Int]?)] = []
    }

    private func annotations(coordinateType: String? = "2D", origin: String? = "VOLUME", reference: (uid: String, frame: Int?)? = ("1.2.3.4.0", nil),
                             frameOfReference: String? = "1.2.3.4.9", groups: [GroupSpec]) throws -> DataSet {
        let builder = DICOMDataSetBuilder()
        builder.set("SOPClassUID", [DICOMBulkAnnotations.sopClassUID])
        builder.set("SOPInstanceUID", ["1.2.826.0.1.3680043.10.1561.334.1"])
        builder.set("SeriesInstanceUID", ["1.2.826.0.1.3680043.10.1561.334"])
        builder.set("Modality", ["ANN"])
        if let frameOfReference { builder.set("FrameOfReferenceUID", [frameOfReference]) }
        builder.set("ContentLabel", ["SEGMENTED"])
        if let coordinateType { builder.set("AnnotationCoordinateType", [coordinateType]) }
        if let origin { builder.set("PixelOriginInterpretation", [origin]) }
        if let reference {
            builder.sequence("ReferencedImageSequence", items: [{ item in
                builder.set("ReferencedSOPClassUID", ["1.2.840.10008.5.1.4.1.1.77.1.6"], in: item)
                builder.set("ReferencedSOPInstanceUID", [reference.uid], in: item)
                if let frame = reference.frame { builder.set("ReferencedFrameNumber", ["\(frame)"], in: item) }
            }])
        }
        builder.sequence("AnnotationGroupSequence", items: groups.map { spec in { item in
            builder.set("AnnotationGroupNumber", UInt16(spec.number), in: item)
            builder.set("AnnotationGroupUID", ["1.2.826.0.1.3680043.10.1561.334.2.\(spec.number)"], in: item)
            builder.set("AnnotationGroupLabel", [spec.label], in: item)
            builder.set("AnnotationGroupGenerationType", ["AUTOMATIC"], in: item)
            builder.code("AnnotationPropertyCategoryCodeSequence", DICOMCode("91723000", scheme: "SCT", meaning: "Anatomical structure"), in: item)
            builder.code("AnnotationPropertyTypeCodeSequence", DICOMCode("84640000", scheme: "SCT", meaning: "Nucleus"), in: item)
            if let type = spec.graphicType { builder.set("GraphicType", [type], in: item) }
            if let count = spec.count { builder.set("NumberOfAnnotations", UInt32(count), in: item) }
            builder.set("AnnotationAppliesToAllOpticalPaths", ["YES"], in: item)
            if coordinateType == "3D" { builder.set("AnnotationAppliesToAllZPlanes", ["NO"], in: item) }
            if let z = spec.commonZ { builder.set("CommonZCoordinateValue", Self.od(z), vr: .FD, in: item) }
            if let data = spec.coordinates {
                builder.set(spec.double ? "DoublePointCoordinatesData" : "PointCoordinatesData", data, vr: spec.double ? .OD : .OF, in: item)
            }
            if let indices = spec.indices { builder.set("LongPrimitivePointIndexList", Self.ol(indices), vr: .OL, in: item) }
            if let color = spec.color { builder.set("RecommendedDisplayCIELabValue", Self.bytes(color), vr: .US, in: item) }
            if !spec.measurements.isEmpty {
                builder.sequence("MeasurementsSequence", in: item, items: spec.measurements.map { measure in { measurement in
                    builder.code("ConceptNameCodeSequence", DICOMCode(measure.name, scheme: "SCT", meaning: measure.name), in: measurement)
                    builder.code("MeasurementUnitsCodeSequence", DICOMCode(measure.unit, scheme: "UCUM", meaning: measure.unit), in: measurement)
                    builder.sequence("MeasurementValuesSequence", in: measurement, items: [{ values in
                        builder.set("FloatingPointValues", Self.of(measure.values), vr: .OF, in: values)
                        if let indices = measure.indices { builder.set("AnnotationIndexList", Self.ol(indices), vr: .OL, in: values) }
                    }])
                } })
            }
        } })
        return builder.finish()
    }

    private func write(_ dataSet: DataSet) throws -> URL {
        dataSet.transferSyntax = TransferSyntax(TransferSyntax.explicitVRLittleEndian)
        dataSet.hasPreamble = true
        _ = dataSet.set(value: "1.2.826.0.1.3680043.10.999", forTagName: "ImplementationClassUID")
        let url = folder.appendingPathComponent("annotations.dcm")
        XCTAssertTrue(try DicomOutputStream(url: url).write(dataset: dataSet))
        return url
    }

    /// Ten thousand hexagons on a grid of 100 × 100, 30 pixels apart.
    static func hexagons(_ count: Int = 10_000) -> (coordinates: [Float], indices: [Int]) {
        var coordinates: [Float] = []
        coordinates.reserveCapacity(count * 12)
        var indices: [Int] = []
        for index in 0..<count {
            indices.append(coordinates.count + 1)
            let cx = Float(index % 100) * 30 + 15, cy = Float(index / 100) * 30 + 15
            for corner in 0..<6 {
                let angle = Float(corner) * .pi / 3
                coordinates += [cx + 10 * cos(angle), cy + 10 * sin(angle)]
            }
        }
        return (coordinates, indices)
    }

    func testTenThousandPolygonsAreReadInBulk() throws {
        let hexagons = Self.hexagons()
        let areas = (0..<10_000).map { Float($0) / 10 }
        let polygons = GroupSpec(number: 1, label: "Nuclei", count: 10_000, coordinates: Self.of(hexagons.coordinates), indices: hexagons.indices,
                                 color: [0x8000, 0xC000, 0x4000],
                                 measurements: [("Area", "um2", areas, nil), ("Roundness", "1", [0.5, 0.75], [2, 10_000])])
        let points = GroupSpec(number: 2, label: "Mitoses", graphicType: "POINT", count: 3, coordinates: Self.od([1, 2, 3.5, 4.25, 5, 6]), double: true)
        let url = try write(try annotations(groups: [polygons, points]))

        let start = Date()
        let file = try DicomFile(tolerantlyReadingPath: url.path, bulkDataLoadingPolicy: .lazy(minimumLength: 512))
        let read = try DICOMBulkAnnotations(dataSet: XCTUnwrap(file.dataset))
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertLessThan(elapsed, 5, "10 000 polygons read in \(elapsed) s")
        XCTAssertTrue(DICOMBulkAnnotations.isBulkAnnotations(try XCTUnwrap(file.dataset)))
        XCTAssertTrue(read.issues.isEmpty, "\(read.issues)")
        XCTAssertEqual(read.coordinateType, .twoDimensional)
        XCTAssertEqual(read.pixelOrigin, .volume)
        XCTAssertEqual(read.referencedImage, .init(sopClassUID: "1.2.840.10008.5.1.4.1.1.77.1.6", sopInstanceUID: "1.2.3.4.0", frame: nil))
        XCTAssertEqual(read.contentLabel, "SEGMENTED")
        XCTAssertEqual(read.groups.count, 2)

        let nuclei = read.groups[0]
        XCTAssertEqual(nuclei.graphicType, .polygon)
        XCTAssertEqual([nuclei.number, nuclei.count, nuclei.pointCount, nuclei.dimensions], [1, 10_000, 60_000, 2])
        XCTAssertEqual(nuclei.points(of: 9_999), 59_994..<60_000)
        // The first corner of the polygon 101: second row, second column.
        let corner = nuclei.point(nuclei.points(of: 101).lowerBound)
        XCTAssertEqual(corner.x, 55, accuracy: 1e-4)
        XCTAssertEqual(corner.y, 45, accuracy: 1e-4)
        XCTAssertNil(nuclei.z(of: 0))
        XCTAssertEqual(nuclei.type?.meaning, "Nucleus")
        XCTAssertEqual(nuclei.generationType, "AUTOMATIC")
        XCTAssertEqual(nuclei.displayColor?.scaled, [0x8000, 0xC000, 0x4000])
        XCTAssertEqual(nuclei.measurements.map { $0.name?.value }, ["Area", "Roundness"])
        XCTAssertEqual(nuclei.measurements[0].unit?.value, "um2")
        XCTAssertEqual(nuclei.measurements[0].value(of: 1234), 123.4)
        // Values for a subset: annotations 2 and 10 000, from 1.
        XCTAssertEqual(nuclei.measurements[1].value(of: 1), 0.5)
        XCTAssertEqual(nuclei.measurements[1].value(of: 9_999), 0.75)
        XCTAssertNil(nuclei.measurements[1].value(of: 0))
        let boxes = nuclei.boundingBoxes()
        XCTAssertEqual(boxes.count, 40_000)
        XCTAssertEqual(boxes[0], 5, accuracy: 1e-4)
        XCTAssertEqual(boxes[2], 25, accuracy: 1e-4)

        let mitoses = read.groups[1]
        XCTAssertEqual(mitoses.graphicType, .point)
        XCTAssertEqual(mitoses.count, 3)
        XCTAssertEqual(mitoses.point(1).x, 3.5)
        XCTAssertEqual(mitoses.point(1).y, 4.25)
    }

    func testRectanglesEllipsesAndThreeDimensionalPoints() throws {
        // Two rectangles, one ellipse; 3D points with their own Z, and 2D ones at a common Z.
        let rectangles = GroupSpec(number: 1, label: "Regions", graphicType: "RECTANGLE", count: 2,
                                   coordinates: Self.of([0, 0, 10, 0, 10, 10, 0, 10, 20, 20, 30, 20, 30, 30, 20, 30]))
        let ellipse = GroupSpec(number: 2, label: "Cells", graphicType: "ELLIPSE", count: 1, coordinates: Self.of([0, 5, 10, 5, 5, 3, 5, 7]))
        let planar = try DICOMBulkAnnotations(dataSet: try annotations(groups: [rectangles, ellipse]))
        XCTAssertEqual(planar.groups.map(\.count), [2, 1])
        XCTAssertEqual(planar.groups[0].points(of: 1), 4..<8)

        let solid = GroupSpec(number: 1, label: "Points", graphicType: "POINT", count: 2, coordinates: Self.od([1, 2, 0.01, 3, 4, 0.02]), double: true)
        let flat = GroupSpec(number: 2, label: "Flat", graphicType: "POINT", count: 2, coordinates: Self.od([1, 2, 3, 4]), double: true, commonZ: [0.005])
        let space = try DICOMBulkAnnotations(dataSet: try annotations(coordinateType: "3D", origin: nil, reference: nil, groups: [solid, flat]))
        XCTAssertEqual(space.coordinateType, .threeDimensional)
        XCTAssertNil(space.pixelOrigin)
        XCTAssertEqual(space.groups.map(\.dimensions), [3, 2])
        XCTAssertEqual(space.groups[0].z(of: 1), 0.02)
        XCTAssertEqual(space.groups[1].z(of: 1), 0.005)
        XCTAssertEqual(space.groups[0].appliesToAllZPlanes, false)
        XCTAssertTrue(space.issues.isEmpty, "\(space.issues)")
    }

    /// A tiled image of 400 × 300 pixels in tiles of 100 × 100, placed on the slide.
    private func slideImage(uid: String, columns: Int, rows: Int, spacing: Double) throws -> DICOMSlideImage {
        let builder = DICOMDataSetBuilder()
        builder.set("SOPClassUID", [DICOMSlideImage.sopClassUID])
        builder.set("SOPInstanceUID", [uid])
        builder.set("FrameOfReferenceUID", ["1.2.3.4.9"])
        builder.set("ImageType", ["ORIGINAL", "PRIMARY", "VOLUME", "NONE"])
        builder.set("Rows", UInt16(100))
        builder.set("Columns", UInt16(100))
        let frames = ((columns + 99) / 100) * ((rows + 99) / 100)
        builder.set("NumberOfFrames", ["\(frames)"])
        builder.set("TotalPixelMatrixColumns", UInt32(columns))
        builder.set("TotalPixelMatrixRows", UInt32(rows))
        builder.set("DimensionOrganizationType", ["TILED_FULL"])
        // Along a row (columns increasing), +Y of the slide; down a column (rows increasing), +X.
        builder.set("ImageOrientationSlide", ["0", "1", "0", "1", "0", "0"])
        builder.sequence("TotalPixelMatrixOriginSequence", items: [{ item in
            builder.set("XOffsetInSlideCoordinateSystem", ["20"], in: item)
            builder.set("YOffsetInSlideCoordinateSystem", ["40"], in: item)
        }])
        builder.sequence("SharedFunctionalGroupsSequence", items: [{ item in
            builder.sequence("PixelMeasuresSequence", in: item, items: [{ builder.set("PixelSpacing", ["\(spacing)", "\(spacing)"], in: $0) }])
        }])
        return try DICOMSlideImage(dataSet: builder.finish())
    }

    func testAnnotationsArePlacedOnTheLargestLevel() throws {
        let base = try slideImage(uid: "1.2.3.4.0", columns: 400, rows: 300, spacing: 0.001)
        let half = try slideImage(uid: "1.2.3.4.1", columns: 200, rows: 150, spacing: 0.002)
        XCTAssertEqual(base.imageOrientation, [0, 1, 0, 1, 0, 0])
        XCTAssertEqual(base.totalPixelMatrixOrigin?.x, 20)
        let slide = DICOMSlidePyramid(images: [half, base])
        let point = GroupSpec(number: 1, label: "P", graphicType: "POINT", count: 1, coordinates: Self.of([10, 20]))

        // On the half level, scaled to the largest.
        let onHalf = try DICOMBulkAnnotations(dataSet: try annotations(reference: ("1.2.3.4.1", nil), groups: [point]))
        XCTAssertTrue(slide.contains(onHalf))
        let scaled = try XCTUnwrap(slide.placement(of: onHalf)).apply(x: 10, y: 20)
        XCTAssertEqual([scaled.x, scaled.y], [20, 40])

        // From the top left corner of frame 6 of the largest level: column 1, row 1 of a 4 × 3 grid.
        let onFrame = try DICOMBulkAnnotations(dataSet: try annotations(origin: "FRAME", reference: ("1.2.3.4.0", 6), groups: [point]))
        let framed = try XCTUnwrap(slide.placement(of: onFrame)).apply(x: 10, y: 20)
        XCTAssertEqual([framed.x, framed.y], [110, 120])

        // 3D: X down the rows, Y along the columns, 1 µm a pixel, from (20, 40) mm.
        let solid = GroupSpec(number: 1, label: "P", graphicType: "POINT", count: 1, coordinates: Self.od([20.05, 40.1]), double: true, commonZ: [0])
        let inSpace = try DICOMBulkAnnotations(dataSet: try annotations(coordinateType: "3D", origin: nil, reference: nil, groups: [solid]))
        XCTAssertTrue(slide.contains(inSpace))
        let placed = try XCTUnwrap(slide.placement(of: inSpace)).apply(x: 20.05, y: 40.1)
        XCTAssertEqual(placed.x, 100, accuracy: 1e-6)
        XCTAssertEqual(placed.y, 50, accuracy: 1e-6)

        // Another slide: neither its image nor its Frame of Reference.
        let elsewhere = try DICOMBulkAnnotations(dataSet: try annotations(reference: ("9.9", nil), frameOfReference: "9.9.9", groups: [point]))
        XCTAssertFalse(slide.contains(elsewhere))
        XCTAssertNil(slide.placement(of: elsewhere))
    }

    func testDeviantAnnotationsAreReadAsFarAsTheyGo() throws {
        // A polygon list out of order, a count that does not match, values short of the annotations.
        let polygons = GroupSpec(number: 1, label: "Odd", count: 4, coordinates: Self.of([0, 0, 1, 0, 1, 1, 5, 5, 6, 5, 6, 6, 7]),
                                 indices: [1, 7, 3], measurements: [("Area", "um2", [1], nil)])
        let lines = GroupSpec(number: 2, label: "Lines", graphicType: "POLYLINE", coordinates: Self.of([0, 0, 1, 1, 2, 2]))
        let unknown = GroupSpec(number: 3, label: "Arcs", graphicType: "ARC", coordinates: Self.of([0, 0]))
        let empty = GroupSpec(number: 4, label: "Empty", coordinates: nil)
        let read = try DICOMBulkAnnotations(dataSet: try annotations(coordinateType: nil, origin: nil, reference: nil, groups: [polygons, lines, unknown, empty]))
        XCTAssertEqual(read.coordinateType, .twoDimensional)
        XCTAssertEqual(read.pixelOrigin, .volume)
        XCTAssertEqual(read.groups.map(\.label), ["Odd", "Lines", "Arcs"])
        // An odd value left out; the index 3 after 7 left out: two polygons of three points.
        XCTAssertEqual(read.groups[0].count, 2)
        XCTAssertEqual(read.groups[0].points(of: 1), 3..<6)
        XCTAssertEqual(read.groups[0].measurements[0].value(of: 0), 1)
        XCTAssertNil(read.groups[0].measurements[0].value(of: 1))
        // Without an index list, the polyline is one annotation; an unknown type is read as points.
        XCTAssertEqual(read.groups[1].count, 1)
        XCTAssertEqual(read.groups[2].graphicType, .point)
        XCTAssertGreaterThanOrEqual(read.issues.count, 8, "\(read.issues)")
        XCTAssertThrowsError(try DICOMBulkAnnotations(dataSet: try annotations(groups: [])))
    }
}
