import Foundation

/// A named set of documents in an archive index.
public struct DICOMArchiveCollection: RawRepresentable, Hashable, Sendable, CustomStringConvertible {
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }

    /// Composite instances: their indexed attributes, and their location
    /// in the instance store.
    public static let instances = DICOMArchiveCollection(rawValue: "instances")
    /// Modality Worklist items (PS3.4 K.6).
    public static let worklist = DICOMArchiveCollection(rawValue: "worklist")
    /// Modality Performed Procedure Steps (PS3.4 F.7).
    public static let performedProcedureSteps = DICOMArchiveCollection(rawValue: "performedProcedureSteps")
    /// Instance Availability Notifications received (PS3.4 R).
    public static let instanceAvailability = DICOMArchiveCollection(rawValue: "instanceAvailability")
    /// Application events logged (PS3.4 P).
    public static let eventLog = DICOMArchiveCollection(rawValue: "eventLog")
    /// Storage Commitment results waiting for delivery (PS3.4 J).
    public static let storageCommitmentResults = DICOMArchiveCollection(rawValue: "storageCommitmentResults")
    /// Unified Procedure Steps (PS3.4 CC).
    public static let unifiedProcedureSteps = DICOMArchiveCollection(rawValue: "unifiedProcedureSteps")
    /// Per-AE and global subscriptions to UPS events (PS3.4 CC.2.3).
    public static let unifiedProcedureStepSubscriptions = DICOMArchiveCollection(rawValue: "unifiedProcedureStepSubscriptions")
    /// The archive's own entries, such as the version of its index entries.
    public static let archive = DICOMArchiveCollection(rawValue: "archive")

    public var description: String { rawValue }
}

/// A document of an archive index: DICOM attributes in the DICOM JSON
/// Model (PS3.18 F, IS and DS Values as strings), and metadata the
/// services keep beside them.
public struct DICOMArchiveDocument: @unchecked Sendable {
    /// Unique in its collection, such as a SOP Instance UID.
    public var id: String
    /// Attributes in the DICOM JSON Model, keyed by 8 upper-case
    /// hexadecimal digits.
    public var attributes: [String: Any]
    /// Service data, such as an instance's location and transfer syntax.
    public var metadata: [String: String]
    /// Incremented by the index at each replacement, for optimistic
    /// concurrency; 0 before the first insertion.
    public var version: Int

    public init(id: String, attributes: [String: Any], metadata: [String: String] = [:], version: Int = 0) {
        self.id = id
        self.attributes = attributes
        self.metadata = metadata
        self.version = version
    }

    /// A document from a data set.
    public init(id: String, dataSet: DataSet, metadata: [String: String] = [:]) throws {
        self.init(id: id, attributes: try DICOMJSON.object(
            dataSet, options: DICOMJSON.EncodingOptions(numbersAsStrings: true)), metadata: metadata)
    }

    /// The attributes as a data set.
    public func dataSet() throws -> DataSet {
        try DICOMJSON.dataSet(attributes)
    }

    /// Whether identifier `first` comes before `second` in the pages of an archive index: by the
    /// bytes of their UTF-8 encoding, as SQLite compares text by default.
    /// - Parameters:
    ///   - first: An identifier.
    ///   - second: Another identifier.
    public static func identifierPrecedes(_ first: String, _ second: String) -> Bool {
        first.utf8.lexicographicallyPrecedes(second.utf8)
    }
}

public enum DICOMArchiveError: Error, Equatable, Sendable {
    /// A document with this identifier already exists.
    case duplicate(String)
    /// The document changed since it was read (its version differs).
    case conflict(String)
    /// No document has this identifier.
    case notFound(String)
}

