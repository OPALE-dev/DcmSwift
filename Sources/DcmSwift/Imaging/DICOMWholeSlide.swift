//
//  DICOMWholeSlide.swift
//  DcmSwift
//
//  VL Whole Slide Microscopy images (PS3.3 A.32.8): the frames of an
//  instance are tiles of its Total Pixel Matrix, placed in an implicit order
//  (TILED_FULL) or by their Plane Position (Slide) (TILED_SPARSE), at a
//  focal plane and in an optical path (C.8.12.4, C.7.6.17.3). The instances
//  of a series that share a pyramid are its resolution levels, beside its
//  label and overview images. Tiles are read one at a time, on demand.
//

import Foundation

/// One instance of a whole slide: a resolution level, a thumbnail, a label
/// or an overview image, and where each of its tiles lies.
public struct DICOMSlideImage: Sendable, Equatable {
    /// VL Whole Slide Microscopy Image Storage.
    public static let sopClassUID = "1.2.840.10008.5.1.4.1.1.77.1.6"

    /// What the instance shows: Value 3 of Image Type (0008,0008) (PS3.3 C.8.12.4.1.1).
    public enum Kind: String, Sendable, Equatable {
        case volume = "VOLUME"
        case thumbnail = "THUMBNAIL"
        case label = "LABEL"
        case overview = "OVERVIEW"
        /// Another value, or none.
        case other = ""
    }

    /// How the frames are placed: Dimension Organization Type (0020,9311).
    public enum Organization: Sendable, Equatable {
        /// Every tile of every focal plane and optical path, in an implicit order.
        case tiledFull
        /// Each frame at its Plane Position (Slide).
        case tiledSparse
    }

    /// A frame placed in the Total Pixel Matrix.
    public struct Tile: Sendable, Equatable, Hashable {
        /// The frame, from 0.
        public let frame: Int
        /// The column and row of its top left pixel in the Total Pixel Matrix, from 0.
        public let column: Int
        public let row: Int
        /// Its focal plane and optical path: indices in ``DICOMSlideImage/focalPlanes`` and
        /// ``DICOMSlideImage/opticalPaths``.
        public let focalPlane: Int
        public let opticalPath: Int
    }

    /// An optical path (PS3.3 C.8.12.5).
    public struct OpticalPath: Sendable, Equatable, Hashable {
        /// Optical Path Identifier (0048,0106).
        public let identifier: String
        /// Optical Path Description (0048,0107).
        public let description: String?
    }

    public let sopInstanceUID: String
    public let seriesInstanceUID: String?
    /// Pyramid UID (0008,0019), Frame of Reference UID and Container Identifier (0040,0512):
    /// what tells the instances of one pyramid.
    public let pyramidUID: String?
    public let frameOfReferenceUID: String?
    public let containerIdentifier: String?
    public let kind: Kind
    /// Total Pixel Matrix Columns (0048,0006) and Rows (0048,0007); Columns and Rows of a single frame without them.
    public let totalColumns: Int
    public let totalRows: Int
    /// Columns and Rows of each tile.
    public let tileColumns: Int
    public let tileRows: Int
    public let numberOfFrames: Int
    public let organization: Organization
    /// The spacing of rows and of columns, in millimeters: Pixel Spacing (0028,0030) of the
    /// Pixel Measures macro, else Imaged Volume Height and Width (0048,0002, 0048,0001)
    /// over the Total Pixel Matrix; nil without either.
    public let pixelSpacing: (row: Double, column: Double)?
    /// The focal planes, in micrometers along Z Offset in Slide Coordinate System
    /// (0040,074A) when it is given; their indices otherwise (see ``focalPlanesHaveOffsets``).
    public let focalPlanes: [Double]
    public let focalPlanesHaveOffsets: Bool
    /// X and Y Offset in Slide Coordinate System (0040,072A, 0040,073A) of the Total Pixel Matrix Origin
    /// Sequence, in millimeters; nil without them.
    public let totalPixelMatrixOrigin: (x: Double, y: Double)?
    /// Image Orientation (Slide) (0048,0102): the direction cosines of a row, then of a column; nil without six values.
    public let imageOrientation: [Double]?
    public let opticalPaths: [OpticalPath]
    /// Every frame placed, in frame order.
    public let tiles: [Tile]
    /// What deviates from the Standard and how it was read instead.
    public let issues: [String]

