@testable import DcmSwift
import DcmSwiftSQLite
import Foundation
import XCTest

/// C-FIND and QIDO-RS on an archive indexed by SQLite answer as on the same archive indexed in
/// memory, whose services read every instance of the entities they find: same entities, same
/// return keys, same counts (PS3.4 C.3.4), same pages (PS3.18 8.3.4.4).
final class DcmSwiftSQLiteArchiveQueryTests: XCTestCase {
    /// A synthetic archive: patients with several studies of several series, names with accents
    /// and component groups, dates and times, several modalities and SOP classes.
    static func records() -> [DICOMArchive.Record] {
        let names = ["DOE^JANE", "Doe^John", "DUPONT^Élodie", "Yamada^Tarou=山田^太郎", "SMITH^ANN", "O'BRIEN^PAT"]
        let modalities = ["CT", "MR", "US", "PT", "SR", "OT"]
        let classes = ["1.2.840.10008.5.1.4.1.1.2", "1.2.840.10008.5.1.4.1.1.4", "1.2.840.10008.5.1.4.1.1.6.1",
                       "1.2.840.10008.5.1.4.1.1.128", "1.2.840.10008.5.1.4.1.1.88.22", "1.2.840.10008.5.1.4.1.1.7"]
        var records: [DICOMArchive.Record] = []
        for patient in 0..<24 {
            for study in 0..<(1 + patient % 4) {
                let studyUID = "2.25.302.\(patient).\(study)"
                let date = String(format: "20%02d%02d%02d", 10 + (patient + study) % 14, 1 + (patient * 3 + study) % 12, 1 + (patient * 7 + study) % 28)
                for series in 0..<(1 + (patient + study) % 3) {
                    let modality = (patient + study + series) % modalities.count
                    for instance in 0..<(1 + (patient * 5 + study * 3 + series) % 4) {
                        let uid = "\(studyUID).\(series).\(instance)"
                        var attributes: [String: String] = [
                            "PatientName": names[patient % names.count], "PatientID": "PID\(patient)",
                            "PatientBirthDate": String(format: "19%02d0101", 40 + patient), "PatientSex": patient % 2 == 0 ? "F" : "M",
                            "StudyInstanceUID": studyUID, "StudyDate": date, "StudyTime": String(format: "%02d1500", 8 + study * 3),
                            "AccessionNumber": "ACC\(patient)\(study)", "StudyID": "\(study + 1)",
                            "StudyDescription": ["Chest", "Head", "Abdomen", "Chest Abdomen"][(patient + study) % 4],
                            "ReferringPhysicianName": "REF^\(patient % 3)",
                            "SeriesInstanceUID": "\(studyUID).\(series)", "Modality": modalities[modality],
                            "SeriesNumber": "\(series + 1)", "SeriesDescription": "Series \(series + 1)",
                            "SOPInstanceUID": uid, "SOPClassUID": classes[modality], "InstanceNumber": "\(instance + 1)",
                            "Rows": "64", "Columns": "64",
                        ]
                        if patient % 5 == 0 { attributes["IssuerOfPatientID"] = "HOSP\(patient % 2)" }
                        records.append(DICOMArchive.Record(
                            location: "/archive/\(uid).dcm", sopClassUID: classes[modality],
                            transferSyntaxUID: TransferSyntax.explicitVRLittleEndian, attributes: attributes))
                    }
                }
            }
        }
        return records
    }

    static func identifier(_ level: String, _ keys: [String: String]) -> DataSet {
        let identifier = DataSet()
        _ = identifier.set(value: level, forTagName: "QueryRetrieveLevel")
        for (keyword, value) in keys.sorted(by: { $0.key < $1.key }) { _ = identifier.set(value: value, forTagName: keyword) }
        return identifier
    }