/// Where an archive keeps its documents: the protocol a database adapter
/// implements. DcmSwift provides `DICOMMemoryArchiveIndex` and
/// `DICOMFileArchiveIndex`; adapters for databases live in their own
/// packages and pass `DICOMArchiveConformance`.
///
/// Implementations must be safe to call concurrently. Each method acts on
/// one document atomically; `replace` fails with `conflict` when the stored
/// version is not the one the caller read, which lets several processes
/// share an index.
public protocol DICOMArchiveIndex: Sendable {
    /// Adds a document with version 1; throws `duplicate` if its
    /// identifier exists.
    func insert(_ document: DICOMArchiveDocument, into collection: DICOMArchiveCollection) async throws

    /// Adds or replaces a document whatever its version.
    func save(_ document: DICOMArchiveDocument, in collection: DICOMArchiveCollection) async throws

    /// Adds or replaces several documents whatever their versions. The
    /// default saves them one by one; a database adapter saves them together.
    /// - Parameters:
    ///   - documents: The documents, a later one replacing an earlier one of the same identifier.
    ///   - collection: The collection they are saved in.
    func save(_ documents: [DICOMArchiveDocument], in collection: DICOMArchiveCollection) async throws

    /// Replaces a document whose stored version is `document.version`, and
    /// stores it with the next version, which is returned; throws
    /// `notFound` or `conflict`.
    @discardableResult
    func replace(_ document: DICOMArchiveDocument, in collection: DICOMArchiveCollection) async throws -> Int

    /// The document with this identifier.
    func document(_ id: String, in collection: DICOMArchiveCollection) async throws -> DICOMArchiveDocument?

    /// Removes a document; returns whether it existed.
    @discardableResult
    func delete(_ id: String, from collection: DICOMArchiveCollection) async throws -> Bool

    /// Removes several documents; returns how many existed. The default
    /// removes them one by one; a database adapter removes them together.
    /// - Parameters:
    ///   - ids: The identifiers of the documents, missing ones ignored.
    ///   - collection: The collection they are removed from.
    @discardableResult
    func delete(_ ids: [String], from collection: DICOMArchiveCollection) async throws -> Int

    /// Every document that may match `query`: at least all those that do,
    /// in a stable order. Conditions that cannot be translated may be
    /// ignored; the caller filters the documents.
    func documents(in collection: DICOMArchiveCollection, matching query: DICOMQuery) async throws -> [DICOMArchiveDocument]

    /// One page of the documents that may match `query`, ordered by identifier: the first
    /// `limit` whose identifier comes after `identifier`, from the first when it is nil. An
    /// application lists a large collection, such as the tasks of a worklist, a page at a time;
    /// a page starts after the last identifier of the one before, so that documents added or
    /// removed meanwhile neither repeat nor hide the others.
    ///
    /// Identifiers are compared by the bytes of their UTF-8 encoding, as
    /// ``DICOMArchiveDocument/identifierPrecedes(_:_:)`` does. The documents are those
    /// `documents(in:matching:)` returns, conditions that cannot be translated ignored alike:
    /// the caller filters each page. The default reads them all and keeps the page; a database
    /// adapter reads the page alone, without decoding the others.
    /// - Parameters:
    ///   - collection: The collection of the documents.
    ///   - query: The conditions the documents may match.
    ///   - identifier: The identifier the page starts after, usually the last of the page
    ///     before; nil for the first page.
    ///   - limit: The most documents of the page; none when it is 0 or less.
    func documents(in collection: DICOMArchiveCollection, matching query: DICOMQuery,
                   after identifier: String?, limit: Int) async throws -> [DICOMArchiveDocument]

    /// The documents whose `metadata[key]` is one of `values`, in a stable
    /// order. UPS events use it to find the subscriptions of one work item
    /// without reading every subscription. The default filters the whole
    /// collection; a database adapter answers from an index.
    func documents(in collection: DICOMArchiveCollection, metadata key: String,
                   oneOf values: Set<String>) async throws -> [DICOMArchiveDocument]

