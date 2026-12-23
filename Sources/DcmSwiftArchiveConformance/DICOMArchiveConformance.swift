import DcmSwift
import Foundation

/// Checks that a `DICOMArchiveIndex` behaves as DcmSwift's services expect.
/// It needs no test framework: call `check` from XCTest, Swift Testing, or
/// a command, with a factory of empty indexes.
///
/// ```swift
/// func testConformance() async throws {
///     try await DICOMArchiveConformance.check { try await MySQLIndex.makeEmpty() }
/// }
/// ```
public enum DICOMArchiveConformance {
    public struct Failure: Error, CustomStringConvertible {
        public let description: String
    }

    /// Runs every check, each on a new empty index; throws the first
    /// failure.
    public static func check(_ makeIndex: () async throws -> DICOMArchiveIndex) async throws {
        try await documents(makeIndex())
        try await versions(makeIndex())
        try await collections(makeIndex())
        try await queries(makeIndex())
        try await metadataLookup(makeIndex())
        try await summaries(makeIndex())
        try await pages(makeIndex())
    }

    static func expect(_ condition: Bool, _ message: @autoclosure () -> String) throws {
        if !condition { throw Failure(description: message()) }
    }

    static func expectError(_ expected: DICOMArchiveError, _ body: () async throws -> Void) async throws {
        do {
            try await body()
        } catch let error as DICOMArchiveError {
            try expect(error == expected, "expected \(expected), got \(error)")
            return
        }
        throw Failure(description: "expected \(expected), got no error")
    }

    static func attribute(_ vr: String, _ values: [Any]) -> [String: Any] {
        values.isEmpty ? ["vr": vr] : ["vr": vr, "Value": values]
    }

    /// Insertion, reading, saving, deletion, and identifiers with any
    /// character.
    static func documents(_ index: DICOMArchiveIndex) async throws {
        let collection = DICOMArchiveCollection.instances
        let id = "1.2.826.0.1.3680043.2.1125.1"
        let document = DICOMArchiveDocument(
            id: id, attributes: ["00100010": attribute("PN", [["Alphabetic": "Müller^Hans"]])],
            metadata: ["location": "a/b.dcm"])
        try await index.insert(document, into: collection)
        let read = try await index.document(id, in: collection)
        try expect(read?.id == id, "an inserted document is read back")
        try expect(read?.metadata == ["location": "a/b.dcm"], "metadata are kept")
        try expect(read?.version == 1, "an inserted document has version 1, not \(read?.version ?? 0)")
        let name = ((read?.attributes["00100010"] as? [String: Any])?["Value"] as? [[String: Any]])?.first?["Alphabetic"]
        try expect(name as? String == "Müller^Hans", "attributes are kept, Unicode included")
        try await expectError(.duplicate(id)) { try await index.insert(document, into: collection) }

        var changed = document
        changed.metadata = ["location": "c.dcm"]
        try await index.save(changed, in: collection)
        try expect(try await index.document(id, in: collection)?.metadata["location"] == "c.dcm", "save replaces")

        let odd = "a/b c:é?"
        try await index.save(DICOMArchiveDocument(id: odd, attributes: [:]), in: collection)
        try expect(try await index.document(odd, in: collection) != nil, "identifiers may hold any character")

        try expect(try await index.delete(id, from: collection), "delete reports an existing document")
        try expect(try await index.document(id, in: collection) == nil, "a deleted document is gone")
        try expect(!(try await index.delete(id, from: collection)), "delete reports a missing document")

        // Several at once, missing ones and other collections left alone.
        for n in 1...3 { try await index.save(DICOMArchiveDocument(id: "many.\(n)", attributes: [:]), in: collection) }
        try await index.save(DICOMArchiveDocument(id: "many.1", attributes: [:]), in: .worklist)
        let removed = try await index.delete(["many.1", "many.2", "missing"], from: collection)
        try expect(removed == 2, "a deletion of several reports those that existed, not \(removed)")
        try expect(try await index.document("many.2", in: collection) == nil, "documents deleted together are gone")
        try expect(try await index.document("many.3", in: collection) != nil, "a document not listed stays")
        try expect(try await index.document("many.1", in: .worklist) != nil, "a deletion of several leaves other collections alone")
        try expect(try await index.delete([], from: collection) == 0, "an empty deletion removes nothing")

        // Several saved at once: new ones added, existing ones replaced, the last of an identifier kept.
        try await index.save([
            DICOMArchiveDocument(id: "many.3", attributes: [:], metadata: ["n": "replaced"]),
            DICOMArchiveDocument(id: "many.4", attributes: [:], metadata: ["n": "first"]),
            DICOMArchiveDocument(id: "many.4", attributes: [:], metadata: ["n": "last"]),
        ], in: collection)
        try expect(try await index.document("many.3", in: collection)?.metadata["n"] == "replaced",
                   "a save of several replaces an existing document")
        try expect(try await index.document("many.4", in: collection)?.metadata["n"] == "last",
                   "a save of several keeps the last document of an identifier")
        try await index.save([], in: collection)
    }

