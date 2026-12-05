import Foundation

/// Builds the attributes of a new instance, Sequences and Items included.
final class DICOMDataSetBuilder {
    let dataSet = DataSet()

    /// Sets an attribute of the data set, or of an Item.
    func set(_ name: String, _ value: Any, vr: VR.VR? = nil, in item: DataItem? = nil) {
        guard let element = DataElement(withTagName: name, dataset: dataSet, parent: item) else { return }
        if let vr { element.vr = vr }
        if let data = value as? Data {
            element.data = data
            element.length = data.count
        } else if let values = value as? [String] {
            _ = element.setTextValues(values)
        } else if let number = value as? UInt16 {
            element.data = Data([UInt8(number & 0xFF), UInt8(number >> 8)])
            element.length = 2
        } else if let number = value as? UInt32 {
            element.data = Data((0..<4).map { UInt8(truncatingIfNeeded: number >> UInt32($0 * 8)) })
            element.length = 4
        } else if let tags = value as? [DataTag] {
            _ = element.setValue(tags)
        } else {
            _ = element.setValue(value)
        }
        if let item { item.elements.append(element) } else { dataSet.add(element: element) }
    }

    /// Adds a Sequence with one Item per closure.
    @discardableResult
    func sequence(_ name: String, in parent: DataItem? = nil, items: [(DataItem) -> Void]) -> DataSequence? {
        guard let tag = DicomSpec.shared.dataTag(forName: name) else { return nil }
        let sequence = DataSequence(withTag: tag, parent: parent)
        sequence.vr = .SQ
        sequence.length = -1
        sequence.dataset = dataSet
        for fill in items {
            let item = DataItem(withTag: DataTag(withGroup: "fffe", element: "e000"), parent: sequence)
            item.length = -1
            sequence.items.append(item)
            fill(item)
            item.elements.sort { $0.tagCode() < $1.tagCode() }
        }
        if let parent { parent.elements.append(sequence) } else { dataSet.add(element: sequence) }
        return sequence
    }

    /// A Code Sequence Macro Item.
    func code(_ name: String, _ code: DICOMCode, in parent: DataItem? = nil) {
        sequence(name, in: parent, items: [{ item in
            self.set("CodeValue", code.value, in: item)
            self.set("CodingSchemeDesignator", code.scheme, in: item)
            self.set("CodeMeaning", code.meaning, in: item)
        }])
    }

    /// Copies attributes of a source data set when it has them.
    func copy(_ names: [String], from source: DataSet, empty: Bool = true) {
        for name in names {
            if let element = source.element(forTagName: name), let value = element.textValues {
                set(name, value.count == 1 ? value[0] as Any : value as Any)
            } else if empty {
                set(name, "")
            }
        }
    }

    func finish() -> DataSet {
        dataSet.sortElements()
        return dataSet
    }

    static func newUID() -> String { DICOMEncapsulatedDocument.newUID() }

    static func dateAndTime(_ date: Date = Date()) -> (date: String, time: String) {
        let parts = Calendar(identifier: .gregorian).dateComponents(in: TimeZone.current, from: date)
        return (String(format: "%04d%02d%02d", parts.year ?? 1970, parts.month ?? 1, parts.day ?? 1),
                String(format: "%02d%02d%02d", parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0))
    }
}

extension DICOMSegmentation {
    /// The description of a segment to make.
    public struct SegmentDescription: Sendable {
        public var label: String
        public var category: DICOMCode
        public var type: DICOMCode
        /// AUTOMATIC, SEMIAUTOMATIC, or MANUAL.
        public var algorithmType: String
        /// Required unless the algorithm type is MANUAL.
        public var algorithmName: String?
        /// Recommended Display CIELab Value (0062,000D); none is written when nil.
        public var displayColor: DICOMCIELab?

        public init(label: String, category: DICOMCode, type: DICOMCode, algorithmType: String = "MANUAL",
                    algorithmName: String? = nil, displayColor: DICOMCIELab? = nil) {
            self.displayColor = displayColor
            self.label = label
            self.category = category
            self.type = type
            self.algorithmType = algorithmType
            self.algorithmName = algorithmName
        }
    }

