//
//  DICOMCompression.swift
//  DcmSwift
//
//  An instance with native Pixel Data made encapsulated: its frames encoded
//  by the built-in encoders, one Fragment a frame, with a Basic or an
//  Extended Offset Table, and the attributes of the encoded image (PS3.5
//  8.2, A.4; PS3.3 C.7.6.3, C.7.6.1.1.5). The counterpart of
//  `DICOMDecompression`.
//

import Foundation

/// Compresses the Pixel Data of instances into an encapsulated Transfer
/// Syntax, the counterpart of ``DICOMDecompression``.
///
/// Each frame is encoded on its own and placed in one Fragment (PS3.5 A.4).
/// The Basic Offset Table holds the offset of each frame; when an offset
/// does not fit in 32 bits, or when asked, the Basic Offset Table stays empty
/// and Extended Offset Table (7FE0,0001) and Extended Offset Table Lengths
/// (7FE0,0002) are given instead (PS3.3 C.7.6.3.1.8). The Photometric
/// Interpretation becomes that of the encoded frames (`YBR_RCT` for an RGB
/// image in reversible JPEG 2000, `YBR_FULL_422` for an RGB image in JPEG
/// Baseline…), and the Planar Configuration of a color image 0 (PS3.5 8.2).
///
/// A lossy target marks the image as PS3.3 C.7.6.1.1.5 asks of a compressed
/// version of another image: Lossy Image Compression (0028,2110) `01`, its
/// ratio and method added to Lossy Image Compression Ratio (0028,2112) and
/// Method (0028,2114) after those of earlier compressions, Image Type
/// (0008,0008) value 1 `DERIVED`, the compression told in Derivation
/// Description (0008,2111), and a new SOP Instance UID, which the caller
/// gives.
///
/// What an encoder cannot write is refused before anything changes, with its
/// reason (``refusal(_:for:)``): the bit depth, the sign, the color model, a
/// layout the codecs do not take, data held outside the stored bits.
public enum DICOMCompression {
    /// An encapsulated Transfer Syntax to compress to, with the rate of its
    /// encoder for the lossy ones.
    public enum Target: Sendable, Equatable, Hashable {
        /// RLE Lossless, 1.2.840.10008.1.2.5 (PS3.5 A.4.2, Annex G).
        case rle
        /// JPEG Lossless, Non-Hierarchical, First-Order Prediction (Process
        /// 14, Selection Value 1), 1.2.840.10008.1.2.4.70.
        case jpegLossless
        /// JPEG-LS Lossless, 1.2.840.10008.1.2.4.80.
        case jpegLSLossless
        /// JPEG 2000 Lossless Only, 1.2.840.10008.1.2.4.90.
        case jpeg2000Lossless
        /// HTJ2K Lossless Only, 1.2.840.10008.1.2.4.201; needs
        /// ``DICOMCapabilities/isHTJ2KEnabled``.
        case htj2kLossless
        /// HTJ2K Lossless RPCL Only, 1.2.840.10008.1.2.4.202; needs
        /// ``DICOMCapabilities/isHTJ2KEnabled``.
        case htj2kLosslessRPCL
        /// JPEG XL Lossless, 1.2.840.10008.1.2.4.110.
        case jpegXLLossless
        /// JPEG Baseline (Process 1), 8-bit samples, 1.2.840.10008.1.2.4.50,
        /// at an IJG quality from 1 to 100.
        case jpegBaseline(quality: Int)
        /// JPEG Extended (Process 2 & 4), 12-bit samples,
        /// 1.2.840.10008.1.2.4.51, at an IJG quality from 1 to 100.
        case jpegExtended(quality: Int)
        /// JPEG-LS Near-Lossless, 1.2.840.10008.1.2.4.81, with the largest
        /// error allowed on a sample: from 1 to 255, and at most half the
        /// largest value of the Bits Stored (ITU-T T.87 C.2.1).
        case jpegLSNearLossless(near: Int)
        /// JPEG 2000, irreversible, 1.2.840.10008.1.2.4.91, aiming at a
        /// compression ratio of more than 1, such as 10 for 10:1.
        case jpeg2000(ratio: Double)
        /// HTJ2K, irreversible, 1.2.840.10008.1.2.4.203, with its base
        /// quantization step; needs ``DICOMCapabilities/isHTJ2KEnabled``.
        case htj2k(quantizationStep: Float)
        /// JPEG XL, 1.2.840.10008.1.2.4.112, at a Butteraugli distance from
        /// 0.01 to 25 (1 is visually lossless).
        case jpegXL(distance: Float)