    /// Optimistic concurrency of `replace`.
    static func versions(_ index: DICOMArchiveIndex) async throws {
        let collection = DICOMArchiveCollection.performedProcedureSteps
        let id = "step"
        try await expectError(.notFound(id)) {
            try await index.replace(DICOMArchiveDocument(id: id, attributes: [:], version: 1), in: collection)
        }
        try await index.insert(DICOMArchiveDocument(id: id, attributes: [:]), into: collection)
        var read = try await index.document(id, in: collection)!
        read.metadata = ["state": "A"]
        let next = try await index.replace(read, in: collection)
        try expect(next == read.version + 1, "replace returns the next version")
        try expect(try await index.document(id, in: collection)?.version == next, "replace stores the next version")
        read.metadata = ["state": "B"]
        try await expectError(.conflict(id)) { try await index.replace(read, in: collection) }
        try expect(try await index.document(id, in: collection)?.metadata["state"] == "A",
                   "a conflicting replacement changes nothing")
    }

    /// Collections do not share identifiers.
    static func collections(_ index: DICOMArchiveIndex) async throws {
        let document = DICOMArchiveDocument(id: "same", attributes: [:])
        try await index.insert(document, into: .worklist)
        try await index.insert(document, into: .unifiedProcedureSteps)
        try expect(try await index.delete("same", from: .worklist), "a document is deleted from its collection")
        try expect(try await index.document("same", in: .unifiedProcedureSteps) != nil,
                   "a deletion leaves other collections alone")
        let other = try await index.documents(in: .worklist, matching: DICOMQuery(conditions: []))
        try expect(other.isEmpty, "an emptied collection has no documents")
    }

    /// `documents(in:metadata:oneOf:)` returns exactly the documents whose
    /// metadata value is listed, as UPS subscriptions are looked up.
    static func metadataLookup(_ index: DICOMArchiveIndex) async throws {
        let collection = DICOMArchiveCollection.unifiedProcedureStepSubscriptions
        for (ae, uid) in [("A", "1.2.3"), ("B", "1.2.3"), ("A", "1.2.4"), ("C", DICOMSOPClass.upsGlobalSubscription)] {
            try await index.insert(DICOMArchiveDocument(id: ae + "|" + uid, attributes: [:],
                metadata: ["ae": ae, "uid": uid, "lock": "FALSE"]), into: collection)
        }
        let one = try await index.documents(in: collection, metadata: "uid", oneOf: ["1.2.3"]).map(\.id)
        try expect(one.sorted() == ["A|1.2.3", "B|1.2.3"], "metadata lookup found \(one)")
        let two = try await index.documents(in: collection, metadata: "uid",
                                            oneOf: ["1.2.4", DICOMSOPClass.upsGlobalSubscription]).map(\.id)
        try expect(two.sorted() == ["A|1.2.4", "C|" + DICOMSOPClass.upsGlobalSubscription], "metadata lookup found \(two)")
        try expect(try await index.documents(in: collection, metadata: "uid", oneOf: ["9"]).isEmpty,
                   "metadata lookup finds nothing for an unknown value")
    }

