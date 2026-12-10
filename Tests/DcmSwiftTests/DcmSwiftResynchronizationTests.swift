import XCTest
@testable import DcmSwift

/// Reading on after a Data Element that cannot be read (PS3.5 7.1): the next
/// plausible element is found, reading resumes there, and the bytes stepped
/// over are reported, never repaired. The files are built here, one fault
/// each: what is read after the fault is what was written there.
final class DcmSwiftResynchronizationTests: XCTestCase {
    typealias Writer = DcmSwiftFuzzTests.Writer

    private func part10(_ writer: Writer, _ syntax: String = TransferSyntax.explicitVRLittleEndian) -> [UInt8] {
        DcmSwiftFuzzTests.part10(transferSyntax: syntax, dataSet: writer.bytes)
    }

    private func read(_ bytes: [UInt8], limits: DicomReadLimits = DicomReadLimits()) -> (DataSet, DicomReadFailure?, DicomInputStream) {
        let stream = DicomInputStream(data: Data(bytes))
        stream.resynchronizes = true
        stream.limits = limits
        let (dataSet, failure) = stream.readPartialDataset()
        return (dataSet, failure, stream)
    }

    /// The bytes of the data set after a first element, and the offset in
    /// the Part 10 file of what is written next.
    private func offset(in file: [UInt8], ofDataSetByte position: Int, dataSet: [UInt8]) -> Int {
        file.count - dataSet.count + position
    }

    // MARK: Elements of the data set