        /// The lossless targets, in the order they are usually offered.
        public static let lossless: [Target] = [
            .jpegLSLossless, .jpeg2000Lossless, .htj2kLossless, .htj2kLosslessRPCL, .jpegXLLossless, .jpegLossless, .rle,
        ]

        /// The lossy targets at their default rate.
        public static let lossy: [Target] = [
            .jpegBaseline(quality: 90), .jpegExtended(quality: 90), .jpegLSNearLossless(near: 2),
            .jpeg2000(ratio: 10), .htj2k(quantizationStep: 0.005), .jpegXL(distance: 1),
        ]

        /// The target of a Transfer Syntax, at its default rate when lossy;
        /// nil for a syntax DcmSwift does not compress to.
        ///
        /// - Parameter transferSyntaxUID: the UID of an encapsulated syntax.
        public init?(transferSyntaxUID: String) {
            guard let target = (Self.lossless + Self.lossy).first(where: { $0.transferSyntaxUID == transferSyntaxUID }) else {
                return nil
            }
            self = target
        }

        public var transferSyntaxUID: String {
            switch self {
            case .rle: DICOMRLECodec.transferSyntaxUID
            case .jpegLossless: DICOMJPEGLosslessCodec.firstOrderPrediction
            case .jpegLSLossless: DICOMJPEGLSCodec.lossless
            case .jpeg2000Lossless: DICOMJPEG2000Codec.lossless
            case .htj2kLossless: DICOMJPEG2000Codec.htj2kLossless
            case .htj2kLosslessRPCL: DICOMJPEG2000Codec.htj2kLosslessRPCL
            case .jpegXLLossless: DICOMJPEGXLCodec.lossless
            case .jpegBaseline: DICOMJPEGBaselineCodec.baseline
            case .jpegExtended: DICOMJPEGBaselineCodec.extended
            case .jpegLSNearLossless: DICOMJPEGLSCodec.nearLossless
            case .jpeg2000: DICOMJPEG2000Codec.lossy
            case .htj2k: DICOMJPEG2000Codec.htj2k
            case .jpegXL: DICOMJPEGXLCodec.general
            }
        }

        /// Whether the encoded frames differ from the native ones.
        public var isLossy: Bool { lossyMethod != nil }

        /// The Defined Term of Lossy Image Compression Method (0028,2114)
        /// for the target (PS3.3 C.7.6.1.1.5.1); nil when lossless.
        public var lossyMethod: String? {
            switch self {
            case .jpegBaseline, .jpegExtended: "ISO_10918_1"
            case .jpegLSNearLossless: "ISO_14495_1"
            case .jpeg2000: "ISO_15444_1"
            case .htj2k: "ISO_15444_15"
            case .jpegXL: "ISO_18181_1"
            default: nil
            }
        }

        /// The name of the compression, as Derivation Description tells it.
        public var name: String {
            switch self {
            case .rle: "RLE Lossless"
            case .jpegLossless: "JPEG Lossless, First-Order Prediction"
            case .jpegLSLossless: "JPEG-LS Lossless"
            case .jpeg2000Lossless: "JPEG 2000 Lossless"
            case .htj2kLossless: "HTJ2K Lossless"
            case .htj2kLosslessRPCL: "HTJ2K Lossless RPCL"
            case .jpegXLLossless: "JPEG XL Lossless"
            case .jpegBaseline(let quality): "JPEG Baseline, quality \(quality)"
            case .jpegExtended(let quality): "JPEG Extended, quality \(quality)"
            case .jpegLSNearLossless(let near): "JPEG-LS Near-Lossless, NEAR \(near)"
            case .jpeg2000(let ratio): "JPEG 2000, target ratio \(Self.format(ratio)):1"
            case .htj2k(let step): "HTJ2K, quantization step \(step)"
            case .jpegXL(let distance): "JPEG XL, distance \(distance)"
            }
        }