    /// `summaries(in:groupedBy:values:)`, when the index computes it, counts
    /// every document of each entity and only non-empty values; nil is the
    /// default, the services then count the documents themselves. So does
    /// `entities(in:identifiedBy:uids:orderedBy:range:)` list them.
    static func summaries(_ index: DICOMArchiveIndex) async throws {
        let collection = DICOMArchiveCollection.instances
        let study = "1.2.826.0.1.3680043.2.1125.302"
        let other = "1.2.826.0.1.3680043.2.1125.303"
        let instances: [(String, String, String, [String], String)] = [
            ("1", study, ".1", ["CT"], DICOMSOPClass.storage[0]),
            ("2", study, ".1", ["CT"], DICOMSOPClass.storage[0]),
            ("3", study, ".2", ["PT", "CT"], DICOMSOPClass.storage[1]),
            ("4", study, ".3", [], DICOMSOPClass.storage[1]),
            ("5", other, ".1", ["MR"], DICOMSOPClass.storage[2]),
        ]
        for (number, studyUID, series, modalities, sopClass) in instances {
            let uid = "1.2.826.0.1.3680043.2.1125.304.\(number)"
            try await index.save(DICOMArchiveDocument(id: uid, attributes: [
                "00080016": attribute("UI", [sopClass]), "00080018": attribute("UI", [uid]),
                "00080060": attribute("CS", modalities), "0020000D": attribute("UI", [studyUID]),
                "0020000E": attribute("UI", [studyUID + series]),
            ], metadata: ["location": uid]), in: collection)
        }
        // The entities, when the index lists them: ordered by their first location, a page at a time.
        if let page = try await index.entities(in: collection, identifiedBy: "0020000D", uids: [:], orderedBy: "location", range: 0..<Int.max) {
            try expect(page == DICOMArchiveEntityPage(values: [study, other], total: 2), "the studies, by location: \(page)")
            let second = try await index.entities(in: collection, identifiedBy: "0020000D", uids: [:], orderedBy: "location", range: 1..<2)
            try expect(second == DICOMArchiveEntityPage(values: [other], total: 2), "the second page of studies")
            let series = try await index.entities(in: collection, identifiedBy: "0020000E", uids: ["0020000D": [study]],
                                                  orderedBy: "location", range: 0..<Int.max)
            try expect(series == DICOMArchiveEntityPage(values: [study + ".1", study + ".2", study + ".3"], total: 3),
                       "the series of a study: \(String(describing: series))")
            // By a Modality, when the index lists them so.
            if let found = try await index.entities(in: collection, identifiedBy: "0020000D", uids: ["00080060": ["MR", "NM"]],
                                                    orderedBy: "location", range: 0..<Int.max) {
                try expect(found == DICOMArchiveEntityPage(values: [other], total: 1), "the studies of a Modality: \(found)")
            }
            let several = try await index.entities(in: collection, identifiedBy: "0020000E", uids: ["00080060": ["PT"]],
                                                   orderedBy: "location", range: 0..<Int.max)
            try expect(several == nil, "a Modality held among several is left to the services")
            if let found = try await index.entities(in: collection, identifiedBy: "0020000D", uids: ["00080061": ["PT"]],
                                                    orderedBy: "location", range: 0..<Int.max) {
                try expect(found == DICOMArchiveEntityPage(values: [study], total: 1), "the studies by Modalities in Study: \(found)")
            }
        }
        guard let found = try await index.summaries(in: collection, groupedBy: "0020000D", values: [study, other, "9.9"]) else {
            return
        }
        try expect(found.count == 2, "summaries of the two studies held, not \(found.keys.sorted())")
        try expect(found[study] == DICOMArchiveEntitySummary(
            instances: 4, series: 3, studies: 1, modalities: ["CT", "PT"],
            sopClasses: [DICOMSOPClass.storage[0], DICOMSOPClass.storage[1]].sorted()),
                   "summary of a study: \(String(describing: found[study]))")
        try expect(found[other]?.instances == 1 && found[other]?.modalities == ["MR"], "summary of another study")
        let series = try await index.summaries(in: collection, groupedBy: "0020000E", values: [study + ".1"])
        try expect(series?[study + ".1"]?.instances == 2 && series?[study + ".1"]?.series == 1, "summary of a series")
        let none = try await index.summaries(in: collection, groupedBy: "0020000D", values: [])
        try expect(none?.isEmpty == true, "no summary for no value")
    }

    // MARK: Queries

