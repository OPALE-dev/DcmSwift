import Foundation

/// Identifier rules for the standard archive information models (PS3.4 C, Y, Z).
enum DICOMArchiveQueryRetrieve {
    static func validate(_ identifier: DataSet, model: String, options: DICOMQueryRetrieveOptions,
                         retrieve: Bool) throws -> String {
        func invalid(_ reason: String) throws -> Never {
            throw DICOMServiceError(status: .identifierDoesNotMatchSOPClass, comment: reason)
        }
        let composite = [DICOMSOPClass.compositeInstanceRootGet, DICOMSOPClass.compositeInstanceRootMove,
                         DICOMSOPClass.compositeInstanceRetrieveWithoutBulkDataGet].contains(model)
        guard (retrieve ? DICOMQueryRetrieveOptions.retrieveModels + [DICOMSOPClass.compositeInstanceRetrieveWithoutBulkDataGet]
                        : DICOMQueryRetrieveOptions.findModels).contains(model) else { try invalid("unsupported information model") }
        if let zone = identifier.string(forTag: "TimezoneOffsetFromUTC"), !zone.isEmpty {
            guard zone.count == 5, zone.first == "+" || zone.first == "-",
                  let hours = Int(zone.dropFirst().prefix(2)), let minutes = Int(zone.suffix(2)),
                  zone.dropFirst().allSatisfy({ $0 >= "0" && $0 <= "9" }), minutes < 60,
                  hours < (zone.first == "-" ? 12 : 14) || (hours == (zone.first == "-" ? 12 : 14) && minutes == 0) else {
                try invalid("invalid Timezone Offset From UTC")
            }
        }
        if identifier.element(forTagName: "QueryRetrieveView") != nil {
            guard options.contains(.enhancedMultiFrameConversion),
                  let view = identifier.string(forTag: "QueryRetrieveView"), DICOMEnhancedMultiFrameConversion.View(rawValue: view) != nil else {
                try invalid("invalid or unnegotiated Query/Retrieve View")
            }
        }
        let level = identifier.string(forTag: "QueryRetrieveLevel") ?? ""
        if composite {
            guard ["IMAGE", "FRAME"].contains(level),
                  model != DICOMSOPClass.compositeInstanceRetrieveWithoutBulkDataGet || level == "IMAGE",
                  identifier.element(forTagName: "SpecificCharacterSet") == nil else { try invalid("invalid Composite Instance Root identifier") }
            try requireUID(identifier, keyword: "SOPInstanceUID", list: level == "IMAGE")
            let allowed: Set<String> = ["QueryRetrieveLevel", "SOPInstanceUID", "SimpleFrameList", "CalculatedFrameList", "TimeRange", "QueryRetrieveView"]
            guard identifier.allElements.allSatisfy({ allowed.contains($0.name) }),
                  level == "FRAME" || identifier.allElements.allSatisfy({ !["SimpleFrameList", "CalculatedFrameList", "TimeRange"].contains($0.name) }) else {
                try invalid("unexpected key in Composite Instance Root identifier")
            }
            return level
        }
        let hierarchy = hierarchy(model)
        guard let depth = hierarchy.firstIndex(where: { $0.level == level }) else { try invalid("invalid Query/Retrieve Level") }
        if !options.contains(.relational) {
            for ancestor in hierarchy.prefix(depth) {
                if !retrieve, identifier.allElements.contains(where: { ancestor.keys.contains($0.name) && $0.name != ancestor.unique }) {
                    try invalid("ancestor query keys must be unique keys")
                }
                if ancestor.unique == "PatientID" {
                    let value = identifier.textValues(forTag: ancestor.unique) ?? []
                    guard value.count == 1, !value[0].isEmpty, !value[0].contains("*"), !value[0].contains("?") else {
                        try invalid("ancestor Patient ID is required")
                    }
                } else { try requireUID(identifier, keyword: ancestor.unique, list: false) }
            }
            if !retrieve {
                let descendants = hierarchy.dropFirst(depth + 1).flatMap(\.keys)
                guard !identifier.allElements.contains(where: { descendants.contains($0.name) }) else {
                    try invalid("keys below query level require relational queries")
                }
            }
        }
        if retrieve {
            if level == "PATIENT" {
                guard let value = identifier.string(forTag: "PatientID"), !value.isEmpty,
                      !value.contains("*"), !value.contains("?"), !value.contains("\\") else { try invalid("Patient ID is required") }
            } else { try requireUID(identifier, keyword: hierarchy[depth].unique, list: true) }
            // Other keys (Patient ID in Study Root, Patient's Name…) are
            // ignored rather than refused, as most archives do: many SCUs
            // send them with a C-MOVE or a C-GET (PS3.4 C.4.2.2.1 asks for
            // unique keys only). `retrievalKeys` leaves them out of matching.
        }
        return level
    }

