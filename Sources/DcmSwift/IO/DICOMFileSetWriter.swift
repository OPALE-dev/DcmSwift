import Foundation

/// The Directory Records as far as their offsets can be followed: what the
/// Root Directory Entity reaches, and what it does not.
///
/// Unlike ``DicomDir/directoryRecordTree``, which is empty for a graph that
/// does not hold together, the outline shows a deviant DICOMDIR: a chain
/// stops at an offset that names no Item or an Item already met, and the
/// records never reached come as trees of their own.
public struct DICOMDirectoryRecordOutline {
    /// The records reached from the first record of the Root Directory Entity.
    public let roots:[DICOMDirectoryRecordTreeNode]
    /// The records no chain reaches, each with what its own offsets reach.
    public let orphans:[DICOMDirectoryRecordTreeNode]
}

extension DICOMDirectoryRecord {
    /// The offset of the Item of the record in the file, which the offsets
    /// of the other records name.
    public var offset:Int { item.startOffset }

    /// Referenced File ID (0004,1500): its components, or nil when the
    /// record refers to no file.
    public var referencedFileID:[String]? {
        guard let value = item.element(withName: "ReferencedFileID")?.value as? String else { return nil }
        let components = value.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
            .split(separator: "\\").map { $0.trimmingCharacters(in: .whitespaces) }
        return components.isEmpty ? nil : components
    }

    /// The file the record refers to, in the File-set of a DICOMDIR.
    ///
    /// - Parameter directory: The URL of the DICOMDIR file.
    public func referencedFileURL(inFileSetOf directory:URL) -> URL? {
        referencedFileID?.reduce(directory.deletingLastPathComponent()) { $0.appendingPathComponent($1) }
    }
}

extension DicomDir {
    /// The records of the directory, reached or not; see ``DICOMDirectoryRecordOutline``.
    public var directoryRecordOutline:DICOMDirectoryRecordOutline {
        guard let dataSet = dataset,
              let sequence = dataSet.element(forTagName: "DirectoryRecordSequence") as? DataSequence else {
            return DICOMDirectoryRecordOutline(roots: [], orphans: [])
        }
        var itemsByOffset:[Int:DataItem] = [:]
        for item in sequence.items where itemsByOffset[item.startOffset] == nil { itemsByOffset[item.startOffset] = item }
        var visited:Set<Int> = []

        func offset(_ name:String, in item:DataItem) -> Int {
            Int(item.element(withName: name)?.value as? UInt32 ?? 0)
        }
        func siblings(startingAt start:Int, depth:Int) -> [DICOMDirectoryRecordTreeNode] {
            var result:[DICOMDirectoryRecordTreeNode] = []
            var current = start
            while current != 0, let item = itemsByOffset[current], visited.insert(current).inserted {
                let lower = offset("OffsetOfReferencedLowerLevelDirectoryEntity", in: item)
                let children = lower != 0 && depth < 256 ? siblings(startingAt: lower, depth: depth + 1) : []
                result.append(DICOMDirectoryRecordTreeNode(record: DICOMDirectoryRecord(item: item), children: children))
                current = offset("OffsetOfTheNextDirectoryRecord", in: item)
            }
            return result
        }

        let first = Int(dataSet.element(forTagName: "OffsetOfTheFirstDirectoryRecordOfTheRootDirectoryEntity")?.value as? UInt32 ?? 0)
        let roots = siblings(startingAt: first, depth: 0)
        // An orphan another orphan names belongs below it: those nothing names come first.
        var named:Set<Int> = []
        for item in sequence.items where !visited.contains(item.startOffset) {
            named.insert(offset("OffsetOfTheNextDirectoryRecord", in: item))
            named.insert(offset("OffsetOfReferencedLowerLevelDirectoryEntity", in: item))
        }
        var orphans:[DICOMDirectoryRecordTreeNode] = []
        for item in sequence.items where !visited.contains(item.startOffset) && !named.contains(item.startOffset) {
            orphans += siblings(startingAt: item.startOffset, depth: 0)
        }
        // What is left names itself in a loop.
        for item in sequence.items where !visited.contains(item.startOffset) {
            orphans += siblings(startingAt: item.startOffset, depth: 0)
        }
        return DICOMDirectoryRecordOutline(roots: roots, orphans: orphans)
    }
}