    /// Worklist items covering every kind of condition.
    static let items: [[String: Any]] = [
        item("DOE^JANE", "P1", "CT1", "CT", "20240706", "080000", physician: "SMITH^ANN", accession: "A1"),
        item("DOE^JOHN", "P2", "CT1", "CT", "20240705", "113000", physician: "SMITH^ANN", accession: "A2"),
        item("ROE^RICHARD", "P3", "MR1", "MR", "20240707", "190000", physician: "JONES^BOB", accession: "A3"),
        item("Müller^Hans=ミュラー^ハンス", "P4", "MR1", "MR", "20240707", "170000", physician: "", accession: "A4"),
        item("MOE^ANNA", "P5", "US1", "US", "2024.07.08", "09:30:00", physician: "", accession: ""),
        item("NOE^PAT", "P6", "CT2", "CT\\PT", "20240704", "235959.5", physician: "SMITH^ANN", accession: "A6",
             weight: "70.0"),
    ]

    static func item(
        _ name: String, _ id: String, _ station: String, _ modality: String, _ date: String, _ time: String,
        physician: String, accession: String, weight: String = ""
    ) -> [String: Any] {
        [
            "00080005": attribute("CS", ["ISO_IR 192"]),
            "00080050": attribute("SH", accession.isEmpty ? [] : [accession]),
            "00100010": attribute("PN", [name.split(separator: "=").count > 1
                ? ["Alphabetic": String(name.split(separator: "=")[0]), "Ideographic": String(name.split(separator: "=")[1])]
                : ["Alphabetic": name]]),
            "00100020": attribute("LO", [id]),
            "00101030": attribute("DS", weight.isEmpty ? [] : [weight]),
            "0020000D": attribute("UI", ["1.2.826.0.1.3680043.2.1125.\(id.dropFirst())"]),
            "00400100": attribute("SQ", [[
                "00080060": attribute("CS", modality.split(separator: "\\").map(String.init)),
                "00400001": attribute("AE", [station]),
                "00400002": attribute("DA", [date]),
                "00400003": attribute("TM", [time]),
                "00400006": attribute("PN", physician.isEmpty ? [] : [["Alphabetic": physician]]),
                "00400009": attribute("SH", ["SPS\(id)"]),
            ]]),
        ]
    }

    static func step(_ keys: [String: [String: Any]]) -> [String: Any] {
        ["00400100": attribute("SQ", [keys])]
    }

    /// Identifiers and the items they match, by Patient ID.
    static let cases: [(String, [String: Any], [String])] = [
        ("all", [:], ["P1", "P2", "P3", "P4", "P5", "P6"]),
        ("patient id", ["00100020": attribute("LO", ["P3"])], ["P3"]),
        ("UID list", ["0020000D": attribute("UI", ["1.2.826.0.1.3680043.2.1125.1", "1.2.826.0.1.3680043.2.1125.4"])],
         ["P1", "P4"]),
        ("name wild card, case and accents", ["00100010": attribute("PN", [["Alphabetic": "muller*"]])], ["P4"]),
        ("ideographic group", ["00100010": attribute("PN", [["Alphabetic": "ミュラー*"]])], ["P4"]),
        ("name single character", ["00100010": attribute("PN", [["Alphabetic": "?OE^JANE"]])], ["P1"]),
        ("multi-valued modality", step(["00080060": attribute("CS", ["PT"])]), ["P6"]),
        ("station wild card", step(["00400001": attribute("AE", ["CT*"])]), ["P1", "P2", "P6"]),
        ("station case", step(["00400001": attribute("AE", ["ct1"])]), []),
        ("date single, retired form stored", step(["00400002": attribute("DA", ["20240708"])]), ["P5"]),
        ("date range", step(["00400002": attribute("DA", ["20240705-20240707"])]), ["P1", "P2", "P3", "P4"]),
        ("date open low", step(["00400002": attribute("DA", ["-20240705"])]), ["P2", "P6"]),
        ("time precision", step(["00400003": attribute("TM", ["2359"])]), ["P6"]),
        ("time range", step(["00400003": attribute("TM", ["0800-1200"])]), ["P1", "P2", "P5"]),
        ("combined date and time", step([
            "00400002": attribute("DA", ["20240705-20240707"]), "00400003": attribute("TM", ["1000-1800"]),
        ]), ["P1", "P2", "P4"]),
        ("unknown value", ["00080050": attribute("SH", ["A*"])], ["P1", "P2", "P3", "P4", "P6"]),
        ("physician unknown", step(["00400006": attribute("PN", [["Alphabetic": "*"]])]),
         ["P1", "P2", "P3", "P4", "P5", "P6"]),
        ("number", ["00101030": attribute("DS", ["70"])], ["P6"]),
        ("same Item", step([
            "00080060": attribute("CS", ["CT"]), "00400001": attribute("AE", ["CT2"]),
        ]), ["P6"]),
    ]

