import Foundation

/// A finding on the Pixel Data of an image against the attributes that
/// describe it: its length, the bits of its samples, the values the Image
/// Pixel Module declares, its padding value, and its Overlay Planes
/// (PS3.3 C.7.6.3, C.7.5.1.1.2, C.9.2; PS3.5 8.1.1).
///
/// Nothing is corrected: each finding says what the file holds and what its
/// own attributes require.
public struct DICOMPixelDataCheck: Sendable, Equatable, CustomStringConvertible {
    public enum Severity: String, Sendable, Comparable {
        case notice, warning, error

        public static func < (a: Severity, b: Severity) -> Bool {
            let order: [Severity] = [.notice, .warning, .error]
            return order.firstIndex(of: a)! < order.firstIndex(of: b)!
        }
    }

    public var severity: Severity
    /// The attribute the finding is about, such as "(7FE0,0010)".
    public var tag: String
    /// The message, with its template, for an application to translate.
    public var diagnostic: DICOMDiagnostic
    /// The part and section of the Standard.
    public var reference: String

    /// The English message.
    public var message: String { diagnostic.description }

    /// Creates a finding.
    ///
    /// - Parameters:
    ///   - severity: how serious the finding is.
    ///   - tag: the attribute it is about, as "(gggg,eeee)".
    ///   - diagnostic: the message, with its template.
    ///   - reference: the part and section of the Standard.
    public init(_ severity: Severity, _ tag: String, _ diagnostic: DICOMDiagnostic, reference: String) {
        self.severity = severity
        self.tag = tag
        self.diagnostic = diagnostic
        self.reference = reference
    }

    public var description: String { "\(severity.rawValue) \(tag): \(message) [\(reference)]" }
}

extension DICOMPixelDataCheck {
    /// The most native Pixel Data whose sample values are read by default: 64 MiB.
    public static let defaultMaximumScannedBytes = 64 * 1024 * 1024

    static let pixelDataTag = "(7FE0,0010)"

    /// Checks the Pixel Data of an image against its own attributes; empty
    /// when nothing is wrong, nil when the data set holds neither Pixel
    /// Data nor an Overlay Plane.
    ///
    /// - The length of native Pixel Data against Rows, Columns, Samples per
    ///   Pixel, Bits Allocated and Number of Frames, and the byte that pads
    ///   it to an even length (PS3.5 8.1.1).
    /// - Samples with bits set outside Bits Stored, which are neither the
    ///   sign of a signed value nor a retired overlay (PS3.5 8.1.1).
    /// - Smallest and Largest Image Pixel Value against the stored values
    ///   (PS3.3 C.7.6.3).
    /// - Pixel Padding Value and its Range Limit (PS3.3 C.7.5.1.1.2).
    /// - A Photometric Interpretation of compressed images on native Pixel
    ///   Data (PS3.3 C.7.6.3.1.2).
    /// - The Overlay Planes, beside or within the Pixel Data (PS3.3 C.9.2).
    ///
    /// The sample values of encapsulated Pixel Data are not read.
    ///
    /// - Parameters:
    ///   - dataSet: an image.
    ///   - maximumScannedBytes: native Pixel Data longer than this is checked
    ///     for its length, not for its sample values; a notice says so.
    /// - Returns: the findings, the most severe first.
    public static func checks(
        of dataSet: DataSet,
        maximumScannedBytes: Int = defaultMaximumScannedBytes
    ) -> [DICOMPixelDataCheck]? {
        let scope = DICOMAttributeScope(dataset: dataSet)
        let keyword = ["PixelData", "FloatPixelData", "DoubleFloatPixelData"].first { scope.element($0) != nil }
        let planes = DICOMOverlayPlane.planes(in: dataSet)
        guard keyword != nil || !planes.isEmpty else { return nil }

        var checks: [DICOMPixelDataCheck] = []
        if let keyword, let element = scope.element(keyword) {
            let tag = "(\(element.group.uppercased()),\(element.element.uppercased()))"
            do {
                let description = try DICOMPixelDescription(dataset: dataSet)
                checks += padding(scope, description)
                if !(element is DataSequence) {
                    checks += photometric(description, tag: tag)
                    let whole = length(of: element, description, tag: tag, into: &checks)
                    if whole, description.sampleFormat == .integer {
                        checks += values(dataSet, scope, description, element: element, planes: planes,
                                         maximumScannedBytes: maximumScannedBytes)
                    }
                }
            } catch DICOMPixelDataError.missingAttribute(let name) {
                checks.append(.init(.error, tag, .init(.pixelAttributeMissing, name), reference: "PS3.3 C.7.6.3"))
            } catch DICOMPixelDataError.invalidAttribute(let name, let reason) {
                checks.append(.init(.error, tag, .init(.pixelAttributeInvalid, name, reason), reference: "PS3.3 C.7.6.3"))
            } catch {
                checks.append(.init(.notice, tag, .init(.pixelDataNotChecked, String(describing: error)), reference: "PS3.3 C.7.6.3"))
            }
        }
        for plane in planes { checks += overlay(plane, in: dataSet) }
        // Stable: the most severe first, then as found.
        return checks.enumerated().sorted {
            $0.element.severity != $1.element.severity ? $0.element.severity > $1.element.severity : $0.offset < $1.offset
        }.map(\.element)
    }