        fileprivate static func format(_ ratio: Double) -> String {
            String(format: "%.2f", ratio).replacingOccurrences(of: ".00", with: "")
        }

        /// The HTJ2K targets, which run only while the HTJ2K codec is enabled.
        fileprivate var isHTJ2K: Bool {
            switch self {
            case .htj2kLossless, .htj2kLosslessRPCL, .htj2k: true
            default: false
            }
        }
    }

    /// Where the offsets of the frames are written (PS3.5 A.4, PS3.3 C.7.6.3.1.8).
    public enum OffsetTable: Sendable, Equatable {
        /// The Basic Offset Table, unless an offset does not fit in 32 bits:
        /// then the Extended Offset Table.
        case automatic
        /// The Basic Offset Table, filled.
        case basic
        /// An empty Basic Offset Table, and the Extended Offset Table with
        /// its lengths.
        case extended
    }

    /// Why a data set is not compressed.
    public enum Failure: Error, Equatable, CustomStringConvertible {
        /// The data set has no Pixel Data, or its Pixel Data is not integer.
        case noPixelData
        /// The encoder does not write such an image, and why.
        case refused(String)
        /// A lossy compression makes another image, which takes a new SOP
        /// Instance UID (PS3.3 C.7.6.1.1.5): none was given.
        case newSOPInstanceUIDRequired

        public var description: String {
            switch self {
            case .noPixelData: return "The data set has no integer Pixel Data to compress"
            case .refused(let reason): return reason
            case .newSOPInstanceUIDRequired: return "A lossy compression needs a new SOP Instance UID"
            }
        }
    }

    /// What a compression did.
    public struct Result: Sendable, Equatable {
        /// The bytes of the native frames over those of the encoded ones.
        public let ratio: Double
        public let frames: Int
        /// Whether the offsets went to the Extended Offset Table.
        public let usesExtendedOffsetTable: Bool
    }

