//
//  DICOMSupplementalPalette.swift
//  DcmSwift
//
//  The Supplemental Palette Color Lookup Table of an enhanced grayscale
//  image (PS3.3 C.7.6.19) as the standard applies it: stored values from
//  the first value mapped of its descriptors upward are colors of the
//  table, those below go through the grayscale pipeline. Pixel
//  Presentation (0008,9205) says whether the image, or a frame of it, is
//  meant to show in color (PS3.3 C.8.16.2.1.1, C.8.13.1.1.1).
//

import Foundation

/// How an image, or a frame, is meant to be presented (Pixel Presentation, 0008,9205).
public enum DICOMPixelPresentation: Equatable, Sendable {
    case monochrome
    /// Best in color through the Supplemental Palette; gray is allowed.
    case color
    /// Frames of the image differ: each frame says its own.
    case mixed
    case trueColor
    case other(String)

    public init(rawValue: String) {
        switch rawValue.trimmingCharacters(in: .whitespaces.union(["\0"])) {
        case "MONOCHROME": self = .monochrome
        case "COLOR": self = .color
        case "MIXED": self = .mixed
        case "TRUE_COLOR": self = .trueColor
        case let other: self = .other(other)
        }
    }

    public var rawValue: String {
        switch self {
        case .monochrome: "MONOCHROME"
        case .color: "COLOR"
        case .mixed: "MIXED"
        case .trueColor: "TRUE_COLOR"
        case .other(let value): value
        }
    }

    /// Whether the stored values in the range of a Supplemental Palette show as its colors.
    public var showsSupplementalColors: Bool { self == .color || self == .mixed }

    /// The Pixel Presentation of a frame: the one of its Frame Type macro
    /// (per-frame, then shared Functional Groups, e.g. MR Image Frame Type),
    /// else the image's. Nil when neither says.
    public static func of(_ dataset: DataSet, frame: Int = 0) -> DICOMPixelPresentation? {
        of(DICOMAttributeScope(dataset: dataset), frame: frame)
    }

    static func of(_ scope: DICOMAttributeScope, frame: Int) -> DICOMPixelPresentation? {
        let perFrame = scope.items("PerFrameFunctionalGroupsSequence")
        var groups: [DataItem] = []
        if perFrame.indices.contains(frame) { groups.append(perFrame[frame]) }
        groups += scope.items("SharedFunctionalGroupsSequence").prefix(1)
        for group in groups {
            for case let sequence as DataSequence in group.elements {
                guard let item = sequence.items.first,
                      let value = DICOMAttributeScope(item: item).strings("PixelPresentation").first, !value.isEmpty else { continue }
                return DICOMPixelPresentation(rawValue: value)
            }
        }
        return scope.strings("PixelPresentation").first.flatMap { $0.isEmpty ? nil : DICOMPixelPresentation(rawValue: $0) }
    }
}

/// The colors of the stored values at or above the first value mapped of a
/// Supplemental Palette Color Lookup Table (PS3.3 C.7.6.19, C.8.16.2.1.1).
public struct DICOMSupplementalPalette: Equatable, Sendable {
    /// The lowest stored value shown in color.
    public let firstValueMapped: Int
    /// The entries, 8 bits: 16-bit entries keep their most significant byte.
    public let red: [UInt8]
    public let green: [UInt8]
    public let blue: [UInt8]

    public init?(firstValueMapped: Int, red: [UInt8], green: [UInt8], blue: [UInt8]) {
        guard !red.isEmpty, red.count == green.count, red.count == blue.count else { return nil }
        self.firstValueMapped = firstValueMapped
        (self.red, self.green, self.blue) = (red, green, blue)
    }

    /// The table of an image; nil when it has none; throws when the
    /// descriptors are incomplete, differ, or the data does not fit them.
    public init?(in dataset: DataSet) throws {
        try self.init(scope: DICOMAttributeScope(dataset: dataset))
    }

    init?(scope: DICOMAttributeScope) throws {
        guard scope.element("RedPaletteColorLookupTableDescriptor") != nil else { return nil }
        let signed = scope.integer("PixelRepresentation") == 1
        let tables = try ["Red", "Green", "Blue"].map { color -> DICOMLookupTable in
            let name = "\(color)PaletteColorLookupTableDescriptor"
            guard let descriptor = scope.element(name) else { throw DICOMPixelDataError.missingAttribute(name) }
            return try DICOMLookupTable(
                descriptor: descriptor,
                data: scope.element("\(color)PaletteColorLookupTableData"),
                segmentedData: scope.element("Segmented\(color)PaletteColorLookupTableData"),
                signedFirstValue: signed, allowedBits: 8...16, name: name)
        }
        guard tables[0].firstValueMapped == tables[1].firstValueMapped, tables[0].firstValueMapped == tables[2].firstValueMapped,
              tables[0].entries.count == tables[1].entries.count, tables[0].entries.count == tables[2].entries.count else {
            throw DICOMPixelDataError.invalidLookupTable("PaletteColorLookupTableDescriptor", "Red, Green, and Blue descriptors differ")
        }
        let channels = tables.map { table in
            table.entries.map { table.bitsPerEntry > 8 ? UInt8(truncatingIfNeeded: $0 >> UInt16(table.bitsPerEntry - 8)) : UInt8(truncatingIfNeeded: $0) }
        }
        firstValueMapped = tables[0].firstValueMapped
        (red, green, blue) = (channels[0], channels[1], channels[2])
    }

    public var count: Int { red.count }

    /// The color of a stored value; nil below the first value mapped, where
    /// the value is gray. Past the table, the last entry.
    public func color(ofStored value: Int) -> (red: UInt8, green: UInt8, blue: UInt8)? {
        guard value >= firstValueMapped else { return nil }
        let index = min(value - firstValueMapped, red.count - 1)
        return (red[index], green[index], blue[index])
    }

    /// Colors the pixels of a rendered frame whose stored values are in the
    /// table; the others keep their gray, or the color a palette gave them.
    public func apply(to image: DICOMRenderedImage, stored: [Int64]) -> DICOMRenderedImage {
        guard stored.count == image.width * image.height else { return image }
        let bytes = image.format.bytesPerPixel
        var pixels = [UInt8](repeating: 0, count: stored.count * 3)
        for index in stored.indices {
            if let color = color(ofStored: Int(clamping: stored[index])) {
                pixels[index * 3] = color.red
                pixels[index * 3 + 1] = color.green
                pixels[index * 3 + 2] = color.blue
            } else if bytes == 1 {
                let gray = image.pixels[index]
                (pixels[index * 3], pixels[index * 3 + 1], pixels[index * 3 + 2]) = (gray, gray, gray)
            } else {
                for channel in 0..<3 { pixels[index * 3 + channel] = image.pixels[index * 3 + channel] }
            }
        }
        return DICOMRenderedImage(width: image.width, height: image.height, format: .rgb8, pixels: pixels)
    }
}