    /// The levels of an information model, from its root.
    static func hierarchy(_ model: String) -> [(level: String, unique: String, keys: [String])] {
        let patientStudy = [DICOMSOPClass.patientStudyOnlyFind, DICOMSOPClass.patientStudyOnlyGet, DICOMSOPClass.patientStudyOnlyMove].contains(model)
        let studyRoot = [DICOMSOPClass.studyRootFind, DICOMSOPClass.studyRootGet, DICOMSOPClass.studyRootMove].contains(model)
        return Array(DICOMArchive.levels.dropFirst(studyRoot ? 1 : 0).prefix(patientStudy ? 2 : 4))
    }

    /// A retrieval identifier with its unique keys only, those of `level`
    /// and the levels above it in `model`: the others do not take part in
    /// matching.
    static func retrievalKeys(_ identifier: DataSet, model: String, level: String) -> DataSet {
        let hierarchy = hierarchy(model)
        let depth = hierarchy.firstIndex(where: { $0.level == level }) ?? hierarchy.count - 1
        let kept = Set(hierarchy.prefix(depth + 1).map(\.unique) + ["QueryRetrieveLevel", "SpecificCharacterSet", "IssuerOfPatientID", "QueryRetrieveView"])
        let keys = DataSet()
        for keyword in kept {
            guard let values = identifier.textValues(forTag: keyword) else { continue }
            _ = keys.set(value: values.joined(separator: "\\"), forTagName: keyword)
        }
        return keys
    }

    static func requireUID(_ identifier: DataSet, keyword: String, list: Bool) throws {
        let values = identifier.textValues(forTag: keyword) ?? []
        guard !values.isEmpty, list || values.count == 1,
              values.allSatisfy(DICOMUniqueIdentifier.isValid) else {
            throw DICOMServiceError(status: .identifierDoesNotMatchSOPClass, comment: "invalid or missing \(keyword)")
        }
    }

    static func matcher(_ options: DICOMQueryRetrieveOptions) -> DICOMQueryMatcher {
        DICOMQueryMatcher(combinedDateTime: options.contains(.combinedDateTime) ? [("00080020", "00080030")] : [],
            echoed: ["00080052"], fuzzyPersonNames: options.contains(.fuzzyPersonNames),
            timezoneAdjustment: options.contains(.timezoneAdjustment), literalPersonNames: true)
    }

    /// PS3.4 Z.1.3: only these top-level attributes and nested waveform samples.
    /// Icon Image Sequence pixel data and private attributes are retained.
    static func withoutBulkData(_ item: DICOMRetrieveItem) throws -> DICOMRetrieveItem {
        let dataSet = try DICOMDataSetCoding.decode(item.payload.data(), transferSyntax: item.transferSyntaxUID)
        let tags: Set<String> = ["7fe00010", "7fe00008", "7fe00009", "00287fe0", "56000020", "00420011"]
        for element in dataSet.allElements {
            let code = element.tag.code.lowercased()
            let repeating = (element.group.hasPrefix("60") && element.element == "3000") ||
                (element.group.hasPrefix("50") && ["3000", "200c"].contains(element.element.lowercased()))
            if tags.contains(code) || repeating { _ = dataSet.remove(dataElement: element) }
        }
        for waveform in dataSet.sequence(forTagName: "WaveformSequence")?.items ?? [] {
            waveform.elements.removeAll { $0.tag.code.lowercased() == "54001010" }
        }
        // Retaining the original transfer syntax also preserves compressed icon
        // images. No stored bytes or UIDs are changed.
        return try DICOMRetrieveItem(dataSet: dataSet, transferSyntaxUID: item.transferSyntaxUID)
    }
}

extension DICOMArchive {
    /// DIMSE matching with negotiated behavior. Group first so relational
    /// predicates select complete response entities and counts, not fragments.
    nonisolated func extendedMatches(_ identifier: DataSet, level: String, options: DICOMQueryRetrieveOptions) async throws -> [[Record]] {
        try await extendedEntities(identifier, level: level, options: options, complete: true)
    }