    /// The summaries of the entities whose top-level attribute `tag` holds one of `values`, by
    /// value: each counts the documents of `collection` that hold that value, and the values of
    /// the other levels among them, as ``DICOMArchiveEntitySummary`` defines them. The services
    /// answer the optional return keys of C-FIND and QIDO-RS (PS3.4 C.3.4) with it, without
    /// reading every instance of the entities they find.
    ///
    /// The default returns nil: the index cannot compute them, and the services read the
    /// documents. An index that computes them returns an empty dictionary for an empty `values`,
    /// and leaves out the values no document holds.
    /// - Parameters:
    ///   - collection: The collection of the documents, usually `.instances`.
    ///   - tag: The attribute that identifies an entity, as 8 upper-case hexadecimal digits: Study
    ///     Instance UID (`0020000D`) or Series Instance UID (`0020000E`).
    ///   - values: The values of `tag` of the entities to summarize.
    func summaries(in collection: DICOMArchiveCollection, groupedBy tag: String,
                   values: Set<String>) async throws -> [String: DICOMArchiveEntitySummary]?

    /// One page of the entities a UID identifies (studies, series, instances), and their number,
    /// read at the level of the entity: QIDO-RS answers a page of a large archive without
    /// reading every instance.
    ///
    /// The entities are the distinct values of `tag` among the documents whose UID attributes
    /// hold one of the values `uids` gives for them (every document when `uids` is empty),
    /// ordered by the smallest metadata `order` of those documents, then by value. The index
    /// returns nil when it cannot answer exactly: the default, and any document of the collection
    /// without exactly one value of `tag` or of a key of `uids`. The services read the documents
    /// then.
    /// - Parameters:
    ///   - collection: The collection of the documents, usually `.instances`.
    ///   - tag: The UID attribute of the entities, as 8 upper-case hexadecimal digits.
    ///   - uids: The values a document's UID attributes must hold, by tag; any value of each list.
    ///     Two other keys may be given: Modality (`00080060`), which a document must hold, and, for
    ///     studies, Modalities in Study (`00080061`), a Modality any document of the study holds.
    ///     An index that does not list the entities by them returns nil, as for a document that
    ///     holds one of the values of Modality among several.
    ///   - order: The metadata whose smallest value orders the entities, such as `location`.
    ///   - range: The positions of the entities of the page.
    func entities(in collection: DICOMArchiveCollection, identifiedBy tag: String, uids: [String: [String]],
                  orderedBy order: String, range: Range<Int>) async throws -> DICOMArchiveEntityPage?
}

/// One page of the entities of an archive index, and how many there are in all.
public struct DICOMArchiveEntityPage: Sendable, Equatable {
    /// The values that identify the entities of the page, in their order.
    public var values: [String]
    /// The number of entities in all pages.
    public var total: Int

    /// - Parameters:
    ///   - values: The values that identify the entities of the page, in their order.
    ///   - total: The number of entities in all pages.
    public init(values: [String], total: Int) {
        self.values = values
        self.total = total
    }
}

/// What the instances of an entity of an archive (a study, a series) hold: the counts and the
/// values of the optional return keys of PS3.4 C.3.4, such as Number of Study Related Instances
/// or Modalities in Study. Only non-empty values count.
public struct DICOMArchiveEntitySummary: Sendable, Equatable {
    /// The number of instances (documents).
    public var instances: Int
    /// The number of distinct Series Instance UIDs (0020,000E).
    public var series: Int
    /// The number of distinct Study Instance UIDs (0020,000D).
    public var studies: Int
    /// The distinct values of Modality (0008,0060), sorted.
    public var modalities: [String]
    /// The distinct SOP Class UIDs (0008,0016), sorted.
    public var sopClasses: [String]

    /// A summary.
    /// - Parameters:
    ///   - instances: The number of instances.
    ///   - series: The number of distinct Series Instance UIDs.
    ///   - studies: The number of distinct Study Instance UIDs.
    ///   - modalities: The distinct values of Modality, sorted.
    ///   - sopClasses: The distinct SOP Class UIDs, sorted.
    public init(instances: Int, series: Int, studies: Int, modalities: [String], sopClasses: [String]) {
        self.instances = instances
        self.series = series
        self.studies = studies
        self.modalities = modalities
        self.sopClasses = sopClasses
    }

