import Foundation

/// A message of DcmSwift with what an application needs to translate it:
/// its template, among ``DICOMDiagnosticTemplate``, and its arguments.
/// ``description`` is the English message; ``formatted(_:)`` renders it
/// with the templates of another language.
///
/// Read failures (``DicomReadFailure``, ``DicomSkippedRange``), encoding checks
/// (``ValidationResult``), IOD findings (``DICOMIODFinding``), and checks of
/// the Pixel Data (``DICOMPixelDataCheck``) carry one.
public struct DICOMDiagnostic: Sendable, Equatable, CustomStringConvertible {
    /// An argument of a template: text shown as it is, such as a tag, a
    /// number or a UID, or another message, translated in turn.
    public enum Argument: Sendable, Equatable {
        case text(String)
        indirect case diagnostic(DICOMDiagnostic)
    }

    public let template: DICOMDiagnosticTemplate
    public let arguments: [Argument]

    public init(_ template: DICOMDiagnosticTemplate, _ arguments: [Argument] = []) {
        self.template = template
        self.arguments = arguments
    }

    /// A template with text arguments.
    public init(_ template: DICOMDiagnosticTemplate, _ arguments: String...) {
        self.init(template, arguments.map(Argument.text))
    }

    /// A message DcmSwift does not know, shown as it is.
    public static func verbatim(_ text: String) -> DICOMDiagnostic {
        DICOMDiagnostic(.verbatim, [.text(text)])
    }

    /// The diagnostic of an English message: the template it is, for a
    /// message without arguments, otherwise the message shown as it is.
    public static func parsing(_ message: String) -> DICOMDiagnostic {
        DICOMDiagnosticTemplate(rawValue: message).map { DICOMDiagnostic($0) } ?? .verbatim(message)
    }

    /// The English message.
    public var description: String { formatted { $0.rawValue } }

    /// The message with the templates `translate` gives, such as those of a
    /// string catalog. A template names its arguments `%1$@`, `%2$@`…; a
    /// translation may reorder them.
    public func formatted(_ translate: (DICOMDiagnosticTemplate) -> String) -> String {
        let values = arguments.map { argument -> String in
            switch argument {
            case .text(let text): text
            case .diagnostic(let diagnostic): diagnostic.formatted(translate)
            }
        }
        return Self.substitute(translate(template), values)
    }

    /// Replaces `%n$@` by the nth value, and `%@` by the next one.
    static func substitute(_ format: String, _ values: [String]) -> String {
        var result = ""
        var next = 0
        var index = format.startIndex
        while index < format.endIndex {
            let character = format[index]
            guard character == "%" else {
                result.append(character)
                index = format.index(after: index)
                continue
            }
            var cursor = format.index(after: index)
            var digits = ""
            while cursor < format.endIndex, format[cursor].isNumber {
                digits.append(format[cursor])
                cursor = format.index(after: cursor)
            }
            if !digits.isEmpty, cursor < format.endIndex, format[cursor] == "$" {
                cursor = format.index(after: cursor)
            } else {
                digits = ""
                cursor = format.index(after: index)
            }
            if cursor < format.endIndex, format[cursor] == "@" {
                let position = digits.isEmpty ? next : (Int(digits) ?? 1) - 1
                next = position + 1
                result += values.indices.contains(position) ? values[position] : ""
                index = format.index(after: cursor)
            } else if cursor < format.endIndex, format[cursor] == "%" {
                result.append("%")
                index = format.index(after: cursor)
            } else {
                result.append(character)
                index = format.index(after: index)
            }
        }
        return result
    }
}

/// The English templates of the messages of DcmSwift: the key of each in a
/// string catalog. Their arguments are `%1$@`, `%2$@`…
public enum DICOMDiagnosticTemplate: String, CaseIterable, Sendable {
    /// A message shown as it is, such as an error of the system.
    case verbatim = "%1$@"

    // MARK: Reading (DicomReadFailure)