extension DICOMDirectoryRecordType {
    /// The type of the Directory Record of a SOP Instance stored on media
    /// (PS3.3 F.4, F.5), or nil for a SOP Class whose record is not below a
    /// series: hanging protocols, palettes, implant templates, inventories.
    ///
    /// - Parameter sopClassUID: The SOP Class UID of the instance.
    public static func referencing(sopClassUID uid:String) -> DICOMDirectoryRecordType? {
        let storage = "1.2.840.10008.5.1.4.1.1."
        guard uid.hasPrefix(storage) else {
            // Hanging Protocol, Color Palette, implant templates: records of the Root Directory Entity.
            return ["1.2.840.10008.5.1.4.38.1", "1.2.840.10008.5.1.4.39.1", "1.2.840.10008.5.1.4.43.1",
                    "1.2.840.10008.5.1.4.44.1", "1.2.840.10008.5.1.4.45.1"].contains(uid) ? nil : .image
        }
        let rest = String(uid.dropFirst(storage.count))
        switch rest {
        case "481.2": return .rtDose
        case "481.3": return .rtStructureSet
        case "481.5", "481.8": return .rtPlan
        case "481.4", "481.6", "481.7", "481.9": return .rtTreatmentRecord
        case "481.1", "481.23", "481.24": return .image
        case "88.59": return .keyObjectDocument
        case "88.70": return .plan
        case "78.6", "79.1": return .structuredReport
        case "4.2": return .spectroscopy
        case "66": return .rawData
        case "66.1", "66.3": return .registration
        case "66.2": return .fiducial
        case "66.5": return .surface
        case "66.6": return .tract
        case "67": return .valueMap
        case "77.1.5.3": return .stereometric
        case "78.1", "78.2", "78.3", "78.4", "78.5", "78.7", "78.8", "80.1": return .measurement
        case "68.1", "68.2": return .surfaceScan
        case "90.1": return .assessment
        case "91.1": return .annotation
        case "201.1": return nil
        default: break
        }
        if rest.hasPrefix("481.") { return .radiotherapy }
        if rest.hasPrefix("9.100.") { return .waveformPresentation }
        if rest.hasPrefix("9.") { return .waveform }
        if rest.hasPrefix("11.") { return .presentation }
        if rest.hasPrefix("88.") { return .structuredReport }
        if rest.hasPrefix("104.") { return .encapsulatedDocument }
        return .image
    }
}

/// Writes a File-set (PS3.10 8): a folder with the Part 10 files given,
/// copied as they are under File IDs of the mandated repertoire, and the
/// DICOMDIR that describes them, PATIENT, STUDY, SERIES, then one record a
/// SOP Instance (PS3.3 Annex F).
public enum DICOMFileSetWriter {
    /// An Application Profile the File-set is checked against (PS3.11).
    public enum Profile: Sendable {
        /// The General Purpose profiles STD-GEN-CD and STD-GEN-DVD-RAM
        /// (PS3.11 Annex D): any Storage SOP Class, in Explicit VR Little
        /// Endian only.
        case generalPurpose

        /// The identifier of the profile class.
        public var identifier:String { "STD-GEN" }

        /// Whether a SOP Instance in this Transfer Syntax is within the profile.
        ///
        /// - Parameter transferSyntaxUID: The Transfer Syntax UID of the file.
        public func allows(transferSyntaxUID:String) -> Bool {
            transferSyntaxUID == TransferSyntax.explicitVRLittleEndian
        }
    }

    public struct Options: Sendable {
        /// File-set ID (0004,1130): at most 16 characters of the File ID repertoire.
        public var fileSetID:String
        /// The profile the instances are checked against, if any.
        public var profile:Profile?
        /// Whether the instances outside the profile are left out, or
        /// written and reported.
        public var excludesOutOfProfile:Bool