    // MARK: Length (PS3.5 8.1.1)

    /// Whether the Value holds every frame the attributes declare.
    private static func length(
        of element: DataElement, _ description: DICOMPixelDescription, tag: String, into checks: inout [DICOMPixelDataCheck]
    ) -> Bool {
        let actual = element.bulkDataReference?.length ?? element.length
        let bits = DICOMImageLimits.product(
            DICOMImageLimits.product(description.encodedSamplesPerFrame, description.bitsAllocated), description.numberOfFrames)
        guard actual >= 0, bits < .max else { return false }
        let required = (bits + 7) / 8
        let arguments = [
            "\(actual)", "\(description.rows)", "\(description.columns)", "\(description.samplesPerPixel)",
            "\(description.bitsAllocated)", "\(description.numberOfFrames)", "\(required)",
        ]
        if actual < required {
            checks.append(.init(.error, tag, DICOMDiagnostic(.pixelDataTooShort, (arguments + ["\(required - actual)"]).map { .text($0) }),
                                reference: "PS3.5 8.1.1"))
            return false
        }
        let padded = required + required % 2
        if actual > padded {
            checks.append(.init(.warning, tag, DICOMDiagnostic(.pixelDataTooLong, (arguments + ["\(actual - required)"]).map { .text($0) }),
                                reference: "PS3.5 8.1.1"))
        } else if actual == required + 1, let last = try? element.loadData(range: required..<actual), let byte = last.first, byte != 0 {
            // One byte of padding to an even length: 00H (PS3.5 6.2, OB).
            checks.append(.init(.warning, tag, .init(.pixelDataPaddingByte, String(format: "%02X", byte)), reference: "PS3.5 6.2, 8.1.1"))
        }
        return true
    }

    // MARK: Photometric Interpretation (PS3.3 C.7.6.3.1.2)

    private static func photometric(_ description: DICOMPixelDescription, tag: String) -> [DICOMPixelDataCheck] {
        let compressedOnly: Set<DICOMPhotometricInterpretation> = [.ybrICT, .ybrRCT, .ybrPartial420, .xyb]
        guard compressedOnly.contains(description.photometricInterpretation) else { return [] }
        return [.init(.error, "(0028,0004)", .init(.photometricOfCompressedPixelData, description.photometricInterpretation.rawValue),
                      reference: "PS3.3 C.7.6.3.1.2")]
    }

    // MARK: Sample values (PS3.5 8.1.1, PS3.3 C.7.6.3)