    private let buckets: [Bucket: [Int]]
    private struct Bucket: Hashable, Sendable {
        let column: Int, row: Int, focalPlane: Int, opticalPath: Int
    }

    public static func == (lhs: DICOMSlideImage, rhs: DICOMSlideImage) -> Bool {
        lhs.sopInstanceUID == rhs.sopInstanceUID && lhs.tiles == rhs.tiles && lhs.kind == rhs.kind
            && lhs.totalColumns == rhs.totalColumns && lhs.totalRows == rhs.totalRows
    }

    /// Whether a Data Set is a VL Whole Slide Microscopy image.
    public static func isWholeSlide(_ dataSet: DataSet) -> Bool {
        dataSet.string(forTag: "SOPClassUID")?.trimmingCharacters(in: .whitespaces.union(.init(charactersIn: "\0"))) == sopClassUID
    }

    /// Reads the tiling of an image: its attributes only, no pixel is read.
    ///
    /// - Parameter dataSet: The Data Set of the instance.
    /// - Throws: ``DICOMPixelDataError`` when Rows, Columns or the Total Pixel Matrix are missing or invalid.
    public init(dataSet: DataSet) throws {
        let scope = DICOMAttributeScope(dataset: dataSet)
        let groups = DICOMFrameGroups(dataSet)
        var issues: [String] = []
        func number(_ element: DataElement?) -> Double? { element?.decodedNumbers.first }
        func text(_ keyword: String, in scope: DICOMAttributeScope) -> String? {
            scope.strings(keyword).first.flatMap { $0.isEmpty ? nil : $0 }
        }

        guard let rows = scope.integer("Rows"), let columns = scope.integer("Columns"), rows > 0, columns > 0 else {
            throw DICOMPixelDataError.invalidAttribute("Rows", "Rows and Columns are required")
        }
        tileRows = rows
        tileColumns = columns
        numberOfFrames = max(1, text("NumberOfFrames", in: scope).flatMap { Int($0) } ?? 1)
        sopInstanceUID = text("SOPInstanceUID", in: scope) ?? ""
        seriesInstanceUID = text("SeriesInstanceUID", in: scope)
        pyramidUID = text("PyramidUID", in: scope)
        frameOfReferenceUID = text("FrameOfReferenceUID", in: scope)
        containerIdentifier = text("ContainerIdentifier", in: scope)
        let imageType = scope.strings("ImageType")
        kind = imageType.count > 2 ? (Kind(rawValue: imageType[2].uppercased()) ?? .other) : .other

        let totalColumns = number(scope.element("TotalPixelMatrixColumns")).map { Int($0) } ?? 0
        let totalRows = number(scope.element("TotalPixelMatrixRows")).map { Int($0) } ?? 0
        if totalColumns > 0, totalRows > 0 {
            self.totalColumns = totalColumns
            self.totalRows = totalRows
        } else {
            // A label or an overview often has no Total Pixel Matrix: its single frame is the whole image.
            if numberOfFrames > 1 { issues.append("Total Pixel Matrix Columns and Rows missing: one frame taken as the matrix") }
            self.totalColumns = columns
            self.totalRows = rows
        }

        // Pixel Measures of the shared groups, else of the first frame.
        let measures = groups.group("PixelMeasuresSequence", frame: 0).map(DICOMAttributeScope.init(item:))
        if let spacing = measures?.doubles("PixelSpacing"), spacing.count == 2, spacing.allSatisfy({ $0 > 0 }) {
            pixelSpacing = (spacing[0], spacing[1])
        } else if let width = number(scope.element("ImagedVolumeWidth")), let height = number(scope.element("ImagedVolumeHeight")),
                  width > 0, height > 0 {
            pixelSpacing = (height / Double(self.totalRows), width / Double(self.totalColumns))
        } else {
            pixelSpacing = nil
        }

        // Where the matrix lies on the slide (C.8.12.2.1.1).
        let origin = scope.items("TotalPixelMatrixOriginSequence").first.map(DICOMAttributeScope.init(item:))
        if let x = origin?.doubles("XOffsetInSlideCoordinateSystem")?.first, let y = origin?.doubles("YOffsetInSlideCoordinateSystem")?.first {
            totalPixelMatrixOrigin = (x, y)
        } else {
            totalPixelMatrixOrigin = nil
        }
        imageOrientation = scope.doubles("ImageOrientationSlide").flatMap { $0.count == 6 ? $0 : nil }

        // Optical paths, in the order of the Optical Path Sequence.
        var paths = scope.items("OpticalPathSequence").map { item -> OpticalPath in
            let path = DICOMAttributeScope(item: item)
            return OpticalPath(identifier: text("OpticalPathIdentifier", in: path) ?? "", description: text("OpticalPathDescription", in: path))
        }
        let pathCount = max(1, scope.integer("NumberOfOpticalPaths") ?? paths.count)
        if paths.isEmpty { paths = (0..<pathCount).map { OpticalPath(identifier: "\($0 + 1)", description: nil) } }

        let declared = text("DimensionOrganizationType", in: scope)?.uppercased()
        let hasPositions = groups.perFrame.first.flatMap { ($0.element(withName: "PlanePositionSlideSequence") as? DataSequence)?.items.first } != nil
        let gridColumns = (self.totalColumns + columns - 1) / columns
        let gridRows = (self.totalRows + rows - 1) / rows
        let focalCount = max(1, scope.integer("TotalPixelMatrixFocalPlanes") ?? 1)

        var tiles: [Tile] = []
        var focalPlanes: [Double] = []
        var haveOffsets = false
        if declared == "TILED_FULL" || (declared != "TILED_SPARSE" && !hasPositions) {
            if declared == nil, numberOfFrames > 1 { issues.append("Dimension Organization Type missing: frames read as TILED_FULL") }
            organization = .tiledFull
            // PS3.3 C.7.6.17.3: columns vary fastest, then rows, then focal planes, then optical paths.
            let plane = gridColumns * gridRows
            let expected = plane * focalCount * paths.count
            if numberOfFrames != expected {
                issues.append("\(numberOfFrames) frames for \(expected) tiles of a TILED_FULL matrix")
            }
            for frame in 0..<min(numberOfFrames, expected) {
                tiles.append(Tile(frame: frame, column: (frame % gridColumns) * columns, row: (frame / gridColumns % gridRows) * rows,
                                  focalPlane: frame / plane % focalCount, opticalPath: frame / (plane * focalCount)))
            }
            // The first focal plane at the shared Z offset, the next ones Spacing Between Slices apart.
            let position = groups.group("PlanePositionSlideSequence", frame: 0).map(DICOMAttributeScope.init(item:))
            if let z = position?.doubles("ZOffsetInSlideCoordinateSystem")?.first {
                let spacing = (measures?.doubles("SpacingBetweenSlices")?.first ?? 0) * 1000
                focalPlanes = (0..<focalCount).map { z + Double($0) * spacing }
                haveOffsets = focalCount == 1 || spacing != 0
            }
            if !haveOffsets { focalPlanes = (0..<focalCount).map(Double.init) }
        } else {
            organization = .tiledSparse
            var placed: [(frame: Int, column: Int, row: Int, z: Double?, path: String?)] = []
            for frame in 0..<numberOfFrames {
                guard let position = groups.group("PlanePositionSlideSequence", frame: frame).map(DICOMAttributeScope.init(item:)),
                      let column = number(position.element("ColumnPositionInTotalImagePixelMatrix")),
                      let row = number(position.element("RowPositionInTotalImagePixelMatrix")) else {
                    issues.append("frame \(frame + 1) has no Plane Position (Slide): left out")
                    continue
                }
                let identification = groups.group("OpticalPathIdentificationSequence", frame: frame).map(DICOMAttributeScope.init(item:))
                // Positions are from 1 (PS3.3 C.8.12.6.1.1).
                placed.append((frame, Int(column) - 1, Int(row) - 1, position.doubles("ZOffsetInSlideCoordinateSystem")?.first,
                               identification.flatMap { text("OpticalPathIdentifier", in: $0) }))
            }
            haveOffsets = placed.contains { $0.z != nil }
            let values = Set(placed.map { (($0.z ?? 0) * 1000).rounded() / 1000 })
            focalPlanes = values.isEmpty ? [0] : values.sorted()
            for item in placed {
                if let identifier = item.path, !paths.contains(where: { $0.identifier == identifier }) {
                    issues.append("optical path \(identifier) of frame \(item.frame + 1) is not in the Optical Path Sequence")
                    paths.append(OpticalPath(identifier: identifier, description: nil))
                }
            }
            tiles = placed.map { item in
                let z = ((item.z ?? 0) * 1000).rounded() / 1000
                return Tile(frame: item.frame, column: item.column, row: item.row,
                            focalPlane: focalPlanes.firstIndex(of: z) ?? 0,
                            opticalPath: item.path.flatMap { id in paths.firstIndex { $0.identifier == id } } ?? 0)
            }
        }
        self.tiles = tiles
        self.focalPlanes = focalPlanes
        self.focalPlanesHaveOffsets = haveOffsets
        self.opticalPaths = paths
        self.issues = issues
        var buckets: [Bucket: [Int]] = [:]
        for (index, tile) in tiles.enumerated() {
            buckets[Bucket(column: Self.floorDivide(tile.column, columns), row: Self.floorDivide(tile.row, rows),
                           focalPlane: tile.focalPlane, opticalPath: tile.opticalPath), default: []].append(index)
        }
        self.buckets = buckets
    }

