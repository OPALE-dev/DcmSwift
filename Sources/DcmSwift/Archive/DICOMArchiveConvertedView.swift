import Foundation

private struct DICOMConvertedViewStore: DICOMInstanceStore {
    let items: [String: DICOMRetrieveItem]
    func write(_ instance: DICOMReceivedInstance) async throws -> String { throw DICOMEnhancedMultiFrameConversion.error("converted views are read-only") }
    func remove(_ location: String) async throws { throw DICOMEnhancedMultiFrameConversion.error("converted views are read-only") }
    func exists(_ location: String) async -> Bool { items[location] != nil }
    func item(at location: String) async throws -> DICOMRetrieveItem {
        guard let item = items[location] else { throw DICOMEnhancedMultiFrameConversion.error("missing converted instance") }
        return item
    }
}

extension DICOMArchive {
    /// The archive a Query/Retrieve View answers from (PS3.4 C.3.5): the
    /// instances of its scope converted before matching identifiers. This is
    /// a transient read-only index; originals are never overwritten.
    nonisolated func queryRetrieveView(_ identifier: DataSet) async throws -> DICOMArchive {
        guard let name = identifier.string(forTag: "QueryRetrieveView"),
              let view = DICOMEnhancedMultiFrameConversion.View(rawValue: name) else { return self }
        let items = try await items(try await viewScope(identifier).map(Self.record))
        let converted = try DICOMEnhancedMultiFrameConversion.convert(items, to: view)
        let viewStore = DICOMConvertedViewStore(items: Dictionary(uniqueKeysWithValues: converted.map { ($0.sopInstanceUID, $0) }))
        let result = DICOMArchive(store: viewStore)
        for item in converted {
            let dataSet = try DICOMDataSetCoding.decode(item.payload.data(), transferSyntax: item.transferSyntaxUID)
            let header = DICOMPart10Header(sopClassUID: item.sopClassUID, sopInstanceUID: item.sopInstanceUID,
                transferSyntaxUID: item.transferSyntaxUID, dataSetOffset: 0, dataSetLength: 0)
            let record = Self.record(location: item.sopInstanceUID, header: header, dataSet: dataSet)
            try await result.index.save(Self.document(record), in: .instances)
        }
        return result
    }

    /// The instances a view converts: every instance of the patients the
    /// identifier selects by Patient ID or by Study Instance UID, which a view
    /// keeps, conversion being done patient by patient; the whole archive when
    /// it selects by neither, or when one of these patients has no Patient ID.
    nonisolated func viewScope(_ identifier: DataSet) async throws -> [DICOMArchiveDocument] {
        func literal(_ value: String) -> Bool { !value.isEmpty && !value.contains("*") && !value.contains("?") }
        let studies = (identifier.textValues(forTag: "StudyInstanceUID") ?? []).filter(literal)
        let patient = identifier.string(forTag: "PatientID").flatMap { literal($0) ? $0 : nil }
        var conditions: [DICOMQuery.Condition] = []
        if !studies.isEmpty { conditions.append(.init(path: [Self.tags["StudyInstanceUID"]!], vr: "UI", constraint: .equals(studies))) }
        if let patient { conditions.append(.init(path: [Self.tags["PatientID"]!], vr: "LO", constraint: .equals([patient]))) }
        let all = DICOMQuery(conditions: [])
        guard !conditions.isEmpty else { return try await index.documents(in: .instances, matching: all) }
        // The index may return more than asked: the selection is checked here.
        let selected = try await index.documents(in: .instances, matching: DICOMQuery(conditions: conditions)).map(Self.record).filter {
            (studies.isEmpty || studies.contains($0.attributes["StudyInstanceUID"] ?? "")) && (patient == nil || $0.attributes["PatientID"] == patient)
        }
        let patients = Set(selected.map { $0.attributes["PatientID"] ?? "" })
        guard !patients.contains("") else { return try await index.documents(in: .instances, matching: all) }
        guard !patients.isEmpty else { return [] }
        return try await index.documents(in: .instances, matching: DICOMQuery(conditions: [
            .init(path: [Self.tags["PatientID"]!], vr: "LO", constraint: .equals(patients.sorted())),
        ])).filter { patients.contains(Self.record($0).attributes["PatientID"] ?? "") }
    }
}
