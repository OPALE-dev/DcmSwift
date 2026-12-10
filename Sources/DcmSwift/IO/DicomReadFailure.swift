import Foundation

/// Where and why reading a data set stopped before the end of its stream.
///
/// Returned by ``DicomInputStream/readPartialDataset(headerOnly:withoutPixelData:enforceVR:)``
/// and kept by a ``DicomFile`` read with ``DicomFile/init(tolerantlyReadingPath:transferSyntax:bulkDataLoadingPolicy:resynchronizing:)``.
public struct DicomReadFailure: Error, Sendable, Equatable, CustomStringConvertible {
    /// The byte offset, from the start of the stream, at which the reader
    /// stopped: the bytes before it were consumed, those after it were not read.
    public let offset: Int
    /// The tag of the element being read, as eight lowercase hexadecimal
    /// digits, or nil when no tag could be read.
    public let tag: String?
    /// What could not be read, in English.
    public let message: String
    /// What could not be read, to translate.
    public let diagnostic: DICOMDiagnostic

    /// Creates a read failure.
    ///
    /// - Parameters:
    ///   - offset: the byte offset at which the reader stopped.
    ///   - tag: the tag of the element being read, as eight hexadecimal digits.
    ///   - message: what could not be read.
    public init(offset: Int, tag: String?, message: String) {
        self.init(offset: offset, tag: tag, diagnostic: .parsing(message))
    }

    /// Creates a read failure from its diagnostic.
    public init(offset: Int, tag: String?, diagnostic: DICOMDiagnostic) {
        self.offset = offset
        self.tag = tag?.lowercased()
        self.diagnostic = diagnostic
        self.message = diagnostic.description
    }

    public var description: String {
        "\(message) (reading stopped at offset \(offset))"
    }
}

/// A run of bytes the reader could not interpret and stepped over to resume
/// reading at the next plausible Data Element, when
/// ``DicomInputStream/resynchronizes`` is set (PS3.5 7.1).
///
/// Nothing is repaired: the bytes of the range are in no Data Element of the
/// data set, and what follows is read from ``resumeOffset`` as it is encoded.
public struct DicomSkippedRange: Sendable, Equatable, CustomStringConvertible {
    /// The bytes not interpreted, as offsets from the start of the stream:
    /// from the Data Element that could not be read up to the one where
    /// reading resumed. Empty when reading resumed where it stopped, such
    /// as after a Sequence that lacks its Sequence Delimitation Item.
    public let range: Range<Int>
    /// The tag of the element that could not be read, as eight lowercase
    /// hexadecimal digits, or nil when no tag could be read.
    public let tag: String?
    /// The tag of the element where reading resumed, as eight lowercase
    /// hexadecimal digits.
    public let resumeTag: String
    /// Why the element could not be read.
    public let reason: DICOMDiagnostic

    /// Creates a skipped range.
    ///
    /// - Parameters:
    ///   - range: the offsets of the bytes not interpreted.
    ///   - tag: the tag of the element that could not be read.
    ///   - resumeTag: the tag of the element where reading resumed.
    ///   - reason: why the element could not be read.
    public init(range: Range<Int>, tag: String?, resumeTag: String, reason: DICOMDiagnostic) {
        self.range = range
        self.tag = tag?.lowercased()
        self.resumeTag = resumeTag.lowercased()
        self.reason = reason
    }

    /// The offset of the element where reading resumed.
    public var resumeOffset: Int { range.upperBound }

    /// The finding to show and translate: the reason, the bytes skipped and
    /// where reading resumed.
    public var diagnostic: DICOMDiagnostic {
        let resumed = "(\(resumeTag.prefix(4)),\(resumeTag.suffix(4)))"
        return DICOMDiagnostic(.skippedBytes, [
            .diagnostic(reason), .text("\(range.count)"), .text("\(range.lowerBound)"),
            .text("\(range.upperBound)"), .text(resumed),
        ])
    }

    public var description: String { diagnostic.description }
}