    public struct MakingError: Error, CustomStringConvertible {
        public let description: String
    }

    /// What labels a LABELMAP Segmentation with colors: a Palette Color
    /// Lookup Table from the display color of each segment, black for 0
    /// (PS3.3 C.7.9, C.8.20.2), and the ICC Profile its colors are in
    /// (C.11.15), which PALETTE COLOR requires.
    public struct LabelMapPalette: Sendable {
        /// An ICC profile, such as sRGB's: the palette entries are sRGB.
        public var iccProfile: Data

        /// - Parameter iccProfile: the ICC profile of the palette colors.
        public init(iccProfile: Data) {
            self.iccProfile = iccProfile
        }
    }

    /// A BINARY Segmentation of source images of one series and geometry.
    /// `masks[segment][image]` is the mask of a segment on a source image,
    /// row by row, or nil when the segment is absent there; segments are
    /// numbered from 1 in the order given. Frames are ordered by segment,
    /// then by image.
    ///
    /// - Parameters:
    ///   - sources: the source images, of one series and geometry.
    ///   - sourceFrames: when the sources are frames of multi-frame
    ///     images, the frame of each, from 0: its plane is read from the
    ///     functional groups (PS3.3 C.7.6.16) and its Referenced Frame Number
    ///     given (C.7.6.1.1.2). Nil for single-frame images.
    ///   - segments: the segments, numbered from 1 in this order.
    ///   - masks: the mask of each segment on each source image, or nil.
    ///   - seriesNumber: Series Number (0020,0011) of the new series.
    ///   - instanceNumber: Instance Number (0020,0013).
    ///   - contentLabel: Content Label (0070,0080), a code string.
    public static func binary(
        sources: [DataSet], sourceFrames: [Int]? = nil, segments: [SegmentDescription], masks: [[[Bool]?]],
        seriesNumber: Int = 1, instanceNumber: Int = 1, contentLabel: String = "SEGMENTATION"
    ) throws -> DataSet {
        try make(sources: sources, sourceFrames: sourceFrames, segments: segments, pixels: .binary(masks),
                 seriesNumber: seriesNumber, instanceNumber: instanceNumber, contentLabel: contentLabel)
    }

    /// A FRACTIONAL Segmentation (PS3.3 C.8.20.2.3): `values[segment][image]`
    /// is, row by row, the probability that a pixel of a source image is in
    /// the segment, or the fraction of it the segment occupies, from 0 to 1,
    /// or nil when the segment is absent there. Stored on 8 bits, 1 as the
    /// Maximum Fractional Value. Frames are ordered as those of
    /// ``binary(sources:sourceFrames:segments:masks:seriesNumber:instanceNumber:contentLabel:)``.
    ///
    /// - Parameters:
    ///   - sources: the source images, of one series and geometry.
    ///   - sourceFrames: the frame of each source in a multi-frame image,
    ///     from 0; nil for single-frame images.
    ///   - segments: the segments, numbered from 1 in this order.
    ///   - values: the values of each segment on each source image, or nil.
    ///   - fractionalType: PROBABILITY or OCCUPANCY (0062,0010).
    ///   - maximumFractionalValue: the stored value of 1, from 1 to 255.
    ///   - seriesNumber: Series Number (0020,0011) of the new series.
    ///   - instanceNumber: Instance Number (0020,0013).
    ///   - contentLabel: Content Label (0070,0080), a code string.
    public static func fractional(
        sources: [DataSet], sourceFrames: [Int]? = nil, segments: [SegmentDescription], values: [[[Float]?]],
        fractionalType: FractionalType = .probability, maximumFractionalValue: Int = 255,
        seriesNumber: Int = 1, instanceNumber: Int = 1, contentLabel: String = "SEGMENTATION"
    ) throws -> DataSet {
        guard (1...255).contains(maximumFractionalValue) else {
            throw MakingError(description: "the Maximum Fractional Value is from 1 to 255 on 8 bits, not \(maximumFractionalValue)")
        }
        if values.contains(where: { $0.contains { $0?.contains { !$0.isFinite || $0 < 0 || $0 > 1 } == true } }) {
            throw MakingError(description: "a fractional value is not from 0 to 1")
        }
        return try make(sources: sources, sourceFrames: sourceFrames, segments: segments,
                        pixels: .fractional(values, fractionalType, maximumFractionalValue),
                        seriesNumber: seriesNumber, instanceNumber: instanceNumber, contentLabel: contentLabel)
    }