    /// Why an image cannot be compressed to a target, in words; nil when it
    /// can. Nothing is encoded.
    ///
    /// - Parameters:
    ///   - target: the syntax and rate asked for.
    ///   - description: the native image, as ``DICOMPixelDescription``
    ///     reads it from its data set.
    public static func refusal(_ target: Target, for description: DICOMPixelDescription) -> String? {
        let name = target.name
        let photometric = description.photometricInterpretation
        let samples = description.samplesPerPixel
        let bits = description.bitsStored, allocated = description.bitsAllocated
        guard description.sampleFormat == .integer else {
            return "\(name) does not encode floating point Pixel Data"
        }
        if target.isHTJ2K, !DICOMCapabilities.isHTJ2KEnabled {
            return "The HTJ2K codec is turned off"
        }
        if photometric == .ybrFull422 || photometric == .ybrPartial420 || photometric == .ybrICT
            || photometric == .ybrRCT || photometric == .xyb {
            return "\(name) does not encode \(photometric.rawValue) native samples; decompress them to RGB first"
        }
        let monochrome = samples == 1 && photometric.isMonochrome
        let palette = samples == 1 && photometric == .paletteColor
        let color = samples == 3 && (photometric == .rgb || photometric == .ybrFull)
        guard monochrome || palette || color else {
            return "\(name) does not encode \(samples) samples per pixel in \(photometric.rawValue)"
        }
        guard description.highBit == bits - 1 else {
            return "High Bit \(description.highBit) is not Bits Stored − 1: the stored bits would move"
        }
        if description.isSigned, !monochrome {
            return "A color image has unsigned samples (PS3.5 8.2)"
        }
        if allocated == 1 {
            guard target == .rle else { return "\(name) does not encode one bit allocated" }
            guard description.pixelsPerFrame % 8 == 0 || description.numberOfFrames == 1 else {
                return "The frames of one bit do not start on a byte"
            }
            return nil
        }
        guard allocated == 8 || allocated == 16 else {
            return "\(name) does not encode \(allocated) bits allocated"
        }
        switch target {
        case .rle:
            return nil
        case .jpegLossless, .jpegLSLossless:
            return (2...16).contains(bits) ? nil : "\(name) encodes 2 to 16 bits stored, not \(bits)"
        case .jpeg2000Lossless, .htj2kLossless, .htj2kLosslessRPCL:
            return nil
        case .jpegXLLossless, .jpegXL:
            if case .jpegXL(let distance) = target, !(0.01...25).contains(distance) {
                return "JPEG XL distance \(distance) is not from 0.01 to 25"
            }
            if description.isSigned { return "The JPEG XL encoder writes unsigned samples only" }
            if palette { return "\(name) does not encode PALETTE COLOR" }
            if color, photometric != .rgb { return "\(name) encodes RGB color, not \(photometric.rawValue)" }
            if color, bits < 8 { return "\(name) encodes color of 8 to 16 bits stored" }
            return nil
        case .jpegBaseline, .jpegExtended:
            let wanted: Int
            if case .jpegExtended = target { wanted = 12 } else { wanted = 8 }
            if description.isSigned { return "JPEG lossy compression does not encode signed samples (PS3.5 8.2.1)" }
            if palette { return "\(name) does not encode PALETTE COLOR" }
            if color, photometric != .rgb { return "\(name) encodes RGB color, not \(photometric.rawValue)" }
            guard bits == wanted, allocated == (wanted == 8 ? 8 : 16) else {
                return "\(name) encodes \(wanted) bits stored in \(wanted == 8 ? 8 : 16) allocated, not \(bits) in \(allocated)"
            }
            if case .jpegBaseline(let quality) = target, !(1...100).contains(quality) { return "JPEG quality \(quality)" }
            if case .jpegExtended(let quality) = target, !(1...100).contains(quality) { return "JPEG quality \(quality)" }
            return nil
        case .jpegLSNearLossless(let near):
            if palette || (color && photometric != .rgb) {
                return "JPEG-LS Near-Lossless encodes MONOCHROME1, MONOCHROME2 and RGB (PS3.5 8.2.3)"
            }
            // JPEG-LS codes the bits of a sample as an unsigned value: where a signed value changes sign, the
            // near-lossless reconstruction is not within NEAR of it.
            if description.isSigned { return "JPEG-LS Near-Lossless does not keep signed samples within NEAR" }
            guard (2...16).contains(bits) else { return "\(name) encodes 2 to 16 bits stored, not \(bits)" }
            // T.87 C.2.1: NEAR is at most min(255, MAXVAL / 2).
            let largest = min(255, ((1 << bits) - 1) / 2)
            guard near >= 1, near <= largest else { return "NEAR \(near) is not from 1 to \(largest) for \(bits) bits stored" }
            return nil
        case .jpeg2000(let ratio):
            if palette { return "Irreversible JPEG 2000 does not encode PALETTE COLOR (PS3.5 8.2.4)" }
            return ratio > 1 && ratio.isFinite ? nil : "A compression ratio is more than 1"
        case .htj2k(let step):
            if palette { return "Irreversible HTJ2K does not encode PALETTE COLOR (PS3.5 8.2.14)" }
            return step > 0 && step.isFinite ? nil : "Quantization step \(step)"
        }
    }

