//
//  DICOMDecompression.swift
//  DcmSwift
//
//  An instance with encapsulated Pixel Data made native: its frames
//  decoded, the Image Pixel attributes those of the decoded frames, the
//  data set in Explicit VR Little Endian (PS3.5 8.2, A.4).
//

import Foundation

/// Decompresses instances whose Pixel Data is encapsulated, as a sender
/// does when the receiver accepts only uncompressed Transfer Syntaxes.
///
/// The frames are decoded by the decoders of ``DICOMCodecRegistry``. The
/// Photometric Interpretation, Samples per Pixel, Planar Configuration and
/// bit depths become those of the decoded frames: a `YBR_FULL_422` JPEG
/// image becomes `RGB`. An image once compressed lossily stays marked so
/// (PS3.3 C.7.6.1.1.5): from a Transfer Syntax that is always lossy, Lossy
/// Image Compression (0028,2110) becomes `01` and Lossy Image Compression
/// Method (0028,2114) is given when absent; from the others, both are kept.
public enum DICOMDecompression {
    /// Transfer Syntaxes that are always lossy, and the method each names
    /// (PS3.3 C.7.6.1.1.5.1): JPEG Baseline, JPEG Extended, JPEG-LS Near-Lossless.
    public static let lossyMethods: [String: String] = [
        "1.2.840.10008.1.2.4.50": "ISO_10918_1",
        "1.2.840.10008.1.2.4.51": "ISO_10918_1",
        "1.2.840.10008.1.2.4.81": "ISO_14495_1",
    ]

    /// Whether an instance in a Transfer Syntax can be decompressed: its
    /// Pixel Data is encapsulated, and a decoder is registered for it.
    ///
    /// - Parameter transferSyntaxUID: the Transfer Syntax of the instance.
    public static func canDecompress(_ transferSyntaxUID: String) -> Bool {
        !DICOMAssociation.isUncompressed(transferSyntaxUID) && DICOMCodecRegistry.decoder(for: transferSyntaxUID) != nil
    }

    /// Replaces the encapsulated Pixel Data of a data set by its decoded
    /// frames, and its Image Pixel attributes by those of the decoded frames.
    ///
    /// - Parameters:
    ///   - dataSet: the data set, changed in place; its Transfer Syntax
    ///     becomes Explicit VR Little Endian.
    ///   - transferSyntax: the Transfer Syntax its Pixel Data is encoded in.
    /// - Throws: `DICOMPixelDataError` or `DICOMCodecError` when a frame
    ///   cannot be decoded.
    public static func decompress(_ dataSet: DataSet, from transferSyntax: String) throws {
        dataSet.transferSyntax = TransferSyntax(transferSyntax)
        let encapsulated = try DICOMEncapsulatedPixelData(dataset: dataSet)
        var pixels = Data()
        var decoded: DICOMPixelDescription?
        for frame in 0..<encapsulated.description.numberOfFrames {
            let result = try encapsulated.decodedFrame(frame)
            decoded = decoded ?? result.description
            pixels.append(result.data)
        }
        guard let decoded else { throw DICOMCommandError("no frame to decode") }
        if pixels.count % 2 == 1 { pixels.append(0) }
        if let element = dataSet.element(forTagName: "PixelData") { _ = dataSet.remove(dataElement: element) }
        _ = dataSet.set(value: decoded.photometricInterpretation.rawValue, forTagName: "PhotometricInterpretation")
        _ = dataSet.set(value: UInt16(decoded.bitsAllocated), forTagName: "BitsAllocated")
        _ = dataSet.set(value: UInt16(decoded.bitsStored), forTagName: "BitsStored")
        _ = dataSet.set(value: UInt16(decoded.highBit), forTagName: "HighBit")
        _ = dataSet.set(value: UInt16(decoded.samplesPerPixel), forTagName: "SamplesPerPixel")
        if decoded.samplesPerPixel > 1 {
            _ = dataSet.set(value: UInt16(decoded.planarConfiguration), forTagName: "PlanarConfiguration")
        }
        if let method = lossyMethods[transferSyntax] {
            _ = dataSet.set(value: "01", forTagName: "LossyImageCompression")
            if (dataSet.string(forTag: "LossyImageCompressionMethod") ?? "").isEmpty {
                _ = dataSet.set(value: method, forTagName: "LossyImageCompressionMethod")
            }
        }
        guard let element = dataSet.set(value: pixels, forTagName: "PixelData") else {
            throw DICOMCommandError("cannot set the decoded Pixel Data")
        }
        element.vr = decoded.bitsAllocated > 8 ? .OW : .OB
        dataSet.transferSyntax = TransferSyntax(TransferSyntax.explicitVRLittleEndian)
    }

    /// An instance decompressed, in Explicit VR Little Endian.
    ///
    /// - Parameter item: an instance whose Transfer Syntax satisfies
    ///   ``canDecompress(_:)``.
    /// - Returns: the same instance, its data set decompressed and encoded
    ///   in Explicit VR Little Endian.
    /// - Throws: `DICOMCodecError.unsupportedTransferSyntax` without a
    ///   decoder, or the error of a frame that cannot be decoded.
    public static func decompressed(_ item: DICOMRetrieveItem) throws -> DICOMRetrieveItem {
        guard canDecompress(item.transferSyntaxUID) else {
            throw DICOMCodecError.unsupportedTransferSyntax(item.transferSyntaxUID)
        }
        let dataSet = try DICOMDataSetCoding.decode(item.payload.data(), transferSyntax: item.transferSyntaxUID)
        try decompress(dataSet, from: item.transferSyntaxUID)
        return DICOMRetrieveItem(
            sopClassUID: item.sopClassUID, sopInstanceUID: item.sopInstanceUID,
            transferSyntaxUID: TransferSyntax.explicitVRLittleEndian,
            payload: DICOMDataSetPayload(data: try DICOMDataSetCoding.encode(dataSet, transferSyntax: TransferSyntax.explicitVRLittleEndian)))
    }
}