    public enum FractionalType: String, Sendable {
        case probability = "PROBABILITY", occupancy = "OCCUPANCY"
    }

    /// A LABELMAP Segmentation, of the Label Map Segmentation Storage SOP
    /// Class (PS3.3 C.8.20.2, PS3.4 B.5): one frame per source image, each
    /// pixel the number of its segment, 0 for none. `labels[image]` is,
    /// row by row, the segment of each pixel of a source image, from 1 in
    /// the order of `segments`. Stored on 8 bits up to 255 segments, else
    /// on 16. Segments do not overlap.
    ///
    /// - Parameters:
    ///   - sources: the source images, of one series and geometry.
    ///   - sourceFrames: the frame of each source in a multi-frame image,
    ///     from 0; nil for single-frame images.
    ///   - segments: the segments, numbered from 1 in this order.
    ///   - labels: the segment of each pixel of each source image, 0 for none.
    ///   - palette: colors the labels (PALETTE COLOR) from the display
    ///     color of each segment, which all need one; MONOCHROME2 when nil.
    ///   - seriesNumber: Series Number (0020,0011) of the new series.
    ///   - instanceNumber: Instance Number (0020,0013).
    ///   - contentLabel: Content Label (0070,0080), a code string.
    public static func labelMap(
        sources: [DataSet], sourceFrames: [Int]? = nil, segments: [SegmentDescription], labels: [[Int]],
        palette: LabelMapPalette? = nil, seriesNumber: Int = 1, instanceNumber: Int = 1, contentLabel: String = "SEGMENTATION"
    ) throws -> DataSet {
        guard segments.count <= 65535 else { throw MakingError(description: "a label map holds at most 65535 segments") }
        if labels.contains(where: { $0.contains { $0 < 0 || $0 > segments.count } }) {
            throw MakingError(description: "a label is not 0 or the number of a segment, from 1 to \(segments.count)")
        }
        if palette != nil, segments.contains(where: { $0.displayColor == nil }) {
            throw MakingError(description: "a palette needs the display color of every segment")
        }
        if palette?.iccProfile.isEmpty == true { throw MakingError(description: "a palette needs its ICC Profile") }
        return try make(sources: sources, sourceFrames: sourceFrames, segments: segments, pixels: .labelMap(labels, palette),
                        seriesNumber: seriesNumber, instanceNumber: instanceNumber, contentLabel: contentLabel)
    }

    /// The SOP Class UID of Label Map Segmentation Storage (PS3.4 B.5).
    public static let labelMapSOPClassUID = "1.2.840.10008.5.1.4.1.1.66.7"
    /// The SOP Class UID of Segmentation Storage (PS3.4 B.5).
    public static let sopClassUID = "1.2.840.10008.5.1.4.1.1.66.4"

    private enum Pixels {
        case binary([[[Bool]?]])
        case fractional([[[Float]?]], FractionalType, Int)
        case labelMap([[Int]], LabelMapPalette?)
    }