    /// The entities matching `identifier`, by their key, each with its
    /// matching instances first, by location. With `complete`, every instance
    /// of each entity, as retrieval and counts need; otherwise only those that
    /// match, which give the return keys.
    nonisolated func extendedEntities(_ identifier: DataSet, level: String, options: DICOMQueryRetrieveOptions,
                                      complete: Bool) async throws -> [[Record]] {
        let depth = Self.levels.firstIndex(where: { $0.level == level })!
        let keys = options.contains(.relational) ? Self.indexedKeys : Self.levels[...depth].flatMap(\.keys)
        let allowed = Set(keys.compactMap { Self.tags[$0] } + ["00080052", "00080201"])
        let object = try DICOMJSON.object(identifier, options: .init(numbersAsStrings: true)).filter { allowed.contains($0.key) }
        let matcher = DICOMArchiveQueryRetrieve.matcher(options)
        // Adapters may narrow candidates only with predicates compatible with
        // negotiated matching. Fetch complete entities in a second query so
        // descendant constraints cannot truncate counts or return attributes.
        let candidateQuery = DICOMQuery(identifier: object, matcher: matcher)
        let candidates = try await index.documents(in: .instances, matching: candidateQuery)
        let unique = Self.levels[depth].unique
        func key(_ record: Record) -> String {
            (record.attributes[unique] ?? "") + (level == "PATIENT" ? "\u{0}" + (record.attributes["IssuerOfPatientID"] ?? "") : "")
        }
        func ordered(_ groups: [String: [DICOMArchiveDocument]]) -> [[Record]] {
            groups.keys.sorted().compactMap { key in
                var matching: [Record] = [], other: [Record] = []
                for document in groups[key]! {
                    if matcher.match(object, against: document.attributes) != nil { matching.append(Self.record(document)) }
                    else { other.append(Self.record(document)) }
                }
                guard !matching.isEmpty else { return nil }
                return matching.sorted(by: Self.locationPrecedes) + other.sorted(by: Self.locationPrecedes)
            }
        }
        guard complete else {
            // The matching instances alone: the return keys are those of the
            // first one, the counts come from the index.
            var groups: [String: [Record]] = [:]
            for document in candidates where matcher.match(object, against: document.attributes) != nil {
                let record = Self.record(document)
                groups[key(record), default: []].append(record)
            }
            return groups.sorted { $0.key < $1.key }.map { $0.value.sorted(by: Self.locationPrecedes) }
        }
        let ids = Set(candidates.filter { matcher.match(object, against: $0.attributes) != nil }
            .compactMap { Self.record($0).attributes[unique] })
        if ids.isEmpty { return [] }
        let documents: [DICOMArchiveDocument]
        if candidateQuery.conditions.isEmpty { documents = candidates }
        else {
            let tag = Self.tags[unique]!
            documents = try await index.documents(in: .instances, matching: DICOMQuery(conditions: [
                .init(path: [tag], vr: unique == "PatientID" ? "LO" : "UI", constraint: .equals(Array(ids)))
            ]))
        }
        var groups: [String: [DICOMArchiveDocument]] = [:]
        for document in documents {
            groups[key(Self.record(document)), default: []].append(document)
        }
        return ordered(groups)
    }

    /// The entities matching a C-FIND identifier, before their responses
    /// are made. Instances, studies and series need every instance of their
    /// entity for their counts, unless the index summarizes them; an
    /// instance is its own entity.
    nonisolated func extendedFound(_ identifier: DataSet, level: String, options: DICOMQueryRetrieveOptions) async throws -> Matches {
        let summarized = try await summarizes(level)
        if summarized || level == "IMAGE", let listed = try await listedEntities(identifier, level: level, options: options) {
            return Matches(level: level, groups: [], summaries: summarized ? [:] : nil, listed: listed)
        }
        let groups = try await extendedEntities(identifier, level: level, options: options,
                                                complete: !summarized && level != "IMAGE")
        var matches = Matches(level: level, groups: groups, summaries: summarized ? [:] : nil)
        try await matchModalities(&matches, identifier)
        return matches
    }