    /// The number of tiles across and down the Total Pixel Matrix.
    public var gridColumns: Int { (totalColumns + tileColumns - 1) / tileColumns }
    public var gridRows: Int { (totalRows + tileRows - 1) / tileRows }

    /// The tiles that cover part of a region of the Total Pixel Matrix, at a focal plane and in an optical path.
    ///
    /// - Parameters:
    ///   - columns: The columns of the region, from 0.
    ///   - rows: The rows of the region, from 0.
    ///   - focalPlane: An index in ``focalPlanes``.
    ///   - opticalPath: An index in ``opticalPaths``.
    public func tiles(columns: Range<Int>, rows: Range<Int>, focalPlane: Int = 0, opticalPath: Int = 0) -> [Tile] {
        guard !columns.isEmpty, !rows.isEmpty else { return [] }
        // A sparse tile may start anywhere: the buckets before the region hold tiles that reach into it.
        let firstColumn = Self.floorDivide(columns.lowerBound, tileColumns) - 1
        let lastColumn = Self.floorDivide(columns.upperBound - 1, tileColumns)
        let firstRow = Self.floorDivide(rows.lowerBound, tileRows) - 1
        let lastRow = Self.floorDivide(rows.upperBound - 1, tileRows)
        var found: [Tile] = []
        for row in firstRow...lastRow {
            for column in firstColumn...lastColumn {
                for index in buckets[Bucket(column: column, row: row, focalPlane: focalPlane, opticalPath: opticalPath)] ?? [] {
                    let tile = tiles[index]
                    if tile.column < columns.upperBound, tile.column + tileColumns > columns.lowerBound,
                       tile.row < rows.upperBound, tile.row + tileRows > rows.lowerBound {
                        found.append(tile)
                    }
                }
            }
        }
        return found
    }