    private static func make(
        sources: [DataSet], sourceFrames: [Int]?, segments: [SegmentDescription], pixels: Pixels,
        seriesNumber: Int, instanceNumber: Int, contentLabel: String
    ) throws -> DataSet {
        guard !segments.isEmpty else { throw MakingError(description: "no segment") }
        if let segment = segments.first(where: { $0.algorithmType != "MANUAL" && ($0.algorithmName ?? "").isEmpty }) {
            throw MakingError(description: "segment \(segment.label) is \(segment.algorithmType): its Segment Algorithm Name (0062,0009) is required")
        }
        if let segment = segments.first(where: { !["AUTOMATIC", "SEMIAUTOMATIC", "MANUAL"].contains($0.algorithmType) }) {
            throw MakingError(description: "the Segment Algorithm Type of segment \(segment.label) is AUTOMATIC, SEMIAUTOMATIC, or MANUAL")
        }
        if segments.contains(where: { $0.label.isEmpty }) { throw MakingError(description: "a segment has no label") }
        let planes = try DICOMSourcePlanes(sources: sources, sourceFrames: sourceFrames, strict: false)
        let size = planes.rows * planes.columns
        // Frames: one per segment present on a source image; one per image for a label map.
        var frames: [(segment: Int?, image: Int)] = []
        switch pixels {
        case .binary(let masks):
            guard masks.count == segments.count,
                  masks.allSatisfy({ $0.count == sources.count && $0.allSatisfy { $0 == nil || $0!.count == size } })
            else { throw MakingError(description: "one mask of \(planes.rows) x \(planes.columns) per segment and source image is needed") }
            for (segment, perImage) in masks.enumerated() {
                for (image, mask) in perImage.enumerated() where mask != nil { frames.append((segment, image)) }
            }
        case .fractional(let values, _, _):
            guard values.count == segments.count,
                  values.allSatisfy({ $0.count == sources.count && $0.allSatisfy { $0 == nil || $0!.count == size } })
            else { throw MakingError(description: "one map of \(planes.rows) x \(planes.columns) per segment and source image is needed") }
            for (segment, perImage) in values.enumerated() {
                for (image, map) in perImage.enumerated() where map != nil { frames.append((segment, image)) }
            }
        case .labelMap(let labels, _):
            guard labels.count == sources.count, labels.allSatisfy({ $0.count == size }) else {
                throw MakingError(description: "one label map of \(planes.rows) x \(planes.columns) per source image is needed")
            }
            frames = sources.indices.map { (nil, $0) }
        }
        guard !frames.isEmpty else { throw MakingError(description: "every mask is absent") }
        let builder = DICOMDataSetBuilder()
        let isLabelMap: Bool
        if case .labelMap = pixels { isLabelMap = true } else { isLabelMap = false }
        builder.derivedImage(of: sources[0], sopClassUID: isLabelMap ? labelMapSOPClassUID : sopClassUID, modality: "SEG",
                             seriesNumber: seriesNumber, instanceNumber: instanceNumber, contentLabel: contentLabel)
        builder.set("ContentCreatorName", "")
        builder.sequence("SegmentSequence", items: segments.enumerated().map { index, segment in
            { item in
                builder.set("SegmentNumber", UInt16(index + 1), vr: .US, in: item)
                builder.set("SegmentLabel", segment.label, in: item)
                builder.set("SegmentAlgorithmType", segment.algorithmType, in: item)
                if let name = segment.algorithmName { builder.set("SegmentAlgorithmName", name, in: item) }
                builder.code("SegmentedPropertyCategoryCodeSequence", segment.category, in: item)
                builder.code("SegmentedPropertyTypeCodeSequence", segment.type, in: item)
                if let color = segment.displayColor {
                    let values = color.scaled.map { UInt16(min(65535, max(0, $0))) }
                    builder.set("RecommendedDisplayCIELabValue", Data(values.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }), vr: .US, in: item)
                }
            }
        })
        // Image Pixel: 1 bit for BINARY, 8 for FRACTIONAL, 8 or 16 for LABELMAP (C.8.20.2.1).
        let bits: Int
        switch pixels {
        case .binary: bits = 1
        case .fractional(_, let type, let maximum):
            bits = 8
            builder.set("SegmentationType", "FRACTIONAL")
            builder.set("SegmentationFractionalType", type.rawValue)
            builder.set("MaximumFractionalValue", UInt16(maximum), vr: .US)
        case .labelMap:
            bits = segments.count > 255 ? 16 : 8
            builder.set("SegmentationType", "LABELMAP")
            builder.set("SegmentsOverlap", "NO")
        }
        if case .binary = pixels { builder.set("SegmentationType", "BINARY") }
        var photometric = "MONOCHROME2"
        if case .labelMap(_, let palette?) = pixels {
            photometric = "PALETTE COLOR"
            // Entry 0, no segment, black; then each segment in its color (C.7.6.3.1.5).
            let colors = [(0.0, 0.0, 0.0)] + segments.map { segment -> (Double, Double, Double) in
                let rgb = segment.displayColor!.sRGB
                return (rgb.red, rgb.green, rgb.blue)
            }
            for (component, name) in ["Red", "Green", "Blue"].enumerated() {
                let count = UInt16(truncatingIfNeeded: colors.count)
                builder.set("\(name)PaletteColorLookupTableDescriptor",
                            Data([count, 0, 16].flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }), vr: .US)
                let entries = colors.map { color -> UInt16 in
                    let value = component == 0 ? color.0 : component == 1 ? color.1 : color.2
                    return UInt16((min(1, max(0, value)) * 65535).rounded())
                }
                builder.set("\(name)PaletteColorLookupTableData", Data(entries.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }), vr: .OW)
            }
            builder.set("ICCProfile", palette.iccProfile.count % 2 == 1 ? palette.iccProfile + [0] : palette.iccProfile, vr: .OB)
            builder.set("ColorSpace", "SRGB")
        }
        builder.set("SamplesPerPixel", UInt16(1), vr: .US)
        builder.set("PhotometricInterpretation", photometric)
        builder.set("Rows", UInt16(planes.rows), vr: .US)
        builder.set("Columns", UInt16(planes.columns), vr: .US)
        builder.set("BitsAllocated", UInt16(bits), vr: .US)
        builder.set("BitsStored", UInt16(bits), vr: .US)
        builder.set("HighBit", UInt16(bits - 1), vr: .US)
        builder.set("PixelRepresentation", UInt16(0), vr: .US)
        builder.set("NumberOfFrames", String(frames.count))
        // Multi-frame Dimension: segment, then position; position only for a label map.
        builder.dimensions((isLabelMap ? [] : [("0062000B", "0062000A")]) + [("00200032", "00209113")])
        builder.sequence("SharedFunctionalGroupsSequence", items: [{ shared in builder.planeGroups(planes, in: shared) }])
        let derivation = DICOMCode("113076", scheme: "DCM", meaning: "Segmentation")
        builder.sequence("PerFrameFunctionalGroupsSequence", items: frames.map { frame in
            { group in
                builder.derivationImage(of: sources[frame.image], frame: sourceFrames?[frame.image], code: derivation, in: group)
                let indices = (frame.segment.map { [$0 + 1] } ?? []) + [planes.positionIndex[frame.image]]
                builder.sequence("FrameContentSequence", in: group, items: [{ content in
                    builder.set("DimensionIndexValues", Data(indices.flatMap { index -> [UInt8] in
                        (0..<4).map { UInt8(truncatingIfNeeded: UInt32(index) >> UInt32($0 * 8)) }
                    }), vr: .UL, in: content)
                }])
                builder.sequence("PlanePositionSequence", in: group, items: [{ item in
                    builder.set("ImagePositionPatient", planes.positions[frame.image], in: item)
                }])
                if let segment = frame.segment {
                    builder.sequence("SegmentIdentificationSequence", in: group, items: [{ item in
                        builder.set("ReferencedSegmentNumber", UInt16(segment + 1), vr: .US, in: item)
                    }])
                }
            }
        })
        builder.commonInstanceReference(sources)
        // Pixel Data.
        var bytes: [UInt8]
        switch pixels {
        case .binary(let masks):
            // Bits packed least significant first across frames.
            bytes = [UInt8](repeating: 0, count: (frames.count * size + 7) / 8)
            for (index, frame) in frames.enumerated() {
                for (pixel, set) in masks[frame.segment!][frame.image]!.enumerated() where set {
                    let bit = index * size + pixel
                    bytes[bit >> 3] |= 1 << UInt8(bit & 7)
                }
            }
        case .fractional(let values, _, let maximum):
            bytes = []
            bytes.reserveCapacity(frames.count * size)
            for frame in frames {
                bytes += values[frame.segment!][frame.image]!.map { UInt8((Double($0) * Double(maximum)).rounded()) }
            }
        case .labelMap(let labels, _):
            bytes = []
            bytes.reserveCapacity(frames.count * size * bits / 8)
            for frame in frames {
                if bits == 8 {
                    bytes += labels[frame.image].map { UInt8($0) }
                } else {
                    bytes += labels[frame.image].flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
                }
            }
        }
        if bytes.count % 2 == 1 { bytes.append(0) }
        builder.set("PixelData", Data(bytes), vr: bits == 16 ? .OW : .OB)
        return builder.finish()
    }
}