        /// - Parameters:
        ///   - fileSetID: File-set ID, at most 16 characters of the File ID repertoire.
        ///   - profile: The profile the instances are checked against.
        ///   - excludesOutOfProfile: Whether the instances outside the profile are left out.
        public init(fileSetID:String = "", profile:Profile? = .generalPurpose, excludesOutOfProfile:Bool = false) {
            self.fileSetID = fileSetID
            self.profile = profile
            self.excludesOutOfProfile = excludesOutOfProfile
        }
    }

    /// A file of the File-set.
    public struct Member: Sendable {
        public let source:URL
        /// Referenced File ID (0004,1500), its components.
        public let fileID:[String]
        public let sopClassUID:String
        public let sopInstanceUID:String
        public let transferSyntaxUID:String
        public let recordType:DICOMDirectoryRecordType
        /// False when its Transfer Syntax is outside the profile.
        public let isInProfile:Bool
        /// The Type 1 keys of its records the instance lacks, given a value
        /// of the writer: 19000101, 000000, a number in sequence.
        public let inventedKeys:[String]
    }

    /// Why a file is not in the File-set.
    public enum Exclusion: Sendable, Equatable {
        /// Not a readable Part 10 file with its File Meta Information.
        case unreadable
        /// No SOP Instance, Study Instance or Series Instance UID.
        case unidentified
        /// Another file given holds the same SOP Instance.
        case duplicate
        /// Its Directory Record is not below a series (hanging protocol, palette, implant template, inventory).
        case notInAStudy
        /// Its Transfer Syntax is outside the profile, and such instances are left out.
        case outOfProfile(transferSyntaxUID:String)
        /// A Type 1 key of its Directory Record that the instance lacks and that cannot be given a value.
        case missingKey(String)
        /// Its Directory Record does not pass the checks of PS3.3 Annex F.
        case invalidRecord(String)
    }

    public struct Excluded: Sendable {
        public let source:URL
        public let reason:Exclusion
    }

    public struct Result: Sendable {
        /// The DICOMDIR written.
        public let directory:URL
        public let members:[Member]
        public let excluded:[Excluded]
        /// The members written although outside the profile.
        public var outOfProfile:[Member] { members.filter { !$0.isInProfile } }
    }

    public enum Failure: Error, Equatable, CustomStringConvertible {
        case invalidFileSetID(String)
        /// The folder already holds a DICOMDIR or a DICOM folder.
        case folderNotEmpty
        case noInstance
        case tooManyFiles
        /// The DICOMDIR does not pass its own checks.
        case directoryRejected(String)
        case cancelled

        public var description:String {
            switch self {
            case .invalidFileSetID(let id): "File-set ID \(id) is not at most 16 characters of A-Z, 0-9, and underscore"
            case .folderNotEmpty: "The folder already holds a DICOMDIR or a DICOM folder"
            case .noInstance: "No instance can be written to the File-set"
            case .tooManyFiles: "A level of the File-set holds more files than its File IDs can number"
            case .directoryRejected(let reason): "The DICOMDIR cannot be written: \(reason)"
            case .cancelled: "Cancelled"
            }
        }
    }

    /// The name of the folder of the files, beside the DICOMDIR.
    public static let filesFolder = "DICOM"

    private struct Instance {
        var source:URL
        var sopClassUID:String, sopInstanceUID:String, transferSyntaxUID:String
        var type:DICOMDirectoryRecordType
        var keys:[String:DICOMDirectoryValue]
        var invented:[String]
        var isInProfile:Bool
        var fileID:[String] = []
    }
    private struct Series { var uid:String; var keys:[String:DICOMDirectoryValue]; var instances:[Instance] = [] }
    private struct Study { var uid:String; var keys:[String:DICOMDirectoryValue]; var series:[Series] = [] }
    private struct Patient { var key:String; var keys:[String:DICOMDirectoryValue]; var studies:[Study] = [] }