    /// Identifiers of every level: universal, single value, wild cards, names, date ranges, lists
    /// of UIDs, Modalities in Study, and every optional count.
    static var identifiers: [DataSet] {
        let study: [String: String] = [
            "PatientName": "", "PatientID": "", "StudyInstanceUID": "", "StudyDate": "", "StudyTime": "", "AccessionNumber": "",
            "StudyDescription": "", "ModalitiesInStudy": "", "SOPClassesInStudy": "", "NumberOfStudyRelatedSeries": "",
            "NumberOfStudyRelatedInstances": "",
        ]
        let series: [String: String] = [
            "StudyInstanceUID": "", "SeriesInstanceUID": "", "Modality": "", "SeriesNumber": "", "NumberOfSeriesRelatedInstances": "",
        ]
        let patient: [String: String] = [
            "PatientName": "", "PatientID": "", "IssuerOfPatientID": "", "PatientBirthDate": "", "NumberOfPatientRelatedStudies": "",
            "NumberOfPatientRelatedSeries": "", "NumberOfPatientRelatedInstances": "",
        ]
        let image: [String: String] = ["SeriesInstanceUID": "", "SOPInstanceUID": "", "SOPClassUID": "", "InstanceNumber": "",
                                       "Rows": "", "Columns": ""]
        func with(_ base: [String: String], _ keys: [String: String]) -> [String: String] { base.merging(keys) { $1 } }
        return [
            identifier("STUDY", study),
            identifier("STUDY", with(study, ["PatientName": "DOE*"])),
            identifier("STUDY", with(study, ["PatientName": "dupont^elodie"])),
            identifier("STUDY", with(study, ["PatientName": "山田*"])),
            identifier("STUDY", with(study, ["PatientID": "PID7"])),
            identifier("STUDY", with(study, ["PatientID": "PID1*"])),
            identifier("STUDY", with(study, ["StudyDate": "20150101-20181231"])),
            identifier("STUDY", with(study, ["StudyDate": "-20120601"])),
            identifier("STUDY", with(study, ["StudyDate": "20150101-20201231", "StudyTime": "090000-120000"])),
            identifier("STUDY", with(study, ["ModalitiesInStudy": "MR"])),
            identifier("STUDY", with(study, ["ModalitiesInStudy": "C*"])),
            identifier("STUDY", with(study, ["ModalitiesInStudy": "PT\\SR"])),
            identifier("STUDY", with(study, ["StudyDescription": "*Chest*"])),
            identifier("STUDY", with(study, ["AccessionNumber": "ACC30\\ACC71\\ACC152"])),
            identifier("STUDY", with(study, ["StudyInstanceUID": "2.25.302.3.0\\2.25.302.7.2\\2.25.302.11.1"])),
            identifier("STUDY", with(study, ["Modality": "CT"])),
            identifier("SERIES", series),
            identifier("SERIES", with(series, ["StudyInstanceUID": "2.25.302.7.2"])),
            identifier("SERIES", with(series, ["Modality": "MR"])),
            identifier("SERIES", with(series, ["Modality": "MR", "PatientName": "D*"])),
            identifier("SERIES", with(series, ["Modality": "MR\\CT"])),
            identifier("SERIES", with(series, ["Modality": "M?"])),
            identifier("STUDY", with(study, ["ModalitiesInStudy": "XX"])),
            identifier("STUDY", with(study, ["ModalitiesInStudy": "CT", "Modality": "MR"])),
            identifier("STUDY", with(study, ["ModalitiesInStudy": "CT", "PatientID": "PID7"])),
            identifier("IMAGE", with(image, ["Modality": "PT"])),
            identifier("IMAGE", image),
            identifier("PATIENT", patient),
            identifier("PATIENT", with(patient, ["PatientName": "*ANN"])),
            identifier("PATIENT", with(patient, ["PatientID": "PID5"])),
            identifier("IMAGE", with(image, ["SeriesInstanceUID": "2.25.302.11.1.0"])),
            identifier("IMAGE", with(image, ["SOPClassUID": "1.2.840.10008.5.1.4.1.1.4", "InstanceNumber": "2"])),
        ]
    }

    /// The responses as canonical JSON, one line each.
    static func canonical(_ responses: [DataSet]) throws -> [String] {
        try responses.map {
            String(decoding: try JSONSerialization.data(withJSONObject: try DICOMJSON.object($0, options: .init(numbersAsStrings: true)),
                                                        options: [.sortedKeys]), as: UTF8.self)
        }
    }

    static func temporaryPath() -> String {
        FileManager.default.temporaryDirectory.appendingPathComponent("dcmswift-sqlite-query-\(UUID().uuidString).db").path
    }