    case noSuchFile = "No such file"
    case cannotOpenStream = "Cannot open stream, init failed"
    case cannotReadMagic = "Cannot read DICOM magic bytes (DICM)"
    case notDICOM = "Not a DICOM file, no DICM magic bytes found"
    case unsupportedTransferSyntax = "Unsupported Transfer Syntax %1$@"
    case cannotReadDeflated = "Cannot read deflated Data Set"
    case cannotParseInflated = "Cannot parse inflated Data Set"
    case datasetCorrupted = "Dataset is corrupted"
    case unreadableElement = "Unreadable data element at offset %1$@"
    case elementCountExceeded = "Fatal, maximum Data Element count exceeded (%1$@)"
    case truncatedHeader = "Fatal, truncated header for %1$@"
    case invalidExplicitVRHeader = "Fatal, invalid or truncated Explicit VR header for %1$@ at offset %2$@"
    case truncatedValueLength = "Fatal, truncated value length for %1$@ at offset %2$@"
    case negativeLength = "Fatal, invalid negative length for %1$@ at offset %2$@"
    case lengthExceedsMaximum = "Fatal, value length for %1$@ exceeds configured maximum (%2$@ > %3$@)"
    case lengthOverflows = "Fatal, cannot read length properly, decoded %1$@ length at offset(%2$@) overflows (%3$@)"
    case sequenceDepthExceeded = "Fatal, maximum Sequence nesting depth exceeded (%1$@)"
    case truncatedDelimiterLength = "Fatal, truncated %1$@ length"
    case delimiterLengthNotZero = "Fatal, %1$@ length must be zero (%2$@)"
    case expectedItemTag = "Fatal, expected Item tag in Sequence but found %1$@"
    case negativeItemLength = "Fatal, invalid negative Item length (%1$@)"
    case itemLengthExceedsMaximum = "Fatal, Item length exceeds configured maximum (%1$@ > %2$@)"
    case itemCountExceeded = "Fatal, maximum Sequence Item count exceeded (%1$@)"
    case truncatedUndefinedLengthItem = "Fatal, truncated undefined-length Item"
    case sequenceDelimiterBeforeItemDelimiter = "Fatal, Sequence Delimitation Item found before Item Delimitation Item"
    case unreadableElementInUndefinedLengthItem = "Fatal, cannot read Data Element in undefined-length Item"
    case itemLengthOverflowsStream = "Fatal, Item length overflows the remaining stream"
    case itemLengthExceedsSequence = "Fatal, Item length exceeds its enclosing Sequence"
    case unreadableElementInDefinedLengthItem = "Fatal, cannot read Data Element in defined-length Item"
    case elementCrossesItem = "Fatal, Data Element crosses the defined Item boundary"
    case sequenceLengthOverflowsStream = "Fatal, Sequence length overflows the remaining stream"
    case truncatedItemHeader = "Fatal, truncated Item header in defined-length Sequence"
    case sequenceLengthMismatch = "Fatal, Sequence content does not match its defined length"
    case missingSequenceDelimiter = "Fatal, missing Sequence Delimitation Item"
    case truncatedItemLength = "Fatal, truncated Item length in undefined-length Sequence"
    case invalidPixelDelimiter = "Fatal, invalid Pixel Data Sequence Delimitation Item"
    case unexpectedPixelTag = "Fatal, unexpected tag %1$@ in encapsulated Pixel Data"
    case fragmentCountExceeded = "Fatal, maximum Pixel Data fragment count exceeded (%1$@)"
    case undefinedFragmentLength = "Fatal, encapsulated Pixel Data items require defined lengths"
    case fragmentLengthOverflows = "Fatal, cannot read PixelSequence item length properly, decoded length at offset(%1$@) overflows (%2$@)"
    /// A ``DicomSkippedRange``: the reason, a message itself, then the bytes
    /// skipped, their first offset, the offset and the tag where reading resumed.
    case skippedBytes = "%1$@: %2$@ bytes skipped from offset %3$@, not interpreted; reading resumed at offset %4$@ with %5$@ (PS3.5 7.1)"