    /// The summary of index documents, from their top-level attributes.
    /// - Parameter documents: The documents of one entity.
    public init(documents: [DICOMArchiveDocument]) {
        func values(_ tag: String) -> Set<String> {
            Set(documents.flatMap { DICOMQueryMatcher.storedStrings($0.attributes[tag] as? [String: Any] ?? [:]) }.filter { !$0.isEmpty })
        }
        self.init(instances: documents.count, series: values("0020000E").count, studies: values("0020000D").count,
                  modalities: values("00080060").sorted(), sopClasses: values("00080016").sorted())
    }
}

extension DICOMArchiveIndex {
    public func save(_ documents: [DICOMArchiveDocument], in collection: DICOMArchiveCollection) async throws {
        for document in documents { try await save(document, in: collection) }
    }

    @discardableResult
    public func delete(_ ids: [String], from collection: DICOMArchiveCollection) async throws -> Int {
        var removed = 0
        for id in ids where try await delete(id, from: collection) { removed += 1 }
        return removed
    }

    public func documents(in collection: DICOMArchiveCollection, matching query: DICOMQuery,
                          after identifier: String?, limit: Int) async throws -> [DICOMArchiveDocument] {
        guard limit > 0 else { return [] }
        var found = try await documents(in: collection, matching: query)
        if let identifier { found.removeAll { !DICOMArchiveDocument.identifierPrecedes(identifier, $0.id) } }
        found.sort { DICOMArchiveDocument.identifierPrecedes($0.id, $1.id) }
        return Array(found.prefix(limit))
    }

    public func documents(in collection: DICOMArchiveCollection, metadata key: String,
                          oneOf values: Set<String>) async throws -> [DICOMArchiveDocument] {
        try await documents(in: collection, matching: DICOMQuery(conditions: []))
            .filter { $0.metadata[key].map(values.contains) ?? false }
    }

    public func summaries(in collection: DICOMArchiveCollection, groupedBy tag: String,
                          values: Set<String>) async throws -> [String: DICOMArchiveEntitySummary]? {
        nil
    }

    public func entities(in collection: DICOMArchiveCollection, identifiedBy tag: String, uids: [String: [String]],
                         orderedBy order: String, range: Range<Int>) async throws -> DICOMArchiveEntityPage? {
        nil
    }
}

/// An index in memory. It ignores query conditions: the services filter
/// every document of the collection.
public actor DICOMMemoryArchiveIndex: DICOMArchiveIndex {
    private var collections: [DICOMArchiveCollection: [String: DICOMArchiveDocument]] = [:]

    public init() {}

    public func insert(_ document: DICOMArchiveDocument, into collection: DICOMArchiveCollection) throws {
        guard collections[collection]?[document.id] == nil else { throw DICOMArchiveError.duplicate(document.id) }
        var stored = document
        stored.version = 1
        collections[collection, default: [:]][document.id] = stored
    }

    public func save(_ document: DICOMArchiveDocument, in collection: DICOMArchiveCollection) {
        var stored = document
        stored.version = (collections[collection]?[document.id]?.version ?? 0) + 1
        collections[collection, default: [:]][document.id] = stored
    }

    public func replace(_ document: DICOMArchiveDocument, in collection: DICOMArchiveCollection) throws -> Int {
        guard let current = collections[collection]?[document.id] else { throw DICOMArchiveError.notFound(document.id) }
        guard current.version == document.version else { throw DICOMArchiveError.conflict(document.id) }
        var stored = document
        stored.version += 1
        collections[collection]![document.id] = stored
        return stored.version
    }

    /// Stores a document as it is, version included.
    func restore(_ document: DICOMArchiveDocument, in collection: DICOMArchiveCollection) {
        collections[collection, default: [:]][document.id] = document
    }

    public func document(_ id: String, in collection: DICOMArchiveCollection) -> DICOMArchiveDocument? {
        collections[collection]?[id]
    }

    public func delete(_ id: String, from collection: DICOMArchiveCollection) -> Bool {
        collections[collection]?.removeValue(forKey: id) != nil
    }

    public func documents(in collection: DICOMArchiveCollection, matching query: DICOMQuery) -> [DICOMArchiveDocument] {
        (collections[collection] ?? [:]).values.sorted { $0.id < $1.id }
    }
}

