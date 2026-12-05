import XCTest
@testable import DcmSwift

/// VL Whole Slide Microscopy images (PS3.3 A.32.8, C.8.12.4): a synthetic
/// three-level pyramid written here, its tiles placed and read one by one.
final class DcmSwiftWholeSlideTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("dcmswift-wsi-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// The value of every pixel of a tile: its level, its frame.
    private static func value(level: Int, frame: Int) -> UInt8 { UInt8(level * 64 + frame) }

    /// A level of the slide: tiles of 16 × 16, 8-bit gray, written TILED_FULL in native Pixel Data,
    /// or RLE with an Extended Offset Table.
    private func level(
        _ level: Int, columns: Int, rows: Int, kind: String = "VOLUME", rle: Bool = false, spacing: Double? = 0.001,
        focalPlanes: Int = 1, paths: [String] = ["1"], sparse: [(column: Int, row: Int, z: Double, path: String)]? = nil
    ) throws -> URL {
        let tile = 16
        let builder = DICOMDataSetBuilder()
        let grid = ((columns + tile - 1) / tile) * ((rows + tile - 1) / tile)
        let frames = sparse?.count ?? grid * focalPlanes * paths.count
        builder.set("SOPClassUID", [DICOMSlideImage.sopClassUID])
        builder.set("SOPInstanceUID", ["1.2.826.0.1.3680043.10.1561.333.\(level)"])
        builder.set("SeriesInstanceUID", ["1.2.826.0.1.3680043.10.1561.333"])
        builder.set("FrameOfReferenceUID", ["1.2.826.0.1.3680043.10.1561.333.9"])
        builder.set("PyramidUID", ["1.2.826.0.1.3680043.10.1561.333.8"])
        builder.set("ContainerIdentifier", ["SLIDE-1"])
        builder.set("ImageType", ["DERIVED", "PRIMARY", kind, "NONE"])
        builder.set("Rows", UInt16(tile))
        builder.set("Columns", UInt16(tile))
        builder.set("SamplesPerPixel", UInt16(1))
        builder.set("PhotometricInterpretation", ["MONOCHROME2"])
        builder.set("BitsAllocated", UInt16(8))
        builder.set("BitsStored", UInt16(8))
        builder.set("HighBit", UInt16(7))
        builder.set("PixelRepresentation", UInt16(0))
        builder.set("NumberOfFrames", ["\(frames)"])
        builder.set("TotalPixelMatrixColumns", UInt32(columns))
        builder.set("TotalPixelMatrixRows", UInt32(rows))
        builder.set("TotalPixelMatrixFocalPlanes", UInt32(focalPlanes))
        builder.set("DimensionOrganizationType", [sparse == nil ? "TILED_FULL" : "TILED_SPARSE"])
        builder.sequence("OpticalPathSequence", items: paths.map { id in { builder.set("OpticalPathIdentifier", [id], in: $0) } })
        builder.set("NumberOfOpticalPaths", UInt16(paths.count))
        builder.sequence("SharedFunctionalGroupsSequence", items: [{ item in
            builder.sequence("PixelMeasuresSequence", in: item, items: [{ measures in
                if let spacing { builder.set("PixelSpacing", ["\(spacing)", "\(spacing)"], in: measures) }
                builder.set("SpacingBetweenSlices", ["0.002"], in: measures)
            }])
            if sparse == nil {
                builder.sequence("PlanePositionSlideSequence", in: item, items: [{ builder.set("ZOffsetInSlideCoordinateSystem", ["1"], in: $0) }])
            }
        }])
        if let sparse {
            builder.sequence("PerFrameFunctionalGroupsSequence", items: sparse.map { place in { item in
                builder.sequence("PlanePositionSlideSequence", in: item, items: [{ position in
                    builder.set("ColumnPositionInTotalImagePixelMatrix", Data(withUnsafeBytes(of: Int32(place.column + 1).littleEndian, Array.init)), vr: .SL, in: position)
                    builder.set("RowPositionInTotalImagePixelMatrix", Data(withUnsafeBytes(of: Int32(place.row + 1).littleEndian, Array.init)), vr: .SL, in: position)
                    builder.set("ZOffsetInSlideCoordinateSystem", ["\(place.z)"], in: position)
                }])
                builder.sequence("OpticalPathIdentificationSequence", in: item, items: [{ builder.set("OpticalPathIdentifier", [place.path], in: $0) }])
            } })
        }
        let dataSet = builder.finish()
        let tiles = (0..<frames).map { Data(repeating: Self.value(level: level, frame: $0), count: tile * tile) }
        if rle {
            dataSet.transferSyntax = TransferSyntax(DICOMRLECodec.transferSyntaxUID)
            let layout = DICOMPixelDescription(rows: tile, columns: tile, samplesPerPixel: 1, photometricInterpretation: .monochrome2,
                                               bitsAllocated: 8, bitsStored: 8, highBit: 7, isSigned: false, planarConfiguration: 0,
                                               numberOfFrames: 1)
            let encoded = try tiles.map { try DICOMRLECodec().encode($0, description: layout) }
            let sequence = PixelSequence(withTag: DataTag(withGroup: "7fe0", element: "0010"))
            sequence.vr = .OB
            sequence.length = -1
            for value in [Data()] + encoded {
                let item = DataItem(withTag: DataTag(withGroup: "fffe", element: "e000"), parent: sequence)
                item.data = value
                item.length = value.count
                sequence.items.append(item)
            }
            var offsets: [UInt64] = []
            var position: UInt64 = 0
            for data in encoded { offsets.append(position); position += UInt64(8 + data.count) }
            func ov(_ values: [UInt64]) -> Data {
                values.reduce(into: Data()) { data, value in data.append(contentsOf: (0..<8).map { UInt8((value >> (8 * UInt64($0))) & 0xFF) }) }
            }
            builder.set("ExtendedOffsetTable", ov(offsets), vr: .OV)
            builder.set("ExtendedOffsetTableLengths", ov(encoded.map { UInt64($0.count) }), vr: .OV)
            dataSet.add(element: sequence)
        } else {
            dataSet.transferSyntax = TransferSyntax(TransferSyntax.explicitVRLittleEndian)
            builder.set("PixelData", tiles.reduce(Data(), +), vr: .OB)
        }
        dataSet.sortElements()
        dataSet.hasPreamble = true
        _ = dataSet.set(value: "1.2.826.0.1.3680043.10.999", forTagName: "ImplementationClassUID")
        let url = folder.appendingPathComponent("level-\(level).dcm")
        XCTAssertTrue(try DicomOutputStream(url: url).write(dataset: dataSet))
        return url
    }

    /// Three levels of 64 × 48, 32 × 24 (RLE, Extended Offset Table) and 16 × 12, a label.
    private func pyramid() throws -> [URL] {
        [try level(0, columns: 64, rows: 48), try level(1, columns: 32, rows: 24, rle: true, spacing: nil),
         try level(2, columns: 16, rows: 12, kind: "THUMBNAIL", spacing: nil), try level(3, columns: 16, rows: 16, kind: "LABEL", spacing: nil)]
    }

    func testTilesOfATiledFullMatrixAreInRowOrder() throws {
        let reader = try DICOMSlideTileReader(url: try level(0, columns: 64, rows: 48))
        let image = reader.image
        XCTAssertEqual(image.kind, .volume)
        XCTAssertEqual(image.organization, .tiledFull)
        XCTAssertEqual([image.totalColumns, image.totalRows, image.gridColumns, image.gridRows], [64, 48, 4, 3])
        XCTAssertEqual(image.tiles.count, 12)
        // Frame 5: second column, second row.
        XCTAssertEqual(image.tiles[5], .init(frame: 5, column: 16, row: 16, focalPlane: 0, opticalPath: 0))
        XCTAssertEqual(image.pixelSpacing?.row, 0.001)
        XCTAssertEqual(image.focalPlanes, [1])
        XCTAssertTrue(image.issues.isEmpty, "\(image.issues)")
        // A region across four tiles.
        let region = image.tiles(columns: 10..<20, rows: 20..<40)
        XCTAssertEqual(Set(region.map(\.frame)), [4, 5, 8, 9])
        XCTAssertEqual(reader.decodedTileCount, 0)
    }

    func testFocalPlanesAndOpticalPathsVarySlowerThanTheTiles() throws {
        let image = try DICOMSlideTileReader(url: try level(0, columns: 32, rows: 16, focalPlanes: 2, paths: ["R", "G"])).image
        XCTAssertEqual(image.tiles.count, 8)
        // Two tiles a plane; planes, then paths.
        XCTAssertEqual(image.tiles[3], .init(frame: 3, column: 16, row: 0, focalPlane: 1, opticalPath: 0))
        XCTAssertEqual(image.tiles[6], .init(frame: 6, column: 0, row: 0, focalPlane: 1, opticalPath: 1))
        // Z at 1 µm, the next plane 2 µm further (Spacing Between Slices of 0.002 mm).
        XCTAssertEqual(image.focalPlanes, [1, 3])
        XCTAssertEqual(image.opticalPaths.map(\.identifier), ["R", "G"])
        XCTAssertEqual(image.tiles(columns: 0..<32, rows: 0..<16, focalPlane: 1, opticalPath: 1).map(\.frame), [6, 7])
    }

    func testSparseTilesArePlacedByTheirPlanePosition() throws {
        let places: [(column: Int, row: Int, z: Double, path: String)] = [
            (16, 0, 0, "1"), (0, 0, 0, "1"), (8, 16, 0, "1"), (0, 0, 2.5, "1"), (0, 0, 0, "2"),
        ]
        let image = try DICOMSlideTileReader(url: try level(0, columns: 32, rows: 32, paths: ["1", "2"], sparse: places)).image
        XCTAssertEqual(image.organization, .tiledSparse)
        XCTAssertEqual(image.tiles[2], .init(frame: 2, column: 8, row: 16, focalPlane: 0, opticalPath: 0))
        XCTAssertEqual(image.focalPlanes, [0, 2.5])
        XCTAssertTrue(image.focalPlanesHaveOffsets)
        XCTAssertEqual(image.tiles[3].focalPlane, 1)
        XCTAssertEqual(image.tiles[4].opticalPath, 1)
        // A tile off the grid reaches a region from the bucket before it.
        XCTAssertEqual(image.tiles(columns: 20..<22, rows: 20..<22).map(\.frame), [2])
        XCTAssertEqual(Set(image.tiles(columns: 0..<32, rows: 0..<8).map(\.frame)), [0, 1])
    }

    func testAThreeLevelPyramidIsReadATileAtATime() throws {
        let readers = try pyramid().map { try DICOMSlideTileReader(url: $0) }
        let pyramids = DICOMSlidePyramid.pyramids(of: readers.map(\.image))
        XCTAssertEqual(pyramids.count, 1)
        let slide = try XCTUnwrap(pyramids.first)
        XCTAssertEqual(slide.levels.map(\.totalColumns), [64, 32, 16])
        XCTAssertEqual(slide.levels.map(\.tileCount), [12, 4, 1])
        XCTAssertEqual(slide.labels.count, 1)
        XCTAssertEqual(slide.downsample(of: 2), 4)
        // The level from the scale: full size, half, a quarter and less.
        XCTAssertEqual([1, 0.9, 0.5, 0.3, 0.25, 0.1].map(slide.level(forScale:)), [0, 0, 1, 1, 2, 2])
        // The spacing of the smaller levels from that of the largest.
        XCTAssertEqual(slide.pixelSpacing(of: 1)?.column ?? 0, 0.002, accuracy: 1e-12)

        // The tiles of a region of the middle level, RLE, located by the Extended Offset Table.
        let tiles = slide.tiles(level: 1, columns: 20..<32, rows: 0..<10)
        XCTAssertEqual(tiles.map(\.tile.frame), [1])
        let middle = readers[1]
        let rendered = try middle.render(frame: tiles[0].tile.frame)
        XCTAssertEqual([rendered.width, rendered.height], [16, 16])
        XCTAssertEqual(rendered.pixels.first, Self.value(level: 1, frame: 1))
        XCTAssertEqual(try readers[0].render(frame: 11).pixels.last, Self.value(level: 0, frame: 11))
        // Only the tiles asked were decoded.
        XCTAssertEqual(readers.map(\.decodedTileCount), [1, 1, 0, 0])
    }

    func testADeviantSlideIsReadAsFarAsItGoes() throws {
        let builder = DICOMDataSetBuilder()
        builder.set("SOPClassUID", [DICOMSlideImage.sopClassUID])
        builder.set("Rows", UInt16(8))
        builder.set("Columns", UInt16(8))
        builder.set("NumberOfFrames", ["3"])
        builder.set("TotalPixelMatrixColumns", UInt32(16))
        builder.set("TotalPixelMatrixRows", UInt32(16))
        let image = try DICOMSlideImage(dataSet: builder.finish())
        // No Dimension Organization Type: TILED_FULL, three frames of four tiles.
        XCTAssertEqual(image.organization, .tiledFull)
        XCTAssertEqual(image.tiles.count, 3)
        XCTAssertEqual(image.issues.count, 2)
        XCTAssertThrowsError(try DICOMSlideImage(dataSet: DataSet()))
    }
}