    // MARK: Encoding (ValidationResult)

    case noPreamble = "No prefix header was found"
    case implicitFileMeta = "File Meta Information is encoded in Implicit VR; it shall be Explicit VR Little Endian (PS3.10 7.1)"
    case privateTransferSyntax = "Transfer Syntax %1$@ is private (%2$@), not a DICOM Transfer Syntax (PS3.5 10)"
    case groupLengthMismatch = "File Meta Information Group Length is %1$@ but the group holds %2$@ bytes (PS3.10 7.1)"
    case duplicateElement = "Data Element %1$@ appears more than once (PS3.5 7.1)"
    case tagsNotAscending = "Data Element %1$@ follows %2$@: tags are not in ascending order (PS3.5 7.1)"
    case noPrivateCreator = "Private Data Element %1$@ has no Private Creator (%2$@) (PS3.5 7.8.1)"
    case oddLength = "Value Field length must be even (%1$@)"
    case unsupportedTransferSyntaxElement = "Transfer Syntax is not supported by this implementation [%1$@]"
    case unsupportedSOPClass = "SOP Class is not supported by this implementation [%1$@]"
    case fixedWidthLength = "Invalid VR length of %1$@ element [%2$@] (%3$@ is not a multiple of %4$@)"
    case invalidValue = "Value %1$@ of %2$@ is invalid for %3$@: %4$@"
    case undecodableText = "%1$@ cannot be decoded in its Specific Character Set"
    case uiPaddedWithSpace = "%1$@ is padded with a space; UI is padded with NUL (PS3.5 6.2)"
    case paddedWithNUL = "%1$@ is padded with NUL; %2$@ is padded with a space (PS3.5 6.2)"
    case retiredTag = "Tag %1$@ %2$@ is retired"
    case unknownTag = "Unknow tag, may be private"
    case vrMismatch = "Value Representation mismatch, %1$@ permits %2$@"
    case vmMismatch = "Value Multiplicity mismatch, %1$@ requires VM %2$@ but contains %3$@"
    case missingMetaElement = "Missing required File Meta Information element %1$@"
    case metaMismatch = "%1$@ does not match %2$@"
    case transferSyntaxMismatch = "TransferSyntaxUID does not match the Data Set transfer syntax"

    // MARK: Values (PS3.5 Table 6.2-1)

    case longerThanBytes = "longer than %1$@ bytes"
    case longerThanCharacters = "longer than %1$@ characters"
    case outsideDefaultRepertoire = "outside the Default Character Repertoire"
    case onlySpaces = "only spaces"
    case notAge = "not nnnD, nnnW, nnnM, or nnnY"
    case notCodeString = "not uppercase letters, digits, space, or underscore"
    case acrNemaDate = "ACR-NEMA YYYY.MM.DD format, not compliant"
    case notDate = "not a YYYYMMDD date"
    case notDecimal = "not a decimal number"
    case notDateTime = "not a YYYYMMDDHHMMSS.FFFFFF&ZZXX date and time"
    case notInteger = "not an integer between -2^31 and 2^31-1"
    case acrNemaTime = "HH:MM:SS format of ACR-NEMA, not compliant"
    case notTime = "not an HHMMSS.FFFFFF time"
    case notUID = "not digits in dot-separated components without leading zeros"
    case leadingSpace = "leading space"
    case notURI = "not a URI of the Default Character Repertoire"
    case controlOrBackslash = "control character or backslash"
    case controlCharacter = "control character other than TAB, LF, FF, CR, or ESC"
    case tooManyComponentGroups = "more than three component groups"
    case longComponentGroup = "a component group longer than 64 characters"
    case tooManyComponents = "more than five components"

    // MARK: IOD (DICOMIODFinding)