    /// Replaces the native Pixel Data of a data set by its frames encoded in
    /// a compressed Transfer Syntax. Encapsulated Pixel Data is decoded
    /// first, by ``DICOMDecompression``.
    ///
    /// - Parameters:
    ///   - dataSet: the data set, changed in place only when it can be
    ///     compressed; its Transfer Syntax becomes that of `target`, and its
    ///     File Meta Information follows when it has some.
    ///   - transferSyntax: the Transfer Syntax its Pixel Data is encoded in.
    ///   - target: the syntax and rate to compress to.
    ///   - newSOPInstanceUID: the SOP Instance UID of the compressed image,
    ///     required for a lossy target; for a lossless one, given to make
    ///     another instance, nil to keep the instance.
    ///   - offsetTable: where the offsets of the frames go.
    /// - Returns: the ratio reached, the frames, the offset table used.
    /// - Throws: ``Failure`` when the image is refused, or the error of a
    ///   frame that cannot be decoded or encoded.
    @discardableResult
    public static func compress(
        _ dataSet: DataSet, from transferSyntax: String, to target: Target,
        newSOPInstanceUID: String? = nil, offsetTable: OffsetTable = .automatic
    ) throws -> Result {
        guard dataSet.element(forTagName: "PixelData") != nil else { throw Failure.noPixelData }
        if target.isLossy, (newSOPInstanceUID ?? "").isEmpty { throw Failure.newSOPInstanceUIDRequired }
        if !DICOMAssociation.isUncompressed(transferSyntax) {
            // Checked on a decoded copy first: a refusal leaves the data set as it was.
            let copy = try DICOMDataSetCoding.decode(
                try DICOMDataSetCoding.encode(dataSet, transferSyntax: transferSyntax), transferSyntax: transferSyntax)
            try DICOMDecompression.decompress(copy, from: transferSyntax)
            if let reason = refusal(target, for: try DICOMPixelDescription(dataset: copy)) { throw Failure.refused(reason) }
            try DICOMDecompression.decompress(dataSet, from: transferSyntax)
        } else {
            dataSet.transferSyntax = TransferSyntax(transferSyntax)
        }
        return try compressNative(dataSet, to: target, newSOPInstanceUID: newSOPInstanceUID, offsetTable: offsetTable)
    }

