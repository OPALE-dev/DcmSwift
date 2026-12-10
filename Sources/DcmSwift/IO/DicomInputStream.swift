//
//  DicomInputStream.swift
//  DcmSwift
//
//  Created by Rafael Warnault, OPALE on 10/06/2021.
//  Copyright © 2021 OPALE. All rights reserved.
//

import Foundation

public class DicomInputStream: OffsetInputStream {
    private var dataset:DataSet!
    
    public var hasPreamble:Bool         = false
    public var vrMethod:VRMethod        = .Explicit
    public var byteOrder:ByteOrder      = .LittleEndian
    public var limits                   = DicomReadLimits()
    public var bulkDataLoadingPolicy    = DICOMBulkDataLoadingPolicy.eager
    /// The Transfer Syntax to read the data set with, in place of the one
    /// the File Meta Information declares or the one detected without it:
    /// for a file whose declaration is wrong (PS3.10 7.1). The File Meta
    /// Information is read as written, its Transfer Syntax UID included;
    /// the data set's ``DataSet/transferSyntax`` is the one used, and must
    /// be one whose data set DcmSwift reads (``TransferSyntax/capability``).
    public var imposedTransferSyntax: TransferSyntax?
    /// Whether ``readPartialDataset(headerOnly:withoutPixelData:enforceVR:)``
    /// goes on after a Data Element it cannot read: the next plausible
    /// element of the data set is looked for, reading resumes there, and the
    /// bytes in between are kept as a ``DicomSkippedRange`` in
    /// ``skippedRanges``. Nothing is repaired, and never silently.
    ///
    /// An element is plausible when its tag is above the last one read
    /// (PS3.5 7.1), its VR is one of PS3.5 6.2 in Explicit VR (in Implicit
    /// VR, its tag is in the data dictionary), its Value fits in
    /// the stream and is followed by the end of the stream or by another
    /// such element; one of undefined length starts with an Item. After a
    /// failure inside a Sequence, reading resumes only at the end of that
    /// Sequence: its defined length, a Sequence Delimitation Item, or the
    /// element found where an Item was expected. The search is bounded by
    /// ``DicomReadLimits/maximumResynchronizationLength``; the File Meta
    /// Information and a deflated data set are not resynchronized.
    public var resynchronizes           = false
    private var decodedElementCount     = 0
    private var decodedItemCount        = 0
    private var decodedFragmentCount    = 0
    private var sequenceDepth           = 0
    /// The next element is the first after the File Meta Information:
    /// files labelled Explicit VR but encoded Implicit VR are detected there.
    private var checksImplicitVR        = false
    /// Set when that detection switched the data set to Implicit VR.
    private var detectedImplicitVR      = false
    /// The File Meta Information: whether its first element was looked at,
    /// and whether it turned out to be Implicit VR (PS3.10 7.1 says Explicit
    /// VR Little Endian; some old GE writers did not follow it).
    private var checkedFileMetaVR       = false
    private var fileMetaIsImplicitVR    = false
    /// Set by `readPartialDataset`: keep what precedes an unreadable element.
    private var keepsPartialDataSet     = false
    /// For the first failure: where its element starts, when it is not a
    /// Sequence, and how deep in Sequences it was met.
    private var failureStart: Int?
    private var failureDepth            = 0

    /// The runs of bytes stepped over by the last read, in the order of the
    /// stream; see ``resynchronizes``.
    public private(set) var skippedRanges: [DicomSkippedRange] = []

    /// Why the last read stopped before the end of the stream, or nil when it
    /// did not. Only the first failure is kept: what follows it is not read.
    public private(set) var readFailure: DicomReadFailure?
    
    /**
     Init a DicomInputStream with a file path
     */
    public override init(filePath:String) {
        super.init(filePath: filePath)
        dataset = DataSet()
    }
    
    /**
    Init a DicomInputStream with a file URL
    */
    public override init(url:URL) {
        super.init(url: url)
        dataset = DataSet()
    }
    