    case noSOPClass = "SOP Class UID is missing, so the IOD is unknown"
    case noIOD = "SOP Class %1$@ has no IOD in PS3.3 %2$@"
    case missing = "is missing (Type %1$@)"
    case missingByCondition = "is missing (Type %1$@, required by its condition)"
    case empty = "is empty (Type %1$@)"
    case notEnumerated = "has the value \"%1$@\", not one of the Enumerated Values %2$@"
    case missingFunctionalGroup = "is in neither the Shared nor every Per-Frame Functional Groups Sequence Item"
    case notDefinedTerm = "has the value \"%1$@\", not one of the Defined Terms %2$@"
    case codeNotInBaselineGroup = "has the code %1$@, not in the Baseline Context Group CID %2$@ \"%3$@\""
    case codeNotInDefinedGroup = "has the code %1$@, not in the Defined Context Group CID %2$@ \"%3$@\""
    case codeNotListedInDefinedGroup = "has the code %1$@, not listed in the extensible Defined Context Group CID %2$@ \"%3$@\""
    case notInIOD = "is in no module of the IOD; a Standard Extended SOP Class may add it"
    case notInSequenceItem = "is not an attribute of the Items of this Sequence in the IOD; a Standard Extended SOP Class may add it"
    case notEnumeratedForValue = "has the Value %1$@ \"%2$@\", not one of the Enumerated Values for that Value: %3$@"
    case notDefinedTermForValue = "has the Value %1$@ \"%2$@\", not one of the Defined Terms for that Value: %3$@"

    // MARK: Encapsulated documents (DICOMEncapsulatedDocumentCheck)

    case encapsulatedMIMEMissing = "MIME Type of Encapsulated Document is missing or empty; the IOD requires %1$@"
    case encapsulatedMIMEMismatch = "MIME Type of Encapsulated Document is %1$@, the IOD requires %2$@"
    case encapsulatedDocumentMissing = "Encapsulated Document is missing"
    case encapsulatedOddValue = "the Value of Encapsulated Document has an odd length, %1$@ bytes; OB is padded to an even length"
    case encapsulatedTruncated = "Encapsulated Document Length is %1$@ bytes, more than the %2$@ bytes of the Value: the document is truncated"
    case encapsulatedExtraBytes = "Encapsulated Document Length is %1$@ bytes, but the Value holds %2$@ more: only one byte of padding is allowed"
    case encapsulatedPaddingByte = "the padding byte is %1$@H, not 00H"
    case encapsulatedLengthAbsent = "Encapsulated Document Length is absent: the trailing 00H may be padding or the document's own last byte"
    case encapsulatedNotPDF = "the document does not start with %1$@: it is not a PDF"
    case encapsulatedNoPDFTrailer = "the document has no %1$@ in its last 1024 bytes: the PDF may be truncated"
    case encapsulatedNotCDA = "the document has no ClinicalDocument element: it is not an HL7 CDA document"
    case encapsulatedASCIISTL = "the document is an ASCII STL; the IOD holds binary STL only"
    case encapsulatedSTLSize = "the binary STL declares %1$@ triangles, %2$@ bytes, but holds %3$@"
    case encapsulatedSTLShort = "the document is shorter than the 84 bytes of a binary STL header"
    case encapsulatedNotText = "the document is not UTF-8 text, as %1$@ files are"

    // MARK: Pixel Data (DICOMPixelDataCheck, PS3.3 C.7.6.3, C.9.2; PS3.5 8.1.1)

