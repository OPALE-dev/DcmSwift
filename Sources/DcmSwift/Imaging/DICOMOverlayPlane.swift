//
//  DICOMOverlayPlane.swift
//  DcmSwift
//
//  The Overlay Planes of an image (PS3.3 C.9.2, C.9.3): bitmaps of graphics
//  or of regions of interest stored beside the Pixel Data, in the repeating
//  groups 6000 to 601E. Each plane has one bit a pixel, packed in Overlay
//  Data from the least significant bit of its first byte; in the retired
//  form, the bit lies in an unused bit of each sample of the Pixel Data.
//  A plane that does not hold together is read as far as it goes, and says
//  what is wrong with it.
//

import Foundation

public struct DICOMOverlayPlane: Sendable, Equatable {
    /// Overlay Type (60xx,0040).
    public enum Kind: String, Sendable {
        case graphics = "G"
        case regionOfInterest = "R"
    }

    /// Where the bits of the plane are stored.
    public enum Source: Sendable, Equatable {
        /// Overlay Data (60xx,3000), one bit a pixel.
        case overlayData
        /// A bit of each sample of the Pixel Data, above Bits Stored (retired, PS3.3 2004 C.9.2).
        case pixelData(bit: Int)
    }

    public enum Issue: Sendable, Equatable {
        /// Overlay Rows or Overlay Columns is missing or zero.
        case missingSize
        /// Neither Overlay Data nor a bit of the Pixel Data.
        case missingData
        /// Overlay Data holds fewer bits than rows × columns × frames: the bits missing are read as zero.
        case dataTooShort(expectedBits: Int, bits: Int)
        /// The plane lies in the Pixel Data: a form retired from the standard.
        case embeddedInPixelData(bit: Int)
        /// The Pixel Data could not be read for a plane that lies in it.
        case pixelDataUnreadable(String)
        /// The bit of the plane is not above Bits Stored: it is part of the pixel values.
        case bitWithinStoredBits(bit: Int)
        /// Overlay Type is neither G nor R.
        case unknownType(String)
        /// Overlay Bits Allocated is not 1 beside Overlay Data.
        case bitsAllocated(Int)
        /// Overlay Bit Position is not 0 beside Overlay Data.
        case bitPosition(Int)
        /// Overlay Origin is missing or does not hold two numbers: taken as 1\1.
        case missingOrigin
    }

    /// The group of the plane, 0x6000 to 0x601E.
    public let group: UInt16
    public let rows: Int
    public let columns: Int
    /// Overlay Origin: the row and the column of the image, from 1, of the first pixel of the plane.
    public let originRow: Int
    public let originColumn: Int
    public let kind: Kind?
    /// Overlay Type as written.
    public let typeText: String
    public let subtype: String?
    public let label: String?
    public let planeDescription: String?
    /// Number of Frames in Overlay, 1 when absent.
    public let frameCount: Int
    /// Image Frame Origin: the frame of the image, from 1, the first frame of the plane lies on.
    public let imageFrameOrigin: Int
    public let source: Source
    public let issues: [Issue]
    /// One byte a pixel, 0 or 1, frame after frame, row after row.
    private let bits: [UInt8]

    /// The index of the plane, 0 for group 6000 to 15 for group 601E.
    public var index: Int { Int(group - 0x6000) / 2 }

    /// Every plane of a Data Set, by group.
    public static func planes(in dataSet: DataSet) -> [DICOMOverlayPlane] {
        var groups: [UInt16: [String: DataElement]] = [:]
        for element in dataSet.datasetElements {
            guard let group = UInt16(element.tag.group, radix: 16), group >= 0x6000, group <= 0x601E, group % 2 == 0 else { continue }
            groups[group, default: [:]][element.tag.element.uppercased()] = element
        }
        let bigEndian = dataSet.transferSyntax?.tsUID == "1.2.840.10008.1.2.2"
        return groups.keys.sorted().compactMap { group in
            DICOMOverlayPlane(group: group, elements: groups[group] ?? [:], dataSet: dataSet, bigEndian: bigEndian)
        }
    }