/// The planes of the source images of a derived multi-frame image: its
/// Pixel Measures, Plane Orientation and Plane Positions (PS3.3 C.7.6.16).
struct DICOMSourcePlanes {
    let rows: Int
    let columns: Int
    let spacing: [String]
    let thickness: String
    let orientation: [String]
    /// The position of each source image.
    let positions: [[String]]
    /// The rank of the position of each source image along the normal of
    /// the planes, from 1, for its dimension index.
    let positionIndex: [Int]

    /// - Parameter strict: refuses a source without its plane, rather than
    ///   writing the defaults of a plane at the origin.
    init(sources: [DataSet], sourceFrames: [Int]?, strict: Bool) throws {
        guard let first = sources.first else { throw DICOMSegmentation.MakingError(description: "no source image") }
        if let sourceFrames, sourceFrames.count != sources.count {
            throw DICOMSegmentation.MakingError(description: "one frame per source image is needed")
        }
        let geometries = sourceFrames.map { frames in sources.indices.map { DICOMImageGeometry(dataset: sources[$0], frame: frames[$0]) } }
        if let geometries, geometries.contains(where: { $0 == nil }) {
            throw DICOMSegmentation.MakingError(description: "a source frame lacks its plane")
        }
        let rows = first.element(forTagName: "Rows")?.decodedNumbers.first.map { Int($0) } ?? 0
        let columns = first.element(forTagName: "Columns")?.decodedNumbers.first.map { Int($0) } ?? 0
        self.rows = rows
        self.columns = columns
        guard rows > 0, columns > 0 else { throw DICOMSegmentation.MakingError(description: "the source images have no Rows and Columns") }
        if let index = sources.firstIndex(where: {
            $0.element(forTagName: "Rows")?.decodedNumbers.first.map { Int($0) } != rows
                || $0.element(forTagName: "Columns")?.decodedNumbers.first.map { Int($0) } != columns
        }) {
            throw DICOMSegmentation.MakingError(description: "source image \(index + 1) is not of \(rows) x \(columns) pixels")
        }
        if let first = geometries?.first ?? nil {
            let thickness = DICOMFunctionalGroups(dataSet: sources[0])
                .numbers("SliceThickness", in: "PixelMeasuresSequence", frame: sourceFrames?.first ?? 0)?.values.first
            spacing = [first.rowSpacing, first.columnSpacing].map(Self.decimal)
            self.thickness = thickness.map(Self.decimal) ?? sources[0].element(forTagName: "SliceThickness")?.textValues?.first ?? "1"
            orientation = (first.plane.row + first.plane.column).map(Self.decimal)
            positions = geometries!.map { $0!.plane.position.map(Self.decimal) }
        } else {
            spacing = try Self.numbers("PixelSpacing", count: 2, of: first, strict: strict) ?? ["1", "1"]
            thickness = first.element(forTagName: "SliceThickness")?.textValues?.first.flatMap { Double($0) == nil ? nil : $0 } ?? "1"
            orientation = try Self.numbers("ImageOrientationPatient", count: 6, of: first, strict: strict) ?? ["1", "0", "0", "0", "1", "0"]
            positions = try sources.map { try Self.numbers("ImagePositionPatient", count: 3, of: $0, strict: strict) ?? ["0", "0", "0"] }
        }
        positionIndex = Self.ranks(of: positions, orientation: orientation)
    }