    /// `documents(in:matching:)` returns at least every matching document.
    static func queries(_ index: DICOMArchiveIndex) async throws {
        for (offset, item) in items.enumerated() {
            try await index.insert(DICOMArchiveDocument(id: "item\(offset)", attributes: item), into: .worklist)
        }
        let matcher = DICOMQueryMatcher.modalityWorklist
        for (name, identifier, expected) in cases {
            let candidates = try await index.documents(
                in: .worklist, matching: DICOMQuery(identifier: identifier, matcher: matcher))
            let found = candidates.compactMap { document -> String? in
                guard matcher.match(identifier, against: document.attributes) != nil else { return nil }
                return ((document.attributes["00100020"] as? [String: Any])?["Value"] as? [Any])?.first as? String
            }.sorted()
            try expect(found == expected, "query \"\(name)\" found \(found), expected \(expected)")
        }
    }

    /// `documents(in:matching:after:limit:)` reads, page after page, the documents of
    /// `documents(in:matching:)` in the order of their identifiers: none twice, none missed,
    /// the last page partial, the other collections left alone.
    static func pages(_ index: DICOMArchiveIndex) async throws {
        let collection = DICOMArchiveCollection.unifiedProcedureSteps
        // Identifiers whose order by bytes differs from the order of numbers, and from Unicode's.
        let ids = (0..<11).map { "1.2.826.0.1.3680043.2.1125.\($0)" } + ["é", "z", "Z", "a b"]
        for id in ids.reversed() { try await index.save(DICOMArchiveDocument(id: id, attributes: [:]), in: collection) }
        try await index.save(DICOMArchiveDocument(id: "other", attributes: [:]), in: .worklist)
        let all = DICOMQuery(conditions: [])
        var read: [String] = []
        var last: String?
        while true {
            let page = try await index.documents(in: collection, matching: all, after: last, limit: 4).map(\.id)
            try expect(page.count <= 4, "a page of 4 holds \(page.count) documents")
            guard let end = page.last else { break }
            read += page
            last = end
        }
        let sorted = ids.sorted(by: DICOMArchiveDocument.identifierPrecedes)
        try expect(read == sorted, "the pages read \(read), expected \(sorted)")
        try expect(try await index.documents(in: collection, matching: all, after: sorted[12], limit: 4).map(\.id)
                   == Array(sorted[13...]), "the last page is partial")
        try expect(try await index.documents(in: collection, matching: all, after: nil, limit: 0).isEmpty, "a page of none")
        try expect(try await index.documents(in: collection, matching: all, after: "1.2.826.0.1.3680043.2.1125.10a", limit: 1)
                   .map(\.id) == ["1.2.826.0.1.3680043.2.1125.2"], "a page after an identifier that is not stored")

        // A filter: the page keeps the documents that may match, the matcher the others.
        let matcher = DICOMQueryMatcher.modalityWorklist
        for (offset, item) in items.enumerated() {
            try await index.save(DICOMArchiveDocument(id: "item\(offset)", attributes: item), in: .worklist)
        }
        for (name, identifier, expected) in cases {
            let query = DICOMQuery(identifier: identifier, matcher: matcher)
            var found: [String] = []
            var after: String?
            while true {
                let page = try await index.documents(in: .worklist, matching: query, after: after, limit: 2)
                guard let end = page.last else { break }
                found += page.compactMap { document -> String? in
                    guard matcher.match(identifier, against: document.attributes) != nil else { return nil }
                    return ((document.attributes["00100020"] as? [String: Any])?["Value"] as? [Any])?.first as? String
                }
                after = end.id
            }
            try expect(found == expected, "query \"\(name)\" by pages found \(found), expected \(expected)")
        }
    }
}