    private static func values(
        _ dataSet: DataSet, _ scope: DICOMAttributeScope, _ description: DICOMPixelDescription, element: DataElement,
        planes: [DICOMOverlayPlane], maximumScannedBytes: Int
    ) -> [DICOMPixelDataCheck] {
        let length = element.bulkDataReference?.length ?? element.length
        guard length <= maximumScannedBytes else {
            return [.init(.notice, pixelDataTag, .init(.pixelValuesNotScanned, "\(length)", "\(maximumScannedBytes)"),
                          reference: "PS3.5 8.1.1")]
        }
        guard let pixels = try? DICOMNativePixelData(dataset: dataSet, description: description) else { return [] }

        let stored = description.storedBits
        let allocated = description.bitsAllocated
        let all: UInt64 = allocated >= 64 ? .max : (UInt64(1) << UInt64(allocated)) - 1
        let valueMask: UInt64 = description.bitsStored >= 64 ? .max : (UInt64(1) << UInt64(description.bitsStored)) - 1
        // The bits of a retired overlay are not unused (PS3.3 C.9.2).
        var overlayBits: UInt64 = 0
        for plane in planes {
            if case .pixelData(let bit) = plane.source, bit >= 0, bit < allocated { overlayBits |= UInt64(1) << UInt64(bit) }
        }
        let unused = all & ~(valueMask << UInt64(stored.lowerBound)) & ~overlayBits
        let above = stored.upperBound >= 63 ? 0 : unused & ~((UInt64(1) << UInt64(stored.upperBound + 1)) - 1)
        let signBit = UInt64(1) << UInt64(stored.upperBound)
        let isSigned = description.isSigned
        let shift = UInt64(stored.lowerBound)
        let valueSign = UInt64(1) << UInt64(description.bitsStored - 1)

        var outside = 0, total = 0
        var bitsSet: UInt64 = 0
        var smallest = Int64.max, largest = Int64.min
        for frame in 0..<description.numberOfFrames {
            guard let cells = try? pixels.cells(frame: frame) else { return [] }
            total += cells.count
            for cell in cells {
                let extra = cell & unused
                // A signed value may be extended through the bits above High Bit.
                if extra != 0, !(isSigned && cell & signBit != 0 && extra == above) {
                    outside += 1
                    bitsSet |= extra
                }
                let raw = (cell >> shift) & valueMask
                let value = isSigned && raw & valueSign != 0 ? Int64(bitPattern: raw | ~valueMask) : Int64(raw)
                if value < smallest { smallest = value }
                if value > largest { largest = value }
            }
        }

        var checks: [DICOMPixelDataCheck] = []
        if outside > 0 {
            let bits = (0..<allocated).reversed().filter { bitsSet >> UInt64($0) & 1 == 1 }.map(String.init).joined(separator: ", ")
            checks.append(.init(.warning, pixelDataTag, .init(
                .pixelUnusedBitsSet, "\(outside)", "\(total)", "\(description.bitsStored)", "\(stored.upperBound)", bits),
                reference: "PS3.5 8.1.1"))
        }
        // The values the module declares for the image, a single plane of samples.
        guard total > 0, description.samplesPerPixel == 1 else { return checks }
        let declaredSmallest = scope.integer("SmallestImagePixelValue"), declaredLargest = scope.integer("LargestImagePixelValue")
        if let declaredSmallest, let declaredLargest, declaredSmallest > declaredLargest {
            checks.append(.init(.error, "(0028,0106)", .init(.smallestAboveLargest, "\(declaredSmallest)", "\(declaredLargest)"),
                                reference: "PS3.3 C.7.6.3"))
        }
        if let declaredSmallest, Int64(declaredSmallest) != smallest {
            checks.append(.init(.warning, "(0028,0106)", .init(.smallestPixelValueMismatch, "\(declaredSmallest)", "\(smallest)"),
                                reference: "PS3.3 C.7.6.3"))
        }
        if let declaredLargest, Int64(declaredLargest) != largest {
            checks.append(.init(.warning, "(0028,0107)", .init(.largestPixelValueMismatch, "\(declaredLargest)", "\(largest)"),
                                reference: "PS3.3 C.7.6.3"))
        }
        return checks
    }

    // MARK: Pixel Padding Value (PS3.3 C.7.5.1.1.2)

    private static func padding(_ scope: DICOMAttributeScope, _ description: DICOMPixelDescription) -> [DICOMPixelDataCheck] {
        guard description.sampleFormat == .integer else { return [] }
        var checks: [DICOMPixelDataCheck] = []
        let reference = "PS3.3 C.7.5.1.1.2"
        let range = description.storedValueRange
        let value = scope.integer("PixelPaddingValue"), limit = scope.integer("PixelPaddingRangeLimit")
        for (name, tag, number) in [("Pixel Padding Value", "(0028,0120)", value), ("Pixel Padding Range Limit", "(0028,0121)", limit)] {
            guard let number, !range.contains(Int64(number)) else { continue }
            // Written unsigned (US) beside signed pixels: the same bits are a value of the image.
            let asSigned = description.isSigned && number > 0x7FFF && number <= 0xFFFF && range.contains(Int64(number) - 0x10000)
            checks.append(.init(asSigned ? .warning : .error, tag, .init(.pixelPaddingOutOfRange, name, "\(number)", "\(range.lowerBound)", "\(range.upperBound)"),
                                reference: reference))
        }
        if limit != nil, value == nil {
            checks.append(.init(.error, "(0028,0121)", .init(.pixelPaddingLimitAlone), reference: reference))
        }
        if value != nil, !description.photometricInterpretation.isMonochrome {
            checks.append(.init(.warning, "(0028,0120)", .init(.pixelPaddingNotMonochrome, description.photometricInterpretation.rawValue),
                                reference: reference))
        }
        return checks
    }