    /// The numbers of an attribute as written, when there are as many as needed.
    private static func numbers(_ name: String, count: Int, of source: DataSet, strict: Bool) throws -> [String]? {
        let values = source.element(forTagName: name)?.textValues?.map { $0.trimmingCharacters(in: .whitespaces) }
        if let values, values.count == count, values.allSatisfy({ Double($0) != nil }) { return values }
        if strict { throw DICOMSegmentation.MakingError(description: "a source image lacks its \(name)") }
        return nil
    }

    /// The rank of each position along the normal of the planes, from 1.
    private static func ranks(of positions: [[String]], orientation: [String]) -> [Int] {
        let o = orientation.map { Double($0) ?? 0 }
        let normal = [o[1] * o[5] - o[2] * o[4], o[2] * o[3] - o[0] * o[5], o[0] * o[4] - o[1] * o[3]]
        var distances: [String: Double] = [:]
        for position in positions {
            distances[position.joined(separator: "\\")] = zip(position.map { Double($0) ?? 0 }, normal).reduce(0) { $0 + $1.0 * $1.1 }
        }
        let distinct = distances.sorted { $0.value < $1.value }.map(\.key)
        return positions.map { (distinct.firstIndex(of: $0.joined(separator: "\\")) ?? 0) + 1 }
    }