    private static func floorDivide(_ value: Int, _ divisor: Int) -> Int {
        value >= 0 ? value / divisor : -((-value + divisor - 1) / divisor)
    }
}

/// The instances of one slide: its resolution levels, largest first, its labels and overviews (PS3.3 C.8.12.4.1.1).
public struct DICOMSlidePyramid: Sendable {
    /// A resolution level: the VOLUME or THUMBNAIL images of one Total Pixel Matrix size, which may
    /// split its focal planes or optical paths between them.
    public struct Level: Sendable {
        public let images: [DICOMSlideImage]
        public var totalColumns: Int { images[0].totalColumns }
        public var totalRows: Int { images[0].totalRows }
        public var tileColumns: Int { images[0].tileColumns }
        public var tileRows: Int { images[0].tileRows }
        public var tileCount: Int { images.reduce(0) { $0 + $1.tiles.count } }
    }

    /// A tile of a level: the image holding it, by its index in ``Level/images``.
    public struct LevelTile: Sendable, Hashable {
        public let image: Int
        public let tile: DICOMSlideImage.Tile
    }

    public let levels: [Level]
    public let labels: [DICOMSlideImage]
    public let overviews: [DICOMSlideImage]

    /// A pyramid of the images of one slide.
    ///
    /// - Parameter images: The images of the slide, in any order; those of another kind are left out.
    public init(images: [DICOMSlideImage]) {
        let tiled = images.filter { ($0.kind == .volume || $0.kind == .thumbnail || $0.kind == .other) && !$0.tiles.isEmpty }
        var bySize: [[DICOMSlideImage]] = []
        for image in tiled.sorted(by: { $0.totalColumns * $0.totalRows > $1.totalColumns * $1.totalRows }) {
            if let index = bySize.firstIndex(where: { $0[0].totalColumns == image.totalColumns && $0[0].totalRows == image.totalRows }) {
                bySize[index].append(image)
            } else {
                bySize.append([image])
            }
        }
        // A VOLUME before a THUMBNAIL of the same size.
        levels = bySize.map { Level(images: $0.sorted { ($0.kind == .volume ? 0 : 1) < ($1.kind == .volume ? 0 : 1) }) }
        labels = images.filter { $0.kind == .label }
        overviews = images.filter { $0.kind == .overview }
    }

