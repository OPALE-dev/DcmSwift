import DcmSwift
import DcmSwiftArchiveConformance
import DcmSwiftSQLite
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
}