    /**
    Init a DicomInputStream with a Data object
    */
    public override init(data:Data) {
        super.init(data: data)
        dataset = DataSet()
    }
    
    
    // MARK: -
    /**
     Reads a data set from the stream.
     
     - Parameters:
        - headerOnly: only read the header. Default is set to false
        - withoutPixelData: avoid reading the pixel data
        - enforceVR: reject invalid explicit Value Representation codes
     - Throws: StreamError.notDicomFile, StreamError.cannotReadStream
     - Returns: the `DataSet` read from the stream
     */
    public func readDataset(headerOnly:Bool = false, withoutPixelData:Bool = false, enforceVR:Bool = true) throws -> DataSet? {
        if stream == nil {
            throw StreamError.cannotOpenStream(message: "Cannot open stream, init failed")
        }
                
        self.open()
        defer { self.close() }
        readFailure = nil
        failureStart = nil
        failureDepth = 0
        skippedRanges = []
        checkedFileMetaVR = false
        fileMetaIsImplicitVR = false
        decodedElementCount = 0
        decodedItemCount = 0
        decodedFragmentCount = 0
        sequenceDepth = 0
        
        // try to read 128 00H + DCIM magic world
        let preambleData = read(length: 132)
        
        // A Part 10 file: any 128-byte preamble (PS3.10 7.1 leaves its content
        // to the application, e.g. a TIFF header), then "DICM".
        let isPart10 = preambleData.map { $0.count == 132 && $0.suffix(4).elementsEqual(Array("DICM".utf8)) } ?? false
        if !isPart10 {
            // print("no DCIM preamble found, try to read dataset anyway")
            hasPreamble = false
            
        } else {
            // try to read DCIM magic word
            guard let magicData = preambleData?.dropFirst(128) else {
                throw StreamError.cannotReadStream(message: "Cannot read DICOM magic bytes (DICM)")
            }
            
            guard let magicWord = String(bytes: magicData, encoding: .ascii),
                  magicWord == DicomConstants.dicomMagicWord else {
                throw StreamError.notDicomFile(message: "Not a DICOM file, no DICM magic bytes found")
            }
            
            hasPreamble = true
        }
        
        // enforce vr Method
        if hasPreamble {
            // we kill the 00000000 not-a-tag read earlier
            // tag = nil
            // we will parse the DICOM meta Info header as Explicit VR
            vrMethod = .Explicit
        } else {
            if let imposed = imposedTransferSyntax {
                dataset.transferSyntax = imposed
                vrMethod = imposed.vrMethod
                byteOrder = imposed.byteOrder
            } else if enforceVR == true {
                // A data set without File Meta Information: Implicit VR
                // Little Endian (the default, and old ACR-NEMA files) unless
                // the first element carries a VR code, and Big Endian when
                // its group reads that way (e.g. 00 08 for 0008).
                let head = [UInt8](preambleData?.prefix(6) ?? Data())
                let explicitVR = head.count == 6 && head[4...5].allSatisfy({ (0x41...0x5A).contains($0) })
                    && DicomSpec.vr(for: String(decoding: head[4...5], as: UTF8.self)) != nil
                if explicitVR {
                    let bigEndian = head[0] == 0 && head[1] != 0
                    byteOrder = bigEndian ? .BigEndian : .LittleEndian
                    dataset.transferSyntax = TransferSyntax(
                        bigEndian ? TransferSyntax.explicitVRBigEndian : TransferSyntax.explicitVRLittleEndian)
                    vrMethod = .Explicit
                } else {
                    dataset.transferSyntax = TransferSyntax(TransferSyntax.implicitVRLittleEndian)
                    vrMethod = .Implicit
                }
            }
            
            // reset stream and offset using backstream
            backstream.open()
            
            stream = backstream
            offset = 0
        }
                                
        // preambule processing is done
        dataset.hasPreamble = hasPreamble
        if hasPreamble, let preambleData, preambleData.prefix(128).contains(where: { $0 != 0 }) {
            dataset.preamble = preambleData.prefix(128)
        }
        dataset.vrMethod = vrMethod
        dataset.byteOrder = byteOrder
        var fileMetaEndOffset: Int? = nil
        var shouldInflateDataSet = false
        // The highest tag read in the data set, to resume reading above it.
        var lastTag: UInt32 = 0
    
        // read elements to fill the dataset
        while(stream.hasBytesAvailable && offset < total && !dataset.isCorrupted) {
            // Fewer bytes than a tag: trailing padding, ignored.
            if total - offset < 4 { break }
            let elementStart = offset
            var order = byteOrder
            checksImplicitVR = hasPreamble && vrMethod == .Explicit && !shouldInflateDataSet
                && fileMetaEndOffset == offset && imposedTransferSyntax == nil
            
            // The group length excludes the 12-byte (0002,0000) element itself.
            // Until it is known, the first Part 10 element is always Little Endian.
            if hasPreamble && (fileMetaEndOffset == nil || offset < fileMetaEndOffset!) {
                order = .LittleEndian
            }
            let canResynchronize = resynchronizes && keepsPartialDataSet && !shouldInflateDataSet
                && (hasPreamble
                    ? dataset.transferSyntax != nil && (fileMetaEndOffset == nil || elementStart >= fileMetaEndOffset!)
                    : true)
            let validationsBefore = dataset.internalValidations.count
            
            let readElement = readDataElement(dataset: dataset, parent: nil, vrMethod: vrMethod, order: order)
            checksImplicitVR = false
            if detectedImplicitVR {
                detectedImplicitVR = false
                vrMethod = .Implicit
                dataset.vrMethod = .Implicit
            }
            if let newElement = readElement {
                // header only option
                if headerOnly && newElement.tag.group != DicomConstants.metaInformationGroup {
                    break
                }
                
                // without pixel data option
                if !headerOnly && withoutPixelData && newElement.tagCode() == "7fe00010" {
                    break
                }
                
                // grab the file Meta Information Group Length
                // theorically used to determine the end of the Meta Info Header
                // but we rely on 0002 group to really check this for now
                if newElement.name == "FileMetaInformationGroupLength" {
                    if let length = newElement.value as? UInt32 {
                        dataset.fileMetaInformationGroupLength = Int(length)
                        fileMetaEndOffset = newElement.endOffset + Int(length)
                    }
                }
                
                // determine file transfer syntax (used later to read the actual dataset part of the DICOM attributes)
                if newElement.name == "TransferSyntaxUID" {
                    vrMethod  = .Explicit
                    byteOrder = .LittleEndian
                    
                    guard let syntax = imposedTransferSyntax
                            ?? (newElement.value as? String).flatMap({ TransferSyntax($0) }),
                          syntax.capability.canReadDataset else {
                        let uid = (newElement.value as? String) ?? ""
                        throw StreamError.unsupportedTransferSyntax(uid: uid)
                    }
                    let uid = syntax.tsUID
                    dataset.transferSyntax = syntax
                    vrMethod = syntax.vrMethod
                    byteOrder = syntax.byteOrder
                    shouldInflateDataSet = TransferSyntax.deflatesDataSet(uid)
                    
                    // update the dataset properties
                    dataset.vrMethod = vrMethod
                    dataset.byteOrder = byteOrder
                }
                                                            
                // A Sequence that stopped inside one of its Items keeps the
                // Items read before, as the rest of a partial data set does.
                if dataset.isCorrupted, keepsPartialDataSet, newElement is DataSequence {
                    dataset.add(element: newElement)
                }
                if dataset.isCorrupted, canResynchronize, newElement.group != DicomConstants.metaInformationGroup,
                   resumeReading(after: newElement, startingAt: elementStart, above: lastTag, validationsBefore: validationsBefore) {
                    if newElement is DataSequence { lastTag = max(lastTag, Self.number(of: newElement.tag)) }
                    continue
                }

                // append element to sub-datasets, if everything is OK
                if !dataset.isCorrupted {
                    dataset.add(element: newElement)
                    if newElement.group != DicomConstants.metaInformationGroup {
                        lastTag = max(lastTag, Self.number(of: newElement.tag))
                    }

                    if shouldInflateDataSet,
                       let fileMetaEndOffset,
                       offset == fileMetaEndOffset {
                        guard let compressed = read(length: readableBytes) else {
                            throw StreamError.cannotReadStream(message: "Cannot read deflated Data Set")
                        }
                        let inflated = try DICOMDeflate.decompress(
                            compressed,
                            maximumOutputLength: limits.maximumInflatedDataSetLength
                        )
                        let inflatedStream = DicomInputStream(data: inflated)
                        inflatedStream.limits = limits
                        guard let inflatedDataSet = try inflatedStream.readDataset(enforceVR: false) else {
                            throw StreamError.cannotReadStream(message: "Cannot parse inflated Data Set")
                        }
                        for inflatedElement in inflatedDataSet.datasetElements {
                            dataset.add(element: inflatedElement)
                        }
                        break
                    }
                    
                } else {
                    throw StreamError.datasetIsCorrupted(message: "Dataset is corrupted")
                }
            } else if offset <= elementStart {
                // Nothing could be read: stop instead of retrying forever.
                let diagnostic = DICOMDiagnostic(.unreadableElement, "\(elementStart)")
                if canResynchronize, !dataset.isCorrupted,
                   resumeReading(after: nil, startingAt: elementStart, above: lastTag, validationsBefore: validationsBefore) {
                    continue
                }
                recordFailure(DicomReadFailure(offset: elementStart, tag: nil, diagnostic: diagnostic))
                throw StreamError.datasetIsCorrupted(message: diagnostic.description)
            }
        }

        if dataset.isCorrupted {
            throw StreamError.datasetIsCorrupted(message: "Dataset is corrupted")
        }
        
        dataset.sortElements()
        // Read to its end, but not whole: bytes were stepped over.
        if !skippedRanges.isEmpty { dataset.isCorrupted = true }
        
        return dataset
    }