    /// The slides of a set of images: their levels grouped by Pyramid UID, else by Frame of Reference,
    /// Container Identifier and series; each label or overview joins the slide of its Pyramid UID, else
    /// of its Frame of Reference, else of its container, else the only slide.
    ///
    /// - Parameter images: The images, of one or several slides.
    public static func pyramids(of images: [DICOMSlideImage]) -> [DICOMSlidePyramid] {
        func key(_ image: DICOMSlideImage) -> String {
            image.pyramidUID.map { "p:\($0)" }
                ?? "f:\(image.frameOfReferenceUID ?? "")|\(image.containerIdentifier ?? "")|\(image.seriesInstanceUID ?? "")"
        }
        let associated: Set<DICOMSlideImage.Kind> = [.label, .overview]
        var keys: [String] = []
        var groups: [String: [DICOMSlideImage]] = [:]
        for image in images where !associated.contains(image.kind) {
            if groups[key(image)] == nil { keys.append(key(image)) }
            groups[key(image), default: []].append(image)
        }
        for image in images where associated.contains(image.kind) {
            let bases = keys.compactMap { groups[$0]?.first }
            let match = bases.first { image.pyramidUID != nil && $0.pyramidUID == image.pyramidUID }
                ?? bases.first { image.frameOfReferenceUID != nil && $0.frameOfReferenceUID == image.frameOfReferenceUID }
                ?? bases.first { image.containerIdentifier != nil && $0.containerIdentifier == image.containerIdentifier }
                ?? (bases.count == 1 ? bases[0] : nil)
            let target = match.map(key) ?? key(image)
            if groups[target] == nil { keys.append(target) }
            groups[target, default: []].append(image)
        }
        return keys.map { DICOMSlidePyramid(images: groups[$0]!) }
    }

    /// How many pixels of the largest level a pixel of a level spans, across.
    public func downsample(of level: Int) -> Double {
        guard let base = levels.first, levels.indices.contains(level) else { return 1 }
        return Double(base.totalColumns) / Double(levels[level].totalColumns)
    }

    /// The level to show at a scale: the smallest whose pixels are not larger than a displayed pixel.
    ///
    /// - Parameter scale: Displayed pixels per pixel of the largest level.
    public func level(forScale scale: Double) -> Int {
        guard scale > 0 else { return max(0, levels.count - 1) }
        let wanted = 1 / scale
        var chosen = 0
        for index in levels.indices where downsample(of: index) <= wanted * 1.0001 {
            chosen = index
        }
        return chosen
    }

    /// The spacing of rows and of columns of a level, in millimeters: its own, else that of the
    /// largest level scaled by their sizes.
    public func pixelSpacing(of level: Int) -> (row: Double, column: Double)? {
        guard levels.indices.contains(level) else { return nil }
        if let own = levels[level].images.lazy.compactMap(\.pixelSpacing).first { return own }
        guard let base = levels.first, let spacing = base.images.lazy.compactMap(\.pixelSpacing).first else { return nil }
        return (spacing.row * Double(base.totalRows) / Double(levels[level].totalRows),
                spacing.column * Double(base.totalColumns) / Double(levels[level].totalColumns))
    }