    private static func compressNative(
        _ dataSet: DataSet, to target: Target, newSOPInstanceUID: String?, offsetTable: OffsetTable
    ) throws -> Result {
        let native = try DICOMNativePixelData(dataset: dataSet)
        let description = native.description
        if let reason = refusal(target, for: description) { throw Failure.refused(reason) }
        let frames = description.numberOfFrames
        // Data outside the stored bits (a retired overlay) would be lost by any codec.
        if description.bitsAllocated > 1, description.bitsStored < description.bitsAllocated {
            let mask = ~((UInt64(1) << description.bitsStored) - 1)
            for frame in 0..<frames where try native.cells(frame: frame).contains(where: { $0 & mask != 0 }) {
                throw Failure.refused("Frame \(frame + 1) holds data outside its \(description.bitsStored) stored bits, which compression would lose")
            }
        }
        // Color by pixel: the encoders take samples interleaved.
        let interleaved = description.decodedFrame(planarConfiguration: 0)
        var encoded: [Data] = []
        var photometric = description.photometricInterpretation
        for frame in 0..<frames {
            var data = try native.frameData(frame)
            if description.samplesPerPixel > 1, description.planarConfiguration == 1 {
                data = interleave(data, description: description)
            }
            let (bytes, encodedPhotometric) = try encode(data, description: interleaved, target: target)
            photometric = encodedPhotometric
            encoded.append(bytes)
        }

        // One Fragment a frame, of even length.
        let fragments = encoded.map { $0.count % 2 == 1 ? $0 + Data([0]) : $0 }
        var offsets: [UInt64] = []
        var position: UInt64 = 0
        for fragment in fragments {
            offsets.append(position)
            position += 8 + UInt64(fragment.count)
        }
        let extended: Bool
        switch offsetTable {
        case .basic:
            guard offsets.allSatisfy({ $0 <= UInt64(UInt32.max) }) else {
                throw Failure.refused("The offsets of the frames exceed 4 GiB: they need the Extended Offset Table")
            }
            extended = false
        case .extended: extended = true
        case .automatic: extended = offsets.contains { $0 > UInt64(UInt32.max) }
        }

        let sequence = PixelSequence(withTag: DataTag(withGroup: "7fe0", element: "0010"))
        sequence.vr = .OB
        sequence.length = -1
        let table = extended ? Data() : offsets.reduce(into: Data()) { data, offset in
            data.append(contentsOf: withUnsafeBytes(of: UInt32(offset).littleEndian, Array.init))
        }
        for value in [table] + fragments {
            let item = DataItem(withTag: DataTag(withGroup: "fffe", element: "e000"), parent: sequence)
            item.data = value
            item.length = value.count
            sequence.items.append(item)
        }
        for name in ["PixelData", "ExtendedOffsetTable", "ExtendedOffsetTableLengths"] {
            if let element = dataSet.element(forTagName: name) { _ = dataSet.remove(dataElement: element) }
        }
        if extended {
            addOV("ExtendedOffsetTable", offsets, to: dataSet)
            addOV("ExtendedOffsetTableLengths", encoded.map { UInt64($0.count) }, to: dataSet)
        }
        sequence.dataset = dataSet
        dataSet.add(element: sequence)

        _ = dataSet.set(value: photometric.rawValue, forTagName: "PhotometricInterpretation")
        if description.samplesPerPixel > 1 {
            _ = dataSet.set(value: UInt16(0), forTagName: "PlanarConfiguration")
        }
        let nativeBytes = Double(frames) * Double(description.bitsPerFrame) / 8
        let ratio = nativeBytes / Double(max(1, encoded.reduce(0) { $0 + $1.count }))
        if let method = target.lossyMethod {
            markLossy(dataSet, method: method, ratio: ratio, target: target)
        }
        if let newSOPInstanceUID, !newSOPInstanceUID.isEmpty {
            _ = dataSet.set(value: newSOPInstanceUID, forTagName: "SOPInstanceUID")
            if dataSet.element(forTagName: "MediaStorageSOPInstanceUID") != nil {
                _ = dataSet.set(value: newSOPInstanceUID, forTagName: "MediaStorageSOPInstanceUID")
            }
        }
        dataSet.transferSyntax = TransferSyntax(target.transferSyntaxUID)
        if dataSet.element(forTagName: "TransferSyntaxUID") != nil {
            _ = dataSet.set(value: target.transferSyntaxUID, forTagName: "TransferSyntaxUID")
        }
        return Result(ratio: ratio, frames: frames, usesExtendedOffsetTable: extended)
    }

    /// One frame encoded, and the Photometric Interpretation of the encoded frame.
    private static func encode(
        _ frame: Data, description: DICOMPixelDescription, target: Target
    ) throws -> (Data, DICOMPhotometricInterpretation) {
        let photometric = description.photometricInterpretation
        // A color transform applies to RGB samples only.
        let rgb = photometric == .rgb
        switch target {
        case .rle:
            return (try DICOMRLECodec().encode(frame, description: description), photometric)
        case .jpegLossless:
            return (try DICOMJPEGLosslessCodec().encode(frame, description: description, predictor: 1), photometric)
        case .jpegLSLossless:
            return (try DICOMJPEGLSCodec().encode(frame, description: description, near: 0), photometric)
        case .jpegLSNearLossless(let near):
            return (try DICOMJPEGLSCodec().encode(frame, description: description, near: near), photometric)
        case .jpeg2000Lossless:
            let (data, encoded) = try DICOMJPEG2000Codec().encode(
                frame, description: description, quality: .lossless, multipleComponentTransform: rgb)
            return (data, encoded)
        case .jpeg2000(let ratio):
            let (data, encoded) = try DICOMJPEG2000Codec().encode(
                frame, description: description, quality: .compressionRatio(ratio), multipleComponentTransform: rgb)
            return (data, encoded)
        case .htj2kLossless:
            let (data, encoded) = try DICOMJPEG2000Codec().encodeHTJ2K(
                frame, description: description, mode: .lossless, multipleComponentTransform: rgb)
            return (data, encoded)
        case .htj2kLosslessRPCL:
            let (data, encoded) = try DICOMJPEG2000Codec().encodeHTJ2K(
                frame, description: description, mode: .losslessRPCL, multipleComponentTransform: rgb)
            return (data, encoded)
        case .htj2k(let step):
            let (data, encoded) = try DICOMJPEG2000Codec().encodeHTJ2K(
                frame, description: description, mode: .irreversible(quantizationStep: step), multipleComponentTransform: rgb)
            return (data, encoded)
        case .jpegXLLossless:
            let (data, encoded) = try DICOMJPEGXLCodec().encode(frame, description: description, mode: .lossless)
            return (data, encoded)
        case .jpegXL(let distance):
            let (data, encoded) = try DICOMJPEGXLCodec().encode(frame, description: description, mode: .distance(distance))
            return (data, encoded)
        case .jpegBaseline(let quality), .jpegExtended(let quality):
            let (data, encoded) = try DICOMJPEGBaselineCodec().encode(frame, description: description, quality: quality)
            return (data, encoded)
        }
    }