    /**
     Reads a data set from the stream as far as it can be read.

     Where ``readDataset(headerOnly:withoutPixelData:enforceVR:)`` throws, this
     method keeps the elements read before the failure, as pydicom does with a
     truncated file: the File Meta Information and the data set elements that
     precede the unreadable one, and a Sequence with the Items it holds before
     the failure. What follows the failure is not read, and the data set is
     marked ``DataSet/isCorrupted``.

     With ``resynchronizes`` set, reading resumes at the next plausible Data
     Element: the bytes stepped over are in ``skippedRanges`` and in
     ``DataSet/skippedRanges``, the data set is still marked corrupted, and
     the failure returned is nil unless reading stopped for good further on.

     - Parameters:
        - headerOnly: only read the header. Default is set to false
        - withoutPixelData: avoid reading the pixel data
        - enforceVR: reject invalid explicit Value Representation codes
     - Returns: the data set read, possibly empty, and why reading stopped
       early, or nil when the whole stream was read.
     */
    public func readPartialDataset(
        headerOnly:Bool = false,
        withoutPixelData:Bool = false,
        enforceVR:Bool = true
    ) -> (dataSet: DataSet, failure: DicomReadFailure?) {
        keepsPartialDataSet = true
        defer { keepsPartialDataSet = false }
        do {
            if let dataSet = try readDataset(headerOnly: headerOnly, withoutPixelData: withoutPixelData, enforceVR: enforceVR) {
                return (dataSet, nil)
            }
        } catch {
            if readFailure == nil {
                recordFailure(DicomReadFailure(offset: offset, tag: nil, diagnostic: Self.diagnostic(for: error)))
            }
        }
        dataset.isCorrupted = true
        dataset.sortElements()
        return (dataset, readFailure)
    }


    private func recordFailure(_ failure: DicomReadFailure) {
        if readFailure == nil { readFailure = failure }
    }


    // MARK: - Resynchronization

    private static func number(of tag: DataTag) -> UInt32 {
        UInt32(tag.code, radix: 16) ?? 0
    }

    /// Failures of a limit of ``DicomReadLimits``: reading does not go on.
    private static let limitTemplates: Set<DICOMDiagnosticTemplate> = [
        .elementCountExceeded, .lengthExceedsMaximum, .sequenceDepthExceeded, .itemLengthExceedsMaximum,
        .itemCountExceeded, .fragmentCountExceeded,
    ]

    /// After a failure at the top level of the data set, looks for the next
    /// plausible element, moves the stream to it and records the bytes
    /// stepped over.
    ///
    /// - Parameters:
    ///   - element: what the reader returned: the Sequence kept with the
    ///     Items read before the failure, the element that failed, or nil.
    ///   - elementStart: where that element starts.
    ///   - lastTag: the highest tag read before it in the data set.
    ///   - validationsBefore: the count of results of the data set before
    ///     the element was read: its fatal result is replaced by the finding.
    /// - Returns: whether reading resumes; if not, nothing has changed.
    private func resumeReading(
        after element: DataElement?,
        startingAt elementStart: Int,
        above lastTag: UInt32,
        validationsBefore: Int
    ) -> Bool {
        guard skippedRanges.count < limits.maximumResynchronizationCount else { return false }
        let failure = readFailure
            ?? DicomReadFailure(offset: elementStart, tag: nil, diagnostic: DICOMDiagnostic(.unreadableElement, "\(elementStart)"))
        guard !Self.limitTemplates.contains(failure.diagnostic.template) else { return false }

        var skipStart = elementStart
        var searchStart = elementStart + 1
        var lowerBound = lastTag
        var sequenceEnd: Int?
        var afterSequence = false
        if let sequence = element as? DataSequence {
            // Inside a Sequence: what was read of it is kept, and reading
            // resumes only where the Sequence ends.
            afterSequence = true
            let expectedItem = failure.diagnostic.template == .expectedItemTag
            skipStart = failureStart ?? (expectedItem ? failure.offset - 8 : failure.offset)
            skipStart = min(max(skipStart, sequence.dataOffset), total)
            searchStart = expectedItem && failureDepth == 1 ? skipStart : skipStart + 1
            lowerBound = max(lastTag, Self.number(of: sequence.tag))
            if sequence.length >= 0, sequence.dataOffset + sequence.length <= total {
                sequenceEnd = sequence.dataOffset + sequence.length
            }
            if expectedItem, failureDepth == 1 { sequenceEnd = skipStart }
        }

        guard let found = nextPlausibleElement(
            from: searchStart, above: lowerBound, afterSequence: afterSequence, sequenceEnd: sequenceEnd),
              reposition(to: found.offset) else { return false }

        let skipped = DicomSkippedRange(
            range: min(skipStart, found.offset)..<found.offset,
            tag: failure.tag,
            resumeTag: String(format: "%08x", found.tag),
            reason: failure.diagnostic
        )
        skippedRanges.append(skipped)
        dataset.skippedRanges.append(skipped)
        // The fatal result of the element becomes the finding of the range.
        if dataset.internalValidations.count > validationsBefore {
            dataset.internalValidations.removeSubrange(validationsBefore...)
        }
        dataset.internalValidations.append(ValidationResult(skipped, diagnostic: skipped.diagnostic, severity: .Error))
        Logger.warning(skipped.description)
        readFailure = nil
        failureStart = nil
        failureDepth = 0
        dataset.isCorrupted = false
        return true
    }