    /// The focal planes of the slide, in micrometers (or indices), from all its levels.
    public var focalPlanes: [Double] {
        Array(Set(levels.flatMap { $0.images.flatMap(\.focalPlanes) })).sorted()
    }

    /// The optical paths of the slide, in the order they are first met.
    public var opticalPaths: [DICOMSlideImage.OpticalPath] {
        var paths: [DICOMSlideImage.OpticalPath] = []
        for path in levels.flatMap({ $0.images.flatMap(\.opticalPaths) }) where !paths.contains(where: { $0.identifier == path.identifier }) {
            paths.append(path)
        }
        return paths
    }

    /// The tiles of a level that cover a region of it, at the focal plane nearest a Z offset and in an optical path.
    ///
    /// - Parameters:
    ///   - level: An index in ``levels``.
    ///   - columns: The columns of the region in the level's Total Pixel Matrix, from 0.
    ///   - rows: The rows of the region.
    ///   - focalPlane: A value of ``focalPlanes``: each image takes its nearest plane.
    ///   - opticalPath: An Optical Path Identifier; nil for the first path of each image.
    public func tiles(level: Int, columns: Range<Int>, rows: Range<Int>, focalPlane: Double? = nil,
                      opticalPath: String? = nil) -> [LevelTile] {
        guard levels.indices.contains(level) else { return [] }
        var found: [LevelTile] = []
        for (index, image) in levels[level].images.enumerated() {
            let path: Int
            if let opticalPath {
                guard let match = image.opticalPaths.firstIndex(where: { $0.identifier == opticalPath }) else { continue }
                path = match
            } else {
                path = 0
            }
            let plane = focalPlane.flatMap { z in image.focalPlanes.indices.min { abs(image.focalPlanes[$0] - z) < abs(image.focalPlanes[$1] - z) } } ?? 0
            found += image.tiles(columns: columns, rows: rows, focalPlane: plane, opticalPath: path).map { LevelTile(image: index, tile: $0) }
        }
        return found
    }
}

/// Reads the tiles of a whole slide image one at a time: the file is read with its Pixel Data left on
/// disk, and each tile reads only its own Fragments or bytes, located by the Extended or Basic Offset
/// Table (PS3.5 A.4) or by its place in native Pixel Data.
public final class DICOMSlideTileReader: @unchecked Sendable {
    public let image: DICOMSlideImage
    public let url: URL?
    private let renderer: DICOMImageRenderer
    // Rendering reads the Data Set without changing it: concurrent tiles need no lock. The count has one.
    private let lock = NSLock()
    private var decoded = 0

    /// Opens a file and reads its tiling, its Pixel Data left on disk.
    ///
    /// - Parameters:
    ///   - url: The file.
    ///   - limits: The limits applied to each tile.
    public convenience init(url: URL, limits: DICOMImageLimits = DICOMImageLimits()) throws {
        let file = try DicomFile(tolerantlyReadingPath: url.path, bulkDataLoadingPolicy: .lazy(minimumLength: 512))
        guard let dataSet = file.dataset else { throw DICOMPixelDataError.missingPixelData }
        try self.init(dataSet: dataSet, url: url, limits: limits)
    }

    /// Reads the tiles of a Data Set already read.
    ///
    /// - Parameters:
    ///   - dataSet: The Data Set of the image.
    ///   - url: The file it was read from, if any.
    ///   - limits: The limits applied to each tile.
    public init(dataSet: DataSet, url: URL? = nil, limits: DICOMImageLimits = DICOMImageLimits()) throws {
        image = try DICOMSlideImage(dataSet: dataSet)
        renderer = try DICOMImageRenderer(dataset: dataSet, limits: limits)
        self.url = url
    }

    /// The number of tiles decoded so far.
    public var decodedTileCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return decoded
    }

    /// Decodes one tile and renders it: 8-bit gray or RGB, as ``DICOMImageRenderer`` renders a frame.
    ///
    /// - Parameter frame: The frame of the tile, from 0.
    public func render(frame: Int) throws -> DICOMRenderedImage {
        lock.lock()
        decoded += 1
        lock.unlock()
        return try renderer.render(frame: frame)
    }
}