    func testAnUnknownVRIsSteppedOverAndTheNextElementsAreRead() throws {
        var writer = Writer()
        writer.text(0x0008, 0x0016, "UI", "1.2.840.10008.5.1.4.1.1.7")
        let faultStart = writer.bytes.count
        writer.text(0x0010, 0x0010, "ZZ", "Doe^Jane")
        let resume = writer.bytes.count
        writer.text(0x0010, 0x0020, "LO", "ID-0001")
        writer.text(0x0020, 0x000D, "UI", "1.2.3")
        let bytes = part10(writer)

        // Without the option, reading stops there, as before.
        let stopped = DicomInputStream(data: Data(bytes)).readPartialDataset()
        XCTAssertEqual(stopped.failure?.tag, "00100010")
        XCTAssertNil(stopped.dataSet.string(forTag: "PatientID"))
        XCTAssertTrue(stopped.dataSet.skippedRanges.isEmpty)

        let (dataSet, failure, stream) = read(bytes)
        XCTAssertNil(failure)
        XCTAssertNil(stream.readFailure)
        XCTAssertTrue(dataSet.isCorrupted, "a data set with bytes stepped over is not whole")
        XCTAssertNil(dataSet.element(forTagName: "PatientName"), "the element that cannot be read is not made up")
        XCTAssertEqual(dataSet.string(forTag: "PatientID"), "ID-0001")
        XCTAssertEqual(dataSet.string(forTag: "StudyInstanceUID"), "1.2.3")

        let skipped = try XCTUnwrap(dataSet.skippedRanges.first)
        XCTAssertEqual(dataSet.skippedRanges.count, 1)
        XCTAssertEqual(stream.skippedRanges, dataSet.skippedRanges)
        let start = offset(in: bytes, ofDataSetByte: faultStart, dataSet: writer.bytes)
        let end = offset(in: bytes, ofDataSetByte: resume, dataSet: writer.bytes)
        XCTAssertEqual(skipped.range, start..<end)
        XCTAssertEqual(skipped.resumeOffset, end)
        XCTAssertEqual(skipped.tag, "00100010")
        XCTAssertEqual(skipped.resumeTag, "00100020")
        XCTAssertEqual(skipped.reason.template, .invalidExplicitVRHeader)
        XCTAssertEqual(skipped.diagnostic.template, .skippedBytes)
        XCTAssertEqual(
            skipped.description,
            "Fatal, invalid or truncated Explicit VR header for (0010,0010) at offset \(start + 4): "
                + "\(end - start) bytes skipped from offset \(start), not interpreted; "
                + "reading resumed at offset \(end) with (0010,0020) (PS3.5 7.1)")

        // The finding replaces the fatal result of the element.
        let results = dataSet.internalValidations
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.severity, .Error)
        XCTAssertEqual(results.first?.diagnostic, skipped.diagnostic)
        XCTAssertEqual(results.first?.object as? DicomSkippedRange, skipped)
        // The element after the range is where the range ends.
        XCTAssertEqual(dataSet.element(forTagName: "PatientID")?.startOffset, end)
    }

    func testALengthBeyondTheFileIsSteppedOver() throws {
        var writer = Writer()
        writer.text(0x0008, 0x0016, "UI", "1.2.840.10008.5.1.4.1.1.7")
        let faultStart = writer.bytes.count
        writer.header(0x0010, 0x0010, "PN", 400)
        writer.bytes += Array("Doe^Jane".utf8)
        let resume = writer.bytes.count
        writer.text(0x0010, 0x0020, "LO", "ID-0001")
        writer.us(0x0028, 0x0010, [4])
        let bytes = part10(writer)

        let (dataSet, failure, _) = read(bytes)
        XCTAssertNil(failure)
        XCTAssertEqual(dataSet.string(forTag: "PatientID"), "ID-0001")
        XCTAssertEqual(dataSet.element(forTagName: "Rows")?.value as? UInt16, 4)
        let skipped = try XCTUnwrap(dataSet.skippedRanges.first)
        XCTAssertEqual(skipped.range.lowerBound, offset(in: bytes, ofDataSetByte: faultStart, dataSet: writer.bytes))
        XCTAssertEqual(skipped.range.upperBound, offset(in: bytes, ofDataSetByte: resume, dataSet: writer.bytes))
        XCTAssertEqual(skipped.reason.template, .lengthOverflows)
    }

    /// A length too short leaves bytes of the Value where a tag is expected:
    /// the element with the wrong length is read as encoded, and reading
    /// resumes after the bytes that are no element.
    func testALengthTooShortResumesAtTheNextElement() throws {
        var writer = Writer()
        writer.text(0x0008, 0x0016, "UI", "1.2.840.10008.5.1.4.1.1.7")
        writer.header(0x0010, 0x0010, "PN", 4)
        writer.bytes += Array("Doe^Jane^Mary^".utf8)
        let resume = writer.bytes.count
        writer.text(0x0010, 0x0020, "LO", "ID-0001")
        let bytes = part10(writer)

        let (dataSet, failure, _) = read(bytes)
        XCTAssertNil(failure)
        XCTAssertEqual(dataSet.string(forTag: "PatientName"), "Doe^")
        XCTAssertEqual(dataSet.string(forTag: "PatientID"), "ID-0001")
        let skipped = try XCTUnwrap(dataSet.skippedRanges.first)
        XCTAssertEqual(skipped.range.count, 10)
        XCTAssertEqual(skipped.range.upperBound, offset(in: bytes, ofDataSetByte: resume, dataSet: writer.bytes))
    }

    func testImplicitVRResumesAtAKnownTag() throws {
        var writer = Writer(explicit: false)
        writer.text(0x0008, 0x0016, "UI", "1.2.840.10008.5.1.4.1.1.7")
        writer.header(0x0010, 0x0010, "PN", 4000)
        writer.bytes += Array("Doe^Jane".utf8)
        writer.text(0x0010, 0x0020, "LO", "ID-0001")
        writer.text(0x0020, 0x000D, "UI", "1.2.3")
        let bytes = part10(writer, TransferSyntax.implicitVRLittleEndian)

        let (dataSet, failure, _) = read(bytes)
        XCTAssertNil(failure)
        XCTAssertEqual(dataSet.string(forTag: "PatientID"), "ID-0001")
        XCTAssertEqual(dataSet.string(forTag: "StudyInstanceUID"), "1.2.3")
        XCTAssertEqual(dataSet.skippedRanges.map(\.range.count), [16])
        XCTAssertEqual(dataSet.skippedRanges.first?.resumeTag, "00100020")
    }

    func testBigEndianResumes() throws {
        var writer = Writer(bigEndian: true)
        writer.text(0x0008, 0x0016, "UI", "1.2.840.10008.5.1.4.1.1.7")
        writer.text(0x0010, 0x0010, "ZZ", "Doe^Jane")
        writer.text(0x0010, 0x0020, "LO", "ID-0001")
        writer.us(0x0028, 0x0010, [4])
        let (dataSet, failure, _) = read(part10(writer, TransferSyntax.explicitVRBigEndian))
        XCTAssertNil(failure)
        XCTAssertEqual(dataSet.string(forTag: "PatientID"), "ID-0001")
        XCTAssertEqual(dataSet.element(forTagName: "Rows")?.value as? UInt16, 4)
        XCTAssertEqual(dataSet.skippedRanges.count, 1)
    }

    func testEveryFaultHasItsRange() throws {
        var writer = Writer()
        writer.text(0x0008, 0x0016, "UI", "1.2.840.10008.5.1.4.1.1.7")
        writer.text(0x0008, 0x0020, "ZZ", "20260101")
        writer.text(0x0010, 0x0010, "PN", "Doe^Jane")
        writer.text(0x0010, 0x0020, "LO", "ID-0001")
        writer.text(0x0010, 0x0030, "QQ", "20000101")
        writer.text(0x0020, 0x000D, "UI", "1.2.3")
        writer.text(0x0020, 0x000E, "UI", "1.2.3.4")
        let bytes = part10(writer)
        let (dataSet, failure, _) = read(bytes)
        XCTAssertNil(failure)
        XCTAssertEqual(dataSet.skippedRanges.map(\.tag), ["00080020", "00100030"])
        XCTAssertEqual(dataSet.skippedRanges.map(\.resumeTag), ["00100010", "0020000d"])
        XCTAssertEqual(dataSet.string(forTag: "PatientName"), "Doe^Jane")
        XCTAssertEqual(dataSet.string(forTag: "StudyInstanceUID"), "1.2.3")
        XCTAssertEqual(dataSet.internalValidations.count, 2)

        // No more than the limit of resumptions: reading then stops.
        let (limited, stopped, _) = read(bytes, limits: DicomReadLimits(maximumResynchronizationCount: 1))
        XCTAssertEqual(limited.skippedRanges.count, 1)
        XCTAssertEqual(stopped?.tag, "00100030")
        XCTAssertEqual(limited.string(forTag: "PatientName"), "Doe^Jane")
        XCTAssertNil(limited.string(forTag: "StudyInstanceUID"))
    }

    // MARK: What is not plausible

    /// Bytes that look like a tag but not like an element are not one: a
    /// lower tag, a VR that is none, a Value that does not fit, or an
    /// element followed by what is no element.
    func testImplausibleElementsAreNotResumedAt() throws {
        var writer = Writer()
        writer.text(0x0010, 0x0020, "LO", "ID-0001")
        writer.text(0x0010, 0x0030, "ZZ", "20000101")
        // A lower tag, well formed.
        writer.text(0x0008, 0x0020, "DA", "20260101")
        // A higher tag whose Value does not fit in the file.
        writer.header(0x0018, 0x0015, "CS", 5000)
        // A higher tag followed by bytes that are no element.
        writer.text(0x0018, 0x0050, "DS", "1.25")
        writer.bytes += [0x01, 0x00, 0x00, 0x00, 0x51, 0x51, 0x02, 0x00, 0x41, 0x41]
        let resume = writer.bytes.count
        writer.text(0x0020, 0x000D, "UI", "1.2.3")
        writer.text(0x0020, 0x000E, "UI", "1.2.3.4")
        let bytes = part10(writer)

        let (dataSet, failure, _) = read(bytes)
        XCTAssertNil(failure)
        XCTAssertNil(dataSet.element(forTagName: "StudyDate"))
        XCTAssertNil(dataSet.element(forTagName: "BodyPartExamined"))
        XCTAssertNil(dataSet.element(forTagName: "SliceThickness"))
        XCTAssertEqual(dataSet.string(forTag: "StudyInstanceUID"), "1.2.3")
        XCTAssertEqual(dataSet.string(forTag: "SeriesInstanceUID"), "1.2.3.4")
        XCTAssertEqual(dataSet.skippedRanges.count, 1)
        XCTAssertEqual(dataSet.skippedRanges.first?.range.upperBound, offset(in: bytes, ofDataSetByte: resume, dataSet: writer.bytes))
    }

    /// The search is bounded: beyond the limit, reading stops as it does
    /// without the option, and a truncated Pixel Data is not searched whole.
    func testTheSearchIsBounded() throws {
        var writer = Writer()
        writer.text(0x0008, 0x0016, "UI", "1.2.840.10008.5.1.4.1.1.7")
        writer.header(0x0010, 0x0010, "PN", 60000)
        writer.bytes += [UInt8](repeating: 0x41, count: 4096)
        writer.text(0x0010, 0x0020, "LO", "ID-0001")
        let bytes = part10(writer)

        let (found, none, _) = read(bytes)
        XCTAssertNil(none)
        XCTAssertEqual(found.string(forTag: "PatientID"), "ID-0001")

        let (dataSet, failure, _) = read(bytes, limits: DicomReadLimits(maximumResynchronizationLength: 1024))
        XCTAssertEqual(failure?.tag, "00100010")
        XCTAssertTrue(dataSet.skippedRanges.isEmpty)
        XCTAssertNil(dataSet.string(forTag: "PatientID"))
        XCTAssertTrue(dataSet.isCorrupted)

        var pixels = Writer()
        pixels.text(0x0008, 0x0016, "UI", "1.2.840.10008.5.1.4.1.1.7")
        pixels.header(0x7FE0, 0x0010, "OW", 8_000_000)
        pixels.bytes += [UInt8](repeating: 0x10, count: 3_000_000)
        let truncated = part10(pixels)
        let started = Date()
        let (partial, stopped, _) = read(truncated)
        XCTAssertEqual(stopped?.tag, "7fe00010")
        XCTAssertTrue(partial.skippedRanges.isEmpty)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }

    /// Explicit VR data declared Implicit VR: the VR and length of an element
    /// read as a tag ('OW', 0000 with the length of Pixel Data) are not an
    /// element to resume at. Reading stops, as without the option.
    func testExplicitDataDeclaredImplicitIsNotResumedInItsHeaders() throws {
        var writer = Writer()
        writer.text(0x0008, 0x0005, "CS", "ISO_IR 100")
        writer.text(0x0010, 0x0010, "PN", "Doe^Jane")
        writer.us(0x0028, 0x0010, [64])
        writer.header(0x7FE0, 0x0010, "OW", 8192)
        writer.bytes += [UInt8](repeating: 0, count: 8192)
        let (dataSet, failure, _) = read(part10(writer, TransferSyntax.implicitVRLittleEndian))
        XCTAssertEqual(failure?.tag, "00080005")
        XCTAssertTrue(dataSet.skippedRanges.isEmpty)
        XCTAssertTrue(dataSet.datasetElements.isEmpty)
    }

    func testTheFileMetaInformationIsNotResynchronized() throws {
        var writer = Writer()
        writer.text(0x0010, 0x0010, "PN", "Doe^Jane")
        var bytes = part10(writer)
        // (0002,0002) starts after the preamble, DICM, the group length (12
        // bytes) and (0002,0001) (14 bytes): its VR becomes one that is none.
        let vr = 132 + 12 + 14 + 4
        XCTAssertEqual(Array(bytes[vr..<vr + 2]), Array("UI".utf8))
        bytes[vr] = 0x5A
        bytes[vr + 1] = 0x5A
        let (dataSet, failure, _) = read(bytes)
        XCTAssertEqual(failure?.tag, "00020002")
        XCTAssertTrue(dataSet.skippedRanges.isEmpty)
        XCTAssertNil(dataSet.string(forTag: "PatientName"))
    }

    // MARK: Sequences

    /// A Sequence of undefined length without its Sequence Delimitation
    /// Item: reading resumes at the element found where an Item was
    /// expected, no byte stepped over, and the finding says so.
    func testASequenceWithoutDelimiterResumesAtTheNextElement() throws {
        var writer = Writer()
        writer.text(0x0008, 0x0016, "UI", "1.2.840.10008.5.1.4.1.1.7")
        writer.header(0x0008, 0x1115, "SQ", 0xFFFF_FFFF)
        writer.header(0xFFFE, 0xE000, "", 0xFFFF_FFFF)
        writer.text(0x0020, 0x000E, "UI", "1.2.3")
        writer.header(0xFFFE, 0xE00D, "", 0)
        let resume = writer.bytes.count
        writer.text(0x0010, 0x0010, "PN", "Doe^Jane")
        writer.text(0x0010, 0x0020, "LO", "ID-0001")
        let bytes = part10(writer)

        let (dataSet, failure, _) = read(bytes)
        XCTAssertNil(failure)
        let sequence = try XCTUnwrap(dataSet.element(forTagName: "ReferencedSeriesSequence") as? DataSequence)
        XCTAssertEqual(sequence.items.count, 1)
        XCTAssertEqual(dataSet.string(forTag: "PatientName"), "Doe^Jane")
        XCTAssertEqual(dataSet.string(forTag: "PatientID"), "ID-0001")
        let skipped = try XCTUnwrap(dataSet.skippedRanges.first)
        let position = offset(in: bytes, ofDataSetByte: resume, dataSet: writer.bytes)
        XCTAssertEqual(skipped.range, position..<position)
        XCTAssertEqual(skipped.reason.template, .expectedItemTag)
        XCTAssertEqual(skipped.resumeTag, "00100010")
    }

    /// A fault in an Item of a Sequence of defined length: what was read of
    /// the Sequence is kept, and reading resumes where its length ends.
    func testAFaultInADefinedLengthSequenceResumesAtItsEnd() throws {
        var writer = Writer()
        writer.text(0x0008, 0x0016, "UI", "1.2.840.10008.5.1.4.1.1.7")
        var faultInSequence = 0
        writer.sequence(0x0008, 0x1115, undefined: false, items: [
            { $0.text(0x0020, 0x000E, "UI", "1.2.3") },
            { item in
                item.text(0x0008, 0x0060, "CS", "CT")
                faultInSequence = item.bytes.count
                item.text(0x0020, 0x000E, "ZZ", "1.2.4")
                // In an Item, a tag above that of the Sequence: not an element of the data set.
                item.text(0x0020, 0x0011, "IS", "7")
            },
        ])
        let resume = writer.bytes.count
        writer.text(0x0010, 0x0010, "PN", "Doe^Jane")
        let bytes = part10(writer)

        let (dataSet, failure, _) = read(bytes)
        XCTAssertNil(failure)
        let sequence = try XCTUnwrap(dataSet.element(forTagName: "ReferencedSeriesSequence") as? DataSequence)
        XCTAssertEqual(sequence.items.count, 2)
        XCTAssertEqual(sequence.items[0].elements.first?.value as? String, "1.2.3")
        XCTAssertEqual(sequence.items[1].elements.map { $0.tagCode() }, ["00080060"])
        XCTAssertNil(dataSet.element(forTagName: "SeriesNumber"), "an element of an Item is not moved to the data set")
        XCTAssertEqual(dataSet.string(forTag: "PatientName"), "Doe^Jane")
        let skipped = try XCTUnwrap(dataSet.skippedRanges.first)
        XCTAssertEqual(skipped.range.upperBound, offset(in: bytes, ofDataSetByte: resume, dataSet: writer.bytes))
        // The element that cannot be read (14 bytes) and the one after it (10 bytes).
        XCTAssertEqual(skipped.range.count, 24)
        XCTAssertEqual(skipped.range.lowerBound, sequence.items[1].dataOffset + faultInSequence)
        XCTAssertEqual(skipped.tag, "0020000e")
    }

    /// In a Sequence of undefined length, reading resumes after its
    /// Sequence Delimitation Item, not at an element of one of its Items.
    func testAFaultInAnUndefinedLengthSequenceResumesAfterItsDelimiter() throws {
        var writer = Writer()
        writer.text(0x0008, 0x0016, "UI", "1.2.840.10008.5.1.4.1.1.7")
        writer.sequence(0x0008, 0x1115, undefined: true, items: [
            { item in
                item.text(0x0020, 0x000E, "ZZ", "1.2.4")
                item.text(0x0020, 0x0011, "IS", "7")
                item.text(0x0020, 0x0013, "IS", "8")
            },
        ])
        let resume = writer.bytes.count
        writer.text(0x0010, 0x0010, "PN", "Doe^Jane")
        writer.text(0x0010, 0x0020, "LO", "ID-0001")
        let bytes = part10(writer)

        let (dataSet, failure, _) = read(bytes)
        XCTAssertNil(failure)
        XCTAssertNil(dataSet.element(forTagName: "SeriesNumber"))
        XCTAssertNil(dataSet.element(forTagName: "InstanceNumber"))
        XCTAssertEqual(dataSet.string(forTag: "PatientName"), "Doe^Jane")
        XCTAssertEqual(dataSet.string(forTag: "PatientID"), "ID-0001")
        XCTAssertEqual(dataSet.skippedRanges.first?.range.upperBound, offset(in: bytes, ofDataSetByte: resume, dataSet: writer.bytes))
        XCTAssertEqual((dataSet.element(forTagName: "ReferencedSeriesSequence") as? DataSequence)?.items.count, 1)
    }

    // MARK: Files

    /// A file is read from the offset where reading resumes, its large
    /// Values left in the file.
    func testAFileResumesAndKeepsItsLazyValues() throws {
        var writer = Writer()
        writer.text(0x0008, 0x0016, "UI", "1.2.840.10008.5.1.4.1.1.7")
        writer.text(0x0010, 0x0010, "ZZ", "Doe^Jane")
        writer.text(0x0010, 0x0020, "LO", "ID-0001")
        writer.us(0x0028, 0x0010, [64])
        writer.header(0x7FE0, 0x0010, "OW", 8192)
        writer.bytes += (0..<8192).map { UInt8(truncatingIfNeeded: $0) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("resync-\(UUID().uuidString).dcm")
        try Data(part10(writer)).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let plain = try DicomFile(tolerantlyReadingPath: url.path)
        XCTAssertNotNil(plain.readFailure)
        XCTAssertFalse(plain.isReadCompletely)
        XCTAssertTrue(plain.skippedRanges.isEmpty)

        let file = try DicomFile(
            tolerantlyReadingPath: url.path, bulkDataLoadingPolicy: .lazy(minimumLength: 4096), resynchronizing: true)
        XCTAssertNil(file.readFailure)
        XCTAssertFalse(file.isReadCompletely)
        XCTAssertTrue(file.isCorrupted())
        XCTAssertEqual(file.skippedRanges.count, 1)
        XCTAssertEqual(file.dataset.string(forTag: "PatientID"), "ID-0001")
        let pixelData = try XCTUnwrap(file.dataset.element(forTagName: "PixelData"))
        XCTAssertEqual(pixelData.length, 8192)
        XCTAssertEqual(pixelData.data?.prefix(4), Data([0, 1, 2, 3]))
        XCTAssertEqual(pixelData.data?.count, 8192)

        // A file that reads whole has neither failure nor range.
        var whole = Writer()
        whole.text(0x0010, 0x0010, "PN", "Doe^Jane")
        try Data(part10(whole)).write(to: url)
        let complete = try DicomFile(tolerantlyReadingPath: url.path, resynchronizing: true)
        XCTAssertTrue(complete.isReadCompletely)
        XCTAssertFalse(complete.isCorrupted())
    }
}