    /// The first offset from `start`, within the search limit, where a
    /// plausible element of the data set begins, and its tag.
    private func nextPlausibleElement(
        from start: Int,
        above lowerBound: UInt32,
        afterSequence: Bool,
        sequenceEnd: Int?
    ) -> (offset: Int, tag: UInt32)? {
        guard start >= 0, total - start >= 8 else { return nil }
        let window = Swift.min(limits.maximumResynchronizationLength, total - start)
        // The bytes searched, with those before them that may hold a
        // Sequence Delimitation Item and those after that end a header.
        let bufferStart = Swift.max(0, start - 8)
        guard window > 0,
              let data = bytes(at: bufferStart, length: Swift.min(start - bufferStart + window + 12, total - bufferStart))
        else { return nil }
        let buffer = [UInt8](data)
        let bigEndian = byteOrder == .BigEndian
        let explicit = vrMethod == .Explicit

        func fetch(_ position: Int, _ count: Int) -> ArraySlice<UInt8>? {
            guard position >= 0, count <= total - position else { return nil }
            let local = position - bufferStart
            if local >= 0, local + count <= buffer.count {
                return buffer[local..<local + count]
            }
            return bytes(at: position, length: count).map { [UInt8]($0)[...] }
        }
        func u16(_ b: ArraySlice<UInt8>, _ at: Int) -> UInt32 {
            let i = b.startIndex + at
            return bigEndian ? UInt32(b[i]) << 8 | UInt32(b[i + 1]) : UInt32(b[i + 1]) << 8 | UInt32(b[i])
        }
        func u32(_ b: ArraySlice<UInt8>, _ at: Int) -> UInt32 {
            bigEndian ? u16(b, at) << 16 | u16(b, at + 2) : u16(b, at + 2) << 16 | u16(b, at)
        }

        /// The tag of a plausible element header at `position`, and where
        /// its Value ends (nil for an undefined length).
        func header(at position: Int, above bound: UInt32, resuming: Bool = true) -> (tag: UInt32, valueStart: Int, valueEnd: Int?)? {
            guard let b = fetch(position, 8) else { return nil }
            let group = u16(b, 0), number = u16(b, 2)
            let tag = group << 16 | number
            guard tag > bound, group > 0x0002, group < 0xFFFE else { return nil }
            let isPrivate = group % 2 == 1
            let isPixelData = tag == 0x7FE0_0010
            // A private tag is a group length, a Private Creator or an
            // element of a reserved block (PS3.5 7.8.1).
            if isPrivate { guard number == 0 || (0x0010...0x00FF).contains(number) || number >= 0x1000 else { return nil } }
            var valueStart = position + 8
            let length: UInt32
            let mayBeUndefined: Bool
            if explicit {
                let first = b[b.startIndex + 4], second = b[b.startIndex + 5]
                guard (0x41...0x5A).contains(first), (0x41...0x5A).contains(second),
                      let vr = DicomSpec.vr(for: String(decoding: [first, second], as: UTF8.self)) else { return nil }
                switch vr {
                case .OB, .OD, .OF, .OL, .OV, .OW, .SQ, .SV, .UC, .UN, .UR, .UT, .UV:
                    guard b[b.startIndex + 6] == 0, b[b.startIndex + 7] == 0, let l = fetch(position + 8, 4) else { return nil }
                    length = u32(l, 0)
                    valueStart = position + 12
                    mayBeUndefined = vr == .SQ || vr == .UN || (isPixelData && (vr == .OB || vr == .OW))
                default:
                    length = u16(b, 6)
                    mayBeUndefined = false
                }
                if number == 0 { guard vr == .UL, length == 4 else { return nil } }
            } else {
                // Implicit VR has no VR to check: reading resumes at a tag
                // of the data dictionary only; a private one may follow it.
                let known = DicomSpec.shared.vrsForTag(withCode: String(format: "%08x", tag))
                guard !known.isEmpty || number == 0 || (isPrivate && !resuming) else { return nil }
                length = u32(b, 4)
                mayBeUndefined = known.contains(.SQ) || isPixelData || (known.isEmpty && isPrivate && number != 0)
                if number == 0 { guard length == 4 else { return nil } }
            }
            if length == UInt32.max {
                guard mayBeUndefined else { return nil }
                return (tag, valueStart, nil)
            }
            guard Int(length) <= total - valueStart else { return nil }
            return (tag, valueStart, valueStart + Int(length))
        }

        func isTag(_ b: ArraySlice<UInt8>, _ element: UInt32) -> Bool {
            u16(b, 0) == 0xFFFE && u16(b, 2) == element
        }

        for position in start..<start + window {
            if afterSequence {
                // Only where the Sequence ends: at its defined length, or
                // after a Sequence Delimitation Item.
                var ends = position == sequenceEnd
                if !ends, position >= 8, let b = fetch(position - 8, 8) {
                    ends = isTag(b, 0xE0DD) && u32(b, 4) == 0
                }
                guard ends else { continue }
            }
            guard let candidate = header(at: position, above: lowerBound) else { continue }
            if let valueEnd = candidate.valueEnd {
                // Followed by the end of the stream, or its padding, or by
                // another plausible element.
                if total - valueEnd >= 8, header(at: valueEnd, above: candidate.tag, resuming: false) == nil { continue }
            } else {
                // An undefined length starts with an Item, or ends at once.
                guard let b = fetch(candidate.valueStart, 4), isTag(b, 0xE000) || isTag(b, 0xE0DD) else { continue }
            }
            return (position, candidate.tag)
        }
        return nil
    }


    private static func diagnostic(for error: Error) -> DICOMDiagnostic {
        switch error {
        case StreamError.notDicomFile(let message),
             StreamError.cannotOpenStream(let message),
             StreamError.cannotReadStream(let message),
             StreamError.cannotWriteStream(let message),
             StreamError.datasetIsCorrupted(let message):
            return .parsing(message)
        case StreamError.unsupportedTransferSyntax(let uid):
            return DICOMDiagnostic(.unsupportedTransferSyntax, uid)
        default:
            return .verbatim(error.localizedDescription)
        }
    }
    


    
    // MARK: -
    /**
     Tries to reads a `DataTag` with a given byte order
     
     - Parameter order: the byte order to read the stream to
     - Returns: the `DataTag` read from the stream, or `nil` on failure
     */
    private func readDataTag(order:ByteOrder = .LittleEndian) -> DataTag? {
        return DataTag(withStream: self, byteOrder:order)
    }
    