    case pixelAttributeMissing = "%1$@ is missing: the Pixel Data is not checked against the Image Pixel description"
    case pixelAttributeInvalid = "%1$@ is not valid (%2$@): the Pixel Data is not checked against the Image Pixel description"
    case pixelDataNotChecked = "the Pixel Data is not checked: %1$@"
    case pixelDataTooShort = "Pixel Data holds %1$@ bytes; Rows %2$@, Columns %3$@, Samples per Pixel %4$@, Bits Allocated %5$@ and Number of Frames %6$@ require %7$@: %8$@ bytes are missing"
    case pixelDataTooLong = "Pixel Data holds %1$@ bytes; Rows %2$@, Columns %3$@, Samples per Pixel %4$@, Bits Allocated %5$@ and Number of Frames %6$@ require %7$@: %8$@ bytes follow the last frame"
    case pixelDataPaddingByte = "the byte that pads Pixel Data to an even length is %1$@H, not 00H"
    case photometricOfCompressedPixelData = "Photometric Interpretation %1$@ is used with compressed Pixel Data only; this Pixel Data is native"
    case pixelValuesNotScanned = "the sample values were not checked: Pixel Data holds %1$@ bytes, more than the %2$@ read for this check"
    case pixelUnusedBitsSet = "%1$@ of %2$@ samples have a value outside the %3$@ Bits Stored (High Bit %4$@): bit %5$@ set outside the stored bits"
    case smallestAboveLargest = "Smallest Image Pixel Value %1$@ is above Largest Image Pixel Value %2$@"
    case smallestPixelValueMismatch = "Smallest Image Pixel Value is %1$@; the smallest stored value is %2$@"
    case largestPixelValueMismatch = "Largest Image Pixel Value is %1$@; the largest stored value is %2$@"
    case pixelPaddingOutOfRange = "%1$@ %2$@ is outside the values Bits Stored and Pixel Representation allow (%3$@ to %4$@)"
    case pixelPaddingLimitAlone = "Pixel Padding Range Limit is present without Pixel Padding Value"
    case pixelPaddingNotMonochrome = "Pixel Padding Value is present, but Photometric Interpretation is %1$@: padding applies to MONOCHROME1 and MONOCHROME2 images"
    case overlayMissingSize = "Overlay %1$@: Overlay Rows or Overlay Columns is missing or zero"
    case overlayMissingData = "Overlay %1$@: neither Overlay Data nor a bit of the Pixel Data holds the plane"
    case overlayDataTooShort = "Overlay %1$@: Overlay Data holds %2$@ bits, fewer than the %3$@ of its rows, columns and frames"
    case overlayDataTooLong = "Overlay %1$@: Overlay Data holds %2$@ bytes; its rows, columns and frames require %3$@"
    case overlayEmbedded = "Overlay %1$@ is stored in bit %2$@ of the Pixel Data, a form retired from the Standard"
    case overlayPixelDataUnreadable = "Overlay %1$@ lies in a Pixel Data that cannot be read: %2$@"
    case overlayBitWithinStored = "Overlay %1$@: bit %2$@ of the Pixel Data is among the Bits Stored, part of the pixel values"
    case overlayUnknownType = "Overlay %1$@: Overlay Type \"%2$@\" is neither G nor R"
    case overlayBitsAllocated = "Overlay %1$@: Overlay Bits Allocated is %2$@, not 1, beside Overlay Data"
    case overlayBitPosition = "Overlay %1$@: Overlay Bit Position is %2$@, not 0, beside Overlay Data"
    case overlayMissingOrigin = "Overlay %1$@: Overlay Origin is missing or does not hold two values"

    case losslessNotVerifiable = "the compression is not verified: %1$@ is not a reversible Transfer Syntax that can be encoded again"
    case losslessNotVerified = "the compression is not verified: %1$@"
    case losslessFrameDiffers = "frame %1$@ is not the same once decoded, encoded again as %2$@ and decoded: %3$@ of %4$@ bytes differ, the first at byte %5$@"
    case losslessFramesIdentical = "%1$@ frames decoded, encoded again as %2$@ and decoded: every sample is the same"

    // MARK: Media Storage Directory (DicomDir, PS3.3 Annex F, PS3.10 8)