/// An index kept as files: one directory per collection, one JSON file per
/// document (`{"id", "version", "metadata", "attributes"}`), written
/// atomically and read once at start-up. It suits a single process.
public actor DICOMFileArchiveIndex: DICOMArchiveIndex {
    public nonisolated let directory: URL
    private let memory = DICOMMemoryArchiveIndex()
    private var loaded: Set<DICOMArchiveCollection> = []

    public init(directory: URL) {
        self.directory = directory
    }

    private func folder(_ collection: DICOMArchiveCollection) -> URL {
        directory.appendingPathComponent(collection.rawValue, isDirectory: true)
    }

    /// The file of a document; identifiers are percent-encoded.
    private func file(_ id: String, _ collection: DICOMArchiveCollection) -> URL {
        let name = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: ".-_")))
            ?? id
        return folder(collection).appendingPathComponent(name + ".json")
    }

    private func load(_ collection: DICOMArchiveCollection) async throws {
        guard !loaded.contains(collection) else { return }
        loaded.insert(collection)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder(collection), includingPropertiesForKeys: nil)) ?? []
        for url in files where url.pathExtension == "json" {
            guard let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any],
                  let id = object["id"] as? String else { continue }
            let document = DICOMArchiveDocument(
                id: id, attributes: object["attributes"] as? [String: Any] ?? [:],
                metadata: object["metadata"] as? [String: String] ?? [:], version: object["version"] as? Int ?? 1)
            await memory.restore(document, in: collection)
        }
    }

    private func write(_ id: String, _ collection: DICOMArchiveCollection) async throws {
        guard let document = await memory.document(id, in: collection) else { return }
        try FileManager.default.createDirectory(at: folder(collection), withIntermediateDirectories: true)
        let object: [String: Any] = ["id": document.id, "version": document.version, "metadata": document.metadata,
                                     "attributes": document.attributes]
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        try data.write(to: file(id, collection), options: .atomic)
    }

    public func insert(_ document: DICOMArchiveDocument, into collection: DICOMArchiveCollection) async throws {
        try await load(collection)
        try await memory.insert(document, into: collection)
        try await write(document.id, collection)
    }

    public func save(_ document: DICOMArchiveDocument, in collection: DICOMArchiveCollection) async throws {
        try await load(collection)
        await memory.save(document, in: collection)
        try await write(document.id, collection)
    }

    public func replace(_ document: DICOMArchiveDocument, in collection: DICOMArchiveCollection) async throws -> Int {
        try await load(collection)
        let version = try await memory.replace(document, in: collection)
        try await write(document.id, collection)
        return version
    }

    public func document(_ id: String, in collection: DICOMArchiveCollection) async throws -> DICOMArchiveDocument? {
        try await load(collection)
        return await memory.document(id, in: collection)
    }

    public func delete(_ id: String, from collection: DICOMArchiveCollection) async throws -> Bool {
        try await load(collection)
        guard await memory.delete(id, from: collection) else { return false }
        try? FileManager.default.removeItem(at: file(id, collection))
        return true
    }

    public func documents(
        in collection: DICOMArchiveCollection, matching query: DICOMQuery
    ) async throws -> [DICOMArchiveDocument] {
        try await load(collection)
        return await memory.documents(in: collection, matching: query)
    }
}