    /// Writes the File-set.
    ///
    /// - Parameters:
    ///   - files: The Part 10 files, in the order of their records.
    ///   - folder: The folder of the File-set, created if needed; it holds
    ///     neither a DICOMDIR nor a `DICOM` folder yet.
    ///   - options: The File-set ID and the profile.
    ///   - progress: Called with the number of files read, then copied, out of twice their count.
    /// - Returns: The files written, with those outside the profile, and the files left out.
    /// - Throws: ``Failure``, or the error of a copy.
    public static func write(
        _ files:[URL], to folder:URL, options:Options = Options(),
        progress:((_ done:Int, _ total:Int) -> Void)? = nil
    ) throws -> Result {
        guard DicomDir.isValidFileSetID(options.fileSetID) else { throw Failure.invalidFileSetID(options.fileSetID) }
        let manager = FileManager.default
        let directoryURL = folder.appendingPathComponent("DICOMDIR")
        let filesURL = folder.appendingPathComponent(filesFolder, isDirectory: true)
        guard !manager.fileExists(atPath: directoryURL.path), !manager.fileExists(atPath: filesURL.path) else {
            throw Failure.folderNotEmpty
        }

        var patients:[Patient] = []
        var excluded:[Excluded] = []
        var seen:Set<String> = []
        let total = files.count * 2
        for (index, file) in files.enumerated() {
            if Task.isCancelled { throw Failure.cancelled }
            progress?(index, total)
            switch read(file, options: options) {
            case .failure(let reason):
                excluded.append(Excluded(source: file, reason: reason.reason))
            case .success(let read):
                guard seen.insert(read.instance.sopInstanceUID).inserted else {
                    excluded.append(Excluded(source: file, reason: .duplicate))
                    continue
                }
                let p = patients.firstIndex { $0.key == read.patientKey } ?? {
                    patients.append(Patient(key: read.patientKey, keys: read.patient))
                    return patients.count - 1
                }()
                let s = patients[p].studies.firstIndex { $0.uid == read.studyUID } ?? {
                    patients[p].studies.append(Study(uid: read.studyUID, keys: read.study))
                    return patients[p].studies.count - 1
                }()
                let e = patients[p].studies[s].series.firstIndex { $0.uid == read.seriesUID } ?? {
                    patients[p].studies[s].series.append(Series(uid: read.seriesUID, keys: read.series))
                    return patients[p].studies[s].series.count - 1
                }()
                patients[p].studies[s].series[e].instances.append(read.instance)
            }
        }

        // The keys only the whole set can give: numbers in sequence, File IDs.
        func number(_ prefix:String, _ value:Int) throws -> String {
            let digits = String(value)
            guard prefix.count + digits.count <= 8 else { throw Failure.tooManyFiles }
            return prefix + String(repeating: "0", count: 8 - prefix.count - digits.count) + digits
        }
        for p in patients.indices {
            if case .string("")? = patients[p].keys["PatientID"] { patients[p].keys["PatientID"] = .string(try number("PAT", p + 1)) }
            for s in patients[p].studies.indices {
                if patients[p].studies[s].keys["StudyID"] == nil { patients[p].studies[s].keys["StudyID"] = .string(String(s + 1)) }
                for e in patients[p].studies[s].series.indices {
                    if patients[p].studies[s].series[e].keys["SeriesNumber"] == nil {
                        patients[p].studies[s].series[e].keys["SeriesNumber"] = .string(String(e + 1))
                    }
                    for i in patients[p].studies[s].series[e].instances.indices {
                        if patients[p].studies[s].series[e].instances[i].invented.contains("InstanceNumber") {
                            patients[p].studies[s].series[e].instances[i].keys["InstanceNumber"] = .string(String(i + 1))
                        }
                    }
                }
            }
        }

        // The DICOMDIR is written first; a record its checks refuse leaves with its file, once.
        var rejected:Set<String> = []
        var members:[Member] = []
        for attempt in 0..<2 {
            var roots:[DICOMDirectoryRecordDefinition] = []
            var order:[String?] = []
            members = []
            var p = 0
            for patient in patients {
                var studies:[DICOMDirectoryRecordDefinition] = []
                var patientOrder:[String?] = []
                var s = 0
                for study in patient.studies {
                    var seriesRecords:[DICOMDirectoryRecordDefinition] = []
                    var studyOrder:[String?] = []
                    var e = 0
                    for series in study.series {
                        let kept = series.instances.filter { !rejected.contains($0.sopInstanceUID) }
                        guard !kept.isEmpty else { continue }
                        e += 1
                        var records:[DICOMDirectoryRecordDefinition] = []
                        for (i, instance) in kept.enumerated() {
                            let fileID = [filesFolder, try number("PT", p + 1), try number("ST", s + 1), try number("SE", e),
                                          try number("IM", i + 1)]
                            var keys = instance.keys
                            keys["ReferencedFileID"] = .string(fileID.joined(separator: "\\"))
                            records.append(DICOMDirectoryRecordDefinition(type: instance.type, elements: keys))
                            members.append(Member(source: instance.source, fileID: fileID, sopClassUID: instance.sopClassUID,
                                                  sopInstanceUID: instance.sopInstanceUID, transferSyntaxUID: instance.transferSyntaxUID,
                                                  recordType: instance.type, isInProfile: instance.isInProfile,
                                                  inventedKeys: instance.invented))
                        }
                        seriesRecords.append(DICOMDirectoryRecordDefinition(type: .series, elements: series.keys, children: records))
                        studyOrder += [nil] + kept.map { Optional($0.sopInstanceUID) }
                    }
                    guard !seriesRecords.isEmpty else { continue }
                    s += 1
                    studies.append(DICOMDirectoryRecordDefinition(type: .study, elements: study.keys, children: seriesRecords))
                    patientOrder += [nil] + studyOrder
                }
                guard !studies.isEmpty else { continue }
                p += 1
                roots.append(DICOMDirectoryRecordDefinition(type: .patient, elements: patient.keys, children: studies))
                order += [nil] + patientOrder
            }
            guard !members.isEmpty else { throw Failure.noInstance }

            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            let directory = DicomDir()
            directory.fileSetID = options.fileSetID
            directory.directoryRecordRoots = roots
            if directory.writeDicomDir(atPath: folder.path) { break }

            // What was refused: the records of instances leave; anything else ends the writing.
            let findings = directory.dataset == nil ? [] : directory.validateDirectoryStructure() + directory.validateDirectoryRecordKeys()
            let items = (directory.dataset?.element(forTagName: "DirectoryRecordSequence") as? DataSequence)?.items ?? []
            var reasons:[String:String] = [:]
            var other:String?
            for finding in findings where finding.severity == .Error || finding.severity == .Fatal {
                var element = finding.object as? DataElement
                while let current = element, !(current is DataItem && items.contains { $0 === current }) { element = current.parent }
                if let item = element, let index = items.firstIndex(where: { $0 === item }), index < order.count, let uid = order[index] {
                    if reasons[uid] == nil { reasons[uid] = finding.message }
                } else if other == nil {
                    other = finding.message
                }
            }
            guard attempt == 0, other == nil, !reasons.isEmpty else {
                throw Failure.directoryRejected(other ?? reasons.values.sorted().first ?? "the Directory Records could not be encoded")
            }
            rejected = Set(reasons.keys)
            for patient in patients {
                for study in patient.studies {
                    for series in study.series {
                        for instance in series.instances {
                            if let reason = reasons[instance.sopInstanceUID] {
                                excluded.append(Excluded(source: instance.source, reason: .invalidRecord(reason)))
                            }
                        }
                    }
                }
            }
        }

        // The files, as they are: a File-set holds the bytes of each instance.
        do {
            for (index, member) in members.enumerated() {
                if Task.isCancelled { throw Failure.cancelled }
                progress?(files.count + index, total)
                let target = member.fileID.reduce(folder) { $0.appendingPathComponent($1) }
                try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try manager.copyItem(at: member.source, to: target)
            }
        } catch {
            // A File-set whose DICOMDIR names absent files is not left behind.
            try? manager.removeItem(at: directoryURL)
            try? manager.removeItem(at: filesURL)
            throw error
        }
        progress?(total, total)
        return Result(directory: directoryURL, members: members, excluded: excluded)
    }