    /**
     Tries to reads a Value Representation
     
     If the data element has an explicit VR, the stream can read the VR. If the VR is implicit, it
     means the stream does not contains the VR, but we can catch the VR with the data element tag, that's
     why the data element is provided in the parameters
     
     - Parameters:
        - element: the data element to get the tag (and thus the vr)
        - vrMethod: is the VR explicit (written in the data) or implicit (not written in the data) ?
     - Returns: the value representation of the element, or nil
     */
    private func readVR(element:DataElement, vrMethod:VRMethod = .Explicit, prefetched:Data? = nil) -> VR.VR? {
        var vr:VR.VR? = nil
        
        if vrMethod == .Explicit {
            guard let data = prefetched ?? self.read(length: 2) else {
                return nil
            }

            guard let explicitVR = DicomSpec.vr(for: data.toString()) else {
                return nil
            }
            vr = explicitVR
        }
        else {
            // PS3.5 7.8.1 assigns LO to Private Creator Data Elements even
            // though their tags are not part of the public data dictionary.
            vr = element.tag.isPrivateCreator
                ? .LO
                : DicomSpec.shared.vrForTag(withCode: element.tagCode())
            let candidates = DicomSpec.shared.vrsForTag(withCode: element.tagCode())
            if candidates.count > 1 {
                if candidates.contains(.OW), !candidates.contains(.SS) {
                    // Pixel Data and other OB/OW data are OW in Implicit VR
                    // (PS3.5 A.1).
                    vr = .OW
                } else {
                    // US or SS (or OW) follows Pixel Representation (0028,0103).
                    let signed = element.dataset?.allElements.last(where: { $0.tagCode() == "00280103" })
                        .flatMap { $0.data.count >= 2 ? $0.data.toUInt16(byteOrder: $0.byteOrder) : nil } == 1
                    vr = signed ? .SS : .US
                }
            }
        }
        
        if element.element == "0000" {
            vr = .UL
        }
        
        if vr == nil {
            vr = .UN
        }
        
        if     vr == .SQ ||
               vr == .OB ||
               vr == .OD ||
               vr == .OL ||
               vr == .OV ||
               vr == .OW ||
               vr == .OF ||
               vr == .SQ ||
               vr == .SV ||
               vr == .UC ||
               vr == .UT ||
               vr == .UN ||
               vr == .UR ||
               vr == .UV {
            // Long-form Explicit VR headers contain two reserved zero bytes.
            if vrMethod == .Explicit {
                guard read(length: 2) == Data([0x00, 0x00]) else { return nil }
            }
        }
        
        return vr!
    }
    
    /**
     Reads the length of a data element
     
     - Parameters:
        - vrMethod: is the VR explicit (written in the data) or implicit (not written in the data) ?
        - vr: the VR of the data element the length belongs to
        - order: the byte order of the length bytes
     - Returns: the length of a data element
     */
    private func readLength(
        vrMethod:VRMethod = .Explicit,
        vr:VR.VR,
        order:ByteOrder = .LittleEndian
    ) -> Int? {
        let usesLongLength = vr == .SQ || vr == .OB || vr == .OD || vr == .OF ||
            vr == .OL || vr == .OV || vr == .OW || vr == .SV || vr == .UC ||
            vr == .UN || vr == .UR || vr == .UT || vr == .UV

        if vrMethod == .Explicit {
            if usesLongLength {
                guard let bytes = read(length: 4) else { return nil }
                let value = bytes.toUInt32(byteOrder: order)
                return value == UInt32.max ? -1 : Int(value)
            } else {
                guard let bytes = read(length: 2) else { return nil }
                return Int(bytes.toUInt16(byteOrder: order))
            }
        } else {
            guard let bytes = read(length: 4) else { return nil }
            let value = bytes.toUInt32(byteOrder: order)
            return value == UInt32.max ? -1 : Int(value)
        }
    }
    

    /**
     Tries to read a value of a `DataElement`.
     
     - Parameter length: the length of the value
     - Returns: The value as `Data`
     */
    private func readValue(length:Int) -> Data? {
        if length > 0 && (offset + length <= total) {
            return read(length: length)
        }
        
        return nil
    }

    private func read32BitLength(byteOrder: ByteOrder) -> Int? {
        guard let bytes = read(length: 4) else { return nil }
        let value = bytes.toUInt32(byteOrder: byteOrder)
        return value == UInt32.max ? -1 : Int(value)
    }
    
    
    