    // MARK: Overlay Planes (PS3.3 C.9.2)

    private static func overlay(_ plane: DICOMOverlayPlane, in dataSet: DataSet) -> [DICOMPixelDataCheck] {
        let group = String(format: "%04X", plane.group)
        let reference = "PS3.3 C.9.2"
        func tag(_ element: String) -> String { "(\(group),\(element))" }
        var checks: [DICOMPixelDataCheck] = plane.issues.map { issue in
            switch issue {
            case .missingSize:
                .init(.error, tag("0010"), .init(.overlayMissingSize, group), reference: reference)
            case .missingData:
                .init(.error, tag("3000"), .init(.overlayMissingData, group), reference: reference)
            case .dataTooShort(let expected, let bits):
                .init(.error, tag("3000"), .init(.overlayDataTooShort, group, "\(bits)", "\(expected)"), reference: reference)
            case .embeddedInPixelData(let bit):
                .init(.notice, tag("0102"), .init(.overlayEmbedded, group, "\(bit)"), reference: "PS3.3 C.9.2, PS3.5 8.1.2")
            case .pixelDataUnreadable(let reason):
                .init(.warning, tag("0102"), .init(.overlayPixelDataUnreadable, group, reason), reference: reference)
            case .bitWithinStoredBits(let bit):
                .init(.error, tag("0102"), .init(.overlayBitWithinStored, group, "\(bit)"), reference: reference)
            case .unknownType(let type):
                .init(.error, tag("0040"), .init(.overlayUnknownType, group, type), reference: reference)
            case .bitsAllocated(let bits):
                .init(.error, tag("0100"), .init(.overlayBitsAllocated, group, "\(bits)"), reference: reference)
            case .bitPosition(let bit):
                .init(.error, tag("0102"), .init(.overlayBitPosition, group, "\(bit)"), reference: reference)
            case .missingOrigin:
                .init(.error, tag("0050"), .init(.overlayMissingOrigin, group), reference: reference)
            }
        }
        // Overlay Data longer than its rows, columns and frames, padding to an even length apart.
        if plane.source == .overlayData, plane.rows > 0, plane.columns > 0,
           let element = dataSet.datasetElements.first(where: { $0.group.uppercased() == group && $0.element == "3000" }) {
            let actual = element.bulkDataReference?.length ?? element.length
            let required = (plane.rows * plane.columns * plane.frameCount + 7) / 8
            if actual > required + required % 2 {
                checks.append(.init(.warning, tag("3000"), .init(.overlayDataTooLong, group, "\(actual)", "\(required)"), reference: reference))
            }
        }
        return checks
    }
}

// MARK: - Lossless compression, verified (PS3.5 8.2, A.4)

extension DICOMPixelDataCheck {
    /// One frame encoded again in a reversible Transfer Syntax: the stream,
    /// and the Photometric Interpretation it is to be decoded with.
    private typealias Encoded = (data: Data, photometric: DICOMPhotometricInterpretation)

    /// The encoder of a reversible Transfer Syntax; nil for the others,
    /// lossy or without an encoder in DcmSwift.
    private static func losslessEncoder(
        _ transferSyntaxUID: String
    ) -> (@Sendable (Data, DICOMPixelDescription) throws -> Encoded)? {
        switch transferSyntaxUID {
        case DICOMRLECodec.transferSyntaxUID:
            return { (try DICOMRLECodec().encode($0, description: $1), $1.photometricInterpretation) }
        case DICOMDeflatedFrameCodec.transferSyntaxUID:
            return { (try DICOMDeflatedFrameCodec().encode($0), $1.photometricInterpretation) }
        case DICOMJPEGLosslessCodec.processFourteen, DICOMJPEGLosslessCodec.firstOrderPrediction:
            return { (try DICOMJPEGLosslessCodec().encode($0, description: $1), $1.photometricInterpretation) }
        case DICOMJPEGLSCodec.lossless:
            return { (try DICOMJPEGLSCodec().encode($0, description: $1), $1.photometricInterpretation) }
        case DICOMJPEG2000Codec.lossless:
            return { try DICOMJPEG2000Codec().encode($0, description: $1, quality: .lossless) }
        case DICOMJPEG2000Codec.htj2kLossless:
            return { try DICOMJPEG2000Codec().encodeHTJ2K($0, description: $1, mode: .lossless) }
        case DICOMJPEG2000Codec.htj2kLosslessRPCL:
            return { try DICOMJPEG2000Codec().encodeHTJ2K($0, description: $1, mode: .losslessRPCL) }
        case DICOMJPEGXLCodec.lossless:
            return { try DICOMJPEGXLCodec().encode($0, description: $1, mode: .lossless) }
        default:
            return nil
        }
    }

