import Foundation

/// The instances of an archive, indexed by the attributes of the
/// Query/Retrieve information models (PS3.4 C.6): their index entries are
/// documents of the `instances` collection of a `DICOMArchiveIndex`, their
/// bytes are kept by a `DICOMInstanceStore`. It backs the storage, query,
/// retrieval, and Storage Commitment services of `DcmServer`, over DIMSE and
/// DICOMweb.
///
/// The archive holds no state of its own beside its index and its store, both
/// safe to call concurrently: its methods run where their caller runs, so that
/// the associations and requests it serves do not wait for each other.
public actor DICOMArchive {
    public struct Record: Sendable {
        /// The location of the instance in the store.
        public var location: String
        public var sopClassUID: String
        public var transferSyntaxUID: String
        /// Indexed attributes, by keyword.
        public var attributes: [String: String]
    }

    /// Unique keys and indexed attributes per level (PS3.4 C.6.1.1, C.6.2.1).
    static let levels: [(level: String, unique: String, keys: [String])] = [
        ("PATIENT", "PatientID", ["PatientName", "PatientID", "IssuerOfPatientID", "PatientBirthDate", "PatientSex"]),
        ("STUDY", "StudyInstanceUID", ["StudyInstanceUID", "StudyDate", "StudyTime", "AccessionNumber", "StudyID",
                                       "StudyDescription", "ReferringPhysicianName"]),
        ("SERIES", "SeriesInstanceUID", ["SeriesInstanceUID", "Modality", "SeriesNumber", "SeriesDescription"]),
        ("IMAGE", "SOPInstanceUID", ["SOPInstanceUID", "SOPClassUID", "InstanceNumber", "Rows", "Columns",
                                     "BitsAllocated", "NumberOfFrames"]),
    ]
    static let indexedKeys = levels.flatMap(\.keys) + ["TimezoneOffsetFromUTC"]
    /// Indexed keywords by tag (8 upper-case hexadecimal digits), and back.
    static let tags: [String: String] = Dictionary(uniqueKeysWithValues: indexedKeys.map {
        ($0, DicomSpec.shared.dataTag(forName: $0)!.code.uppercased())
    })
    static let keywords: [String: String] = Dictionary(uniqueKeysWithValues: tags.map { ($1, $0) })

    public nonisolated let index: DICOMArchiveIndex
    public nonisolated let store: DICOMInstanceStore

    public init(index: DICOMArchiveIndex = DICOMMemoryArchiveIndex(), store: DICOMInstanceStore) {
        self.index = index
        self.store = store
    }

    /// An archive of the Part 10 files of a directory, indexed in memory
    /// (call `scan()` to index the files already there).
    public init(directory: URL) {
        self.init(store: DICOMFileInstanceStore(directory: directory))
    }

    /// Indexes the Part 10 files of a `DICOMFileInstanceStore`; returns the
    /// number of instances indexed.
    public nonisolated func scan() async throws -> Int {
        guard let files = store as? DICOMFileInstanceStore else { return 0 }
        var count = 0
        for url in files.files() {
            guard let record = try? Self.record(of: url) else { continue }
            try await index.save(Self.document(record), in: .instances)
            count += 1
        }
        return count
    }

    static func record(of url: URL) throws -> Record {
        let header = try DICOMPart10Header.read(url)
        // Read as far as possible: a deviant file (truncated Pixel Data, an
        // unknown VR) is indexed with the attributes before the deviation,
        // its large Values left in the file.
        let file = try DicomFile(tolerantlyReadingPath: url.path, bulkDataLoadingPolicy: .lazy(minimumLength: 64 * 1024))
        guard let dataSet = file.dataset else {
            throw DICOMCommandError("cannot read \(url.lastPathComponent)")
        }
        return record(location: url.path, header: header, dataSet: dataSet)
    }

    static func record(location: String, header: DICOMPart10Header, dataSet: DataSet) -> Record {
        var attributes: [String: String] = [:]
        for key in indexedKeys {
            if let values = dataSet.textValues(forTag: key) ?? numericValues(dataSet.element(forTagName: key)) {
                attributes[key] = values.joined(separator: "\\")
            }
        }
        // The data set's UIDs prevail over File Meta Information that
        // disagrees with them.
        if attributes["SOPInstanceUID"]?.isEmpty ?? true { attributes["SOPInstanceUID"] = header.sopInstanceUID }
        if attributes["SOPClassUID"]?.isEmpty ?? true { attributes["SOPClassUID"] = header.sopClassUID }
        return Record(location: location, sopClassUID: attributes["SOPClassUID"] ?? header.sopClassUID,
                      transferSyntaxUID: header.transferSyntaxUID, attributes: attributes)
    }

    /// The Values of a binary numeric element (US, UL, SS, SL, SV, UV, FL,
    /// FD), as text: Rows, Columns, Bits Allocated have no text Values.
    static func numericValues(_ element: DataElement?) -> [String]? {
        guard let element else { return nil }
        if let values = element.uint16Values { return values.map { String($0) } }
        if let values = element.uint32Values { return values.map { String($0) } }
        if let values = element.int16Values { return values.map { String($0) } }
        if let values = element.int32Values { return values.map { String($0) } }
        if let values = element.uint64Values { return values.map { String($0) } }
        if let values = element.int64Values { return values.map { String($0) } }
        if let values = element.float32Values { return values.map { String($0) } }
        if let values = element.float64Values { return values.map { String($0) } }
        return nil
    }

    /// The VRs whose Values the DICOM JSON Model writes as numbers (PS3.18 F.2.3).
    static let numberVRs: Set<String> = ["US", "UL", "SS", "SL", "SV", "UV", "FL", "FD"]

    /// The version of the attributes an index entry holds, in the metadata
    /// `recordVersion` of its document: raised when the indexed attributes
    /// or their form change. Version 2 indexes binary numeric Values, as
    /// numbers. ``upgradeIndex()`` reads the instances of older entries again.
    public static let recordVersion = "2"

    /// The index document of a record: its attributes in the DICOM JSON
    /// Model, its location, transfer syntax and `recordVersion` as metadata.
    static func document(_ record: Record) -> DICOMArchiveDocument {
        var attributes: [String: Any] = [:]
        for (keyword, value) in record.attributes {
            guard let tag = tags[keyword] else { continue }
            let vr = DicomSpec.shared.vrForTag(withCode: tag.lowercased()).map { "\($0)" } ?? "UN"
            let values = value.isEmpty ? [] : value.components(separatedBy: "\\")
            if vr == "PN" {
                attributes[tag] = ["vr": vr, "Value": values.map { name -> [String: String] in
                    var groups: [String: String] = [:]
                    for (offset, group) in name.split(separator: "=", omittingEmptySubsequences: false).prefix(3).enumerated()
                    where !group.isEmpty {
                        groups[["Alphabetic", "Ideographic", "Phonetic"][offset]] = String(group)
                    }
                    return groups
                }]
            } else if numberVRs.contains(vr) {
                // Numbers, as the DICOM JSON Model writes them; a Value that is not one stays text.
                let numbers: [Any] = values.map { value in
                    if let integer = Int(value) { return integer }
                    if let real = Double(value) { return real }
                    return value
                }
                attributes[tag] = numbers.isEmpty ? ["vr": vr] : ["vr": vr, "Value": numbers]
            } else {
                attributes[tag] = values.isEmpty ? ["vr": vr] : ["vr": vr, "Value": values]
            }
        }
        return DICOMArchiveDocument(
            id: record.attributes["SOPInstanceUID"] ?? record.location, attributes: attributes,
            metadata: ["location": record.location, "sopClassUID": record.sopClassUID,
                       "transferSyntaxUID": record.transferSyntaxUID, "recordVersion": recordVersion])
    }

    static func record(_ document: DICOMArchiveDocument) -> Record {
        var attributes: [String: String] = [:]
        for (tag, value) in document.attributes {
            guard let keyword = keywords[tag], let attribute = value as? [String: Any] else { continue }
            attributes[keyword] = DICOMQueryMatcher.strings(attribute).joined(separator: "\\")
        }
        return Record(location: document.metadata["location"] ?? "", sopClassUID: document.metadata["sopClassUID"] ?? "",
                      transferSyntaxUID: document.metadata["transferSyntaxUID"] ?? "", attributes: attributes)
    }

    /// Writes a received instance and indexes it; returns its record. Its data
    /// set is read where the caller runs, without its bulk data: the data set
    /// the receiver already decoded (STOW-RS), else the attributes before Pixel
    /// Data, large values left unread.
    @discardableResult
    public nonisolated func store(_ instance: DICOMReceivedInstance) async throws -> Record {
        let dataSet = try Self.indexedDataSet(of: instance)
        let location = try await store.write(instance)
        let header = DICOMPart10Header(
            sopClassUID: instance.sopClassUID, sopInstanceUID: instance.sopInstanceUID,
            transferSyntaxUID: instance.transferSyntaxUID, dataSetOffset: 0, dataSetLength: 0)
        let record = Self.record(location: location, header: header, dataSet: dataSet)
        try await index.save(Self.document(record), in: .instances)
        return record
    }

    /// The data set of a received instance as its index entry needs it.
    static func indexedDataSet(of instance: DICOMReceivedInstance) throws -> DataSet {
        if let decoded = instance.decodedDataSet { return decoded }
        return try attributes(of: instance.payload, transferSyntax: instance.transferSyntaxUID)
    }

    /// The data set of a payload without its bulk data, as an index entry needs it.
    static func attributes(of payload: DICOMDataSetPayload, transferSyntax uid: String) throws -> DataSet {
        guard !TransferSyntax.deflatesDataSet(uid), let syntax = TransferSyntax(uid),
              let file = payload.part10File(transferSyntax: uid).map({ (url: $0, raw: false) })
                ?? payload.rawDataSetFile.map({ (url: $0, raw: true) }) else {
            // In memory: the bytes are already read.
            return try DICOMDataSetCoding.decode(payload.data(), transferSyntax: uid)
        }
        // From the file: values of 64 KiB and more left in it, reading stopped at Pixel Data.
        let stream = DicomInputStream(url: file.url)
        if file.raw { stream.imposedTransferSyntax = syntax }
        stream.bulkDataLoadingPolicy = .lazy(minimumLength: 64 * 1024)
        guard let dataSet = try stream.readDataset(withoutPixelData: true, enforceVR: false) else {
            throw DICOMCommandError("cannot parse the data set")
        }
        return dataSet
    }

    /// Reads again the instances whose index entries are older than
    /// ``recordVersion``, and indexes them anew; returns how many. The
    /// archive's own entry in the `archive` collection records the version
    /// once done: later calls return at once. An entry whose instance cannot
    /// be read stays as it is. Call it when an archive written by an earlier
    /// version opens.
    @discardableResult
    public nonisolated func upgradeIndex() async throws -> Int {
        let marker = try await index.document("index", in: .archive)
        guard marker?.metadata["recordVersion"] != Self.recordVersion else { return 0 }
        var upgraded = 0
        var batch: [DICOMArchiveDocument] = []
        for document in try await index.documents(in: .instances, matching: DICOMQuery(conditions: []))
        where document.metadata["recordVersion"] != Self.recordVersion {
            let old = Self.record(document)
            guard await store.exists(old.location), let item = try? await store.item(at: old.location),
                  let dataSet = try? Self.attributes(of: item.payload, transferSyntax: item.transferSyntaxUID) else { continue }
            let header = DICOMPart10Header(sopClassUID: old.sopClassUID, sopInstanceUID: item.sopInstanceUID,
                                           transferSyntaxUID: old.transferSyntaxUID, dataSetOffset: 0, dataSetLength: 0)
            var updated = Self.document(Self.record(location: old.location, header: header, dataSet: dataSet))
            // Metadata an application added stays.
            updated.metadata = document.metadata.merging(updated.metadata) { $1 }
            updated.id = document.id
            batch.append(updated)
            if batch.count == 500 {
                try await index.save(batch, in: .instances)
                upgraded += batch.count
                batch = []
            }
        }
        try await index.save(batch, in: .instances)
        upgraded += batch.count
        try await index.save(DICOMArchiveDocument(id: "index", attributes: [:], metadata: ["recordVersion": Self.recordVersion]),
                             in: .archive)
        return upgraded
    }

    /// Indexes a Part 10 file where it is, without copying it: an
    /// application that keeps its own files serves them through the archive.
    /// An entry of the same SOP Instance UID is replaced. The file is read
    /// where the caller runs, not on the archive: several are read together.
    @discardableResult
    public nonisolated func index(file url: URL) async throws -> Record {
        let record = try Self.record(of: url)
        try await index.save(Self.document(record), in: .instances)
        return record
    }

    /// The record of a Part 10 file whose data set the caller already read:
    /// only its File Meta Information is read again.
    public static func record(of url: URL, dataSet: DataSet) throws -> Record {
        record(location: url.path, header: try DICOMPart10Header.read(url), dataSet: dataSet)
    }

    /// Indexes a record made by `record(of:dataSet:)`; an entry of the same SOP Instance UID is replaced.
    public nonisolated func index(_ record: Record) async throws {
        try await index.save(Self.document(record), in: .instances)
    }

    /// Indexes several records made by `record(of:dataSet:)` in one call;
    /// entries of the same SOP Instance UIDs are replaced. A database index
    /// writes them together: an application that receives many instances at
    /// once indexes them without one commit each.
    /// - Parameter records: The records, a later one replacing an earlier one of the same SOP Instance UID.
    public nonisolated func index(_ records: [Record]) async throws {
        try await index.save(records.map(Self.document), in: .instances)
    }

    /// Removes an instance from the index and, unless `keepingFile`, its
    /// bytes from the store; returns whether it was indexed.
    @discardableResult
    public nonisolated func remove(_ sopInstanceUID: String, keepingFile: Bool = false) async throws -> Bool {
        guard let record = try await record(sopInstanceUID) else { return false }
        let removed = try await index.delete(sopInstanceUID, from: .instances)
        if !keepingFile, await store.exists(record.location) { try await store.remove(record.location) }
        return removed
    }

    /// Removes several instances from the index in one call, and, unless
    /// `keepingFiles`, their bytes from the store; returns how many were
    /// indexed. An application that keeps its own files removes thousands
    /// of entries without reading each record.
    /// - Parameters:
    ///   - sopInstanceUIDs: The SOP Instance UIDs, those not indexed ignored.
    ///   - keepingFiles: Whether the bytes stay in the store.
    @discardableResult
    public nonisolated func remove(_ sopInstanceUIDs: [String], keepingFiles: Bool = false) async throws -> Int {
        guard !keepingFiles else { return try await index.delete(sopInstanceUIDs, from: .instances) }
        var removed = 0
        for uid in sopInstanceUIDs where try await remove(uid) { removed += 1 }
        return removed
    }

    /// The record of an instance.
    public nonisolated func record(_ sopInstanceUID: String) async throws -> Record? {
        try await index.document(sopInstanceUID, in: .instances).map(Self.record)
    }

    /// The instance of a record, to send.
    public nonisolated func item(_ record: Record) async throws -> DICOMRetrieveItem {
        try await store.item(at: record.location)
    }

    /// Entities whose C-FIND responses are made together, their counts read
    /// from the index in one request.
    static let responseBatch = 64

    /// Instances read at the same time by `items(_:)`: a store may verify each one (checksum,
    /// index lookups) before it is sent.
    public static let retrieveConcurrency = 8

    /// The instances of `records`, in their order, read by the store together.
    public nonisolated func items(_ records: [Record]) async throws -> [DICOMRetrieveItem] {
        try await store.items(at: records.map(\.location))
    }

    /// The groups of records at `level` matching `identifier`, each the
    /// records of one patient, study, series, or instance, in a stable order.
    public nonisolated func match(_ identifier: DataSet, level: String) async throws -> [[Record]] {
        guard let depth = Self.levels.firstIndex(where: { $0.level == level }) else {
            throw DICOMCommandError("unknown Query/Retrieve Level \(level)")
        }
        // Keys of this level and the levels above it take part in matching.
        let keys = Self.levels[...depth].flatMap(\.keys)
        var conditions: [(String, String)] = []
        for key in keys {
            guard let values = identifier.textValues(forTag: key) else { continue }
            let value = values.joined(separator: "\\")
            if !value.isEmpty, value != "*" { conditions.append((key, value)) }
        }
        // The index is asked for the candidates of these keys only.
        let allowed = Set(keys.compactMap { Self.tags[$0] })
        let query = DICOMQuery(conditions: try DICOMQuery(identifier: identifier).conditions.filter {
            $0.path.count == 1 && allowed.contains($0.path[0])
        })
        let candidates = try await index.documents(in: .instances, matching: query).map(Self.record)
        let unique = Self.levels[depth].unique
        var groups: [String: [Record]] = [:]
        var order: [String] = []
        for record in candidates.sorted(by: Self.locationPrecedes) {
            guard conditions.allSatisfy({ key, value in
                DICOMQueryMatching.matches(record.attributes[key] ?? "", key: value, keyword: key)
            }) else { continue }
            let id = record.attributes[unique] ?? ""
            if groups[id] == nil { order.append(id) }
            groups[id, default: []].append(record)
        }
        return order.map { groups[$0]! }
    }

    /// The matches of a query grouped by entity, before their responses are
    /// made: the counts of the entities of a page are read when the page is
    /// answered, not those of every entity found.
    struct Matches: Sendable {
        var level: String
        /// The records of each entity, those that match first, by location.
        var groups: [[Record]]
        /// The summaries the index computed, by the value of the entities'
        /// unique key; nil when it does not compute them: they come from
        /// `groups` then, which hold every instance of their entities.
        var summaries: [String: DICOMArchiveEntitySummary]?
        /// The unique keys of the entities an index listed, whose records are read with their
        /// responses: `groups` is empty then.
        var listed: [String]?

        var count: Int { listed?.count ?? groups.count }
    }

    /// The order of locations: their UTF-8 bytes, as an index orders them.
    static func locationPrecedes(_ lhs: Record, _ rhs: Record) -> Bool {
        lhs.location.utf8.lexicographicallyPrecedes(rhs.location.utf8)
    }

    /// The values of Modality of a record, the empty ones of a deviant file (`MR\`) left out, as an index holds them.
    static func modalities(of record: Record) -> [String] {
        (record.attributes["Modality"] ?? "").components(separatedBy: "\\").filter { !$0.isEmpty }
    }

    /// The Modalities in Study asked, when the index matches them by equality: empty without
    /// the key, nil for a wild card.
    static func literalModalities(_ identifier: DataSet) -> [String]? {
        let values = identifier.textValues(forTag: "ModalitiesInStudy")?.filter { !$0.isEmpty } ?? []
        guard !values.contains("*") else { return [] }
        return values.contains { $0.contains("*") || $0.contains("?") } ? nil : values
    }

    /// The tag of the unique key of the entities of `level` the index may
    /// summarize: studies and series.
    static func summaryTag(_ level: String) -> String? {
        ["STUDY": "0020000D", "SERIES": "0020000E"][level]
    }

    /// Whether the index summarizes the entities of `level`.
    nonisolated func summarizes(_ level: String) async throws -> Bool {
        guard let tag = Self.summaryTag(level) else { return false }
        return try await index.summaries(in: .instances, groupedBy: tag, values: []) != nil
    }

    /// Reads from the index the summaries of the entities of `range` it has not read yet.
    nonisolated func summarize(_ matches: inout Matches, _ range: Range<Int>) async throws {
        guard var summaries = matches.summaries, let tag = Self.summaryTag(matches.level),
              let unique = Self.levels.first(where: { $0.level == matches.level })?.unique else { return }
        let missing = Set(matches.groups[range].compactMap { $0.first?.attributes[unique] }.filter { summaries[$0] == nil })
        guard !missing.isEmpty else { return }
        for (value, summary) in try await index.summaries(in: .instances, groupedBy: tag, values: missing) ?? [:] {
            summaries[value] = summary
        }
        matches.summaries = summaries
    }

    /// The summary of an entity: the index's, else counted on its records.
    static func summary(of group: [Record], in matches: Matches) -> DICOMArchiveEntitySummary {
        if let summaries = matches.summaries, let unique = levels.first(where: { $0.level == matches.level })?.unique,
           let value = group.first?.attributes[unique], let summary = summaries[value] {
            return summary
        }
        return DICOMArchiveEntitySummary(records: group)
    }

    /// The studies one of whose series has one of the Modalities in Study
    /// asked (PS3.4 C.6.2.1.2.1), each value matched with its wildcards
    /// (C.2.2.2.4); other levels, an empty key and a lone `*` (universal
    /// matching) keep them all.
    nonisolated func matchModalities(_ matches: inout Matches, _ identifier: DataSet) async throws {
        guard matches.level == "STUDY", let values = identifier.textValues(forTag: "ModalitiesInStudy")?.filter({ !$0.isEmpty }),
              !values.isEmpty, !values.contains("*") else { return }
        try await summarize(&matches, 0..<matches.groups.count)
        let found = matches
        matches.groups = found.groups.filter { group in
            Self.summary(of: group, in: found).modalities.contains { modality in
                values.contains { DICOMQueryMatching.matches(modality, key: $0, keyword: "Modality") }
            }
        }
    }

    /// The matches of a C-FIND identifier, with its return keys filled.
    public nonisolated func find(_ identifier: DataSet) async throws -> [DataSet] {
        try await find(identifier, range: 0..<Int.max).matches
    }

    /// One page of the matches of a C-FIND identifier, with its return keys
    /// filled, and the number of matches in all: only the entities of the
    /// page are counted (PS3.18 8.3.4.4, `offset` and `limit` of QIDO-RS).
    /// - Parameters:
    ///   - identifier: The identifier, its Query/Retrieve Level included.
    ///   - range: The positions of the matches to answer, in their stable order.
    /// - Returns: The matches of `range`, and the number of matches.
    public nonisolated func find(_ identifier: DataSet, range: Range<Int>) async throws -> (matches: [DataSet], total: Int) {
        let level = identifier.string(forTag: "QueryRetrieveLevel") ?? ""
        var matches: Matches
        let page: Range<Int>
        let total: Int
        if let entities = try await entityPage(identifier, level: level, range: range) {
            // The entities of the page alone, from an index that lists them.
            matches = Matches(level: level, groups: entities.groups, summaries: try await summarizes(level) ? [:] : nil)
            page = 0..<entities.groups.count
            total = entities.total
        } else {
            matches = Matches(level: level, groups: try await match(identifier, level: level),
                              summaries: try await summarizes(level) ? [:] : nil)
            try await matchModalities(&matches, identifier)
            page = range.clamped(to: 0..<matches.groups.count)
            total = matches.groups.count
        }
        try await summarize(&matches, page)
        let requested = identifier.allElements.map(\.name)
        let responses = matches.groups[page].map { group in
            let summary = Self.summary(of: group, in: matches)
            // Indexed values are UTF-8: declare it first, or a non-ASCII
            // value cannot be encoded in the default repertoire.
            let match = DataSet()
            _ = match.set(value: "ISO_IR 192", forTagName: "SpecificCharacterSet")
            for keyword in requested where keyword != "SpecificCharacterSet" {
                if let value = Self.value(of: keyword, in: group, level: level, summary: summary) {
                    _ = match.set(value: value, forTagName: keyword)
                } else if let element = identifier.element(forTagName: keyword), element.vr != .SQ {
                    // Unsupported keys are returned empty.
                    _ = match.set(value: "", forTagName: keyword)
                }
            }
            return match
        }
        return (responses, total)
    }

    /// The groups of the entities of a page of `match(_:level:)`, and the number of entities,
    /// when the index lists the entities of the level: a study, series or instance query whose
    /// conditions are UIDs (universal matching, or the UIDs of the levels above), a Modality or
    /// Modalities in Study without wild cards, matched exactly by the index. Nil otherwise: every candidate instance is read then.
    nonisolated func entityPage(_ identifier: DataSet, level: String,
                                range: Range<Int>) async throws -> (groups: [[Record]], total: Int)? {
        guard let depth = Self.levels.firstIndex(where: { $0.level == level }), level != "PATIENT",
              let tag = Self.tags[Self.levels[depth].unique] else { return nil }
        var uids: [String: [String]] = [:]
        if level == "STUDY" {
            guard let modalities = Self.literalModalities(identifier) else { return nil }
            if !modalities.isEmpty { uids["00080061"] = modalities }
        }
        var conditions: [(String, String)] = [], modality: String?
        for key in Self.levels[...depth].flatMap(\.keys) {
            guard let values = identifier.textValues(forTag: key) else { continue }
            let value = values.joined(separator: "\\")
            guard !value.isEmpty, value != "*" else { continue }
            if key == "Modality", !value.contains(where: { "*?\\".contains($0) }) {
                uids["00080060"] = [value]
                modality = value
                continue
            }
            // UID list matching is equality (PS3.4 C.2.2.2.2): the index answers it exactly.
            guard let keyTag = Self.tags[key], DicomSpec.shared.vrForTag(withCode: keyTag.lowercased()) == .UI else { return nil }
            uids[keyTag] = value.split(separator: "\\").map(String.init)
            conditions.append((key, value))
        }
        guard let page = try await index.entities(in: .instances, identifiedBy: tag, uids: uids,
                                                  orderedBy: "location", range: range) else { return nil }
        guard !page.values.isEmpty else { return ([], page.total) }
        let unique = Self.levels[depth].unique
        let documents = try await index.documents(in: .instances, matching: DICOMQuery(conditions: [
            .init(path: [tag], vr: "UI", constraint: .equals(page.values)),
        ]))
        var groups: [String: [Record]] = [:]
        for record in documents.map(Self.record).sorted(by: Self.locationPrecedes) where conditions.allSatisfy({ key, value in
            DICOMQueryMatching.matches(record.attributes[key] ?? "", key: value, keyword: key)
        }) && modality.map({ Self.modalities(of: record).contains($0) }) ?? true {
            groups[record.attributes[unique] ?? "", default: []].append(record)
        }
        return (page.values.compactMap { groups[$0] }, page.total)
    }

    /// A return key: an indexed attribute or a count of the entity.
    static func value(of keyword: String, in group: [Record], level: String, summary: DICOMArchiveEntitySummary) -> String? {
        switch keyword {
        case "QueryRetrieveLevel": return level
        case "SpecificCharacterSet": return nil
        case "NumberOfStudyRelatedInstances", "NumberOfSeriesRelatedInstances", "NumberOfPatientRelatedInstances":
            return String(summary.instances)
        case "NumberOfStudyRelatedSeries", "NumberOfPatientRelatedSeries":
            return String(summary.series)
        case "NumberOfPatientRelatedStudies":
            return String(summary.studies)
        case "ModalitiesInStudy":
            return summary.modalities.joined(separator: "\\")
        case "SOPClassesInStudy":
            return summary.sopClasses.joined(separator: "\\")
        default:
            return group.first?.attributes[keyword]
        }
    }
}