    /// The unique keys of the entities matching an identifier that selects a large part of an
    /// archive, listed by the index without reading an instance: one whose only conditions are a
    /// Modality or Modalities in Study without wild cards, or none. Nil otherwise: any other
    /// condition narrows the instances to read by itself.
    nonisolated func listedEntities(_ identifier: DataSet, level: String, options: DICOMQueryRetrieveOptions) async throws -> [String]? {
        guard let depth = Self.levels.firstIndex(where: { $0.level == level }), level != "PATIENT",
              let tag = Self.tags[Self.levels[depth].unique] else { return nil }
        var values: [String: [String]] = [:]
        if level == "STUDY" {
            guard let modalities = Self.literalModalities(identifier) else { return nil }
            if !modalities.isEmpty { values["00080061"] = modalities }
        }
        // Read as the matcher reads them: a number (Rows) is a condition too, and a key that cannot be decoded throws.
        let object = try DICOMJSON.object(identifier, options: .init(numbersAsStrings: true))
        for key in options.contains(.relational) ? Self.indexedKeys : Self.levels[...depth].flatMap(\.keys) where key != "TimezoneOffsetFromUTC" {
            guard let attribute = object[Self.tags[key]!] as? [String: Any] else { continue }
            let asked = DICOMQueryMatcher.strings(attribute)
            guard !DICOMQueryMatcher.isUniversal(asked) else { continue }
            guard key == "Modality", asked.allSatisfy({ !$0.isEmpty && !$0.contains("*") && !$0.contains("?") }) else { return nil }
            values["00080060"] = asked
        }
        return try await index.entities(in: .instances, identifiedBy: tag, uids: values, orderedBy: "location",
                                        range: 0..<Int.max)?.values.sorted()
    }

    /// The records of listed entities that match the identifier, by entity and location.
    private nonisolated func listedGroups(_ listed: ArraySlice<String>, _ identifier: DataSet, level: String) async throws -> [[Record]] {
        guard !listed.isEmpty, let unique = Self.levels.first(where: { $0.level == level })?.unique, let tag = Self.tags[unique] else { return [] }
        let modalities = identifier.textValues(forTag: "Modality").flatMap { DICOMQueryMatcher.isUniversal($0) ? nil : $0 }
        let documents = try await index.documents(in: .instances, matching: DICOMQuery(conditions: [
            .init(path: [tag], vr: "UI", constraint: .equals(Array(listed))),
        ]))
        var groups: [String: [Record]] = [:]
        for record in documents.map(Self.record) {
            if let modalities, !Self.modalities(of: record).contains(where: modalities.contains) { continue }
            groups[record.attributes[unique] ?? "", default: []].append(record)
        }
        // An entity removed since it was listed has no response.
        return listed.compactMap { groups[$0]?.sorted(by: Self.locationPrecedes) }
    }

    /// The responses of the entities of `range`, their summaries read first.
    nonisolated func extendedResponses(_ matches: inout Matches, _ identifier: DataSet, range: Range<Int>) async throws -> [DataSet] {
        let level = matches.level
        var page = range.clamped(to: 0..<matches.count)
        if let listed = matches.listed {
            matches.groups = try await listedGroups(listed[page], identifier, level: level)
            page = 0..<matches.groups.count
        }
        try await summarize(&matches, page)
        let requested = Set(identifier.allElements.map(\.name) + [Self.levels.first(where: { $0.level == level })!.unique])
        return matches.groups[page].map { group in
            let summary = Self.summary(of: group, in: matches)
            let response = DataSet()
            for key in requested {
                if key == "SpecificCharacterSet" { continue }
                if key == "QueryRetrieveView" {
                    _ = response.set(value: identifier.string(forTag: key) ?? "", forTagName: key)
                    continue
                }
                if let value = Self.value(of: key, in: group, level: level, summary: summary) { _ = response.set(value: value, forTagName: key) }
                else if let element = identifier.element(forTagName: key), element.vr != .SQ { _ = response.set(value: "", forTagName: key) }
            }
            if response.allElements.contains(where: { [.PN, .LO, .SH, .ST, .LT, .UT].contains($0.vr) }) {
                _ = response.set(value: "ISO_IR 192", forTagName: "SpecificCharacterSet")
                // Reset strings after setting the character set so non-ASCII
                // return values are encoded as UTF-8, not default ASCII.
                for key in requested {
                    if let value = Self.value(of: key, in: group, level: level, summary: summary) { _ = response.set(value: value, forTagName: key) }
                }
            }
            return response
        }
    }

    nonisolated func extendedFind(_ identifier: DataSet, level: String, options: DICOMQueryRetrieveOptions) async throws -> [DataSet] {
        var matches = try await extendedFound(identifier, level: level, options: options)
        return try await extendedResponses(&matches, identifier, range: 0..<matches.count)
    }
}
