import CSQLite
@testable import DcmSwift
import DcmSwiftArchiveConformance
@testable import DcmSwiftSQLite
import Foundation
import XCTest

final class DcmSwiftSQLiteTests: XCTestCase {
    func testArchiveConformance() async throws {
        try await DICOMArchiveConformance.check { try DICOMSQLiteArchiveIndex(path: ":memory:") }
    }

    func testPersistsAndDetectsCrossConnectionConflicts() async throws {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("dcmswift-sqlite-\(UUID().uuidString).db").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let first = try DICOMSQLiteArchiveIndex(path: path)
        let second = try DICOMSQLiteArchiveIndex(path: path)
        let collection = DICOMArchiveCollection.unifiedProcedureSteps
        let original = DICOMArchiveDocument(id: "1.2.3", attributes: [
            "00080018": ["vr": "UI", "Value": ["1.2.3"]],
        ])
        try await first.insert(original, into: collection)
        let staleRead = try await second.document("1.2.3", in: collection)
        let stale = try XCTUnwrap(staleRead)
        let currentRead = try await first.document("1.2.3", in: collection)
        var current = try XCTUnwrap(currentRead)
        current.metadata["state"] = "IN PROGRESS"
        let version = try await first.replace(current, in: collection)
        XCTAssertEqual(version, 2)
        do {
            _ = try await second.replace(stale, in: collection)
            XCTFail("stale version was accepted")
        } catch DICOMArchiveError.conflict(let id) {
            XCTAssertEqual(id, "1.2.3")
        }
        let query = DICOMQuery(identifier: ["00080018": ["vr": "UI", "Value": ["1.2.3"]]])
        let matches = try await second.documents(in: collection, matching: query)
        XCTAssertEqual(matches.count, 1)
    }