    /// A frame color by plane made color by pixel.
    private static func interleave(_ frame: Data, description: DICOMPixelDescription) -> Data {
        let bytes = description.bitsAllocated / 8, samples = description.samplesPerPixel, pixels = description.pixelsPerFrame
        let source = [UInt8](frame)
        var output = [UInt8](repeating: 0, count: pixels * samples * bytes)
        for sample in 0..<samples {
            for pixel in 0..<pixels {
                let from = (sample * pixels + pixel) * bytes, to = (pixel * samples + sample) * bytes
                for byte in 0..<bytes where from + byte < source.count { output[to + byte] = source[from + byte] }
            }
        }
        return Data(output)
    }

    /// The marks of a compressed version of another image (PS3.3 C.7.6.1.1.5): lossy, the method and the ratio
    /// after those of earlier compressions, DERIVED, and the compression told.
    private static func markLossy(_ dataSet: DataSet, method: String, ratio: Double, target: Target) {
        func values(_ name: String) -> [String] {
            (dataSet.string(forTag: name) ?? "").split(separator: "\\").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        }
        // A ratio fits a DS of 16 characters.
        let shown = String(format: ratio >= 1000 ? "%.0f" : "%.2f", ratio)
        _ = dataSet.set(value: "01", forTagName: "LossyImageCompression")
        _ = dataSet.set(value: (values("LossyImageCompressionRatio") + [shown]).joined(separator: "\\"),
                        forTagName: "LossyImageCompressionRatio")
        _ = dataSet.set(value: (values("LossyImageCompressionMethod") + [method]).joined(separator: "\\"),
                        forTagName: "LossyImageCompressionMethod")
        var imageType = values("ImageType")
        if !imageType.isEmpty {
            imageType[0] = "DERIVED"
            _ = dataSet.set(value: imageType.joined(separator: "\\"), forTagName: "ImageType")
        }
        let told = "Lossy compression: \(target.name), ratio \(shown):1"
        let before = (dataSet.string(forTag: "DerivationDescription") ?? "").trimmingCharacters(in: .whitespaces)
        // Derivation Description is an ST of 1024 characters at most.
        let description = String((before.isEmpty ? told : before + "; " + told).prefix(1024))
        _ = dataSet.set(value: description, forTagName: "DerivationDescription")
    }

    private static func addOV(_ name: String, _ values: [UInt64], to dataSet: DataSet) {
        guard let element = DataElement(withTagName: name, dataset: dataSet) else { return }
        element.vr = .OV
        element.data = values.reduce(into: Data()) { data, value in
            data.append(contentsOf: withUnsafeBytes(of: value.littleEndian, Array.init))
        }
        element.length = values.count * 8
        dataSet.add(element: element)
    }
}