    static func decimal(_ value: Double) -> String {
        var text = String(format: "%.6f", value)
        while text.contains("."), text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text == "-0" ? "0" : text
    }
}

extension DICOMDataSetBuilder {
    /// The modules a derived image shares with its sources and the identity
    /// of the new instance: SOP Common, Patient, General Study, Frame of
    /// Reference, General Series, General and Enhanced General Equipment,
    /// General Image, Content Identification (PS3.3 C.7, C.10.9).
    func derivedImage(of first: DataSet, sopClassUID: String, modality: String, seriesNumber: Int, instanceNumber: Int,
                      contentLabel: String, contentDescription: String = "", imageType: [String] = ["DERIVED", "PRIMARY"]) {
        let (day, time) = DICOMDataSetBuilder.dateAndTime()
        set("SOPClassUID", sopClassUID)
        set("SOPInstanceUID", DICOMDataSetBuilder.newUID())
        // Patient, General Study, Frame of Reference.
        copy(["PatientName", "PatientID", "PatientBirthDate", "PatientSex", "StudyInstanceUID", "StudyDate",
              "StudyTime", "ReferringPhysicianName", "StudyID", "AccessionNumber"], from: first)
        copy(["SpecificCharacterSet", "FrameOfReferenceUID"], from: first, empty: false)
        set("PositionReferenceIndicator", "")
        // General Series.
        set("Modality", modality)
        set("SeriesInstanceUID", DICOMDataSetBuilder.newUID())
        set("SeriesNumber", String(seriesNumber))
        // General and Enhanced General Equipment.
        set("Manufacturer", "DcmSwift")
        set("ManufacturerModelName", "DcmSwift")
        set("DeviceSerialNumber", "0")
        set("SoftwareVersions", DICOMImplementation.versionName)
        // General Image, Content Identification.
        set("InstanceNumber", String(instanceNumber))
        set("ContentDate", day)
        set("ContentTime", time)
        set("ImageType", imageType)
        set("ContentLabel", contentLabel)
        set("ContentDescription", contentDescription)
        // Derived from lossy compressed images, it says so (C.7.6.1.1.5).
        if first.string(forTag: "LossyImageCompression")?.trimmingCharacters(in: .whitespaces) == "01" {
            set("LossyImageCompression", "01")
            copy(["LossyImageCompressionRatio", "LossyImageCompressionMethod"], from: first, empty: false)
        } else {
            set("LossyImageCompression", "00")
        }
    }