    /// A query by UID reads the index of the UIDs: its time does not follow the size of the archive.
    func testFindsByUIDInALargeCollectionThroughTheIndex() async throws {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("dcmswift-sqlite-\(UUID().uuidString).db").path
        defer {
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) }
        }
        let index = try DICOMSQLiteArchiveIndex(path: path)
        let collection = DICOMArchiveCollection.instances
        for study in 0..<400 {
            for instance in 0..<50 {
                let uid = "2.25.7.\(study).\(instance)"
                try await index.save(DICOMArchiveDocument(id: uid, attributes: [
                    "00080018": ["vr": "UI", "Value": [uid]],
                    "0020000D": ["vr": "UI", "Value": ["2.25.7.\(study)"]],
                    "0020000E": ["vr": "UI", "Value": ["2.25.7.\(study).s\(instance % 5)"]],
                ]), in: collection)
            }
        }
        let study = DICOMQuery(identifier: ["0020000D": ["vr": "UI", "Value": ["2.25.7.321", "2.25.7.17"]]])
        let both = DICOMQuery(identifier: ["0020000D": ["vr": "UI", "Value": ["2.25.7.321"]],
                                           "0020000E": ["vr": "UI", "Value": ["2.25.7.321.s2"]]])
        let start = Date()
        var found = 0
        for _ in 0..<20 {
            found = try await index.documents(in: collection, matching: study).count
        }
        let each = Date().timeIntervalSince(start) / 20
        XCTAssertEqual(found, 100)
        let narrowed = try await index.documents(in: collection, matching: both)
        XCTAssertEqual(narrowed.count, 10)
        XCTAssertEqual(Set(narrowed.map(\.id)), Set((0..<50).filter { $0 % 5 == 2 }.map { "2.25.7.321.\($0)" }))
        let elsewhere = try await index.documents(in: .unifiedProcedureSteps, matching: study)
        XCTAssertTrue(elsewhere.isEmpty)
        // 100 documents of 20 000: a few milliseconds by the index, tens of them by a scan.
        XCTAssertLessThan(each, 0.010, "\(each * 1000) ms per query")
    }

    /// Documents of the instances level with the usual query keys, some multi-valued, some names
    /// with accents and component groups, some dates missing or invalid.
    private func queryDocuments(_ count: Int) -> [DICOMArchiveDocument] {
        let names = ["DOE^JANE", "Doe^John", "DUPONT^Élodie", "Yamada^Tarou=山田^太郎=やまだ^たろう", "SMITH^ANN^^^", "O'BRIEN^PAT"]
        let modalities = ["CT", "MR", "US", "PT", "SR"]
        return (0..<count).map { index in
            var attributes: [String: Any] = [
                "00080018": ["vr": "UI", "Value": ["2.25.8.\(index)"]],
                "0020000D": ["vr": "UI", "Value": ["2.25.8.s\(index / 10)"]],
                "00100010": ["vr": "PN", "Value": [["Alphabetic": names[index % names.count].components(separatedBy: "=")[0],
                                                     "Ideographic": names[index % names.count].components(separatedBy: "=").dropFirst().first ?? ""]]],
                "00100020": ["vr": "LO", "Value": ["PID\(index % 97)"]],
                "00080050": ["vr": "SH", "Value": ["ACC\(index / 10)"]],
                "00080060": ["vr": "CS", "Value": [modalities[index % modalities.count]]],
                "00080061": ["vr": "CS", "Value": [modalities[index % modalities.count], "SR"]],
                "00081030": ["vr": "LO", "Value": ["Chest \(index % 7)"]],
            ]
            if index % 13 != 0 {
                attributes["00080020"] = ["vr": "DA", "Value": [index % 29 == 0 ? "2019XX01" : String(format: "20%02d%02d%02d", 10 + index % 15, 1 + index % 12, 1 + index % 28)]]
                attributes["00080030"] = ["vr": "TM", "Value": ["101500"]]
            }
            return DICOMArchiveDocument(id: "2.25.8.\(index)", attributes: attributes)
        }
    }

    private var queryKeys: [[String: Any]] {
        [
            ["00100010": ["vr": "PN", "Value": [["Alphabetic": "doe*"]]]],
            ["00100010": ["vr": "PN", "Value": [["Alphabetic": "dupont^elodie"]]]],
            ["00100010": ["vr": "PN", "Value": [["Alphabetic": "山田*"]]]],
            ["00100010": ["vr": "PN", "Value": [["Alphabetic": "*ANN"]]]],
            ["00100010": ["vr": "PN", "Value": [["Alphabetic": "SMITH^ANN"]]]],
            ["00100020": ["vr": "LO", "Value": ["PID7"]]],
            ["00100020": ["vr": "LO", "Value": ["PID1*"]]],
            ["00100020": ["vr": "LO", "Value": ["P?D3"]]],
            ["00100020": ["vr": "LO", "Value": ["pid7"]]],
            ["00080050": ["vr": "SH", "Value": ["ACC12", "ACC13"]]],
            ["00080060": ["vr": "CS", "Value": ["MR"]]],
            ["00080061": ["vr": "CS", "Value": ["SR"]]],
            ["00081030": ["vr": "LO", "Value": ["Chest*"]]],
            ["00080020": ["vr": "DA", "Value": ["20150101-20161231"]]],
            ["00080020": ["vr": "DA", "Value": ["-20120601"]]],
            ["00080020": ["vr": "DA", "Value": ["20100101"]]],
            ["00080020": ["vr": "DA", "Value": ["20150101-20151231"]], "00080030": ["vr": "TM", "Value": ["090000-120000"]]],
            ["00080020": ["vr": "DA", "Value": ["20180101-"]], "00080060": ["vr": "CS", "Value": ["CT"]],
             "00100010": ["vr": "PN", "Value": [["Alphabetic": "D*"]]]],
            ["00100020": ["vr": "PN", "Value": [["Alphabetic": "PID7"]]]],
        ]
    }

    /// Each query finds through the index every document the matcher accepts, and only a few others.
    private func checkNarrowing(_ index: DICOMSQLiteArchiveIndex, documents: [DICOMArchiveDocument]) async throws {
        let matcher = DICOMQueryMatcher()
        for keys in queryKeys {
            let query = DICOMQuery(identifier: keys)
            let candidates = Set(try await index.documents(in: .instances, matching: query).map(\.id))
            let expected = Set(documents.filter { matcher.match(keys, against: $0.attributes) != nil }.map(\.id))
            XCTAssertTrue(expected.isSubset(of: candidates), "\(keys): \(expected.subtracting(candidates).count) matches missed")
            XCTAssertFalse(expected.isEmpty && keys.count == 1 && keys["00100020"] == nil, "\(keys) finds something")
        }
        // Narrowed, not the whole collection.
        let name = try await index.documents(in: .instances, matching: DICOMQuery(identifier: queryKeys[1]))
        XCTAssertEqual(name.count, documents.count / 6 + (documents.count % 6 > 2 ? 1 : 0))
        let range = try await index.documents(in: .instances, matching: DICOMQuery(identifier: queryKeys[13]))
        XCTAssertLessThan(range.count, documents.count / 3)
    }

    func testNarrowsByTheUsualKeysNeverStricterThanTheMatcher() async throws {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("dcmswift-sqlite-\(UUID().uuidString).db").path
        defer {
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) }
        }
        let documents = queryDocuments(1_200)
        do {
            let index = try DICOMSQLiteArchiveIndex(path: path)
            for document in documents { try await index.save(document, in: .instances) }
            try await checkNarrowing(index, documents: documents)
            // A document saved again keeps one set of values; a removed one, none.
            var changed = documents[1]
            changed.attributes["00100020"] = ["vr": "LO", "Value": ["CHANGED"]]
            try await index.save(changed, in: .instances)
            let old = try await index.documents(in: .instances, matching: DICOMQuery(identifier: ["00100020": ["vr": "LO", "Value": ["PID1"]]]))
            XCTAssertFalse(old.contains { $0.id == changed.id })
            let new = try await index.documents(in: .instances, matching: DICOMQuery(identifier: ["00100020": ["vr": "LO", "Value": ["CHANGED"]]]))
            XCTAssertEqual(new.map(\.id), [changed.id])
            try await index.save(documents[1], in: .instances)
        }
        // An archive written before the values were indexed: they are indexed when it opens.
        do {
            var handle: OpaquePointer?
            XCTAssertEqual(sqlite3_open(path, &handle), SQLITE_OK)
            XCTAssertEqual(sqlite3_exec(handle, "DELETE FROM archive_values; DELETE FROM archive_meta;", nil, nil, nil), SQLITE_OK)
            sqlite3_close(handle)
            let reopened = try DICOMSQLiteArchiveIndex(path: path)
            try await checkNarrowing(reopened, documents: documents)
        }
    }

    func testFindsSubscriptionsByMetadataWithoutReadingTheOthers() async throws {
        let index = try DICOMSQLiteArchiveIndex(path: ":memory:")
        for number in 0..<50 {
            try await index.save(DICOMArchiveDocument(id: "s\(number)", attributes: [:],
                                                      metadata: ["workitem": "w\(number % 5)", "ae": "A\"\(number)"]),
                                 in: .unifiedProcedureSteps)
        }
        let found = try await index.documents(in: .unifiedProcedureSteps, metadata: "workitem", oneOf: ["w1", "w3"])
        XCTAssertEqual(found.map(\.id), (0..<50).filter { $0 % 5 == 1 || $0 % 5 == 3 }.map { "s\($0)" }.sorted())
        let quoted = try await index.documents(in: .unifiedProcedureSteps, metadata: "ae", oneOf: ["A\"7"])
        XCTAssertEqual(quoted.map(\.id), ["s7"])
        let none = try await index.documents(in: .unifiedProcedureSteps, metadata: "missing", oneOf: ["x"])
        XCTAssertTrue(none.isEmpty)
        let identifiers = try await index.identifiers(in: .unifiedProcedureSteps, metadata: "workitem")
        XCTAssertEqual(identifiers.count, 50)
        XCTAssertEqual(identifiers["s12"], "w2")
        let missing = try await index.identifiers(in: .unifiedProcedureSteps, metadata: "missing")
        XCTAssertEqual(missing["s3"], "")
    }

    /// The entities of a UID are listed a page at a time, ordered by the first location of their
    /// documents; an index written before the rank of the UIDs gets it when it opens; a document
    /// without exactly one value of the UID leaves the listing to the services (#501).
    func testListsEntitiesByPageAndRank() async throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("dcmswift-entities-\(UUID().uuidString).db").path
        defer { for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) } }
        func document(_ number: Int, study: String, series: String?) -> DICOMArchiveDocument {
            var attributes: [String: Any] = ["0020000D": ["vr": "UI", "Value": [study]], "00080018": ["vr": "UI", "Value": ["2.25.9.\(number)"]]]
            if let series { attributes["0020000E"] = ["vr": "UI", "Value": [series]] }
            return DICOMArchiveDocument(id: "2.25.9.\(number)", attributes: attributes,
                                        metadata: ["location": String(format: "/a/%03d", 100 - number)])
        }
        // Study 2.25.3 holds the smallest location (/a/090, number 10), then 2.25.2, then 2.25.1.
        var documents: [DICOMArchiveDocument] = []
        for number in 0..<10 { documents.append(document(number, study: "2.25.\(1 + number / 4)", series: "2.25.\(1 + number / 4).\(number % 2)")) }
        documents.append(document(10, study: "2.25.3", series: "2.25.3.0"))
        do {
            let index = try DICOMSQLiteArchiveIndex(path: path)
            try await index.save(documents, in: .instances)
            let all = try await index.entities(in: .instances, identifiedBy: "0020000D", uids: [:], orderedBy: "location", range: 0..<Int.max)
            XCTAssertEqual(all, DICOMArchiveEntityPage(values: ["2.25.3", "2.25.2", "2.25.1"], total: 3))
            let second = try await index.entities(in: .instances, identifiedBy: "0020000D", uids: [:], orderedBy: "location", range: 1..<2)
            XCTAssertEqual(second, DICOMArchiveEntityPage(values: ["2.25.2"], total: 3))
            let beyond = try await index.entities(in: .instances, identifiedBy: "0020000D", uids: [:], orderedBy: "location", range: 5..<9)
            XCTAssertEqual(beyond, DICOMArchiveEntityPage(values: [], total: 3))
            let series = try await index.entities(in: .instances, identifiedBy: "0020000E", uids: ["0020000D": ["2.25.1", "2.25.3"]],
                                                  orderedBy: "location", range: 0..<Int.max)
            XCTAssertEqual(series, DICOMArchiveEntityPage(values: ["2.25.3.0", "2.25.3.1", "2.25.1.1", "2.25.1.0"], total: 4))
            let other = try await index.entities(in: .instances, identifiedBy: "0020000D", uids: [:], orderedBy: "name", range: 0..<1)
            XCTAssertNil(other, "ranked by location only")
            // A document without a series: its series cannot be listed, its study can.
            try await index.save(document(11, study: "2.25.4", series: nil), in: .instances)
            let missing = try await index.entities(in: .instances, identifiedBy: "0020000E", uids: [:], orderedBy: "location", range: 0..<1)
            XCTAssertNil(missing)
            let studies = try await index.entities(in: .instances, identifiedBy: "0020000D", uids: [:], orderedBy: "location", range: 0..<Int.max)
            XCTAssertEqual(studies?.values, ["2.25.4", "2.25.3", "2.25.2", "2.25.1"])
            _ = try await index.delete(["2.25.9.11"], from: .instances)
        }
        // An index written before the rank: it is read from the documents when it opens.
        do {
            var handle: OpaquePointer?
            XCTAssertEqual(sqlite3_open(path, &handle), SQLITE_OK)
            XCTAssertEqual(sqlite3_exec(handle, "DROP INDEX archive_uids_entities; ALTER TABLE archive_uids DROP COLUMN rank;", nil, nil, nil), SQLITE_OK)
            sqlite3_close(handle)
            let reopened = try DICOMSQLiteArchiveIndex(path: path)
            let all = try await reopened.entities(in: .instances, identifiedBy: "0020000D", uids: [:], orderedBy: "location", range: 0..<Int.max)
            XCTAssertEqual(all, DICOMArchiveEntityPage(values: ["2.25.3", "2.25.2", "2.25.1"], total: 3))
        }
    }

    /// Thousands of entries leave together, with the rows that index their UIDs and values.
    func testDeletesManyDocumentsTogether() async throws {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("dcmswift-sqlite-\(UUID().uuidString).db").path
        defer {
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) }
        }
        let index = try DICOMSQLiteArchiveIndex(path: path)
        let uids = (0..<5_000).map { "2.25.8.\($0)" }
        for uid in uids {
            try await index.save(DICOMArchiveDocument(id: uid, attributes: [
                "00080018": ["vr": "UI", "Value": [uid]],
                "00080060": ["vr": "CS", "Value": ["CT"]],
            ], metadata: ["location": "/\(uid).dcm"]), in: .instances)
        }
        let start = Date()
        let removed = try await index.delete(Array(uids.prefix(4_500)) + ["2.25.8.missing"], from: .instances)
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertEqual(removed, 4_500)
        let left = try await index.identifiers(in: .instances, metadata: "location")
        XCTAssertEqual(Set(left.keys), Set(uids.suffix(500)))
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &handle), SQLITE_OK)
        defer { sqlite3_close(handle) }
        for table in ["archive_uids", "archive_values"] {
            var statement: OpaquePointer?
            XCTAssertEqual(sqlite3_prepare_v2(handle, "SELECT count(DISTINCT id) FROM \(table)", -1, &statement, nil), SQLITE_OK)
            XCTAssertEqual(sqlite3_step(statement), SQLITE_ROW)
            XCTAssertEqual(sqlite3_column_int64(statement, 0), 500, table)
            sqlite3_finalize(statement)
        }
        // One transaction: well under the time of one commit per entry. The iOS Simulator of the
        // CI is several times slower (6.8 s): it only has to stay clear of a commit per entry.
        #if targetEnvironment(simulator)
        let bound: TimeInterval = 20
        #else
        let bound: TimeInterval = 2
        #endif
        XCTAssertLessThan(elapsed, bound, "\(elapsed) s")

        // Through the archive, the files kept.
        let archive = DICOMArchive(index: index, store: DICOMFileInstanceStore(directory: FileManager.default.temporaryDirectory))
        let gone = try await archive.remove(Array(uids.suffix(500)), keepingFiles: true)
        XCTAssertEqual(gone, 500)
        let empty = try await index.identifiers(in: .instances, metadata: "location")
        XCTAssertTrue(empty.isEmpty)
    }

    /// Thousands of entries saved in one call, their UIDs and values indexed.
    func testSavesManyDocumentsTogether() async throws {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("dcmswift-sqlite-\(UUID().uuidString).db").path
        defer {
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) }
        }
        let index = try DICOMSQLiteArchiveIndex(path: path)
        let uids = (0..<5_000).map { "2.25.9.\($0)" }
        let documents = uids.map { uid in
            DICOMArchiveDocument(id: uid, attributes: [
                "00080018": ["vr": "UI", "Value": [uid]],
                "00080060": ["vr": "CS", "Value": ["CT"]],
            ], metadata: ["location": "/\(uid).dcm"])
        }
        try await index.save(documents, in: .instances)
        let saved = try await index.identifiers(in: .instances, metadata: "location")
        XCTAssertEqual(Set(saved.keys), Set(uids))
        let found = try await index.documents(in: .instances, matching: DICOMQuery(identifier: ["00080060": ["vr": "CS", "Value": ["CT"]]]))
        XCTAssertEqual(found.count, 5_000)
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &handle), SQLITE_OK)
        defer { sqlite3_close(handle) }
        for table in ["archive_uids", "archive_values"] {
            var statement: OpaquePointer?
            XCTAssertEqual(sqlite3_prepare_v2(handle, "SELECT count(DISTINCT id) FROM \(table)", -1, &statement, nil), SQLITE_OK)
            XCTAssertEqual(sqlite3_step(statement), SQLITE_ROW)
            XCTAssertEqual(sqlite3_column_int64(statement, 0), 5_000, table)
            sqlite3_finalize(statement)
        }
        // Through the archive: records indexed together, saved again in place.
        let archive = DICOMArchive(index: index, store: DICOMFileInstanceStore(directory: FileManager.default.temporaryDirectory))
        let record = DICOMArchive.Record(location: "/moved.dcm", sopClassUID: "1.2.840.10008.5.1.4.1.1.2",
                                         transferSyntaxUID: "1.2.840.10008.1.2.1", attributes: ["SOPInstanceUID": uids[0]])
        try await archive.index([record])
        let moved = try await index.identifiers(in: .instances, metadata: "location")
        XCTAssertEqual(moved[uids[0]], "/moved.dcm")
        XCTAssertEqual(moved.count, 5_000)
    }

    /// The statements are prepared once and run again (rw/dicomix#301): the same query does not add
    /// one, the cache stays under its limit, a long list of values is not kept, and an index released
    /// with its statements kept opens again.
    func testKeepsItsStatementsPrepared() async throws {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("dcmswift-sqlite-\(UUID().uuidString).db").path
        defer {
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) }
        }
        do {
            let index = try DICOMSQLiteArchiveIndex(path: path)
            let uids = (0..<300).map { "2.25.11.\($0)" }
            try await index.save(uids.map { uid in
                DICOMArchiveDocument(id: uid, attributes: [
                    "00080018": ["vr": "UI", "Value": [uid]],
                    "00100010": ["vr": "PN", "Value": [["Alphabetic": "DOE^\(uid.suffix(1))"]]],
                ], metadata: ["location": "/\(uid).dcm"])
            }, in: .instances)
            let byName = DICOMQuery(identifier: ["00100010": ["vr": "PN", "Value": [["Alphabetic": "DOE^7*"]]]])
            let first = try await index.documents(in: .instances, matching: byName).map(\.id)
            let kept = await index.preparedStatementCount
            for _ in 0..<5 {
                let again = try await index.documents(in: .instances, matching: byName).map(\.id)
                XCTAssertEqual(again, first)
            }
            let keptAfter = await index.preparedStatementCount
            XCTAssertEqual(keptAfter, kept, "the same query prepares no other statement")
            XCTAssertEqual(first.count, 30)

            // Lists of every length: as many statements as lengths, the cache bounded.
            for length in 1...200 {
                let found = try await index.documents(in: .instances, matching: DICOMQuery(identifier: [
                    "00080018": ["vr": "UI", "Value": Array(uids.prefix(length))],
                ]))
                XCTAssertEqual(found.count, length)
                let count = await index.preparedStatementCount
                XCTAssertLessThanOrEqual(count, DICOMSQLiteArchiveIndex.keptStatements)
            }
            // A statement longer than those kept is finalized after use.
            let before = await index.preparedStatementCount
            let long = try await index.documents(in: .instances, matching: DICOMQuery(identifier: [
                "00080018": ["vr": "UI", "Value": uids + (0..<2_000).map { "2.25.12.\($0)" }],
            ]))
            XCTAssertEqual(long.count, 300)
            let after = await index.preparedStatementCount
            XCTAssertEqual(after, before)

            // Writes and a failed replace leave the statements reusable.
            let read = try await index.document(uids[0], in: .instances)
            var stale = try XCTUnwrap(read)
            stale.metadata["location"] = "/a.dcm"
            _ = try await index.replace(stale, in: .instances)
            do {
                _ = try await index.replace(stale, in: .instances)
                XCTFail("stale version was accepted")
            } catch DICOMArchiveError.conflict {}
            let deleted = try await index.delete(uids[1], from: .instances)
            XCTAssertTrue(deleted)
            let remaining = try await index.identifiers(in: .instances, metadata: "location")
            XCTAssertEqual(remaining.count, 299)
            XCTAssertEqual(remaining[uids[0]], "/a.dcm")
        }
        // Released with its statements kept: opened again, its documents are there.
        let reopened = try DICOMSQLiteArchiveIndex(path: path)
        let stored = try await reopened.identifiers(in: .instances, metadata: "location")
        XCTAssertEqual(stored.count, 299)
    }

    /// An index that reads its pages by the protocol's default: the SQLite index, without its own pages.
    private struct DefaultPages: DICOMArchiveIndex {
        let base: DICOMSQLiteArchiveIndex
        func insert(_ document: DICOMArchiveDocument, into collection: DICOMArchiveCollection) async throws {
            try await base.insert(document, into: collection)
        }
        func save(_ document: DICOMArchiveDocument, in collection: DICOMArchiveCollection) async throws {
            try await base.save(document, in: collection)
        }
        func replace(_ document: DICOMArchiveDocument, in collection: DICOMArchiveCollection) async throws -> Int {
            try await base.replace(document, in: collection)
        }
        func document(_ id: String, in collection: DICOMArchiveCollection) async throws -> DICOMArchiveDocument? {
            try await base.document(id, in: collection)
        }
        func delete(_ id: String, from collection: DICOMArchiveCollection) async throws -> Bool {
            try await base.delete(id, from: collection)
        }
        func documents(in collection: DICOMArchiveCollection, matching query: DICOMQuery) async throws -> [DICOMArchiveDocument] {
            try await base.documents(in: collection, matching: query)
        }
    }

    /// Every page of `query`, read after the last identifier of the one before.
    private func pages(_ index: any DICOMArchiveIndex, _ query: DICOMQuery, size: Int) async throws -> [[String]] {
        var pages: [[String]] = []
        var last: String?
        while true {
            let page = try await index.documents(in: .instances, matching: query, after: last, limit: size).map(\.id)
            guard let end = page.last else { return pages }
            pages.append(page)
            last = end
        }
    }

    /// The pages read in SQL are those of the protocol's default (rw/dicomix#531): same documents,
    /// same order, none in two pages, the last partial, with or without a filter.
    func testReadsPagesAsTheDefault() async throws {
        let index = try DICOMSQLiteArchiveIndex(path: ":memory:")
        let documents = queryDocuments(250)
        try await index.save(documents, in: .instances)
        try await index.save(DICOMArchiveDocument(id: "2.25.8.3x", attributes: [:]), in: .worklist)
        let reference = DefaultPages(base: index)
        let queries = [DICOMQuery(conditions: [])] + queryKeys.map { DICOMQuery(identifier: $0) }
        for query in queries {
            for size in [1, 7, 100, 1_000] {
                let sql = try await pages(index, query, size: size)
                let fallback = try await pages(reference, query, size: size)
                XCTAssertEqual(sql, fallback, "pages of \(size)")
                let read = sql.flatMap { $0 }
                let expected = try await index.documents(in: .instances, matching: query).map(\.id)
                XCTAssertEqual(read, expected, "the documents of the query, in their order")
                XCTAssertEqual(Set(read).count, read.count, "none in two pages")
                XCTAssertTrue(sql.dropLast().allSatisfy { $0.count == size })
                if let last = sql.last { XCTAssertTrue((1...size).contains(last.count)) }
            }
        }
        let all = try await index.documents(in: .instances, matching: DICOMQuery(conditions: []), after: nil, limit: 251)
        XCTAssertEqual(all.count, 250, "the collection, not the others")
    }

    /// A page decodes its documents alone: those outside it are not read, even unreadable.
    func testReadsAPageWithoutDecodingTheOthers() async throws {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("dcmswift-sqlite-\(UUID().uuidString).db").path
        defer {
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) }
        }
        let index = try DICOMSQLiteArchiveIndex(path: path)
        try await index.save((0..<10).map { DICOMArchiveDocument(id: "task.\($0)", attributes: [:]) }, in: .unifiedProcedureSteps)
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &handle), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(handle, "UPDATE archive_documents SET attributes=X'7B' WHERE id IN ('task.2','task.9')", nil, nil, nil), SQLITE_OK)
        sqlite3_close(handle)
        let all = DICOMQuery(conditions: [])
        let first = try await index.documents(in: .unifiedProcedureSteps, matching: all, after: nil, limit: 2).map(\.id)
        XCTAssertEqual(first, ["task.0", "task.1"])
        let middle = try await index.documents(in: .unifiedProcedureSteps, matching: all, after: "task.2", limit: 6).map(\.id)
        XCTAssertEqual(middle, ["task.3", "task.4", "task.5", "task.6", "task.7", "task.8"])
        do {
            _ = try await index.documents(in: .unifiedProcedureSteps, matching: all)
            XCTFail("the whole collection decodes the unreadable documents")
        } catch {}
    }
}