    private func readError(forLength length:Int, element: DataElement, diagnostic: DICOMDiagnostic) -> DataElement {
        let v = ValidationResult(element, diagnostic: diagnostic, severity: .Fatal)
                
        dataset.internalValidations.append(v)
        dataset.isCorrupted = true
        if readFailure == nil {
            failureStart = element is DataSequence ? nil : element.startOffset
            failureDepth = sequenceDepth
        }
        recordFailure(DicomReadFailure(offset: offset, tag: element.tag.code, diagnostic: diagnostic))
        
        Logger.error(diagnostic.description)
        
        return element
    }
    
    
    /**
     Tries to read a data element from the stream
     
     - Parameters:
        - dataset:
        - parent:
        - vrMethod:
        - order:
        - inTag:
     - Returns: the data element read on success, or nil on failure
     */
    private func readDataElement(
        dataset:DataSet?                    = nil,
        parent:DataElement?                 = nil,
        vrMethod:VRMethod    = .Explicit,
        order:ByteOrder      = .LittleEndian,
        inTag:DataTag?                      = nil
    ) -> DataElement? {
        // A tag given was read already: the element starts at it.
        let startOffset = inTag == nil ? offset : offset - 4
        
        // we try to read the tag only if no `inTag` given
        guard let tag = inTag ?? readDataTag(order: order) else {
            Logger.error("Cannot read tag at offset at \(offset)")
            return nil
        }
                
        // ignore delimitation items
        if tag.code == "fffee0dd" {
            return nil
        }
        else if tag.code == "fffee00d" {
            return nil
        }
                                
        var element = DataElement(withTag:tag, dataset: dataset, parent: parent)
        element.characterSet = (parent as? DataItem)?.effectiveCharacterSet ?? dataset?.characterSet
        decodedElementCount += 1
        if decodedElementCount > limits.maximumElementCount {
            return readError(
                forLength: 0,
                element: element,
                diagnostic: DICOMDiagnostic(.elementCountExceeded, "\(limits.maximumElementCount)")
            )
        }
        
        element.startOffset     = startOffset
        
        // enforce Explicit for group 0002 (Meta Info Header)
        element.vrMethod        = element.group == "0002" ? (fileMetaIsImplicitVR ? .Implicit : .Explicit) : vrMethod
        
        // enforce Little Endian for group 0002 (Meta Info Header)
        element.byteOrder       = element.group == "0002" ? .LittleEndian : order
        element.vrOffset        = offset
        
        // Some writers label Implicit VR data sets as Explicit VR: when the
        // first element after the File Meta Information has no VR code, its
        // bytes start a 32-bit length (pydicom and DCMTK read such files the
        // same way).
        var prefetchedVR: Data?
        var headerRead = false
        let checksFileMeta = element.group == "0002" && hasPreamble && !checkedFileMetaVR
        if checksFileMeta { checkedFileMetaVR = true }
        if checksFileMeta || (checksImplicitVR && element.group != "0002" && element.vrMethod == .Explicit) {
            guard let vrBytes = read(length: 2) else {
                return readError(forLength: 0, element: element, diagnostic: DICOMDiagnostic(.truncatedHeader, "\(tag)"))
            }
            if vrBytes.allSatisfy({ (0x41...0x5A).contains($0) }), DicomSpec.vr(for: vrBytes.toString()) != nil {
                prefetchedVR = vrBytes
            } else {
                guard let rest = read(length: 2) else {
                    return readError(forLength: 0, element: element, diagnostic: DICOMDiagnostic(.truncatedHeader, "\(tag)"))
                }
                let bytes = [UInt8](vrBytes + rest)
                let length = UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24
                if checksFileMeta {
                    Logger.warning("The File Meta Information is encoded in Implicit VR (PS3.10 7.1); reading it as such")
                    fileMetaIsImplicitVR = true
                    dataset?.fileMetaInformationIsImplicitVR = true
                } else {
                    Logger.warning("The data set is labelled Explicit VR but encoded in Implicit VR; reading it as Implicit VR")
                    detectedImplicitVR = true
                    self.vrMethod = .Implicit
                }
                element.vrMethod = .Implicit
                element.vr = readVR(element: element, vrMethod: .Implicit) ?? .UN
                element.lengthOffset = offset - 4
                element.length = length == 0xFFFF_FFFF ? -1 : Int(length)
                headerRead = true
            }
        }

        if !headerRead {
            guard let vr = readVR(element:element, vrMethod: element.vrMethod, prefetched: prefetchedVR) else {
                let message = DICOMDiagnostic(.invalidExplicitVRHeader, "\(tag)", "\(element.vrOffset)")
                return readError(forLength: 0, element: element, diagnostic: message)
            }
            element.vr              = vr
            element.lengthOffset    = offset
            guard let decodedLength = readLength(vrMethod: element.vrMethod, vr: element.vr, order: element.byteOrder) else {
                let message = DICOMDiagnostic(.truncatedValueLength, "\(tag)", "\(offset)")
                return readError(forLength: 0, element: element, diagnostic: message)
            }
            element.length          = decodedLength
        }
        element.dataOffset      = offset
        // Implicit VR carries no VR: a Private Data Element whose Private
        // Creator is known takes the VR of the private dictionary instead of
        // UN (PS3.5 7.8). A Sequence of undefined length is read as one anyway
        // (PS3.5 6.2.2); one of defined length is tried once its value is
        // read, and stays UN if its bytes are not Items.
        var isPrivateSequence = false
        if element.vrMethod == .Implicit, element.vr == .UN, tag.isPrivateDataElement, element.length > 0,
           let creator = privateCreator(for: element, parent: parent, dataset: dataset),
           let definition = DICOMPrivateDictionary.shared.entry(creator: creator, group: tag.group, element: tag.element),
           definition.vr != .UN {
            if definition.vr == .SQ { isPrivateSequence = true } else { element.vr = definition.vr }
        }
        // Encapsulated Pixel Data is OB (PS3.5 A.4), whatever Implicit VR
        // suggested.
        if element.tagCode() == "7fe00010", element.length == -1, element.vr == .OW, element.vrMethod == .Implicit {
            element.vr = .OB
        }
        // The GE private syntax: Pixel Data alone is Big Endian. Its cells are
        // swapped when wider than a byte; 8-bit samples are stored in order
        // (as GDCM reads them), not as swapped 16-bit words.
        if parent == nil, element.group == "7fe0", element.element == "0010", element.length > 0,
           dataset?.transferSyntax?.tsUID == TransferSyntax.privateGEImplicitVRBigEndianPixelData,
           let bits = dataset?.datasetElements.last(where: { $0.tagCode() == "00280100" }),
           bits.data.count >= 2, bits.data.toUInt16(byteOrder: bits.byteOrder) > 8 {
            element.byteOrder = .BigEndian
        }
        
        
        // check for invalid length
        if element.length < -1 {
            let message = DICOMDiagnostic(.negativeLength, "\(tag)", "\(element.lengthOffset)")
            return readError(forLength: element.length, element: element, diagnostic: message)
        }
        if element.length > limits.maximumElementValueLength {
            let message = DICOMDiagnostic(.lengthExceedsMaximum, "\(tag)", "\(element.length)", "\(limits.maximumElementValueLength)")
            return readError(forLength: element.length, element: element, diagnostic: message)
        }
        if element.length > readableBytes {
            let message = DICOMDiagnostic(.lengthOverflows, "\(tag)", "\(offset-4)", "\(element.length)")
            return readError(forLength: element.length, element: element, diagnostic: message)
        }
        
        // read value data
        // if OB/OW but not in prefix header
        if tag.group != "0002" && (element.vr == .OW || element.vr == .OB) {
            if element.name == "PixelData" && element.length == -1 {
                guard let sequence = readPixelSequence(tag: tag, byteOrder: order) else {
                    Logger.error("Cannot read Pixel Sequence \(tag) at \(offset)")
                    return nil
                }
                
                sequence.parent         = element
                sequence.vr             = element.vr
                sequence.startOffset    = element.startOffset
                sequence.dataOffset     = element.dataOffset
                sequence.lengthOffset   = element.lengthOffset
                sequence.vrOffset       = element.vrOffset
                element                 = sequence

            } else if element.length == 0 {
                element.data = Data()
            } else {
                guard readValue(for: element) else { return nil }
            }
        }
        else if element.vr == .SQ || (element.vr == .UN && element.length == -1) {
            // An UN element of undefined length (or an unknown one in Implicit
            // VR) holds a Sequence in Implicit VR Little Endian (PS3.5 6.2.2).
            let isUnknownSequence = element.vr == .UN
            let savedVRMethod = self.vrMethod
            if isUnknownSequence { self.vrMethod = .Implicit }
            let read = readDataSequence(
                tag: element.tag,
                length: Int(element.length),
                byteOrder: isUnknownSequence ? .LittleEndian : order,
                parent: parent
            )
            self.vrMethod = savedVRMethod
            guard let sequence = read else {
                Logger.error("Cannot read Sequence \(tag) at \(self.offset)")
                return nil
            }
                        
            sequence.parent         = element
            sequence.vr             = .SQ
            sequence.vrMethod       = isUnknownSequence ? .Implicit : element.vrMethod
            sequence.startOffset    = element.startOffset
            sequence.dataOffset     = element.dataOffset
            sequence.lengthOffset   = element.lengthOffset
            sequence.vrOffset       = element.vrOffset
            sequence.length         = element.length
            element                 = sequence
        }
        else if element.length == 0 {
            element.data = Data()
        }
        else {
            guard readValue(for: element) else { return nil }
            if isPrivateSequence, let sequence = privateSequence(inValueOf: element, parent: parent) {
                sequence.parent         = element
                sequence.vr             = .SQ
                sequence.vrMethod       = .Implicit
                sequence.startOffset    = element.startOffset
                sequence.dataOffset     = element.dataOffset
                sequence.lengthOffset   = element.lengthOffset
                sequence.vrOffset       = element.vrOffset
                sequence.length         = element.length
                element                 = sequence
            }
        }
        
        element.endOffset = offset

        if element.tag.isPrivateDataElement {
            element.privateCreator = privateCreator(for: element, parent: parent, dataset: dataset)
        }
        if element.name == "SpecificCharacterSet", let item = parent as? DataItem {
            item.characterSet = DICOMCharacterSet(specificCharacterSet: element.data.toString())
        }
        
        //print("element \(element)")
                        
        return element
    }