    /// Whether ``losslessRoundTrip(of:frames:)`` can verify the Pixel Data
    /// of a Transfer Syntax: its compression is reversible, and DcmSwift
    /// both decodes and encodes it.
    ///
    /// - Parameter transferSyntaxUID: the Transfer Syntax of the instance.
    public static func canVerifyLossless(_ transferSyntaxUID: String) -> Bool {
        losslessEncoder(transferSyntaxUID) != nil && DICOMCodecRegistry.decoder(for: transferSyntaxUID) != nil
    }

    /// Verifies that the compression of an image loses nothing: each frame
    /// is decoded, encoded again in the Transfer Syntax of the instance,
    /// decoded once more, and the two decoded frames are compared byte for
    /// byte. The data set is not changed.
    ///
    /// A difference is an error with the frame, the count of bytes that
    /// differ and the first of them. Frames that are identical are one
    /// notice. A Transfer Syntax that is lossy or cannot be encoded, and a
    /// frame that cannot be decoded or encoded, are a notice with the reason.
    ///
    /// - Parameters:
    ///   - dataSet: an image with encapsulated Pixel Data.
    ///   - frames: the frames to verify, from 0; all of them when nil.
    /// - Returns: the findings; nil when the data set has no encapsulated Pixel Data.
    public static func losslessRoundTrip(of dataSet: DataSet, frames: Range<Int>? = nil) -> [DICOMPixelDataCheck]? {
        guard DICOMAttributeScope(dataset: dataSet).element("PixelData") is DataSequence else { return nil }
        let reference = "PS3.5 8.2, A.4"
        func unverified(_ reason: String) -> [DICOMPixelDataCheck] {
            [.init(.notice, pixelDataTag, .init(.losslessNotVerified, reason), reference: reference)]
        }
        let uid = dataSet.transferSyntax?.tsUID ?? ""
        let name = DicomSpec.shared.nameForUID(withUID: uid)
        guard let encode = losslessEncoder(uid), let decoder = DICOMCodecRegistry.decoder(for: uid) else {
            return [.init(.notice, pixelDataTag, .init(.losslessNotVerifiable, name), reference: reference)]
        }
        var checks: [DICOMPixelDataCheck] = []
        var identical = 0
        do {
            let pixels = try DICOMEncapsulatedPixelData(dataset: dataSet)
            let all = 0..<pixels.description.numberOfFrames
            for frame in (frames ?? all).clamped(to: all) {
                let first = try pixels.decodedFrame(frame)
                let encoded = try encode(first.data, first.description)
                let second = try decoder.decode(
                    encoded.data, description: first.description.decodedFrame(photometricInterpretation: encoded.photometric))
                if first.data == second.data {
                    identical += 1
                    continue
                }
                let a = [UInt8](first.data), b = [UInt8](second.data)
                let shared = min(a.count, b.count)
                var differing = abs(a.count - b.count), firstAt = shared
                for at in (0..<shared).reversed() where a[at] != b[at] {
                    differing += 1
                    firstAt = at
                }
                checks.append(.init(.error, pixelDataTag, .init(
                    .losslessFrameDiffers, "\(frame + 1)", name, "\(differing)", "\(max(a.count, b.count))", "\(firstAt)"),
                    reference: reference))
            }
        } catch {
            checks += unverified(String(describing: error))
        }
        if identical > 0 {
            checks.append(.init(.notice, pixelDataTag, .init(.losslessFramesIdentical, "\(identical)", name), reference: reference))
        }
        return checks
    }
}