    private init?(group: UInt16, elements: [String: DataElement], dataSet: DataSet, bigEndian: Bool) {
        func words(_ code: String) -> [Int] {
            guard let data = elements[code]?.data else { return [] }
            let bytes = [UInt8](data)
            var values: [Int] = []
            for at in stride(from: 0, to: bytes.count - 1, by: 2) {
                let low = Int(bytes[bigEndian ? at + 1 : at]), high = Int(bytes[bigEndian ? at : at + 1])
                values.append(high << 8 | low)
            }
            return values
        }
        func text(_ code: String) -> String? {
            guard let data = elements[code]?.data else { return nil }
            let value = String(decoding: data, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
            return value.isEmpty ? nil : value
        }
        // A group that holds none of the attributes of a plane is not one.
        guard elements["0010"] != nil || elements["0011"] != nil || elements["3000"] != nil else { return nil }
        var issues: [Issue] = []
        self.group = group
        rows = words("0010").first ?? 0
        columns = words("0011").first ?? 0
        if rows == 0 || columns == 0 { issues.append(.missingSize) }
        let origin = words("0050").map { Int(Int16(truncatingIfNeeded: $0)) }
        if origin.count >= 2 {
            (originRow, originColumn) = (origin[0], origin[1])
        } else {
            (originRow, originColumn) = (1, 1)
            issues.append(.missingOrigin)
        }
        typeText = text("0040") ?? ""
        kind = Kind(rawValue: typeText)
        if kind == nil { issues.append(.unknownType(typeText)) }
        subtype = text("0045")
        label = text("1500")
        planeDescription = text("0022")
        let frames = text("0015").flatMap { Int($0) } ?? 1
        imageFrameOrigin = max(1, words("0051").first ?? 1)
        let allocated = words("0100").first ?? 1
        let position = words("0102").first ?? 0
        let size = rows * columns

        if let data = elements["3000"]?.data {
            source = .overlayData
            frameCount = max(1, frames)
            if allocated != 1 { issues.append(.bitsAllocated(allocated)) }
            if position != 0 { issues.append(.bitPosition(position)) }
            var bytes = [UInt8](data)
            // Words of 16 bits written high byte first: the first pixel is the lowest bit of the word.
            if bigEndian, elements["3000"]?.vr != .OB {
                for at in stride(from: 0, to: bytes.count - 1, by: 2) { bytes.swapAt(at, at + 1) }
            }
            let expected = size * frameCount
            if bytes.count * 8 < expected { issues.append(.dataTooShort(expectedBits: expected, bits: bytes.count * 8)) }
            var unpacked = [UInt8](repeating: 0, count: expected)
            for bit in 0..<min(expected, bytes.count * 8) {
                let byte: UInt8 = bytes[bit >> 3]
                if (byte >> UInt8(bit & 7)) & 1 == 1 { unpacked[bit] = 1 }
            }
            bits = unpacked
        } else if allocated > 1, size > 0 {
            // The retired form: a bit of each sample of the Pixel Data.
            source = .pixelData(bit: position)
            issues.append(.embeddedInPixelData(bit: position))
            var unpacked: [UInt8] = []
            var count = 0
            do {
                let pixels = try DICOMNativePixelData(dataset: dataSet)
                let description = pixels.description
                if position <= description.highBit && position > description.highBit - description.bitsStored {
                    issues.append(.bitWithinStoredBits(bit: position))
                }
                let samples = description.samplesPerPixel
                for frame in 0..<description.numberOfFrames {
                    let cells = try pixels.cells(frame: frame)
                    guard cells.count >= size * samples else { break }
                    unpacked.reserveCapacity(unpacked.count + size)
                    for pixel in 0..<size {
                        let cell: UInt64 = cells[pixel * samples]
                        unpacked.append(UInt8((cell >> UInt64(position)) & 1))
                    }
                    count += 1
                }
            } catch {
                issues.append(.pixelDataUnreadable(String(describing: error)))
            }
            frameCount = max(1, count)
            if unpacked.count < size * frameCount { unpacked += [UInt8](repeating: 0, count: size * frameCount - unpacked.count) }
            bits = unpacked
        } else {
            source = .overlayData
            frameCount = max(1, frames)
            issues.append(.missingData)
            bits = [UInt8](repeating: 0, count: size * frameCount)
        }
        self.issues = issues
    }

    /// The frame of the plane that lies on a frame of the image, both from 0; nil when none does.
    public func frame(forImageFrame imageFrame: Int) -> Int? {
        // A plane in the Pixel Data lies on the frame it is stored in.
        let first = source == .overlayData ? imageFrameOrigin - 1 : 0
        let frame = imageFrame - first
        return frame >= 0 && frame < frameCount ? frame : nil
    }

    /// Whether a pixel of the plane is set, by its row and column in the plane, from 0.
    public func isSet(frame: Int, row: Int, column: Int) -> Bool {
        guard frame >= 0, frame < frameCount, row >= 0, row < rows, column >= 0, column < columns else { return false }
        return bits[(frame * rows + row) * columns + column] == 1
    }

    /// Whether the plane covers a pixel of the image, by its row and column in the image, from 0.
    public func covers(imageFrame: Int, row: Int, column: Int) -> Bool {
        guard let frame = frame(forImageFrame: imageFrame) else { return false }
        return isSet(frame: frame, row: row - (originRow - 1), column: column - (originColumn - 1))
    }

    /// A frame of the plane, one byte a pixel, 0 or 1, row after row.
    public func mask(frame: Int) -> [UInt8] {
        guard frame >= 0, frame < frameCount else { return [] }
        let size = rows * columns
        return Array(bits[frame * size..<(frame + 1) * size])
    }

    /// The pixels set in a frame of the plane.
    public func setCount(frame: Int) -> Int {
        mask(frame: frame).reduce(0) { $0 + Int($1) }
    }

    /// The bit of Overlay Data that holds a pixel of the plane, from the
    /// first bit of its Value Field; nil for a plane in the Pixel Data.
    public func bitIndex(frame: Int, row: Int, column: Int) -> Int? {
        guard source == .overlayData, frame >= 0, frame < frameCount, row >= 0, row < rows, column >= 0, column < columns else { return nil }
        return (frame * rows + row) * columns + column
    }
}