    case directoryNoDataSet = "DICOMDIR has no Data Set"
    case directoryWrongSOPClass = "DICOMDIR File Meta Information does not identify the Media Storage Directory SOP Class"
    case directoryNotExplicitVR = "DICOMDIR must use Explicit VR Little Endian"
    case directoryNoFileSetID = "DICOMDIR is missing the Type 2 FileSetID element"
    case directoryFileSetIDInvalid = "FileSetID violates the PS3.10 character or 16-character limit"
    case directoryDescriptorFileIDInvalid = "FileSetDescriptorFileID violates PS3.10"
    case directoryDescriptorCharacterSetAlone = "Descriptor character set requires FileSetDescriptorFileID"
    case directoryNoConsistencyFlag = "Directory Information Module is missing FileSetConsistencyFlag"
    case directoryConsistencyFlagNotZero = "FileSetConsistencyFlag must be 0000H"
    case directoryRecordMissingOffset = "Directory Record is missing required UL element %1$@"
    case directoryRecordNoInUseFlag = "Directory Record is missing RecordInUseFlag"
    case directoryRecordNotInUse = "RecordInUseFlag 0000H is retired and shall never be present"
    case directoryRecordNoType = "Directory Record is missing DirectoryRecordType"
    case directoryNoRootOffsets = "Directory Information Module is missing root Directory Record offsets"
    case directoryEmptyWithRootOffsets = "Empty Directory Record Sequence must have zero root offsets"
    case directoryZeroRootOffsets = "Non-empty Directory Record Sequence must have non-zero first and last root offsets"
    case directoryTooDeep = "Directory Record hierarchy exceeds the validation depth limit"
    case directoryOffsetNotAnItem = "Directory Record offset %1$@ does not point to an Item"
    case directoryRecordCycle = "Directory Record graph contains a cycle or duplicate reference at offset %1$@"
    case directoryRecordTypeRetired = "Directory Record Type %1$@ is retired"
    case directoryRecordTypeUnknown = "Unknown Directory Record Type %1$@"
    case directoryRecordTypeMisplaced = "Directory Record Type %1$@ is not permitted below %2$@"
    case directoryRecordTypeNotAtRoot = "Directory Record Type %1$@ is not permitted below the Root Directory Entity"
    case directoryPrivateRecordWithoutUID = "PRIVATE Directory Record requires PrivateRecordUID"
    case directoryLastRootMismatch = "Last root Directory Record offset does not match the root sibling chain"
    case directoryOrphans = "Directory Record Sequence contains unreachable or orphan Items"
    case directoryRecordOrphan = "Directory Record at offset %1$@ is not reachable from the Root Directory Entity"
    case directoryDescriptorOutside = "File-set Descriptor resolves outside the File-set"
    case directoryDescriptorMissing = "File-set Descriptor file does not exist"
    case directoryFileIDInvalid = "ReferencedFileID violates PS3.10"
    case directoryFileIDNotUnique = "ReferencedFileID is not unique within the File-set"
    case directoryFileIDOutside = "ReferencedFileID resolves outside the File-set"
    case directoryFileMissing = "Referenced file does not exist in the File-set"
    case directoryFileUnreadable = "Referenced file is not a readable DICOM Part 10 file"
    case directoryReferenceKeyMissing = "Referenced file record is missing %1$@"
    case directoryReferenceMismatch = "%1$@ does not match the referenced Part 10 file: the record holds %2$@, the file %3$@"
    case directoryRelatedGeneralRequired = "Referenced SOP Instance encodes RelatedGeneralSOPClassUID and requires ReferencedRelatedGeneralSOPClassUIDInFile"
    case directoryConditionalKeyRequired = "Referenced SOP Instance contains %1$@ and requires the Directory Record Type 1C key"
    case directoryKeyMismatch = "Directory Record key %1$@ does not match the referenced Part 10 file"
    case directorySRContentRequired = "Referenced SR root has HAS CONCEPT MOD children and requires Directory Record ContentSequence"
    case directoryKeyMissing = "Directory Record Type %1$@ is missing Type %2$@ key %3$@"
    case directoryKeyEmpty = "Directory Record Type %1$@ has an empty Type %2$@ key %3$@"
    case directoryPrivateUIDRequired = "Directory Record Type PRIVATE requires Type 1C key PrivateRecordUID"
    case directoryReferenceKeyRequired = "Directory Record references a SOP Instance and requires Type 1C key %1$@"
    case directoryCharacterSetRequired = "Directory Record Type %1$@ uses an extended character set in a key and requires Type 1C key SpecificCharacterSet"
    case directoryVerificationDateRequired = "SR DOCUMENT with VerificationFlag VERIFIED requires Type 1C key VerificationDateTime"
    case directoryIconOneItem = "Icon Image Sequence requires exactly one Item"
    case directoryIconKeyRequired = "Icon Image Item requires Type 1 key %1$@"
    case directoryIconPaletteRequired = "PALETTE COLOR Icon Image Item requires %1$@"
    case directoryReferencesOneItem = "%1$@ requires one or more Items"
    case directoryReferenceItemKeyRequired = "%1$@ SOP Instance Reference Item requires %2$@"
    case directoryCodeValueRequired = "%1$@ coded entry requires exactly one of CodeValue, LongCodeValue, or URNCodeValue"
    case directoryCodeMeaningRequired = "%1$@ coded entry requires CodeMeaning"
    case directoryCodingSchemeRequired = "%1$@ coded entry with CodeValue or LongCodeValue requires CodingSchemeDesignator"
    case directoryCodingSchemeVersionAlone = "%1$@ coded entry shall not contain CodingSchemeVersion without CodingSchemeDesignator"
    case directoryCodeContextRequired = "%1$@ coded entry with ContextIdentifier requires %2$@"
    case directoryCodeExtensionRequired = "%1$@ extended coded entry requires %2$@"
    case directoryHangingDefinitionRequired = "Hanging Protocol Definition Item requires Modality or AnatomicRegionSequence"
    case directoryHangingDefinitionEmpty = "Hanging Protocol Definition Item has an empty Type 1C key %1$@"
    case directoryHangingLateralityRequired = "Hanging Protocol Definition Item with AnatomicRegionSequence requires Type 2C key Laterality"
    case directoryScopeOneItem = "ScopeOfInventorySequence permits zero or one Item"
    case directoryScopeMechanismsEmpty = "Scope of Inventory Item has an empty Type 1C key ExtendedMatchingMechanisms"
    case directoryScopeKeyRequired = "Scope of Inventory Item using %1$@ requires %2$@"
    case directoryAndNotEmpty = "%1$@ and it shall not be empty"
    case directorySequenceExactlyOneItem = "%1$@ requires exactly 1 Item"
    case directorySequenceExactItems = "%1$@ requires exactly %2$@ Items"
    case directorySequenceAtLeastItems = "%1$@ requires at least %2$@ Items"
    case directoryIconPixelLength = "Icon Image PixelData length %1$@ does not match the expected %2$@ bytes"
    case directoryIconSamples = "Icon Image SamplesPerPixel shall be 1"
    case directoryIconPhotometric = "Icon Image PhotometricInterpretation shall be MONOCHROME1, MONOCHROME2, or PALETTE COLOR"
    case directoryIconRows = "Icon Image Rows shall be greater than zero"
    case directoryIconColumns = "Icon Image Columns shall be greater than zero"
    case directoryIconBitsAllocated = "Icon Image BitsAllocated shall be 1 or 8"
    case directoryIconBitsStored = "Icon Image BitsStored shall be 1 or 8"
    case directoryIconHighBit = "Icon Image HighBit shall equal BitsStored minus one"
    case directoryIconSigned = "Icon Image PixelRepresentation shall be unsigned (0)"
    case directoryIconPlanar = "Icon Image PlanarConfiguration shall not be present"
    case directoryIconAspect = "Icon Image PixelAspectRatio shall be 1\\1 when present"
    case directoryIconPaletteBits = "Icon Image PALETTE COLOR requires BitsAllocated of 8"

    /// Whether a value problem keeps a format of ACR-NEMA: a warning, not an error.
    public var isACRNEMAFormat: Bool { self == .acrNemaDate || self == .acrNemaTime }
}