extension DICOMArchiveEntitySummary {
    /// The summary of the records of an entity, as an index computes it.
    init(records: [DICOMArchive.Record]) {
        func values(_ keyword: String) -> Set<String> {
            Set(records.flatMap { ($0.attributes[keyword] ?? "").components(separatedBy: "\\") }.filter { !$0.isEmpty })
        }
        self.init(instances: records.count, series: values("SeriesInstanceUID").count, studies: values("StudyInstanceUID").count,
                  modalities: values("Modality").sorted(), sopClasses: Set(records.map(\.sopClassUID).filter { !$0.isEmpty }).sorted())
    }
}

/// Storage, query, retrieval, and Storage Commitment over a
/// `DICOMArchive`, for DIMSE and for DICOMweb.
public struct DICOMArchiveServices: DICOMStorageService, DICOMQueryService, DICOMRetrieveService,
    DICOMStorageCommitmentService, DICOMwebSearchService, DICOMwebRetrieveService, DICOMwebStoreService {
    public var queryRetrieveOptions: DICOMQueryRetrieveOptions { [.relational, .combinedDateTime, .fuzzyPersonNames, .timezoneAdjustment, .enhancedMultiFrameConversion] }
    public let archive: DICOMArchive
    /// C-MOVE destinations and Storage Commitment SCUs, by AE title.
    public let destinations: [String: DICOMRemoteNode]
    /// What to do with received instances that do not conform to their IOD.
    public let validation: DICOMIODValidationPolicy
    /// Receives the audit messages of storage, query, and retrieval (PS3.15
    /// A.5.3): DICOM Instances Transferred, Query, Begin Transferring DICOM
    /// Instances.
    public let audit: DICOMAuditRecorder?
    public let auditSource: DICOMAuditSource
    /// Notified of each instance stored, for Instance Availability
    /// Notification.
    public let availability: DICOMInstanceAvailabilityNotifier?

    public init(archive: DICOMArchive, destinations: [String: DICOMRemoteNode] = [:],
                validation: DICOMIODValidationPolicy = .off, audit: DICOMAuditRecorder? = nil,
                auditSource: DICOMAuditSource = DICOMAuditSource(id: "DcmSwift"),
                availability: DICOMInstanceAvailabilityNotifier? = nil) {
        self.availability = availability
        self.archive = archive
        self.destinations = destinations
        self.validation = validation
        self.audit = audit
        self.auditSource = auditSource
    }

    // MARK: Audit

    /// DICOM Instances Transferred for a received instance: created when the
    /// archive did not hold it, read otherwise.
    private func auditReceived(_ instance: DICOMReceivedInstance, existed: Bool, stored: Bool,
                               sender: DICOMAuditMessage.ActiveParticipant,
                               receiver: DICOMAuditMessage.ActiveParticipant) async {
        guard let audit else { return }
        let objects = (try? instance.dataSet()).map(DICOMAuditMessage.objects(of:))
            ?? (.study(uid: "unknown", sopClasses: [.init(uid: instance.sopClassUID, numberOfInstances: 1)]),
                .patient(id: "unknown", name: "unknown"))
        await audit.record(.instancesTransferred(
            action: existed ? .read : .create, sender: sender, receiver: receiver, studies: [objects.study],
            patient: objects.patient, source: auditSource, outcome: stored ? .success : .minorFailure))
    }

    private func local(_ aeTitle: String, isRequestor: Bool = false) -> DICOMAuditMessage.ActiveParticipant {
        .application(aeTitles: [aeTitle], isRequestor: isRequestor)
    }

    private func remote(_ context: DICOMServiceContext) -> DICOMAuditMessage.ActiveParticipant {
        .node(aeTitle: context.callingAETitle, host: DICOMAuditMessage.host(of: context.remoteAddress), isRequestor: true)
    }

    private func remote(_ context: DICOMwebRequestContext) -> DICOMAuditMessage.ActiveParticipant {
        let host = DICOMAuditMessage.host(of: context.remoteAddress)
        return .node(aeTitle: "", host: host, isRequestor: true)
    }

    /// Validates a received instance as the policy says; true when it is to
    /// be stored with a warning, false when it conforms, and nil when it is
    /// refused.
    private func admit(_ instance: DICOMReceivedInstance) -> Bool? {
        guard let report = validation.report(for: instance) else { return false }
        Logger.warning("\(instance.sopInstanceUID) does not conform to the \(report.iod ?? "IOD"): "
            + report.findings.map(\.description).joined(separator: "; "))
        return validation == .reject ? nil : true
    }

    // MARK: DIMSE

    public func store(_ instance: DICOMReceivedInstance, context: DICOMServiceContext) async throws -> DICOMStatus {
        let existed = audit != nil ? try await archive.record(instance.sopInstanceUID) != nil : false
        guard let warn = admit(instance) else {
            await auditReceived(instance, existed: existed, stored: false, sender: remote(context),
                                receiver: local(context.calledAETitle))
            return .storageDataSetDoesNotMatchSOPClass
        }
        do {
            let record = try await archive.store(instance)
            await availability?.stored(record)
        } catch {
            await auditReceived(instance, existed: existed, stored: false, sender: remote(context),
                                receiver: local(context.calledAETitle))
            throw error
        }
        await auditReceived(instance, existed: existed, stored: true, sender: remote(context),
                            receiver: local(context.calledAETitle))
        return warn ? .storageDataSetDoesNotMatchSOPClassWarning : .success
    }

    public func find(
        _ identifier: DataSet, informationModel: String, context: DICOMServiceContext
    ) async throws -> AsyncThrowingStream<DataSet, Error> {
        let level = try DICOMArchiveQueryRetrieve.validate(identifier, model: informationModel, options: context.queryRetrieveOptions, retrieve: false)
        let archive = try await self.archive.queryRetrieveView(identifier)
        let found = try await archive.extendedFound(identifier, level: level, options: context.queryRetrieveOptions)
        if let audit {
            let syntax = context.presentationContext.transferSyntax
            await audit.record(.query(
                issuer: remote(context), responder: local(context.calledAETitle), sopClassUID: informationModel,
                query: (try? DICOMDataSetCoding.encode(identifier, transferSyntax: syntax)) ?? Data(),
                transferSyntaxUID: syntax, source: auditSource))
        }
        // The responses are made as they are sent, a batch at a time: the
        // first one leaves before the counts of the last entity are read.
        nonisolated(unsafe) let keys = identifier
        return AsyncThrowingStream { continuation in
            let task = Task {
                var matches = found
                var start = 0
                do {
                    while start < matches.count, !Task.isCancelled {
                        let end = min(start + DICOMArchive.responseBatch, matches.count)
                        for response in try await archive.extendedResponses(&matches, keys, range: start..<end) {
                            continuation.yield(response)
                        }
                        start = end
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func retrieve(
        _ identifier: DataSet, informationModel: String, context: DICOMServiceContext
    ) async throws -> [DICOMRetrieveItem] {
        var items: [DICOMRetrieveItem] = []
        for try await item in try await retrieveItems(identifier, informationModel: informationModel, context: context).items {
            items.append(item)
        }
        return items
    }

    /// Instances read from the store by this many at a time while a
    /// C-MOVE or C-GET sends them.
    static let retrievalChunk = 16

    /// The matching instances, read from the store as the sub-operations
    /// send them, 16 at a time: the first one leaves before
    /// the last one is read.
    public func retrieveItems(
        _ identifier: DataSet, informationModel: String, context: DICOMServiceContext
    ) async throws -> DICOMRetrieveItems {
        let level = try DICOMArchiveQueryRetrieve.validate(identifier, model: informationModel, options: context.queryRetrieveOptions, retrieve: true)
        let archive = try await self.archive.queryRetrieveView(identifier)
        let composite = [DICOMSOPClass.compositeInstanceRootGet, DICOMSOPClass.compositeInstanceRootMove,
                         DICOMSOPClass.compositeInstanceRetrieveWithoutBulkDataGet].contains(informationModel)
        var records: [DICOMArchive.Record] = []
        if composite {
            for uid in identifier.textValues(forTag: "SOPInstanceUID") ?? [] {
                if let record = try await archive.record(uid), !records.contains(where: { $0.attributes["SOPInstanceUID"] == uid }) { records.append(record) }
            }
        } else {
            let keys = DICOMArchiveQueryRetrieve.retrievalKeys(identifier, model: informationModel, level: level)
            records = Array(try await archive.extendedMatches(keys, level: level, options: context.queryRetrieveOptions).joined())
        }
        if let audit, !records.isEmpty {
            // C-MOVE sends to the Move Destination, C-GET to the requestor.
            let receiver: DICOMAuditMessage.ActiveParticipant
            var others: [DICOMAuditMessage.ActiveParticipant] = []
            if let destination = context.moveDestination {
                receiver = .node(aeTitle: destination, host: destinations[destination]?.host, isRequestor: false)
                others = [remote(context)]
            } else {
                receiver = remote(context)
            }
            let objects = DICOMAuditMessage.objects(of: records)
            let patients = objects.filter { $0.idType == .patientNumber }
            await audit.record(.beginTransferring(
                sender: local(context.calledAETitle), receiver: receiver, others: others,
                studies: objects.filter { $0.idType != .patientNumber },
                patient: patients.first ?? .patient(id: "unknown", name: "unknown"), source: auditSource))
        }
        let withoutBulkData = informationModel == DICOMSOPClass.compositeInstanceRetrieveWithoutBulkDataGet
        if level == "FRAME" {
            // Frames of one instance, extracted before the sub-operation.
            return DICOMRetrieveItems(try await archive.items(records).map {
                try DICOMFrameExtraction.extract(withoutBulkData ? try DICOMArchiveQueryRetrieve.withoutBulkData($0) : $0,
                                                 identifier: identifier)
            })
        }
        let chunks = stride(from: 0, to: records.count, by: Self.retrievalChunk).map {
            Array(records[$0..<min($0 + Self.retrievalChunk, records.count)])
        }
        let cursor = Cursor()
        // Pulled: a chunk is read when the sub-operations reach it.
        return DICOMRetrieveItems(count: records.count, items: AsyncThrowingStream<DICOMRetrieveItem, Error> {
            if let item = cursor.pop() { return item }
            guard let chunk = cursor.next(chunks.count) else { return nil }
            cursor.push(try await archive.items(chunks[chunk]).map {
                withoutBulkData ? try DICOMArchiveQueryRetrieve.withoutBulkData($0) : $0
            })
            return cursor.pop()
        })
    }

    /// The position of a retrieval among its chunks, and the instances of
    /// the chunk read last; the stream that pulls them uses it serially.
    private final class Cursor: @unchecked Sendable {
        private let lock = NSLock()
        private var position = 0
        private var buffer: [DICOMRetrieveItem] = []

        func push(_ items: [DICOMRetrieveItem]) {
            lock.lock()
            defer { lock.unlock() }
            buffer = items.reversed()
        }

        func pop() -> DICOMRetrieveItem? {
            lock.lock()
            defer { lock.unlock() }
            return buffer.popLast()
        }

        func next(_ count: Int) -> Int? {
            lock.lock()
            defer { lock.unlock() }
            guard position < count else { return nil }
            position += 1
            return position - 1
        }
    }

    public func destination(for aeTitle: String) async -> DICOMRemoteNode? {
        destinations[aeTitle]
    }

    /// Commits the instances in the directory (PS3.4 J.3.3.2).
    public func commit(
        _ request: DICOMStorageCommitmentRequest, context: DICOMServiceContext
    ) async throws -> DICOMStorageCommitmentResult {
        var result = DICOMStorageCommitmentResult(
            transactionUID: request.transactionUID, committed: [], retrieveAETitle: context.calledAETitle)
        for reference in request.references {
            guard let record = try await archive.record(reference.sopInstanceUID),
                  await archive.store.exists(record.location) else {
                result.failed.append(.init(reference: reference, reason: DICOMStorageCommitmentResult.FailureReason.noSuchSOPInstance))
                continue
            }
            if record.sopClassUID == reference.sopClassUID {
                result.committed.append(reference)
            } else {
                result.failed.append(.init(
                    reference: reference, reason: DICOMStorageCommitmentResult.FailureReason.classInstanceConflict))
            }
        }
        return result
    }

    // MARK: DICOMweb

    public func search(
        _ identifier: DataSet, level: DICOMwebSearchLevel, query: DICOMwebSearchQuery, context: DICOMwebRequestContext
    ) async throws -> [DataSet] {
        try await search(identifier, level: level, query: query, range: 0..<Int.max, context: context).matches
    }

    /// One page of the matches: only the entities of the page are counted.
    public func search(
        _ identifier: DataSet, level: DICOMwebSearchLevel, query: DICOMwebSearchQuery, range: Range<Int>,
        context: DICOMwebRequestContext
    ) async throws -> DICOMwebSearchPage {
        let found = try await archive.find(identifier, range: range)
        if let audit {
            // QIDO-RS searches the Study Root information model.
            await audit.record(.query(
                issuer: remote(context), responder: local(auditSource.id),
                sopClassUID: "1.2.840.10008.5.1.4.1.2.2.1",
                query: (try? DICOMDataSetCoding.encode(identifier, transferSyntax: TransferSyntax.explicitVRLittleEndian)) ?? Data(),
                transferSyntaxUID: TransferSyntax.explicitVRLittleEndian, source: auditSource))
        }
        return DICOMwebSearchPage(matches: found.matches, total: found.total)
    }

    public func instances(
        study: String, series: String?, instance: String?, context: DICOMwebRequestContext
    ) async throws -> [DICOMRetrieveItem] {
        let identifier = DataSet()
        _ = identifier.set(value: study, forTagName: "StudyInstanceUID")
        if let series { _ = identifier.set(value: series, forTagName: "SeriesInstanceUID") }
        if let instance { _ = identifier.set(value: instance, forTagName: "SOPInstanceUID") }
        let level = instance != nil ? "IMAGE" : series != nil ? "SERIES" : "STUDY"
        let records = try await archive.match(identifier, level: level).joined()
        // Instances in series and instance number order.
        func key(_ record: DICOMArchive.Record) -> (Int, Int, String) {
            let series: Int = Int(record.attributes["SeriesNumber"] ?? "") ?? 0
            let instance: Int = Int(record.attributes["InstanceNumber"] ?? "") ?? 0
            return (series, instance, record.location)
        }
        let ordered = records.sorted { key($0) < key($1) }
        if let audit, !ordered.isEmpty {
            // WADO-RS sends copies to the user agent.
            let objects = DICOMAuditMessage.objects(of: ordered)
            let patients = objects.filter { $0.idType == .patientNumber }
            await audit.record(.instancesTransferred(
                action: .read, sender: local(auditSource.id), receiver: remote(context),
                studies: objects.filter { $0.idType != .patientNumber },
                patient: patients.first ?? .patient(id: "unknown", name: "unknown"), source: auditSource))
        }
        return try await archive.items(ordered)
    }

    public func store(
        _ instance: DICOMReceivedInstance, context: DICOMwebRequestContext
    ) async throws -> DICOMwebStoreResult {
        let existed = audit != nil ? try await archive.record(instance.sopInstanceUID) != nil : false
        guard let warn = admit(instance) else {
            await auditReceived(instance, existed: existed, stored: false, sender: remote(context),
                                receiver: local(auditSource.id))
            return .failed(DICOMwebStoreResponse.dataSetDoesNotMatchSOPClass)
        }
        do {
            let record = try await archive.store(instance)
            await availability?.stored(record)
            await auditReceived(instance, existed: existed, stored: true, sender: remote(context),
                                receiver: local(auditSource.id))
            return warn ? .storedWithWarning(DICOMwebStoreResponse.dataSetDoesNotMatchSOPClassWarning) : .stored
        } catch {
            await auditReceived(instance, existed: existed, stored: false, sender: remote(context),
                                receiver: local(auditSource.id))
            return .failed(DICOMwebStoreResponse.processingFailure)
        }
    }
}

/// `transform` applied to every element, at most `limit` at a time; the results keep the
/// elements' order. The first error cancels the others and is thrown.
public func orderedConcurrentMap<Element: Sendable, Result: Sendable>(
    _ elements: [Element], limit: Int, _ transform: @escaping @Sendable (Element) async throws -> Result
) async throws -> [Result] {
    guard limit > 1, elements.count > 1 else {
        var results: [Result] = []
        for element in elements { results.append(try await transform(element)) }
        return results
    }
    return try await withThrowingTaskGroup(of: (Int, Result).self) { group in
        var results = [Result?](repeating: nil, count: elements.count)
        var next = 0
        func start() {
            let index = next
            group.addTask { (index, try await transform(elements[index])) }
            next += 1
        }
        while next < min(limit, elements.count) { start() }
        while let (index, result) = try await group.next() {
            results[index] = result
            if next < elements.count { start() }
        }
        return results.map { $0! }
    }
}
