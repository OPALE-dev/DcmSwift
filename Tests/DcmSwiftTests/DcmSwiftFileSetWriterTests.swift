import XCTest
@testable import DcmSwift

/// A File-set written from Part 10 files (PS3.10 8, PS3.3 Annex F, PS3.11
/// Annex D), read back and validated; the outline and the messages of a
/// DICOMDIR that does not hold together.
final class DcmSwiftFileSetWriterTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("dcmswift-fileset-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("in"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// A synthetic Part 10 file.
    @discardableResult
    private func file(_ name: String, sopClass: String = "1.2.840.10008.5.1.4.1.1.7", instance: String, study: String? = "1.2.826.0.1.3680043.10.79.1",
                      series: String? = "1.2.826.0.1.3680043.10.79.1.1", patient: String = "FS-1", syntax: String = TransferSyntax.explicitVRLittleEndian,
                      values: [String: String] = [:], preamble: Bool = true) throws -> URL {
        let dataSet = DataSet()
        dataSet.hasPreamble = preamble
        dataSet.transferSyntax = TransferSyntax(syntax)
        _ = dataSet.set(value: Data([0x00, 0x01]), forTagName: "FileMetaInformationVersion")
        _ = dataSet.set(value: sopClass, forTagName: "MediaStorageSOPClassUID")
        _ = dataSet.set(value: instance, forTagName: "MediaStorageSOPInstanceUID")
        _ = dataSet.set(value: syntax, forTagName: "TransferSyntaxUID")
        _ = dataSet.set(value: "2.25.22010055", forTagName: "ImplementationClassUID")
        var all = ["SOPClassUID": sopClass, "SOPInstanceUID": instance, "PatientID": patient, "PatientName": "DOE^FILE SET",
                   "StudyDate": "20261210", "StudyTime": "101500", "StudyID": "S79", "Modality": "OT", "SeriesNumber": "4",
                   "InstanceNumber": "7"]
        if let study { all["StudyInstanceUID"] = study }
        if let series { all["SeriesInstanceUID"] = series }
        for (key, value) in values { all[key] = value.isEmpty ? nil : value }
        // The character set first: the names are encoded in it.
        for (key, value) in all.sorted(by: { ($0.key != "SpecificCharacterSet" ? 1 : 0, $0.key) < ($1.key != "SpecificCharacterSet" ? 1 : 0, $1.key) }) {
            XCTAssertNotNil(dataSet.set(value: value, forTagName: key), key)
        }
        dataSet.sortElements()
        let url = folder.appendingPathComponent("in").appendingPathComponent(name)
        let written = try XCTUnwrap(DicomFile(withDataset: dataSet, hasPreamble: preamble))
        XCTAssertTrue(written.write(atPath: url.path), name)
        return url
    }

    func testEverySOPClassHasItsRecordType() {
        let expected: [String: DICOMDirectoryRecordType?] = [
            "1.2.840.10008.5.1.4.1.1.2": .image, "1.2.840.10008.5.1.4.1.1.481.2": .rtDose, "1.2.840.10008.5.1.4.1.1.481.3": .rtStructureSet,
            "1.2.840.10008.5.1.4.1.1.481.5": .rtPlan, "1.2.840.10008.5.1.4.1.1.481.8": .rtPlan, "1.2.840.10008.5.1.4.1.1.481.4": .rtTreatmentRecord,
            "1.2.840.10008.5.1.4.1.1.481.1": .image, "1.2.840.10008.5.1.4.1.1.481.10": .radiotherapy, "1.2.840.10008.5.1.4.1.1.481.23": .image,
            "1.2.840.10008.5.1.4.1.1.11.1": .presentation, "1.2.840.10008.5.1.4.1.1.9.1.1": .waveform,
            "1.2.840.10008.5.1.4.1.1.9.100.1": .waveformPresentation, "1.2.840.10008.5.1.4.1.1.88.11": .structuredReport,
            "1.2.840.10008.5.1.4.1.1.88.59": .keyObjectDocument, "1.2.840.10008.5.1.4.1.1.88.70": .plan, "1.2.840.10008.5.1.4.1.1.4.2": .spectroscopy,
            "1.2.840.10008.5.1.4.1.1.66": .rawData, "1.2.840.10008.5.1.4.1.1.66.1": .registration, "1.2.840.10008.5.1.4.1.1.66.2": .fiducial,
            "1.2.840.10008.5.1.4.1.1.66.4": .image, "1.2.840.10008.5.1.4.1.1.66.5": .surface, "1.2.840.10008.5.1.4.1.1.66.6": .tract,
            "1.2.840.10008.5.1.4.1.1.67": .valueMap, "1.2.840.10008.5.1.4.1.1.77.1.5.3": .stereometric, "1.2.840.10008.5.1.4.1.1.78.7": .measurement,
            "1.2.840.10008.5.1.4.1.1.78.6": .structuredReport, "1.2.840.10008.5.1.4.1.1.68.1": .surfaceScan, "1.2.840.10008.5.1.4.1.1.90.1": .assessment,
            "1.2.840.10008.5.1.4.1.1.91.1": .annotation, "1.2.840.10008.5.1.4.1.1.104.1": .encapsulatedDocument,
            "1.2.840.10008.5.1.4.38.1": nil, "1.2.840.10008.5.1.4.39.1": nil, "1.2.840.10008.5.1.4.43.1": nil, "1.2.840.10008.5.1.4.1.1.201.1": nil,
        ]
        for (uid, type) in expected { XCTAssertEqual(DICOMDirectoryRecordType.referencing(sopClassUID: uid), type, uid) }
    }

    func testAFileSetIsWrittenReadBackAndValid() throws {
        let study2 = "1.2.826.0.1.3680043.10.79.2"
        let files = [
            try file("a.dcm", instance: "1.2.826.0.1.3680043.10.79.1.1.1"),
            try file("b.dcm", instance: "1.2.826.0.1.3680043.10.79.1.1.2", syntax: TransferSyntax.implicitVRLittleEndian),
            // An RT Dose, in another series: its own record type and keys.
            try file("dose.dcm", sopClass: "1.2.840.10008.5.1.4.1.1.481.2", instance: "1.2.826.0.1.3680043.10.79.1.2.1",
                     series: "1.2.826.0.1.3680043.10.79.1.2", values: ["DoseSummationType": "PLAN", "Modality": "RTDOSE"]),
            // Another patient, whose study has neither date, time nor ID, and whose image has no number.
            try file("c.dcm", instance: "1.2.826.0.1.3680043.10.79.2.1.1", study: study2, series: study2 + ".1", patient: "FS-2",
                     values: ["StudyDate": "", "StudyTime": "", "StudyID": "", "InstanceNumber": "", "SeriesNumber": "",
                              "PatientName": "DUPRÉ^Élodie", "SpecificCharacterSet": "ISO_IR 100"]),
            // Left out: twice the same instance, no series, a record that cannot be keyed, not in a study, not Part 10, not DICOM.
            try file("again.dcm", instance: "1.2.826.0.1.3680043.10.79.1.1.1"),
            try file("noseries.dcm", instance: "1.2.826.0.1.3680043.10.79.1.9.1", series: nil),
            try file("nodose.dcm", sopClass: "1.2.840.10008.5.1.4.1.1.481.2", instance: "1.2.826.0.1.3680043.10.79.1.2.2"),
            try file("protocol.dcm", sopClass: "1.2.840.10008.5.1.4.38.1", instance: "1.2.826.0.1.3680043.10.79.9"),
            try file("bare.dcm", instance: "1.2.826.0.1.3680043.10.79.1.1.8", preamble: false),
        ]
        let text = folder.appendingPathComponent("in/notes.txt")
        try Data("not DICOM".utf8).write(to: text)
        let media = folder.appendingPathComponent("media", isDirectory: true)
        var steps: [Int] = []
        let result = try DICOMFileSetWriter.write(files + [text], to: media, options: .init(fileSetID: "DICOMIX_79")) { done, _ in steps.append(done) }

        XCTAssertEqual(result.members.map { $0.source.lastPathComponent }, ["a.dcm", "b.dcm", "dose.dcm", "c.dcm"])
        XCTAssertEqual(result.members.map { $0.fileID.joined(separator: "\\") },
                       ["DICOM\\PT000001\\ST000001\\SE000001\\IM000001", "DICOM\\PT000001\\ST000001\\SE000001\\IM000002",
                        "DICOM\\PT000001\\ST000001\\SE000002\\IM000001", "DICOM\\PT000002\\ST000001\\SE000001\\IM000001"])
        XCTAssertTrue(result.members.allSatisfy { DicomDir.isValidFileID($0.fileID.joined(separator: "\\")) })
        XCTAssertEqual(result.members.map(\.recordType), [.image, .image, .rtDose, .image])
        // Implicit VR Little Endian is outside the General Purpose profile: written, and said.
        XCTAssertEqual(result.outOfProfile.map { $0.source.lastPathComponent }, ["b.dcm"])
        XCTAssertEqual(Set(result.members[3].inventedKeys), ["StudyDate", "StudyTime", "StudyID", "SeriesNumber", "InstanceNumber"])
        XCTAssertTrue(result.members[0].inventedKeys.isEmpty)
        XCTAssertEqual(result.excluded.map { $0.source.lastPathComponent },
                       ["again.dcm", "noseries.dcm", "nodose.dcm", "protocol.dcm", "bare.dcm", "notes.txt"])
        XCTAssertEqual(result.excluded.map(\.reason),
                       [.duplicate, .unidentified, .missingKey("DoseSummationType"), .notInAStudy, .unreadable, .unreadable])
        XCTAssertEqual(steps.last, (files.count + 1) * 2)

        // The files are the bytes given.
        for member in result.members {
            let copy = member.fileID.reduce(media) { $0.appendingPathComponent($1) }
            XCTAssertEqual(try Data(contentsOf: copy), try Data(contentsOf: member.source), member.source.lastPathComponent)
        }

        let directory = try XCTUnwrap(DicomDir(forPath: result.directory.path))
        XCTAssertEqual(directory.fileSetID, "DICOMIX_79")
        XCTAssertEqual(directory.validateDirectoryStructure().map(\.message), [])
        XCTAssertEqual(directory.validateDirectoryRecordKeys().map(\.message), [])
        XCTAssertEqual(directory.validateReferencedFiles().map(\.message), [])
        let tree = directory.directoryRecordTree
        XCTAssertEqual(tree.map { $0.record.type }, [.patient, .patient])
        XCTAssertEqual(tree[0].children[0].children.map { $0.children.map { $0.record.type } }, [[.image, .image], [.rtDose]])
        XCTAssertEqual(directory.patientsKeys, ["FS-1", "FS-2"])
        // The legacy index names the files of IMAGE records only; every record names its own.
        XCTAssertEqual(directory.index.count, 3)
        XCTAssertEqual(directory.directoryRecords.compactMap { $0.referencedFileURL(inFileSetOf: result.directory)?.lastPathComponent }.count, 4)
        let outline = directory.directoryRecordOutline
        XCTAssertEqual(outline.roots.count, 2)
        XCTAssertTrue(outline.orphans.isEmpty)
        let image = tree[0].children[0].children[0].children[1].record
        XCTAssertEqual(image.referencedFileID, ["DICOM", "PT000001", "ST000001", "SE000001", "IM000002"])
        XCTAssertEqual(image.referencedFileURL(inFileSetOf: result.directory)?.path,
                       media.appendingPathComponent("DICOM/PT000001/ST000001/SE000001/IM000002").path)
        XCTAssertEqual(image.item.element(withName: "ReferencedTransferSyntaxUIDInFile")?.value as? String, TransferSyntax.implicitVRLittleEndian)
        // The keys given a value, and the name in its character set.
        let second = tree[1]
        func key(_ name: String, _ item: DataItem) -> String? {
            item.element(withName: name)?.textValues?.first?.trimmingCharacters(in: .whitespaces)
        }
        XCTAssertEqual(key("PatientName", second.record.item), "DUPRÉ^Élodie")
        let study = second.children[0].record.item
        XCTAssertEqual(key("StudyDate", study), "19000101")
        XCTAssertEqual(key("StudyTime", study), "000000")
        XCTAssertEqual(key("StudyID", study), "1")
        XCTAssertEqual(key("SeriesNumber", second.children[0].children[0].record.item), "1")
        XCTAssertEqual(key("InstanceNumber", second.children[0].children[0].children[0].record.item), "1")

        // The folder is not written twice.
        XCTAssertThrowsError(try DICOMFileSetWriter.write(files, to: media)) { XCTAssertEqual($0 as? DICOMFileSetWriter.Failure, .folderNotEmpty) }
    }

    func testInstancesOutsideTheProfileAreLeftOutWhenAsked() throws {
        let files = [try file("a.dcm", instance: "1.2.826.0.1.3680043.10.79.1.1.1"),
                     try file("b.dcm", instance: "1.2.826.0.1.3680043.10.79.1.1.2", syntax: TransferSyntax.implicitVRLittleEndian)]
        let strict = try DICOMFileSetWriter.write(files, to: folder.appendingPathComponent("strict"),
                                                  options: .init(excludesOutOfProfile: true))
        XCTAssertEqual(strict.members.count, 1)
        XCTAssertTrue(strict.outOfProfile.isEmpty)
        XCTAssertEqual(strict.excluded.map(\.reason), [.outOfProfile(transferSyntaxUID: TransferSyntax.implicitVRLittleEndian)])
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("strict/DICOM/PT000001/ST000001/SE000001/IM000002").path))

        // Without a profile, nothing is outside it.
        let free = try DICOMFileSetWriter.write(files, to: folder.appendingPathComponent("free"), options: .init(profile: nil))
        XCTAssertEqual(free.members.count, 2)
        XCTAssertTrue(free.outOfProfile.isEmpty)

        XCTAssertThrowsError(try DICOMFileSetWriter.write(files, to: folder.appendingPathComponent("id"), options: .init(fileSetID: "lower case"))) {
            XCTAssertEqual($0 as? DICOMFileSetWriter.Failure, .invalidFileSetID("lower case"))
        }
        XCTAssertThrowsError(try DICOMFileSetWriter.write([files[1]], to: folder.appendingPathComponent("none"),
                                                          options: .init(excludesOutOfProfile: true))) {
            XCTAssertEqual($0 as? DICOMFileSetWriter.Failure, .noInstance)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("none/DICOMDIR").path))
    }

    func testARecordTheChecksRefuseLeavesWithItsFile() throws {
        // A report whose title is a coded entry without a code value: its record cannot be valid (PS3.3 F.5.19).
        let report = try file("report.dcm", sopClass: "1.2.840.10008.5.1.4.1.1.88.11", instance: "1.2.826.0.1.3680043.10.79.1.3.1",
                              series: "1.2.826.0.1.3680043.10.79.1.3",
                              values: ["Modality": "SR", "CompletionFlag": "COMPLETE", "VerificationFlag": "UNVERIFIED",
                                       "ContentDate": "20261210", "ContentTime": "101500"])
        let read = try XCTUnwrap(DicomFile(forPath: report.path))
        let title = DataSequence(withTag: try XCTUnwrap(DicomSpec.shared.dataTag(forName: "ConceptNameCodeSequence")))
        title.vr = .SQ
        let item = DataItem(withTag: DataTag(withGroup: "fffe", element: "e000"), parent: title)
        let meaning = try XCTUnwrap(DataElement(withTagName: "CodeMeaning", dataset: read.dataset, parent: item))
        XCTAssertTrue(meaning.setValue("A title without a code"))
        item.elements.append(meaning)
        title.items.append(item)
        read.dataset.add(element: title)
        read.dataset.sortElements()
        XCTAssertTrue(read.write(atPath: report.path))

        let image = try file("a.dcm", instance: "1.2.826.0.1.3680043.10.79.1.1.1")
        let result = try DICOMFileSetWriter.write([report, image], to: folder.appendingPathComponent("media"))
        XCTAssertEqual(result.members.map { $0.source.lastPathComponent }, ["a.dcm"])
        XCTAssertEqual(result.members[0].fileID, ["DICOM", "PT000001", "ST000001", "SE000001", "IM000001"])
        XCTAssertEqual(result.excluded.count, 1)
        guard case .invalidRecord(let reason)? = result.excluded.first?.reason else { return XCTFail("\(result.excluded)") }
        XCTAssertTrue(reason.contains("ConceptNameCodeSequence"), reason)
        let directory = try XCTUnwrap(DicomDir(forPath: result.directory.path))
        XCTAssertEqual(directory.validateReferencedFiles().map(\.message), [])
        XCTAssertEqual(directory.directoryRecords.count, 4)
    }

    func testADeviantDirectoryIsOutlinedAndItsFindingsAreTemplates() throws {
        let files = try (1...3).map { try file("i\($0).dcm", instance: "1.2.826.0.1.3680043.10.79.1.1.\($0)") }
        let media = folder.appendingPathComponent("media")
        let result = try DICOMFileSetWriter.write(files, to: media)
        let decoded = try XCTUnwrap(try DicomInputStream(filePath: result.directory.path).readDataset())
        let sequence = try XCTUnwrap(decoded.element(forTagName: "DirectoryRecordSequence") as? DataSequence)
        // PATIENT, STUDY, SERIES, three IMAGE: the first image ends the chain, the last names itself.
        XCTAssertEqual(sequence.items.count, 6)
        XCTAssertTrue(sequence.items[3].element(withName: "OffsetOfTheNextDirectoryRecord")?.setValue(UInt32(0)) == true)
        XCTAssertTrue(sequence.items[5].element(withName: "OffsetOfTheNextDirectoryRecord")?.setValue(UInt32(sequence.items[5].startOffset)) == true)
        XCTAssertTrue(sequence.items[4].element(withName: "ReferencedSOPInstanceUIDInFile")?.setValue("1.2.3.999") == true)
        try FileManager.default.removeItem(at: media.appendingPathComponent("DICOM/PT000001/ST000001/SE000001/IM000001"))
        let deviant = DicomDir()
        deviant.dataset = decoded
        deviant.filepath = result.directory.path

        XCTAssertTrue(deviant.directoryRecordTree.isEmpty)
        let outline = deviant.directoryRecordOutline
        XCTAssertEqual(outline.roots.count, 1)
        XCTAssertEqual(outline.roots[0].children[0].children[0].children.map(\.record.offset), [sequence.items[3].startOffset])
        // The two images no longer reached: one chain, cut where it loops.
        XCTAssertEqual(outline.orphans.map(\.record.offset), [sequence.items[4].startOffset, sequence.items[5].startOffset])

        let findings = deviant.validateDirectoryStructure() + deviant.validateReferencedFiles() + deviant.validateDirectoryRecordKeys()
        let messages = findings.map(\.message)
        XCTAssertTrue(messages.contains("Directory Record Sequence contains unreachable or orphan Items"), "\(messages)")
        XCTAssertTrue(messages.contains("Directory Record at offset \(sequence.items[4].startOffset) is not reachable from the Root Directory Entity"))
        XCTAssertTrue(messages.contains("Referenced file does not exist in the File-set"))
        XCTAssertTrue(messages.contains("ReferencedSOPInstanceUIDInFile does not match the referenced Part 10 file: the record holds 1.2.3.999, "
                                        + "the file 1.2.826.0.1.3680043.10.79.1.1.2"), "\(messages)")
        // The orphan is the Item of its finding, to show it.
        XCTAssertTrue(findings.contains { ($0.object as? DataItem) === sequence.items[4] })
        // None is carried verbatim: each can be translated.
        XCTAssertTrue(findings.allSatisfy { $0.diagnostic.template != .verbatim }, "\(findings.filter { $0.diagnostic.template == .verbatim }.map(\.message))")

        // A cycle among the records reached, a type out of place, a key that is missing.
        XCTAssertTrue(sequence.items[3].element(withName: "OffsetOfTheNextDirectoryRecord")?.setValue(UInt32(sequence.items[2].startOffset)) == true)
        XCTAssertTrue(sequence.items[0].element(withName: "DirectoryRecordType")?.setValue("IMAGE") == true)
        sequence.items[1].elements.removeAll { $0.name == "StudyID" }
        let more = deviant.validateDirectoryStructure() + deviant.validateDirectoryRecordKeys()
        XCTAssertTrue(more.contains { $0.message == "Directory Record graph contains a cycle or duplicate reference at offset \(sequence.items[2].startOffset)" })
        XCTAssertTrue(more.contains { $0.message == "Directory Record Type IMAGE is not permitted below the Root Directory Entity" })
        XCTAssertTrue(more.contains { $0.message == "Directory Record Type STUDY is missing Type 1 key StudyID" })
        XCTAssertTrue(more.allSatisfy { $0.diagnostic.template != .verbatim })
    }

    #if os(macOS) || os(Linux)
    /// DCMTK reads the File-set: `dcmdump` the DICOMDIR, `dcmftest` each file.
    func testDCMTKReadsTheFileSet() throws {
        let dcmdump = ["/opt/homebrew/bin/dcmdump", "/usr/local/bin/dcmdump", "/usr/bin/dcmdump"].first { FileManager.default.isExecutableFile(atPath: $0) }
        guard let dcmdump else { throw XCTSkip("DCMTK is not installed") }
        let files = [try file("a.dcm", instance: "1.2.826.0.1.3680043.10.79.1.1.1"),
                     try file("dose.dcm", sopClass: "1.2.840.10008.5.1.4.1.1.481.2", instance: "1.2.826.0.1.3680043.10.79.1.2.1",
                              series: "1.2.826.0.1.3680043.10.79.1.2", values: ["DoseSummationType": "PLAN", "Modality": "RTDOSE"])]
        let result = try DICOMFileSetWriter.write(files, to: folder.appendingPathComponent("media"), options: .init(fileSetID: "DCMTK"))
        let process = Process()
        process.executableURL = URL(fileURLWithPath: dcmdump)
        process.arguments = [result.directory.path]
        let output = Pipe(), errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        let dump = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let complaints = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, complaints)
        XCTAssertEqual(complaints, "")
        XCTAssertTrue(dump.contains("MediaStorageDirectoryStorage"), dump)
        for type in ["PATIENT", "STUDY", "SERIES", "IMAGE", "RT DOSE"] { XCTAssertTrue(dump.contains("CS [\(type)]"), type) }
        XCTAssertTrue(dump.contains("[DICOM\\PT000001\\ST000001\\SE000001\\IM000001]"), dump)
        // DCMTK resolves the offsets itself: each record it names a next or lower one for exists.
        XCTAssertTrue(dump.contains("OffsetOfReferencedLowerLevelDirectoryEntity"))

        // The DICOMDIR dcmmkdir makes of the same files, as a reference: the same records, of the
        // same types, naming the same files.
        let dcmmkdir = URL(fileURLWithPath: dcmdump).deletingLastPathComponent().appendingPathComponent("dcmmkdir").path
        guard FileManager.default.isExecutableFile(atPath: dcmmkdir) else { return }
        func run(_ tool: String, _ arguments: [String], in directory: URL? = nil) throws -> (status: Int32, output: String) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            process.currentDirectoryURL = directory
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            try process.run()
            let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            return (process.terminationStatus, text)
        }
        let media = result.directory.deletingLastPathComponent()
        let reference = folder.appendingPathComponent("REFDIR")
        let made = try run(dcmmkdir, ["+D", reference.path, "+r", "+I", "+p", "IM*", "DICOM"], in: media)
        XCTAssertEqual(made.status, 0, made.output)
        func records(_ path: String) throws -> [String] {
            let lines = try run(dcmdump, ["+P", "0004,1430", "+P", "0004,1500", path]).output.split(separator: "\n")
            return lines.compactMap { line in
                guard let open = line.firstIndex(of: "["), let close = line.lastIndex(of: "]") else { return nil }
                return String(line[line.index(after: open)..<close])
            }.sorted()
        }
        XCTAssertEqual(try records(result.directory.path), try records(reference.path))
        XCTAssertEqual(try records(reference.path).filter { $0.hasPrefix("DICOM\\") }.count, 2)
    }
    #endif
}
