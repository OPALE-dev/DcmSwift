import CSQLite
import DcmSwift
import Dispatch
import Foundation

/// The connection and the statements kept prepared on it. Used only from the
/// isolation of its index (an actor): the statements are finalized before the
/// connection is closed, which `sqlite3_close` requires.
private final class SQLiteConnection: @unchecked Sendable {
    let handle: OpaquePointer
    /// The statements prepared, by their SQL, ready to run again.
    var statements: [String: OpaquePointer] = [:]
    init(_ handle: OpaquePointer) { self.handle = handle }
    deinit {
        for statement in statements.values { sqlite3_finalize(statement) }
        sqlite3_close(handle)
    }
}

/// Runs the jobs of an index on a queue of its own: SQLite blocks its thread on the disk and on its locks, and the
/// threads Swift tasks share are too few to be held so.
private final class SQLiteQueue: SerialExecutor {
    private let queue = DispatchQueue(label: "DcmSwift.DICOMSQLiteArchiveIndex")

    func enqueue(_ job: UnownedJob) {
        let executor = asUnownedSerialExecutor()
        queue.async { job.runSynchronously(on: executor) }
    }

    func asUnownedSerialExecutor() -> UnownedSerialExecutor { UnownedSerialExecutor(ordinary: self) }
}

/// A standalone SQLite archive index. It keeps one JSON document per
/// collection/identifier and indexes top-level UI values, and the values of
/// the usual query keys (`indexedKeys`), for safe C-FIND candidate pruning:
/// equality, the literal start of a wild card or a name, and date ranges.
/// What it cannot narrow is left to DcmSwift's exact matcher.
///
/// The schema is created on open. A SQLite transaction makes each mutation
/// atomic across processes; `replace` compares the stored document version.
public actor DICOMSQLiteArchiveIndex: DICOMArchiveIndex {
    public let path: String
    private let connection: SQLiteConnection
    private let queue = SQLiteQueue()

    /// The index runs on a queue of its own, not on the threads Swift tasks share.
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    public init(path: String) throws {
        self.path = path
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK, let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "cannot open SQLite"
            if let handle { sqlite3_close(handle) }
            throw SQLiteArchiveError(message)
        }
        // Another connection to the same file (an application's own tables) waits in short steps,
        // not the milliseconds of `sqlite3_busy_timeout`: about 5 s in all.
        sqlite3_busy_handler(handle, { _, attempt in
            guard attempt < 25_000 else { return 0 }
            usleep(attempt < 100 ? 50 : 200)
            return 1
        }, nil)
        do {
            try Self.execute(handle, "PRAGMA foreign_keys = ON")
            // Readers beside the writer, and one sync per checkpoint rather than per instance stored:
            // a power failure may lose the last commits, never the consistency of the index.
            try Self.execute(handle, "PRAGMA journal_mode = WAL")
            try Self.execute(handle, "PRAGMA synchronous = NORMAL")
            try Self.execute(handle, "CREATE TABLE IF NOT EXISTS archive_documents (collection TEXT NOT NULL, id TEXT NOT NULL, version INTEGER NOT NULL, attributes BLOB NOT NULL, metadata BLOB NOT NULL, PRIMARY KEY (collection,id))")
            try Self.execute(handle, "CREATE TABLE IF NOT EXISTS archive_uids (collection TEXT NOT NULL, id TEXT NOT NULL, tag TEXT NOT NULL, value TEXT NOT NULL, PRIMARY KEY (collection,id,tag,value), FOREIGN KEY (collection,id) REFERENCES archive_documents(collection,id) ON DELETE CASCADE)")
            try Self.execute(handle, "CREATE INDEX IF NOT EXISTS archive_uids_find ON archive_uids(collection,tag,value,id)")
            // The rank of the document of each UID (its location): the entities of a UID are listed
            // and ordered at their level, a page at a time. An index written before gets it here.
            if try !Self.columns(handle, "archive_uids").contains("rank") {
                try Self.execute(handle, "BEGIN IMMEDIATE")
                do {
                    try Self.execute(handle, "ALTER TABLE archive_uids ADD COLUMN rank TEXT")
                    try Self.execute(handle, "UPDATE archive_uids SET rank=(SELECT json_extract(CAST(d.metadata AS TEXT), '$.\(Self.rankedMetadata)') FROM archive_documents d WHERE d.collection=archive_uids.collection AND d.id=archive_uids.id)")
                    try Self.execute(handle, "COMMIT")
                } catch {
                    try? Self.execute(handle, "ROLLBACK")
                    throw error
                }
            }
            try Self.execute(handle, "CREATE INDEX IF NOT EXISTS archive_uids_entities ON archive_uids(collection,tag,value,rank)")
            // The values of the query keys: text as stored, names folded, dates as their first moment.
            try Self.execute(handle, "CREATE TABLE IF NOT EXISTS archive_values (collection TEXT NOT NULL, id TEXT NOT NULL, tag TEXT NOT NULL, value TEXT, moment INTEGER, FOREIGN KEY (collection,id) REFERENCES archive_documents(collection,id) ON DELETE CASCADE)")
            try Self.execute(handle, "CREATE INDEX IF NOT EXISTS archive_values_text ON archive_values(collection,tag,value,id)")
            try Self.execute(handle, "CREATE INDEX IF NOT EXISTS archive_values_moment ON archive_values(collection,tag,moment,id)")
            try Self.execute(handle, "CREATE INDEX IF NOT EXISTS archive_values_document ON archive_values(collection,id)")
            try Self.execute(handle, "CREATE TABLE IF NOT EXISTS archive_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL)")
        } catch {
            sqlite3_close(handle)
            throw error
        }
        connection = SQLiteConnection(handle)
    }

    /// Whether the values of the documents were checked against `valuesVersion`: at the first use.
    private var valuesChecked = false

    /// The query keys whose values are indexed, by tag, with their VR: those
    /// of the patient, study and series levels that queries constrain most.
    public static let indexedKeys: [String: String] = [
        "00100010": "PN", "00100020": "LO", "00100030": "DA", "00100040": "CS",
        "00080020": "DA", "00080050": "SH", "00080090": "PN", "00081030": "LO", "00200010": "SH",
        "00080060": "CS", "00080061": "CS", "0008103E": "LO",
    ]
    /// Raised when `indexedKeys` or the form of their values changes: the values are indexed again.
    static let valuesVersion = "1"

    /// Indexes the values of the documents written before `archive_values`, or with another `valuesVersion`.
    private func indexValuesIfNeeded() throws {
        guard !valuesChecked else { return }
        valuesChecked = true
        let current: String? = try {
            let read = try prepare("SELECT value FROM archive_meta WHERE key='values_version'")
            defer { release(read) }
            return try step(read) == SQLITE_ROW ? sqlite3_column_text(read, 0).map { String(cString: $0) } : nil
        }()
        guard current != Self.valuesVersion else { return }
        try transaction {
            try Self.execute(db, "DELETE FROM archive_values")
            let all = try prepare("SELECT id,version,attributes,metadata,collection FROM archive_documents")
            defer { release(all) }
            while try step(all) == SQLITE_ROW {
                let document = try decode(all)
                guard let collection = sqlite3_column_text(all, 4).map({ String(cString: $0) }) else { continue }
                try writeValues(document, collection: DICOMArchiveCollection(rawValue: collection), replacing: false)
            }
            try Self.execute(db, "INSERT OR REPLACE INTO archive_meta(key,value) VALUES('values_version','\(Self.valuesVersion)')")
        }
    }

    /// The rows of `archive_values` for a document: each value of an indexed key.
    private func writeValues(_ document: DICOMArchiveDocument, collection: DICOMArchiveCollection, replacing: Bool = true) throws {
        if replacing {
            let remove = try prepare("DELETE FROM archive_values WHERE collection=? AND id=?")
            defer { release(remove) }
            try bind(collection.rawValue, to: remove, at: 1)
            try bind(document.id, to: remove, at: 2)
            _ = try step(remove)
        }
        let insert = try prepare("INSERT INTO archive_values(collection,id,tag,value,moment) VALUES(?,?,?,?,?)")
        defer { release(insert) }
        func add(_ tag: String, value: String?, moment: Int?) throws {
            sqlite3_reset(insert)
            sqlite3_clear_bindings(insert)
            try bind(collection.rawValue, to: insert, at: 1)
            try bind(document.id, to: insert, at: 2)
            try bind(tag, to: insert, at: 3)
            if let value { try bind(value, to: insert, at: 4) }
            if let moment { sqlite3_bind_int64(insert, 5, Int64(moment)) }
            _ = try step(insert)
        }
        for (tag, vr) in Self.indexedKeys {
            guard let item = document.attributes[tag] as? [String: Any] else { continue }
            var stored: Set<String> = []
            for value in DICOMQueryMatcher.storedStrings(item) where !value.isEmpty {
                switch vr {
                case "DA":
                    if let range = DICOMQuery.normalizedRange(value, vr: vr) { try add(tag, value: nil, moment: range.lowerBound) }
                case "PN":
                    // As the matcher tries them: the whole name, and each of its component groups.
                    stored.insert(DICOMQueryMatcher.foldedName(value))
                    for group in value.split(separator: "=", omittingEmptySubsequences: true) {
                        stored.insert(DICOMQueryMatcher.foldedName(String(group)))
                    }
                default:
                    stored.insert(value)
                }
            }
            for value in stored.sorted() { try add(tag, value: value, moment: nil) }
        }
    }

    private var db: OpaquePointer { connection.handle }

    /// The names of the columns of a table.
    private static func columns(_ db: OpaquePointer, _ table: String) throws -> Set<String> {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(\(table))", -1, &statement, nil) == SQLITE_OK, let statement else {
            throw SQLiteArchiveError(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }
        var names: Set<String> = []
        while sqlite3_step(statement) == SQLITE_ROW {
            if let name = sqlite3_column_text(statement, 1) { names.insert(String(cString: name)) }
        }
        return names
    }

    private static func execute(_ db: OpaquePointer, _ sql: String) throws {
        var message: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(db, sql, nil, nil, &message) == SQLITE_OK else {
            let detail = message.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(db))
            sqlite3_free(message)
            throw SQLiteArchiveError(detail)
        }
    }

    private func transaction<T>(_ body: () throws -> T) throws -> T {
        try Self.execute(db, "BEGIN IMMEDIATE")
        do {
            let result = try body()
            try Self.execute(db, "COMMIT")
            return result
        } catch {
            try? Self.execute(db, "ROLLBACK")
            throw error
        }
    }

    /// The most statements kept prepared: past it, those kept are finalized and the cache starts again.
    static let keptStatements = 128
    /// The longest SQL of a statement kept, in bytes.
    static let keptStatementLength = 4_096

    /// The number of statements kept prepared, for the tests.
    var preparedStatementCount: Int { connection.statements.count }

    /// A statement for `sql`, taken from those kept, or prepared: given back by `release`, which
    /// resets it and keeps it for the next call. The actor runs one method at a time, with no
    /// suspension between the two; a statement run inside another of the same SQL is prepared apart.
    private func prepare(_ sql: String) throws -> OpaquePointer {
        if let kept = connection.statements.removeValue(forKey: sql) { return kept }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v3(db, sql, -1, UInt32(SQLITE_PREPARE_PERSISTENT), &statement, nil) == SQLITE_OK,
              let statement else {
            throw SQLiteArchiveError(String(cString: sqlite3_errmsg(db)))
        }
        return statement
    }

    /// Resets a statement from `prepare` and keeps it, unless one of its SQL is kept already.
    private func release(_ statement: OpaquePointer) {
        sqlite3_reset(statement)
        sqlite3_clear_bindings(statement)
        guard let text = sqlite3_sql(statement) else {
            sqlite3_finalize(statement)
            return
        }
        let sql = String(cString: text)
        // A statement for a long list of values is seldom run again with as many.
        guard sql.utf8.count <= Self.keptStatementLength, connection.statements[sql] == nil else {
            sqlite3_finalize(statement)
            return
        }
        if connection.statements.count >= Self.keptStatements {
            for kept in connection.statements.values { sqlite3_finalize(kept) }
            connection.statements.removeAll()
        }
        connection.statements[sql] = statement
    }

    private func bind(_ text: String, to statement: OpaquePointer, at position: Int32) throws {
        let result = text.withCString { sqlite3_bind_text(statement, position, $0, -1,
                                                           unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        guard result == SQLITE_OK else { throw SQLiteArchiveError(String(cString: sqlite3_errmsg(db))) }
    }

    private func bind(_ data: Data, to statement: OpaquePointer, at position: Int32) throws {
        let result = data.withUnsafeBytes { bytes in
            sqlite3_bind_blob(statement, position, bytes.baseAddress, Int32(bytes.count),
                              unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        }
        guard result == SQLITE_OK else { throw SQLiteArchiveError(String(cString: sqlite3_errmsg(db))) }
    }

    private func step(_ statement: OpaquePointer) throws -> Int32 {
        let result = sqlite3_step(statement)
        guard result == SQLITE_ROW || result == SQLITE_DONE else {
            throw SQLiteArchiveError(String(cString: sqlite3_errmsg(db)))
        }
        return result
    }

    private func encode(_ document: DICOMArchiveDocument) throws -> (Data, Data) {
        (try JSONSerialization.data(withJSONObject: document.attributes, options: [.sortedKeys]),
         try JSONSerialization.data(withJSONObject: document.metadata, options: [.sortedKeys]))
    }

    private func decode(_ statement: OpaquePointer) throws -> DICOMArchiveDocument {
        guard let idText = sqlite3_column_text(statement, 0),
              let attrBytes = sqlite3_column_blob(statement, 2),
              let metaBytes = sqlite3_column_blob(statement, 3) else {
            throw SQLiteArchiveError("corrupt archive row")
        }
        let attributesData = Data(bytes: attrBytes, count: Int(sqlite3_column_bytes(statement, 2)))
        let metadataData = Data(bytes: metaBytes, count: Int(sqlite3_column_bytes(statement, 3)))
        guard let attributes = try JSONSerialization.jsonObject(with: attributesData) as? [String: Any],
              let metadata = try JSONSerialization.jsonObject(with: metadataData) as? [String: String] else {
            throw SQLiteArchiveError("corrupt archive JSON")
        }
        return DICOMArchiveDocument(id: String(cString: idText), attributes: attributes, metadata: metadata,
                                    version: Int(sqlite3_column_int64(statement, 1)))
    }

    private func writeUIDs(_ document: DICOMArchiveDocument, collection: DICOMArchiveCollection) throws {
        let remove = try prepare("DELETE FROM archive_uids WHERE collection=? AND id=?")
        defer { release(remove) }
        try bind(collection.rawValue, to: remove, at: 1)
        try bind(document.id, to: remove, at: 2)
        _ = try step(remove)
        let insert = try prepare("INSERT INTO archive_uids(collection,id,tag,value,rank) VALUES(?,?,?,?,?)")
        defer { release(insert) }
        for (tag, raw) in document.attributes.sorted(by: { $0.key < $1.key }) {
            guard let item = raw as? [String: Any], item["vr"] as? String == "UI",
                  let values = item["Value"] as? [String] else { continue }
            for value in Set(values) where !value.isEmpty {
                sqlite3_reset(insert)
                sqlite3_clear_bindings(insert)
                try bind(collection.rawValue, to: insert, at: 1)
                try bind(document.id, to: insert, at: 2)
                try bind(tag, to: insert, at: 3)
                try bind(value, to: insert, at: 4)
                if let rank = document.metadata[Self.rankedMetadata] { try bind(rank, to: insert, at: 5) }
                _ = try step(insert)
            }
        }
    }

    public func insert(_ document: DICOMArchiveDocument, into collection: DICOMArchiveCollection) throws {
        try indexValuesIfNeeded()
        try transaction {
            let (attributes, metadata) = try encode(document)
            let statement = try prepare("INSERT OR IGNORE INTO archive_documents(collection,id,version,attributes,metadata) VALUES(?,?,1,?,?)")
            defer { release(statement) }
            try bind(collection.rawValue, to: statement, at: 1)
            try bind(document.id, to: statement, at: 2)
            try bind(attributes, to: statement, at: 3)
            try bind(metadata, to: statement, at: 4)
            _ = try step(statement)
            guard sqlite3_changes(db) == 1 else { throw DICOMArchiveError.duplicate(document.id) }
            try writeUIDs(document, collection: collection)
            try writeValues(document, collection: collection)
        }
    }

    public func save(_ document: DICOMArchiveDocument, in collection: DICOMArchiveCollection) async throws {
        try await save([document], in: collection)
    }

    /// Saves the documents in one transaction: one commit for all of them,
    /// an application that indexes the instances of a busy server pays it once
    /// for many. Asynchronous, as the requirement it implements: a synchronous
    /// method would lose to the protocol's default in a call on this type.
    public func save(_ documents: [DICOMArchiveDocument], in collection: DICOMArchiveCollection) async throws {
        guard !documents.isEmpty else { return }
        try indexValuesIfNeeded()
        let statement = try prepare("INSERT INTO archive_documents(collection,id,version,attributes,metadata) VALUES(?,?,1,?,?) ON CONFLICT(collection,id) DO UPDATE SET version=version+1, attributes=excluded.attributes, metadata=excluded.metadata")
        defer { release(statement) }
        try transaction {
            for document in documents {
                let (attributes, metadata) = try encode(document)
                sqlite3_reset(statement)
                sqlite3_clear_bindings(statement)
                try bind(collection.rawValue, to: statement, at: 1)
                try bind(document.id, to: statement, at: 2)
                try bind(attributes, to: statement, at: 3)
                try bind(metadata, to: statement, at: 4)
                _ = try step(statement)
                try writeUIDs(document, collection: collection)
                try writeValues(document, collection: collection)
            }
        }
    }

    @discardableResult
    public func replace(_ document: DICOMArchiveDocument, in collection: DICOMArchiveCollection) throws -> Int {
        try indexValuesIfNeeded()
        return try transaction {
            let (attributes, metadata) = try encode(document)
            let statement = try prepare("UPDATE archive_documents SET version=version+1, attributes=?, metadata=? WHERE collection=? AND id=? AND version=?")
            defer { release(statement) }
            try bind(attributes, to: statement, at: 1)
            try bind(metadata, to: statement, at: 2)
            try bind(collection.rawValue, to: statement, at: 3)
            try bind(document.id, to: statement, at: 4)
            sqlite3_bind_int64(statement, 5, Int64(document.version))
            _ = try step(statement)
            guard sqlite3_changes(db) == 1 else {
                if try self.document(document.id, in: collection) == nil { throw DICOMArchiveError.notFound(document.id) }
                throw DICOMArchiveError.conflict(document.id)
            }
            try writeUIDs(document, collection: collection)
            try writeValues(document, collection: collection)
            return document.version + 1
        }
    }

    public func document(_ id: String, in collection: DICOMArchiveCollection) throws -> DICOMArchiveDocument? {
        let statement = try prepare("SELECT id,version,attributes,metadata FROM archive_documents WHERE collection=? AND id=?")
        defer { release(statement) }
        try bind(collection.rawValue, to: statement, at: 1)
        try bind(id, to: statement, at: 2)
        return try step(statement) == SQLITE_ROW ? try decode(statement) : nil
    }

    @discardableResult
    public func delete(_ id: String, from collection: DICOMArchiveCollection) throws -> Bool {
        let statement = try prepare("DELETE FROM archive_documents WHERE collection=? AND id=?")
        defer { release(statement) }
        try bind(collection.rawValue, to: statement, at: 1)
        try bind(id, to: statement, at: 2)
        _ = try step(statement)
        return sqlite3_changes(db) == 1
    }

    /// Removes the documents in one transaction, by one statement per thousand identifiers: their
    /// UIDs and values go with them.
    @discardableResult
    public func delete(_ ids: [String], from collection: DICOMArchiveCollection) async throws -> Int {
        guard !ids.isEmpty else { return 0 }
        // The identifiers as one JSON array: no limit of bound variables, one statement prepared.
        let statement = try prepare("DELETE FROM archive_documents WHERE collection=? AND id IN (SELECT value FROM json_each(?))")
        defer { release(statement) }
        return try transaction {
            var removed = 0
            var start = ids.startIndex
            while start < ids.endIndex {
                let end = ids.index(start, offsetBy: 1_000, limitedBy: ids.endIndex) ?? ids.endIndex
                let data = try JSONSerialization.data(withJSONObject: Array(ids[start..<end]))
                sqlite3_reset(statement)
                sqlite3_clear_bindings(statement)
                try bind(collection.rawValue, to: statement, at: 1)
                try bind(String(decoding: data, as: UTF8.self), to: statement, at: 2)
                _ = try step(statement)
                removed += Int(sqlite3_changes(db))
                start = end
            }
            return removed
        }
    }

    public func documents(in collection: DICOMArchiveCollection,
                          matching query: DICOMQuery) throws -> [DICOMArchiveDocument] {
        try candidates(in: collection, matching: query, after: nil, limit: nil)
    }

    /// A page read by the primary key, `(collection,id)`: only the documents of the page are
    /// decoded, and the page after an identifier is found without reading those before it.
    public func documents(in collection: DICOMArchiveCollection, matching query: DICOMQuery,
                          after identifier: String?, limit: Int) async throws -> [DICOMArchiveDocument] {
        guard limit > 0 else { return [] }
        return try candidates(in: collection, matching: query, after: identifier, limit: limit)
    }

    /// The documents that may match `query`, by identifier, after `identifier` and at most `limit`
    /// when they are given.
    private func candidates(in collection: DICOMArchiveCollection, matching query: DICOMQuery,
                            after identifier: String?, limit: Int?) throws -> [DICOMArchiveDocument] {
        try indexValuesIfNeeded()
        var sql = "SELECT d.id,d.version,d.attributes,d.metadata FROM archive_documents d WHERE d.collection=?"
        var constraints: [(String, [String])] = []
        var narrowing: [(sql: String, texts: [String], numbers: [Int])] = []
        for condition in query.conditions where condition.path.count == 1 {
            if let clause = Self.valueClause(condition) { narrowing.append(clause) }
        }
        for condition in query.conditions where condition.path.count == 1 && condition.vr == "UI" {
            // A list longer than SQLite binds is left to the matcher: looser, never stricter.
            if case .equals(let values) = condition.constraint, !values.isEmpty, values.count <= 10_000 {
                // By `archive_uids_find`: a correlated EXISTS probes every document of the collection.
                sql += " AND d.id IN (SELECT u.id FROM archive_uids u WHERE u.collection=? AND u.tag=? AND u.value IN ("
                    + Array(repeating: "?", count: values.count).joined(separator: ",") + "))"
                constraints.append((condition.path[0], values))
            }
        }
        for clause in narrowing {
            sql += " AND d.id IN (SELECT v.id FROM archive_values v WHERE v.collection=? AND " + clause.sql + ")"
        }
        if identifier != nil { sql += " AND d.id>?" }
        sql += " ORDER BY d.id"
        if limit != nil { sql += " LIMIT ?" }
        let statement = try prepare(sql)
        defer { release(statement) }
        try bind(collection.rawValue, to: statement, at: 1)
        var position: Int32 = 2
        for (tag, values) in constraints {
            try bind(collection.rawValue, to: statement, at: position)
            try bind(tag, to: statement, at: position + 1)
            position += 2
            for value in values { try bind(value, to: statement, at: position); position += 1 }
        }
        for clause in narrowing {
            try bind(collection.rawValue, to: statement, at: position)
            position += 1
            for text in clause.texts { try bind(text, to: statement, at: position); position += 1 }
            for number in clause.numbers { sqlite3_bind_int64(statement, position, Int64(number)); position += 1 }
        }
        if let identifier { try bind(identifier, to: statement, at: position); position += 1 }
        if let limit { sqlite3_bind_int64(statement, position, Int64(limit)) }
        var found: [DICOMArchiveDocument] = []
        while try step(statement) == SQLITE_ROW { found.append(try decode(statement)) }
        return found
    }

    /// The condition of `archive_values` a query condition comes down to, never stricter than the
    /// matcher: nil for a key that is not indexed, or a constraint the index cannot narrow.
    static func valueClause(_ condition: DICOMQuery.Condition) -> (sql: String, texts: [String], numbers: [Int])? {
        // A key sent with another VR is matched as that VR: not by values indexed as this one.
        guard let tag = condition.path.first, let vr = indexedKeys[tag], condition.vr == vr else { return nil }
        /// The values that start with `prefix`: by the index, as a range.
        func starting(_ prefix: String) -> (sql: String, texts: [String], numbers: [Int])? {
            guard !prefix.isEmpty else { return nil }
            return ("v.tag=? AND v.value>=? AND v.value<?", [tag, prefix, prefix + "\u{10FFFF}"], [])
        }
        func literalPrefix(_ pattern: String) -> String {
            String(pattern.prefix { $0 != "*" && $0 != "?" })
        }
        switch condition.constraint {
        case .equals(let values) where vr != "PN" && vr != "DA" && !values.isEmpty && values.count <= 1_000:
            return ("v.tag=? AND v.value IN (" + Array(repeating: "?", count: values.count).joined(separator: ",") + ")",
                    [tag] + values, [])
        case .wildcard(let pattern) where vr != "PN" && vr != "DA":
            return starting(literalPrefix(pattern))
        case .personName(let pattern) where vr == "PN":
            return starting(literalPrefix(pattern))
        case .range(let range) where vr == "DA":
            return ("v.tag=? AND v.moment BETWEEN ? AND ?", [tag], [range.lowerBound, range.upperBound])
        case .dateTime(_, let range) where vr == "DA":
            // The date of a moment in the range: from the start of its first day.
            let day = 86_400_000_000
            let lower = range.lowerBound == Int.min ? Int.min : range.lowerBound - ((range.lowerBound % day) + day) % day
            return ("v.tag=? AND v.moment BETWEEN ? AND ?", [tag], [lower, range.upperBound])
        default:
            return nil
        }
    }

    /// The UIDs whose entities `summaries(in:groupedBy:values:)` counts: Study, Series and SOP
    /// Instance UIDs, SOP Class UID.
    public static let summarizedTags: Set<String> = ["0020000D", "0020000E", "00080018", "00080016"]

    /// The summaries of the entities of a UID, counted in SQLite by the index of the UIDs
    /// and of the values: no document is decoded. Modality comes from `archive_values`, the UIDs
    /// from `archive_uids`; nil for a `tag` other than `summarizedTags`.
    public func summaries(in collection: DICOMArchiveCollection, groupedBy tag: String,
                          values: Set<String>) async throws -> [String: DICOMArchiveEntitySummary]? {
        guard Self.summarizedTags.contains(tag) else { return nil }
        guard !values.isEmpty else { return [:] }
        try indexValuesIfNeeded()
        // The values as one JSON array: no limit of bound variables.
        let list = String(decoding: try JSONSerialization.data(withJSONObject: values.sorted()), as: UTF8.self)
        let entities = "FROM archive_uids g WHERE g.collection=?1 AND g.tag=?2 AND g.value IN (SELECT value FROM json_each(?3))"
        func rows(_ sql: String, _ row: (OpaquePointer) -> Void) throws {
            let statement = try prepare(sql)
            defer { release(statement) }
            try bind(collection.rawValue, to: statement, at: 1)
            try bind(tag, to: statement, at: 2)
            try bind(list, to: statement, at: 3)
            while try step(statement) == SQLITE_ROW { row(statement) }
        }
        func text(_ statement: OpaquePointer, _ column: Int32) -> String {
            sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
        }
        var summaries: [String: DICOMArchiveEntitySummary] = [:]
        try rows("SELECT g.value, count(DISTINCT g.id) " + entities + " GROUP BY g.value") { statement in
            summaries[text(statement, 0)] = DICOMArchiveEntitySummary(
                instances: Int(sqlite3_column_int64(statement, 1)), series: 0, studies: 0, modalities: [], sopClasses: [])
        }
        // The other UIDs of the documents of each entity, by the primary key of `archive_uids`.
        try rows("SELECT g.value, o.tag, count(DISTINCT o.value) " + entities.replacingOccurrences(
            of: "WHERE", with: "JOIN archive_uids o ON o.collection=g.collection AND o.id=g.id AND o.tag IN ('0020000D','0020000E') WHERE")
            + " GROUP BY g.value, o.tag") { statement in
            let count = Int(sqlite3_column_int64(statement, 2))
            if text(statement, 1) == "0020000D" { summaries[text(statement, 0)]?.studies = count }
            else { summaries[text(statement, 0)]?.series = count }
        }
        try rows("SELECT DISTINCT g.value, o.value " + entities.replacingOccurrences(
            of: "WHERE", with: "JOIN archive_uids o ON o.collection=g.collection AND o.id=g.id AND o.tag='00080016' WHERE")
            + " ORDER BY g.value, o.value") { statement in
            summaries[text(statement, 0)]?.sopClasses.append(text(statement, 1))
        }
        // By document: the index of the values of a tag would read every Modality of the collection.
        try rows("SELECT DISTINCT g.value, v.value " + entities.replacingOccurrences(
            of: "WHERE", with: "JOIN archive_values v INDEXED BY archive_values_document ON v.collection=g.collection AND v.id=g.id AND v.tag='00080060' WHERE")
            + " AND v.value IS NOT NULL AND v.value<>'' ORDER BY g.value, v.value") { statement in
            summaries[text(statement, 0)]?.modalities.append(text(statement, 1))
        }
        return summaries
    }

    /// The attributes, by collection, of which every document has exactly one value, in `checkedState`.
    private var singleValued: Set<String> = []
    private var checkedState: [Int64] = []

    /// What changes with any write to the database, by this connection or another.
    private func contentState() throws -> [Int64] {
        let version = try prepare("PRAGMA data_version")
        defer { release(version) }
        return [try step(version) == SQLITE_ROW ? sqlite3_column_int64(version, 0) : 0, Int64(sqlite3_total_changes(db))]
    }

    /// The metadata whose value ranks the documents of the UIDs: ``entities(in:identifiedBy:uids:orderedBy:range:)``
    /// orders by it alone.
    public static let rankedMetadata = "location"

    /// A page of the entities of a UID, read from `archive_uids` and its rank, without decoding a
    /// document; nil for an `order` other than ``rankedMetadata``, when a document of the
    /// collection has not exactly one value of `tag` or of a UID of `uids`, or when a document has
    /// one of the values of Modality among several.
    public func entities(in collection: DICOMArchiveCollection, identifiedBy tag: String, uids: [String: [String]],
                         orderedBy order: String, range: Range<Int>) async throws -> DICOMArchiveEntityPage? {
        guard order == Self.rankedMetadata else { return nil }
        let modality = "00080060", modalitiesInStudy = "00080061"
        guard uids[modalitiesInStudy] == nil || tag == "0020000D" else { return nil }
        if uids[modality] != nil || uids[modalitiesInStudy] != nil { try indexValuesIfNeeded() }
        func json(_ values: [String]) throws -> String {
            String(decoding: try JSONSerialization.data(withJSONObject: values), as: UTF8.self)
        }
        // One value each: an entity is then what grouping the documents by `tag` would give.
        // Checked once for each state of the database: a client reads its pages one after the other.
        let state = try contentState()
        if state != checkedState {
            checkedState = state
            singleValued = []
        }
        let check = try prepare("SELECT 1 FROM archive_documents d WHERE d.collection=?1 AND (SELECT count(*) FROM archive_uids u WHERE u.collection=?1 AND u.id=d.id AND u.tag=?2)<>1 LIMIT 1")
        defer { release(check) }
        for key in [tag] + uids.keys.sorted() where key != modality && key != modalitiesInStudy {
            let name = collection.rawValue + "\u{0}" + key
            if singleValued.contains(name) { continue }
            sqlite3_reset(check)
            sqlite3_clear_bindings(check)
            try bind(collection.rawValue, to: check, at: 1)
            try bind(key, to: check, at: 2)
            if try step(check) == SQLITE_ROW { return nil }
            singleValued.insert(name)
        }
        // Kept like the others: it reads every document of the Modality.
        let modalityName = try uids[modality].map { collection.rawValue + "\u{0}" + modality + "\u{0}" + (try json($0)) }
        if let values = uids[modality], let modalityName, !singleValued.contains(modalityName) {
            let several = try prepare("SELECT 1 FROM archive_values v WHERE v.collection=?1 AND v.tag=?2 AND v.value IN (SELECT value FROM json_each(?3)) AND EXISTS (SELECT 1 FROM archive_values o INDEXED BY archive_values_document WHERE o.collection=v.collection AND o.id=v.id AND o.tag=v.tag AND o.value<>v.value) LIMIT 1")
            defer { release(several) }
            for (offset, text) in [collection.rawValue, modality, try json(values)].enumerated() { try bind(text, to: several, at: Int32(offset + 1)) }
            if try step(several) == SQLITE_ROW { return nil }
            singleValued.insert(modalityName)
        }
        var joins = "", texts: [String] = []
        for (number, (key, values)) in uids.sorted(by: { $0.key < $1.key }).enumerated() where key != modality && key != modalitiesInStudy {
            joins += " JOIN archive_uids c\(number) ON c\(number).collection=e.collection AND c\(number).id=e.id AND c\(number).tag=? AND c\(number).value IN (SELECT value FROM json_each(?))"
            texts += [key, try json(values)]
        }
        texts += [collection.rawValue, tag]
        var conditions = " WHERE e.collection=? AND e.tag=?"
        if let values = uids[modality] {
            conditions += " AND e.id IN (SELECT v.id FROM archive_values v WHERE v.collection=? AND v.tag=? AND v.value IN (SELECT value FROM json_each(?)))"
            texts += [collection.rawValue, modality, try json(values)]
        }
        if let values = uids[modalitiesInStudy] {
            conditions += " AND e.value IN (SELECT s.value FROM archive_values v JOIN archive_uids s ON s.collection=v.collection AND s.id=v.id AND s.tag=? WHERE v.collection=? AND v.tag=? AND v.value IN (SELECT value FROM json_each(?)))"
            texts += [tag, collection.rawValue, modality, try json(values)]
        }
        let from = " FROM archive_uids e" + joins + conditions
        func statement(_ sql: String) throws -> OpaquePointer {
            let statement = try prepare(sql)
            do {
                for (offset, text) in texts.enumerated() { try bind(text, to: statement, at: Int32(offset + 1)) }
            } catch {
                release(statement)
                throw error
            }
            return statement
        }
        let counting = try statement("SELECT count(DISTINCT e.value)" + from)
        defer { release(counting) }
        let total = try step(counting) == SQLITE_ROW ? Int(sqlite3_column_int64(counting, 0)) : 0
        let listing = try statement("SELECT e.value, min(e.rank) AS first" + from + " GROUP BY e.value ORDER BY first, e.value LIMIT ? OFFSET ?")
        defer { release(listing) }
        let start = min(range.lowerBound, total)
        sqlite3_bind_int64(listing, Int32(texts.count + 1), range.upperBound >= total ? -1 : Int64(range.upperBound - start))
        sqlite3_bind_int64(listing, Int32(texts.count + 2), Int64(start))
        var values: [String] = []
        while try step(listing) == SQLITE_ROW {
            values.append(sqlite3_column_text(listing, 0).map { String(cString: $0) } ?? "")
        }
        return DICOMArchiveEntityPage(values: values, total: total)
    }

    /// The identifiers of a collection with one value of their metadata, read without decoding
    /// the documents: an application compares them with its own records at launch.
    public func identifiers(in collection: DICOMArchiveCollection, metadata key: String) throws -> [String: String] {
        let path = "$.\"" + key.replacingOccurrences(of: "\"", with: "\\\"") + "\""
        let statement = try prepare("SELECT id, json_extract(CAST(metadata AS TEXT), ?) FROM archive_documents WHERE collection=?")
        defer { release(statement) }
        try bind(path, to: statement, at: 1)
        try bind(collection.rawValue, to: statement, at: 2)
        var found: [String: String] = [:]
        while try step(statement) == SQLITE_ROW {
            guard let id = sqlite3_column_text(statement, 0) else { continue }
            found[String(cString: id)] = sqlite3_column_text(statement, 1).map { String(cString: $0) } ?? ""
        }
        return found
    }

    public func documents(in collection: DICOMArchiveCollection, metadata key: String,
                          oneOf values: Set<String>) async throws -> [DICOMArchiveDocument] {
        guard !values.isEmpty else { return [] }
        // Read in SQLite, without decoding the documents that do not match.
        let path = "$.\"" + key.replacingOccurrences(of: "\"", with: "\\\"") + "\""
        let sql = "SELECT id,version,attributes,metadata FROM archive_documents WHERE collection=? AND json_extract(CAST(metadata AS TEXT), ?) IN ("
            + Array(repeating: "?", count: values.count).joined(separator: ",") + ") ORDER BY id"
        let statement = try prepare(sql)
        defer { release(statement) }
        try bind(collection.rawValue, to: statement, at: 1)
        try bind(path, to: statement, at: 2)
        var position: Int32 = 3
        for value in values.sorted() { try bind(value, to: statement, at: position); position += 1 }
        var found: [DICOMArchiveDocument] = []
        while try step(statement) == SQLITE_ROW { found.append(try decode(statement)) }
        return found
    }
}

public struct SQLiteArchiveError: Error, CustomStringConvertible, Sendable {
    public let description: String
    public init(_ description: String) { self.description = description }

}