    /// The Sequence a private element of defined length holds, when the
    /// private dictionary says it is one: its value, already read, is parsed
    /// again as Items in Implicit VR Little Endian, at its offsets in the
    /// file. nil unless every byte of the value is an Item read without a
    /// fault: the element then stays as it was read.
    private func privateSequence(inValueOf element: DataElement, parent: DataElement?) -> DataSequence? {
        guard let value = element.data, value.count == element.length, value.count >= 8,
              value.prefix(4).elementsEqual([0xFE, 0xFF, 0x00, 0xE0]) else { return nil }
        let nested = DicomInputStream(data: value)
        nested.limits = limits
        nested.vrMethod = .Implicit
        nested.byteOrder = .LittleEndian
        nested.dataset = DataSet()
        nested.sequenceDepth = sequenceDepth
        nested.open()
        defer { nested.close() }
        // The offsets of what it reads are those of the file.
        nested.offset = element.dataOffset
        nested.total = element.dataOffset + value.count
        guard let sequence = nested.readDataSequence(tag: element.tag, length: value.count, byteOrder: .LittleEndian, parent: parent),
              nested.readableBytes == 0, nested.dataset.internalValidations.isEmpty, !nested.dataset.isCorrupted,
              !sequence.items.isEmpty else { return nil }
        return sequence
    }

    private func readValue(for element:DataElement) -> Bool {
        if case .lazy(let minimumLength) = bulkDataLoadingPolicy,
           minimumLength >= 0,
           element.length >= minimumLength,
           isBulkDataVR(element.vr),
           let sourceURL {
            element.deferData(to: DICOMBulkDataReference(
                url: sourceURL,
                offset: offset,
                length: element.length
            ))
            return skip(length: element.length)
        }

        guard let value = readValue(length: element.length) else { return false }
        element.data = value
        return true
    }

    private func isBulkDataVR(_ vr:VR.VR) -> Bool {
        switch vr {
        case .OB, .OD, .OF, .OL, .OV, .OW, .UN: return true
        default: return false
        }
    }

    private func privateCreator(
        for element: DataElement,
        parent: DataElement?,
        dataset: DataSet?
    ) -> String? {
        guard let creatorElement = element.tag.privateCreatorElement else { return nil }
        let siblings: [DataElement]
        if let item = parent as? DataItem {
            siblings = item.elements
        } else {
            siblings = dataset?.allElements ?? []
        }

        guard let reservation = siblings.last(where: {
            $0.group.lowercased() == element.group.lowercased() &&
            $0.element.lowercased() == creatorElement
        }), reservation.tag.isPrivateCreator, let data = reservation.data else {
            return nil
        }

        return DICOMCharacterSet.defaultRepertoire.decode(data)?
            .trimmingCharacters(in: CharacterSet(charactersIn: " \0"))
    }
    
    
    