    /// The Multi-frame Dimension Module: one dimension per pointer, each the
    /// tag indexed and the Functional Group that holds it.
    func dimensions(_ pointers: [(index: String, group: String)]) {
        let organization = DICOMDataSetBuilder.newUID()
        sequence("DimensionOrganizationSequence", items: [{ self.set("DimensionOrganizationUID", organization, in: $0) }])
        sequence("DimensionIndexSequence", items: pointers.map { pointer, group in
            { item in
                self.set("DimensionOrganizationUID", organization, in: item)
                self.set("DimensionIndexPointer", [DataTag(withGroup: String(pointer.prefix(4)), element: String(pointer.suffix(4)))],
                         vr: .AT, in: item)
                self.set("FunctionalGroupPointer", [DataTag(withGroup: String(group.prefix(4)), element: String(group.suffix(4)))],
                         vr: .AT, in: item)
            }
        })
    }

    /// The Pixel Measures and Plane Orientation Functional Groups of planes.
    func planeGroups(_ planes: DICOMSourcePlanes, in shared: DataItem) {
        sequence("PixelMeasuresSequence", in: shared, items: [{ item in
            self.set("PixelSpacing", planes.spacing, in: item)
            self.set("SliceThickness", planes.thickness, in: item)
        }])
        sequence("PlaneOrientationSequence", in: shared, items: [{ item in
            self.set("ImageOrientationPatient", planes.orientation, in: item)
        }])
    }

    /// The Derivation Image Functional Group of a frame made from a source
    /// image, or one of its frames (from 0), pixel for pixel.
    func derivationImage(of source: DataSet, frame: Int?, code: DICOMCode, in group: DataItem) {
        sequence("DerivationImageSequence", in: group, items: [{ derivation in
            self.code("DerivationCodeSequence", code, in: derivation)
            self.sequence("SourceImageSequence", in: derivation, items: [{ reference in
                self.set("ReferencedSOPClassUID", source.string(forTag: "SOPClassUID") ?? "", in: reference)
                self.set("ReferencedSOPInstanceUID", source.string(forTag: "SOPInstanceUID") ?? "", in: reference)
                if let frame { self.set("ReferencedFrameNumber", String(frame + 1), in: reference) }
                self.code("PurposeOfReferenceCodeSequence", DICOMCode(
                    "121322", scheme: "DCM", meaning: "Source image for image processing operation"), in: reference)
                // The frame has the pixels of the source image.
                self.set("SpatialLocationsPreserved", "YES", in: reference)
            }])
        }])
    }

    /// The Common Instance Reference Module: the series of the sources and
    /// each of their instances once.
    func commonInstanceReference(_ sources: [DataSet]) {
        var bySeries: [(uid: String, instances: [DataSet])] = []
        var seen: Set<String> = []
        for source in sources where seen.insert(source.string(forTag: "SOPInstanceUID") ?? "").inserted {
            let series = source.string(forTag: "SeriesInstanceUID") ?? ""
            if let index = bySeries.firstIndex(where: { $0.uid == series }) {
                bySeries[index].instances.append(source)
            } else {
                bySeries.append((series, [source]))
            }
        }
        sequence("ReferencedSeriesSequence", items: bySeries.map { series in
            { item in
                self.set("SeriesInstanceUID", series.uid, in: item)
                self.sequence("ReferencedInstanceSequence", in: item, items: series.instances.map { source in
                    { reference in
                        self.set("ReferencedSOPClassUID", source.string(forTag: "SOPClassUID") ?? "", in: reference)
                        self.set("ReferencedSOPInstanceUID", source.string(forTag: "SOPInstanceUID") ?? "", in: reference)
                    }
                })
            }
        })
    }
}