    private struct Read {
        var patientKey:String, studyUID:String, seriesUID:String
        var patient:[String:DICOMDirectoryValue], study:[String:DICOMDirectoryValue], series:[String:DICOMDirectoryValue]
        var instance:Instance
    }
    private struct Refusal: Error { var reason:Exclusion }

    /// The Type 1 keys a writer may give a value when the instance has none.
    private static let inventedValues:[String:String] = [
        "StudyDate": "19000101", "StudyTime": "000000", "ContentDate": "19000101", "ContentTime": "000000",
        "PresentationCreationDate": "19000101", "PresentationCreationTime": "000000", "InstanceCreationDate": "19000101",
        "Modality": "OT",
    ]

    private static func read(_ file:URL, options:Options) -> Swift.Result<Read, Refusal> {
        guard let read = try? DicomFile(tolerantlyReadingPath: file.path, bulkDataLoadingPolicy: .lazy(minimumLength: 4096)),
              read.readFailure == nil, read.hasPreamble, let dataSet = read.dataset else {
            return .failure(Refusal(reason: .unreadable))
        }
        func text(_ name:String) -> String {
            (dataSet.string(forTag: name) ?? "").trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        }
        let sopClass = text("MediaStorageSOPClassUID"), sopInstance = text("MediaStorageSOPInstanceUID")
        let syntax = text("TransferSyntaxUID")
        guard !sopClass.isEmpty, !sopInstance.isEmpty, !syntax.isEmpty else { return .failure(Refusal(reason: .unreadable)) }
        let studyUID = text("StudyInstanceUID"), seriesUID = text("SeriesInstanceUID")
        guard let type = DICOMDirectoryRecordType.referencing(sopClassUID: sopClass) else {
            return .failure(Refusal(reason: .notInAStudy))
        }
        guard !studyUID.isEmpty, !seriesUID.isEmpty else { return .failure(Refusal(reason: .unidentified)) }
        let inProfile = options.profile?.allows(transferSyntaxUID: syntax) ?? true
        if !inProfile && options.excludesOutOfProfile {
            return .failure(Refusal(reason: .outOfProfile(transferSyntaxUID: syntax)))
        }

        let characterSet = dataSet.element(forTagName: "SpecificCharacterSet").flatMap(value(of:))
        var invented:[String] = []
        // The keys of a record of PS3.3 F.5, from the instance; a Type 1 key it lacks is given a
        // value when one can be, a Type 2 key is left empty.
        func record(_ type:DICOMDirectoryRecordType) -> Swift.Result<[String:DICOMDirectoryValue], Refusal> {
            var keys:[String:DICOMDirectoryValue] = [:]
            if let characterSet, case .string(let identifier) = characterSet, !identifier.isEmpty { keys["SpecificCharacterSet"] = characterSet }
            for (name, requirement) in (DICOMDirectoryRecordSchemas.requirements[type] ?? [:]).sorted(by: { $0.key < $1.key }) {
                if let element = dataSet.element(forTagName: name), !isEmpty(element), let value = value(of: element) {
                    keys[name] = value
                } else if requirement == .type2 {
                    keys[name] = DicomSpec.shared.dataTag(forName: name).flatMap { DicomSpec.shared.vrForTag(withCode: $0.code) } == .SQ
                        ? .sequence([]) : .string("")
                } else if let fixed = inventedValues[name] {
                    keys[name] = .string(fixed)
                    invented.append(name)
                } else if name == "InstanceNumber" {
                    // Numbered in sequence once every file is read, as StudyID and SeriesNumber are.
                    keys[name] = .string("0")
                    invented.append(name)
                } else if name == "StudyID" || name == "SeriesNumber" {
                    invented.append(name)
                } else if name == "PatientID" {
                    keys[name] = .string("")
                    invented.append(name)
                } else {
                    return .failure(Refusal(reason: .missingKey(name)))
                }
            }
            // The Type 1C keys required when the instance holds them (PS3.3 F.5).
            for name in (DICOMDirectoryRecordSchemas.referencedInstanceConditionalKeys[type] ?? []).sorted() {
                if let element = dataSet.element(forTagName: name), !isEmpty(element), let value = value(of: element) { keys[name] = value }
            }
            return .success(keys)
        }
        guard case .success(var patient) = record(.patient), case .success(var study) = record(.study),
              case .success(var series) = record(.series) else { return .failure(Refusal(reason: .unidentified)) }
        // Of the keys of the levels above, those of the first instance read are kept: said once, with it.
        let recordKeys:[String:DICOMDirectoryValue]
        switch record(type) {
        case .success(let keys): recordKeys = keys
        case .failure(let refusal): return .failure(refusal)
        }
        var instanceKeys = recordKeys
        patient["PatientID"] = .string(text("PatientID"))
        study["StudyInstanceUID"] = .string(studyUID)
        series["SeriesInstanceUID"] = .string(seriesUID)
        instanceKeys["ReferencedSOPClassUIDInFile"] = .string(sopClass)
        instanceKeys["ReferencedSOPInstanceUIDInFile"] = .string(sopInstance)
        instanceKeys["ReferencedTransferSyntaxUIDInFile"] = .string(syntax)
        if let related = dataSet.element(forTagName: "RelatedGeneralSOPClassUID"), let value = value(of: related) {
            instanceKeys["ReferencedRelatedGeneralSOPClassUIDInFile"] = value
        }
        // The content items that modify the title of a report are its record's too (PS3.3 F.5.19, F.5.20).
        if type == .structuredReport || type == .keyObjectDocument,
           let content = dataSet.element(forTagName: "ContentSequence") as? DataSequence {
            let modifiers = content.items.filter {
                ($0.element(withName: "RelationshipType")?.value as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)) == "HAS CONCEPT MOD"
            }
            if !modifiers.isEmpty { instanceKeys["ContentSequence"] = .sequence(modifiers.map(self.item)) }
        }
        // A patient without ID is told from another by its name.
        let patientKey = text("PatientID").isEmpty ? "\u{0}" + text("PatientName") : text("PatientID")
        let instance = Instance(source: file, sopClassUID: sopClass, sopInstanceUID: sopInstance, transferSyntaxUID: syntax,
                                type: type, keys: instanceKeys, invented: invented, isInProfile: inProfile)
        return .success(Read(patientKey: patientKey, studyUID: studyUID, seriesUID: seriesUID, patient: patient, study: study,
                             series: series, instance: instance))
    }

    private static func isEmpty(_ element:DataElement) -> Bool {
        if let sequence = element as? DataSequence { return sequence.items.isEmpty }
        if let value = element.value as? String {
            return value.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)).isEmpty
        }
        return element.length == 0
    }

    private static func item(_ item:DataItem) -> [String:DICOMDirectoryValue] {
        var values:[String:DICOMDirectoryValue] = [:]
        for element in item.elements where DicomSpec.shared.dataTag(forName: element.name) != nil {
            if let value = value(of: element) { values[element.name] = value }
        }
        return values
    }

    /// The value of an element of an instance, as a key of a record.
    private static func value(of element:DataElement) -> DICOMDirectoryValue? {
        if let sequence = element as? DataSequence { return .sequence(sequence.items.map(item)) }
        switch element.vr {
        case .SQ: return nil
        case .AT: return element.attributeTagValues.map { .attributeTags($0) }
        case .US: return element.uint16Values.map { .uint16Values($0) }
        case .UL: return element.uint32Values.map { .uint32Values($0) }
        case .UV: return element.uint64Values.map { .uint64Values($0) }
        case .SS: return element.int16Values.map { .int16Values($0) }
        case .SL: return element.int32Values.map { .int32Values($0) }
        case .SV: return element.int64Values.map { .int64Values($0) }
        case .FL: return element.float32Values.map { .float32Values($0) }
        case .FD: return element.float64Values.map { .float64Values($0) }
        case .OB, .OD, .OF, .OL, .OV, .OW, .UN: return (try? element.loadData()).map { .data($0) }
        default:
            if let values = element.textValues { return .string(values.joined(separator: "\\")) }
            return (element.value as? String).map { .string($0) }
        }
    }
}