    /**
     Tries to read a sequence (SQ) from the stream
     
     - Remark: why provide the length when the parent data element has it ? same for the tag, same for the byte order
     
     - Parameters:
        - tag: the tag of the sequence
        - length: length of the sequence
        - byteOrder: byte order of the sequence
        - parent: the data element containing the sequence
     - Returns: the data sequence read
     */
    private func readDataSequence(
        tag:DataTag,
        length:Int,
        byteOrder:ByteOrder,
        parent: DataElement? = nil
    ) -> DataSequence? {
        let sequence:DataSequence = DataSequence(withTag:tag, parent: parent)
        guard sequenceDepth < limits.maximumSequenceDepth else {
            let message = DICOMDiagnostic(.sequenceDepthExceeded, "\(limits.maximumSequenceDepth)")
            return readError(forLength: length, element: sequence, diagnostic: message) as? DataSequence
        }
        sequenceDepth += 1
        defer { sequenceDepth -= 1 }

        func fail(_ message: DICOMDiagnostic, length: Int = 0) -> Bool {
            _ = readError(forLength: length, element: sequence, diagnostic: message)
            return false
        }

        func consumeDelimiter(_ name: String) -> Bool {
            guard let delimiterLength = read32BitLength(byteOrder: byteOrder) else {
                return fail(DICOMDiagnostic(.truncatedDelimiterLength, name))
            }
            guard delimiterLength == 0 else {
                return fail(DICOMDiagnostic(.delimiterLengthNotZero, name, "\(delimiterLength)"), length: delimiterLength)
            }
            return true
        }

        func readItem(_ itemTag: DataTag, itemLength: Int, enclosingEnd: Int?) -> Bool {
            guard itemTag.code == "fffee000" else {
                return fail(DICOMDiagnostic(.expectedItemTag, "\(itemTag)"))
            }
            guard itemLength >= -1 else {
                return fail(DICOMDiagnostic(.negativeItemLength, "\(itemLength)"), length: itemLength)
            }
            guard itemLength == -1 || itemLength <= limits.maximumElementValueLength else {
                return fail(DICOMDiagnostic(.itemLengthExceedsMaximum, "\(itemLength)", "\(limits.maximumElementValueLength)"), length: itemLength)
            }

            decodedItemCount += 1
            guard decodedItemCount <= limits.maximumItemCount else {
                return fail(DICOMDiagnostic(.itemCountExceeded, "\(limits.maximumItemCount)"), length: itemLength)
            }

            let item = DataItem(withTag: itemTag, parent: sequence)
            item.characterSet = (sequence.parent as? DataItem)?.effectiveCharacterSet
                ?? self.dataset.characterSet
            item.length = itemLength
            item.startOffset = offset - 8
            item.dataOffset = offset
            item.vrMethod = .Implicit
            sequence.items.append(item)

            if itemLength == -1 {
                while true {
                    guard let tagData = read(length: 4) else {
                        return fail(DICOMDiagnostic(.truncatedUndefinedLengthItem))
                    }
                    let nestedTag = DataTag(withData: tagData, byteOrder: byteOrder)
                    if nestedTag.code == "fffee00d" {
                        guard consumeDelimiter("Item Delimitation Item") else { return false }
                        break
                    }
                    if nestedTag.code == "fffee0dd" {
                        return fail(DICOMDiagnostic(.sequenceDelimiterBeforeItemDelimiter))
                    }
                    guard let element = readDataElement(
                        dataset: self.dataset,
                        parent: item,
                        vrMethod: vrMethod,
                        order: byteOrder,
                        inTag: nestedTag
                    ) else {
                        return fail(DICOMDiagnostic(.unreadableElementInUndefinedLengthItem))
                    }
                    if self.dataset.isCorrupted {
                        // What was read of a nested Sequence is kept; the
                        // element that failed is not, and nothing after it.
                        if element is DataSequence { item.elements.append(element) }
                        return false
                    }
                    item.elements.append(element)
                }
            } else {
                guard itemLength <= readableBytes else {
                    return fail(DICOMDiagnostic(.itemLengthOverflowsStream), length: itemLength)
                }
                let itemEnd = offset + itemLength
                if let enclosingEnd, itemEnd > enclosingEnd {
                    return fail(DICOMDiagnostic(.itemLengthExceedsSequence), length: itemLength)
                }
                while offset < itemEnd {
                    let previousOffset = offset
                    guard let element = readDataElement(
                        dataset: self.dataset,
                        parent: item,
                        vrMethod: vrMethod,
                        order: byteOrder
                    ) else {
                        return fail(DICOMDiagnostic(.unreadableElementInDefinedLengthItem))
                    }
                    if self.dataset.isCorrupted {
                        if element is DataSequence { item.elements.append(element) }
                        return false
                    }
                    guard offset > previousOffset, offset <= itemEnd else {
                        return fail(DICOMDiagnostic(.elementCrossesItem))
                    }
                    item.elements.append(element)
                }
            }

            item.endOffset = offset
            return true
        }

        if length >= 0 {
            guard length <= readableBytes else {
                return readError(forLength: length, element: sequence, diagnostic: DICOMDiagnostic(.sequenceLengthOverflowsStream)) as? DataSequence
            }
            let sequenceEnd = offset + length
            while offset < sequenceEnd {
                guard sequenceEnd - offset >= 8,
                      let itemTagData = read(length: 4),
                      let itemLength = read32BitLength(byteOrder: byteOrder) else {
                    _ = fail(DICOMDiagnostic(.truncatedItemHeader))
                    return sequence
                }
                let itemTag = DataTag(withData: itemTagData, byteOrder: byteOrder)
                guard readItem(itemTag, itemLength: itemLength, enclosingEnd: sequenceEnd) else { return sequence }
            }
            if offset != sequenceEnd {
                _ = fail(DICOMDiagnostic(.sequenceLengthMismatch))
            }
        } else if length == -1 {
            sequence.vrMethod = .Implicit
            while true {
                guard let itemTagData = read(length: 4) else {
                    _ = fail(DICOMDiagnostic(.missingSequenceDelimiter))
                    return sequence
                }
                let itemTag = DataTag(withData: itemTagData, byteOrder: byteOrder)
                if itemTag.code == "fffee0dd" {
                    guard consumeDelimiter("Sequence Delimitation Item") else { return sequence }
                    break
                }
                guard let itemLength = read32BitLength(byteOrder: byteOrder) else {
                    _ = fail(DICOMDiagnostic(.truncatedItemLength))
                    return sequence
                }
                guard readItem(itemTag, itemLength: itemLength, enclosingEnd: nil) else { return sequence }
            }
        }
        
        sequence.endOffset = offset
                
        return sequence
    }
    
    
    // Unused by now..
    /// Returns nil
    private func readItem(
        length:Int,
        byteOrder:ByteOrder,
        parent: DataElement? = nil
    ) -> DataItem? {
        return nil
    }
    
    
    /**
     Tries to read a pixel sequence from a stream.
     
     - Remark: why provide the tag, knowing the pixel data always have the same tag, which is (fffee,0dd)
     
     - Parameters:
        - tag: the tag of the pixel sequence
        - byteOrder: how to read the pixel data
     - Returns: the pixel sequence read
     */
    private func readPixelSequence(tag:DataTag, byteOrder:ByteOrder) -> PixelSequence? {
        let pixelSequence = PixelSequence(withTag: tag)
        
        // read item tag
        guard let firstItemTagData = read(length: 4) else { return nil }
        var itemTag = DataTag(withData: firstItemTagData, byteOrder: byteOrder)
        var isOffsetTable = true

        while true {
            if itemTag.code == "fffee0dd" {
                guard let delimiterLength = read32BitLength(byteOrder: byteOrder),
                      delimiterLength == 0 else {
                    let message = DICOMDiagnostic(.invalidPixelDelimiter)
                    return readError(forLength: 0, element: pixelSequence, diagnostic: message) as? PixelSequence
                }
                break
            }
            guard itemTag.code == "fffee000" else {
                let message = DICOMDiagnostic(.unexpectedPixelTag, "\(itemTag)")
                return readError(forLength: 0, element: pixelSequence, diagnostic: message) as? PixelSequence
            }
            if !isOffsetTable {
                decodedFragmentCount += 1
                if decodedFragmentCount > limits.maximumPixelFragmentCount {
                    let message = DICOMDiagnostic(.fragmentCountExceeded, "\(limits.maximumPixelFragmentCount)")
                    return readError(forLength: 0, element: pixelSequence, diagnostic: message) as? PixelSequence
                }
            }
            // create item
            let item            = DataItem(withTag: itemTag)
            item.startOffset    = offset - 4
            item.vrMethod       = .Explicit
            
            // read item length
            guard let itemLength = read32BitLength(byteOrder: byteOrder) else { return nil }
            if itemLength < 0 {
                let message = DICOMDiagnostic(.undefinedFragmentLength)
                return readError(forLength: itemLength, element: pixelSequence, diagnostic: message) as? PixelSequence
            }

            item.dataOffset = offset
                                    
            // check for invalid lengths
            if itemLength > readableBytes {
                let message = DICOMDiagnostic(.fragmentLengthOverflows, "\(offset-4)", "\(itemLength)")
                return readError(forLength: itemLength, element: pixelSequence, diagnostic: message) as? PixelSequence
            }
            
            item.length = itemLength
            
            if itemLength > 0 {
                guard readValue(for: item) else { return nil }
            }
            item.endOffset = offset
            
            pixelSequence.items.append(item)
            isOffsetTable = false
            
            // read next again
            guard let nextItemTagData = read(length: 4) else { return nil }
            itemTag = DataTag(withData: nextItemTagData, byteOrder: byteOrder)
        }
        
        return pixelSequence
    }
}