    static func remove(_ path: String) {
        for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) }
    }

    /// The answers of both archives to every identifier: DIMSE with the negotiated options and
    /// without, then QIDO-RS.
    static func answers(_ archive: DICOMArchive) async throws -> [[String]] {
        var answers: [[String]] = []
        let negotiated = DICOMArchiveServices(archive: archive).queryRetrieveOptions
        for identifier in identifiers {
            let level = identifier.string(forTag: "QueryRetrieveLevel") ?? ""
            for options in [negotiated, DICOMQueryRetrieveOptions.relational] {
                answers.append(try canonical(try await archive.extendedFind(identifier, level: level, options: options)))
            }
            answers.append(try canonical(try await archive.find(identifier)))
        }
        return answers
    }

    func testFindAnswersAsTheArchiveThatReadsEveryInstance() async throws {
        let records = Self.records()
        let memory = DICOMArchive(index: DICOMMemoryArchiveIndex(), store: DICOMFileInstanceStore(directory: FileManager.default.temporaryDirectory))
        try await memory.index(records)
        let path = Self.temporaryPath()
        defer { Self.remove(path) }
        let sqlite = DICOMArchive(index: try DICOMSQLiteArchiveIndex(path: path), store: DICOMFileInstanceStore(directory: FileManager.default.temporaryDirectory))
        try await sqlite.index(records)
        let expected = try await Self.answers(memory)
        let found = try await Self.answers(sqlite)
        XCTAssertEqual(expected.count, found.count)
        for (number, (lhs, rhs)) in zip(expected, found).enumerated() {
            XCTAssertEqual(lhs, rhs, "answer \(number)")
        }
        XCTAssertGreaterThan(expected.map(\.count).reduce(0, +), 500)
        // Through the C-FIND service, whose responses are made a batch at a time as they are sent.
        let services = DICOMArchiveServices(archive: sqlite)
        let context = DICOMServiceContext(
            callingAETitle: "SCU", calledAETitle: "SCP", remoteAddress: "localhost", userIdentity: nil,
            presentationContext: .init(id: 1, abstractSyntax: DICOMSOPClass.patientRootFind, transferSyntax: TransferSyntax.explicitVRLittleEndian),
            queryRetrieveOptions: services.queryRetrieveOptions, cancelled: { false })
        var streamed = 0
        for identifier in Self.identifiers {
            let level = identifier.string(forTag: "QueryRetrieveLevel") ?? ""
            var responses: [DataSet] = []
            for try await response in try await services.find(identifier, informationModel: DICOMSOPClass.patientRootFind, context: context) {
                responses.append(response)
            }
            let direct = try await sqlite.extendedFind(identifier, level: level, options: services.queryRetrieveOptions)
            XCTAssertEqual(try Self.canonical(responses), try Self.canonical(direct))
            streamed = max(streamed, responses.count)
        }
        XCTAssertGreaterThan(streamed, DICOMArchive.responseBatch, "several batches")
        // `DCMSWIFT_QUERY_ANSWERS`: a file the answers are written to, to compare two versions.
        if let file = ProcessInfo.processInfo.environment["DCMSWIFT_QUERY_ANSWERS"] {
            try expected.map { $0.joined(separator: "\n") }.joined(separator: "\n--\n").write(toFile: file, atomically: true, encoding: .utf8)
        }
    }

    /// The summaries SQLite counts are those of the documents of each entity, and the pages of a
    /// search are the slices of all its matches, with their number.
    func testSummariesAndPagesFromTheIndex() async throws {
        let records = Self.records()
        let path = Self.temporaryPath()
        defer { Self.remove(path) }
        let index = try DICOMSQLiteArchiveIndex(path: path)
        let archive = DICOMArchive(index: index, store: DICOMFileInstanceStore(directory: FileManager.default.temporaryDirectory))
        try await archive.index(records)
        let documents = records.map(DICOMArchive.document)
        for (tag, keyword) in [("0020000D", "StudyInstanceUID"), ("0020000E", "SeriesInstanceUID")] {
            let values = Set(records.compactMap { $0.attributes[keyword] })
            let summaries = try await index.summaries(in: .instances, groupedBy: tag, values: values.union(["2.25.302.missing"]))
            let found = try XCTUnwrap(summaries)
            XCTAssertEqual(Set(found.keys), values)
            for value in values {
                let expected = DICOMArchiveEntitySummary(documents: documents.filter { DICOMArchive.record($0).attributes[keyword] == value })
                XCTAssertEqual(found[value], expected, value)
            }
            let none = try await index.summaries(in: .instances, groupedBy: tag, values: [])
            XCTAssertEqual(none, [:])
        }
        let byName = try await index.summaries(in: .instances, groupedBy: "00100010", values: ["DOE^JANE"])
        XCTAssertNil(byName, "a name is not a UID")

        // Pages from the index (its entities, its summaries), against the memory archive that reads every instance.
        let memory = DICOMArchive(index: DICOMMemoryArchiveIndex(), store: DICOMFileInstanceStore(directory: FileManager.default.temporaryDirectory))
        try await memory.index(records)
        for identifier in Self.identifiers {
            let all = try await memory.find(identifier)
            var pages: [DataSet] = []
            var start = 0
            while true {
                let page = try await archive.find(identifier, range: start..<start + 7)
                XCTAssertEqual(page.total, all.count)
                pages += page.matches
                if page.matches.count < 7 { break }
                start += 7
            }
            XCTAssertEqual(try Self.canonical(pages), try Self.canonical(all))
            let beyond = try await archive.find(identifier, range: all.count + 3..<all.count + 10)
            XCTAssertTrue(beyond.matches.isEmpty)
            XCTAssertEqual(beyond.total, all.count)
        }
    }

    /// What the index lists without reading an instance (#503), and what it leaves to the services;
    /// a document that breaks the rule of one value is seen although the check is kept.
    func testEntitiesListedByModality() async throws {
        let path = Self.temporaryPath()
        defer { Self.remove(path) }
        let index = try DICOMSQLiteArchiveIndex(path: path)
        let archive = DICOMArchive(index: index, store: DICOMFileInstanceStore(directory: FileManager.default.temporaryDirectory))
        var records = Self.records()
        try await archive.index(records)
        let options = DICOMArchiveServices(archive: archive).queryRetrieveOptions
        for (level, keys, isListed) in [
            ("STUDY", [:], true), ("STUDY", ["ModalitiesInStudy": "MR"], true), ("STUDY", ["ModalitiesInStudy": "M*"], false),
            ("SERIES", ["Modality": "MR"], true), ("SERIES", ["Modality": "MR", "StudyDate": "2015-"], false),
            ("STUDY", ["PatientID": "PID7"], false), ("PATIENT", [:], false),
        ] as [(String, [String: String], Bool)] {
            let found = try await archive.extendedFound(Self.identifier(level, keys), level: level, options: options)
            XCTAssertEqual(found.listed != nil, isListed, "\(level) \(keys)")
        }
        // A key whose values are numbers, asked with relational queries, is a condition (Rows, US).
        for (rows, isFound) in [(UInt16(64), true), (UInt16(512), false)] {
            for level in ["STUDY", "SERIES", "IMAGE"] {
                let identifier = Self.identifier(level, [:])
                _ = identifier.set(value: rows, forTagName: "Rows")
                let found = try await archive.extendedFound(identifier, level: level, options: options)
                XCTAssertNil(found.listed)
                XCTAssertEqual(found.count > 0, isFound, "\(level) \(rows)")
            }
        }
        // An instance of two modalities: the services read the instances, and answer as before.
        records[0].attributes["Modality"] = "MR\\CT"
        // Locations out of NFC order: by their bytes, in the index as in the services.
        records[1].location = "/archive/e\u{301}.dcm"
        records[2].location = "/archive/\u{E9}.dcm"
        try await archive.index(Array(records[0..<3]))
        let memory = DICOMArchive(index: DICOMMemoryArchiveIndex(), store: DICOMFileInstanceStore(directory: FileManager.default.temporaryDirectory))
        try await memory.index(records)
        let expected = try await Self.answers(memory)
        let found = try await Self.answers(archive)
        for (number, (lhs, rhs)) in zip(expected, found).enumerated() { XCTAssertEqual(lhs, rhs, "answer \(number)") }
        let mixed = try await archive.extendedFound(Self.identifier("SERIES", ["Modality": "MR"]), level: "SERIES", options: options)
        XCTAssertNil(mixed.listed)
        // An empty value beside the Modality, as a deviant file has it: found, and counted once.
        records[0].attributes["Modality"] = "MR\\"
        try await archive.index([records[0]])
        let series = try XCTUnwrap(records[0].attributes["SeriesInstanceUID"])
        let asked = Self.identifier("SERIES", ["Modality": "MR", "SeriesInstanceUID": ""])
        let direct = try await archive.extendedFind(asked, level: "SERIES", options: options)
        XCTAssertTrue(direct.contains { $0.string(forTag: "SeriesInstanceUID") == series })
        let page = try await archive.find(asked, range: 0..<1_000)
        XCTAssertEqual(page.matches.count, page.total)
        // A document without a Study Instance UID, after the check of the others was kept.
        let before = try await index.entities(in: .instances, identifiedBy: "0020000D", uids: [:], orderedBy: "location", range: 0..<1)
        XCTAssertNotNil(before)
        try await index.save(DICOMArchiveDocument(id: "9.9", attributes: [:], metadata: ["location": "x"]), in: .instances)
        let after = try await index.entities(in: .instances, identifiedBy: "0020000D", uids: [:], orderedBy: "location", range: 0..<1)
        XCTAssertNil(after)
    }

    /// The resident memory of the process, in bytes; 0 where it cannot be read.
    static func residentBytes() -> Int {
        #if canImport(Darwin)
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.resident_size) : 0
        #else
        guard let text = try? String(contentsOfFile: "/proc/self/statm", encoding: .utf8),
              let pages = text.split(separator: " ").dropFirst().first.flatMap({ Int($0) }) else { return 0 }
        return pages * Int(sysconf(Int32(_SC_PAGESIZE)))
        #endif
    }

    /// Whether the stores are over.
    actor Flag {
        private(set) var isSet = false
        func set() { isSet = true }
    }

    /// The highest resident memory seen while it runs.
    actor Peak {
        private(set) var bytes = 0
        func sample() { bytes = max(bytes, DcmSwiftSQLiteArchiveQueryTests.residentBytes()) }
    }

    /// An instance of 128 KiB of Pixel Data, of one of 40 studies of 20 patients.
    static func instance(_ number: Int, association: Int) throws -> DICOMRetrieveItem {
        let dataSet = DataSet()
        let study = (association * 7 + number) % 40
        for (keyword, value) in [
            ("SOPClassUID", "1.2.840.10008.5.1.4.1.1.7"), ("SOPInstanceUID", "2.25.3021.\(association).\(number)"),
            ("StudyInstanceUID", "2.25.3022.\(study)"), ("SeriesInstanceUID", "2.25.3022.\(study).\(association % 3)"),
            ("PatientName", "LOAD^\(study % 20)"), ("PatientID", "LOAD\(study % 20)"), ("StudyDate", "202612\(String(format: "%02d", 1 + study % 28))"),
            ("Modality", "OT"), ("InstanceNumber", "\(number + 1)"), ("ConversionType", "WSD"),
            ("SamplesPerPixel", "1"), ("PhotometricInterpretation", "MONOCHROME2"), ("Rows", "256"), ("Columns", "256"),
            ("BitsAllocated", "16"), ("BitsStored", "16"), ("HighBit", "15"), ("PixelRepresentation", "0"),
        ] { _ = dataSet.set(value: value, forTagName: keyword) }
        _ = dataSet.set(value: Data(repeating: UInt8(truncatingIfNeeded: number), count: 256 * 256 * 2), forTagName: "PixelData")
        dataSet.element(forTagName: "PixelData")?.vr = .OW
        return try DICOMRetrieveItem(dataSet: dataSet)
    }

    /// 32 associations store instances at once while others query a large SQLite archive: none
    /// fails, the memory stays bounded, and the throughput is printed (`DCMSWIFT_BENCH_REPORT`
    /// adds it to a file).
    func testConcurrentStoresBesideQueriesOnALargeArchive() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("dcmswift-load-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = Self.temporaryPath()
        defer {
            try? FileManager.default.removeItem(at: directory)
            Self.remove(path)
        }
        let index = try DICOMSQLiteArchiveIndex(path: path)
        let archive = DICOMArchive(index: index, store: DICOMFileInstanceStore(directory: directory))
        // A large archive: 20 000 entries of 2 000 studies, indexed beforehand.
        let indexed = 20_000
        var batch: [DICOMArchive.Record] = []
        for number in 0..<indexed {
            let study = number / 10
            batch.append(DICOMArchive.Record(
                location: directory.appendingPathComponent("absent-\(number).dcm").path, sopClassUID: "1.2.840.10008.5.1.4.1.1.7",
                transferSyntaxUID: TransferSyntax.explicitVRLittleEndian, attributes: [
                    "SOPInstanceUID": "2.25.3023.\(number)", "SOPClassUID": "1.2.840.10008.5.1.4.1.1.7",
                    "StudyInstanceUID": "2.25.3024.\(study)", "SeriesInstanceUID": "2.25.3024.\(study).\(number % 2)",
                    "PatientName": "BULK^\(study % 500)", "PatientID": "BULK\(study % 500)",
                    "StudyDate": String(format: "20%02d%02d%02d", 10 + study % 15, 1 + study % 12, 1 + study % 28),
                    "Modality": ["CT", "MR", "OT"][study % 3], "InstanceNumber": "\(number % 10 + 1)",
                ]))
            if batch.count == 1_000 {
                try await archive.index(batch)
                batch = []
            }
        }

        let services = DICOMArchiveServices(archive: archive)
        var configuration = DICOMServerConfiguration(aeTitle: "PACS", host: "127.0.0.1", port: 0)
        configuration.maximumAssociations = 48
        let server = try DICOMServer(configuration: configuration, storage: services, query: services)
        let ready = AsyncStream<Int>.makeStream()
        let serverTask = Task { try await server.run { ready.continuation.yield($0) } }
        defer { serverTask.cancel() }
        var iterator = ready.stream.makeAsyncIterator()
        let bound = await iterator.next()
        let port = try XCTUnwrap(bound)
        let node = DICOMRemoteNode(aeTitle: "PACS", host: "127.0.0.1", port: port)
        let client = try DICOMClient(configuration: DICOMClientConfiguration(aeTitle: "LOAD"))

        let associations = 32, perAssociation = 20
        let items = try (0..<associations).map { association in
            try (0..<perAssociation).map { try Self.instance($0, association: association) }
        }
        let peak = Peak()
        let baseline = Self.residentBytes()
        let sampling = Task {
            while !Task.isCancelled {
                await peak.sample()
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
        }
        let storing = Task { () -> (failures: Int, seconds: Double) in
            let start = Date()
            let failures = await withTaskGroup(of: Int.self) { group -> Int in
                for association in 0..<associations {
                    let sent = items[association]
                    group.addTask {
                        do {
                            return try await client.withAssociation(
                                to: node, presentationContexts: .proposals(abstractSyntaxes: ["1.2.840.10008.5.1.4.1.1.7"])
                            ) { association in
                                var failed = 0
                                for item in sent {
                                    if try await association.store(item) != .success { failed += 1 }
                                }
                                return failed
                            }
                        } catch {
                            return sent.count
                        }
                    }
                }
                return await group.reduce(0, +)
            }
            return (failures, Date().timeIntervalSince(start))
        }
        // Queries meanwhile, on four associations: by patient, by name, by dates, by study.
        let queries = [
            Self.identifier("STUDY", ["PatientID": "BULK17", "StudyInstanceUID": "", "NumberOfStudyRelatedInstances": "", "ModalitiesInStudy": ""]),
            Self.identifier("STUDY", ["PatientName": "LOAD*", "StudyInstanceUID": "", "NumberOfStudyRelatedSeries": "", "NumberOfStudyRelatedInstances": ""]),
            Self.identifier("STUDY", ["StudyDate": "20150301-20150331", "StudyInstanceUID": "", "NumberOfStudyRelatedInstances": ""]),
            Self.identifier("SERIES", ["StudyInstanceUID": "2.25.3024.42", "SeriesInstanceUID": "", "NumberOfSeriesRelatedInstances": ""]),
        ]
        let storesDone = Flag()
        let querying = Task { () -> (answered: Int, failures: Int) in
            await withTaskGroup(of: (Int, Int).self) { group -> (answered: Int, failures: Int) in
                for identifier in queries {
                    nonisolated(unsafe) let identifier = identifier
                    group.addTask {
                        var answered = 0, failures = 0
                        do {
                            try await client.withAssociation(
                                to: node, presentationContexts: .proposals(abstractSyntaxes: [DICOMSOPClass.studyRootFind])
                            ) { association in
                                repeat {
                                    var results = association.find(identifier).makeAsyncIterator()
                                    while try await results.next() != nil {}
                                    if results.status == .success { answered += 1 } else { failures += 1; print("QUERY STATUS", results.status as Any) }
                                } while await !storesDone.isSet
                            }
                        } catch {
                            print("QUERY ERROR", error)
                            failures += 1
                        }
                        return (answered, failures)
                    }
                }
                return await group.reduce((0, 0)) { ($0.answered + $1.0, $0.failures + $1.1) }
            }
        }
        let stored = await storing.value
        await storesDone.set()
        let queried = await querying.value
        sampling.cancel()
        await peak.sample()
        let highest = await peak.bytes
        let growth = max(0, highest - baseline)

        // Each query alone, after the load.
        var alone: [String] = []
        for identifier in queries {
            nonisolated(unsafe) let identifier = identifier
            let start = Date()
            let count = try await client.withAssociation(
                to: node, presentationContexts: .proposals(abstractSyntaxes: [DICOMSOPClass.studyRootFind])
            ) { association in
                var count = 0
                for try await _ in association.find(identifier) { count += 1 }
                return count
            }
            alone.append(String(format: "%d in %.0f ms", count, Date().timeIntervalSince(start) * 1000))
        }

        // A page of 10 of QIDO-RS, universal: the entities of the page alone are read (#501).
        var pages: [String] = []
        for (level, keys) in [("STUDY", ["StudyInstanceUID": "", "PatientName": "", "NumberOfStudyRelatedInstances": "", "ModalitiesInStudy": ""]),
                              ("SERIES", ["SeriesInstanceUID": "", "Modality": "", "NumberOfSeriesRelatedInstances": ""])] {
            let identifier = Self.identifier(level, keys)
            let start = Date()
            let page = try await archive.find(identifier, range: 0..<10)
            let elapsed: Double = Date().timeIntervalSince(start)
            XCTAssertEqual(page.matches.count, 10)
            XCTAssertLessThan(elapsed, 0.3, "a universal page of " + level)
            pages.append(level + " " + String(Int(elapsed * 1000)) + " ms of " + String(page.total))
        }

        let sent = associations * perAssociation
        let line = String(format: "ARCHIVE LOAD: %d instances over %d associations in %.2f s, %.0f per second, beside %d C-FIND on %d entries; resident memory +%d MiB",
                          sent, associations, stored.seconds, Double(sent) / stored.seconds, queried.answered, indexed, growth >> 20)
            + "; each query alone: " + alone.joined(separator: ", ")
            + "; universal QIDO page of 10: " + pages.joined(separator: ", ")
        print(line)
        if let file = ProcessInfo.processInfo.environment["DCMSWIFT_BENCH_REPORT"] {
            try? (((try? String(contentsOfFile: file, encoding: .utf8)) ?? "") + line + "\n").write(toFile: file, atomically: true, encoding: .utf8)
        }
        XCTAssertEqual(stored.failures, 0)
        XCTAssertEqual(queried.failures, 0)
        XCTAssertGreaterThan(queried.answered, 0)
        let entries = try await index.identifiers(in: .instances, metadata: "location")
        XCTAssertEqual(entries.count, indexed + sent)
        // 80 MiB of instances sent: received a few at a time, not all held.
        XCTAssertLessThan(growth, 400 << 20, "\(growth >> 20) MiB")
    }

    /// Instances of three classes, stored: Rows, Columns and Bits Allocated as the instance has them (US).
    static func storeImages(in archive: DICOMArchive) async throws {
        for number in 1...3 {
            let dataSet = DataSet()
            for (keyword, value) in [
                ("SOPClassUID", "1.2.840.10008.5.1.4.1.1.7"), ("SOPInstanceUID", "2.25.502.1.\(number)"),
                ("StudyInstanceUID", "2.25.502"), ("SeriesInstanceUID", "2.25.502.1"), ("PatientID", "P502"),
                ("Modality", "OT"), ("InstanceNumber", "\(number)"),
            ] { _ = dataSet.set(value: value, forTagName: keyword) }
            for (keyword, value) in [("Rows", UInt16(64 * number)), ("Columns", UInt16(32)), ("BitsAllocated", UInt16(16))] {
                _ = dataSet.set(value: value, forTagName: keyword)
            }
            _ = dataSet.set(value: Data(count: 64 * number * 32 * 2), forTagName: "PixelData")
            dataSet.element(forTagName: "PixelData")?.vr = .OW
            let item = try DICOMRetrieveItem(dataSet: dataSet)
            try await archive.store(DICOMReceivedInstance(
                sopClassUID: item.sopClassUID, sopInstanceUID: item.sopInstanceUID, transferSyntaxUID: item.transferSyntaxUID,
                payload: item.payload, moveOriginatorAETitle: nil, moveOriginatorMessageID: nil, sourceAETitle: ""))
        }
    }

    /// QIDO-RS returns the binary numeric attributes of instances (Rows, Columns, Bits Allocated), as
    /// numbers, from an archive in SQLite as from one in memory (#502).
    func testSearchReturnsBinaryNumericAttributes() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("dcmswift-502-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("m"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("s"), withIntermediateDirectories: true)
        let path = Self.temporaryPath()
        defer {
            try? FileManager.default.removeItem(at: directory)
            Self.remove(path)
        }
        let memory = DICOMArchive(directory: directory.appendingPathComponent("m"))
        let sqlite = DICOMArchive(index: try DICOMSQLiteArchiveIndex(path: path),
                                  store: DICOMFileInstanceStore(directory: directory.appendingPathComponent("s")))
        var bodies: [Data] = []
        for archive in [memory, sqlite] {
            try await Self.storeImages(in: archive)
            let services = DICOMArchiveServices(archive: archive)
            let origin = DICOMwebOriginServer(configuration: .init(basePath: "/dicomweb"), search: services)
            var headers = DICOMwebMultipart.Headers()
            headers["Accept"] = "application/dicom+json"
            let response = await origin.respond(
                to: DICOMwebHTTPRequest(method: "GET", target: "/dicomweb/studies/2.25.502/instances?includefield=Rows,Columns,BitsAllocated",
                                        headers: headers, body: Data()), origin: "http://localhost")
            let body = try await response.collectBody()
            XCTAssertEqual(response.status, 200, String(decoding: body, as: UTF8.self))
            let matches = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [[String: Any]])
            XCTAssertEqual(matches.count, 3)
            let rows = matches.compactMap { (($0["00280010"] as? [String: Any])?["Value"] as? [NSNumber])?.first?.intValue }.sorted()
            XCTAssertEqual(rows, [64, 128, 192])
            for match in matches {
                XCTAssertEqual((match["00280011"] as? [String: Any])?["vr"] as? String, "US")
                XCTAssertEqual(((match["00280011"] as? [String: Any])?["Value"] as? [NSNumber])?.first?.intValue, 32)
                XCTAssertEqual(((match["00280100"] as? [String: Any])?["Value"] as? [NSNumber])?.first?.intValue, 16)
            }
            let canonical = try JSONSerialization.data(withJSONObject: matches.map { $0.filter { $0.key != "00081190" } }, options: [.sortedKeys])
            bodies.append(canonical)
        }
        XCTAssertEqual(bodies[0], bodies[1], "same answer from memory and from SQLite")
    }

    /// The entries of an archive indexed before binary numeric Values were are read again once.
    func testUpgradeIndexReadsOlderEntriesAgain() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("dcmswift-502u-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = Self.temporaryPath()
        defer {
            try? FileManager.default.removeItem(at: directory)
            Self.remove(path)
        }
        let index = try DICOMSQLiteArchiveIndex(path: path)
        let archive = DICOMArchive(index: index, store: DICOMFileInstanceStore(directory: directory))
        try await Self.storeImages(in: archive)
        // As an earlier version wrote them: no Rows, Columns, Bits Allocated, no version; a metadata of the application.
        for var document in try await index.documents(in: .instances, matching: DICOMQuery(conditions: [])) {
            for tag in ["00280010", "00280011", "00280100"] { document.attributes[tag] = nil }
            document.metadata["recordVersion"] = nil
            document.metadata["application"] = "kept"
            try await index.save(document, in: .instances)
        }
        let upgraded = try await archive.upgradeIndex()
        XCTAssertEqual(upgraded, 3)
        let records = try await archive.match(Self.identifier("IMAGE", ["StudyInstanceUID": "2.25.502"]), level: "IMAGE").joined()
        XCTAssertEqual(records.compactMap { $0.attributes["Rows"] }.sorted(), ["128", "192", "64"])
        for document in try await index.documents(in: .instances, matching: DICOMQuery(conditions: [])) {
            XCTAssertEqual(document.metadata["application"], "kept")
            XCTAssertEqual(document.metadata["recordVersion"], DICOMArchive.recordVersion)
        }
        let again = try await archive.upgradeIndex()
        XCTAssertEqual(again, 0)
    }
}
