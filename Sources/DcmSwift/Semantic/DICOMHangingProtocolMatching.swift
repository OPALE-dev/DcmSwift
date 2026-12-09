//
//  DICOMHangingProtocolMatching.swift
//  DcmSwift
//
//  A Hanging Protocol applied to images (PS3.4 U, PS3.3 C.23): whether a
//  study is one a protocol is for and how well, the protocols ranked; the
//  images of an image set by its selectors, of a time based image set by
//  the study they belong to; and the filter and sorting operations of a
//  display set. Laying the display sets out on screens is the viewer's.
//

import Foundation

// MARK: - Selectors (C.23.4)

extension DICOMHangingProtocol.Selector {
    /// The elements the selector names in an image: at its top level, in the Items of the Sequences its
    /// Selector Sequence Pointers name, outermost first, or in the Functional Group Sequence its Functional
    /// Group Pointer names, of the frame then shared. Private attributes are found by their Private Creator.
    /// - Parameters:
    ///   - dataSet: the image.
    ///   - frame: the frame of a multi-frame image, from 0.
    /// - Returns: the elements found, empty when the attribute is absent.
    public func elements(in dataSet: DataSet, frame: Int = 0) -> [DataElement] {
        guard let attribute else { return [] }
        var levels: [[DataElement]] = [dataSet.datasetElements]
        if let pointer = functionalGroupPointer {
            let top = dataSet.datasetElements
            let perFrame = HangingMatch.items(HangingMatch.element(0x5200_9230, in: top))
            let shared = HangingMatch.items(HangingMatch.element(0x5200_9229, in: top)).first
            let groups = (perFrame.indices.contains(frame) ? [perFrame[frame]] : []) + (shared.map { [$0] } ?? [])
            // The frame's own macro first: a shared one is found only when the frame has none.
            levels = groups.lazy.compactMap { group -> [[DataElement]]? in
                let macro = HangingMatch.element(pointer, creator: self.functionalGroupPrivateCreator, in: group.elements)
                let items = HangingMatch.items(macro)
                return items.isEmpty ? nil : items.map(\.elements)
            }.first ?? []
        }
        for (index, pointer) in sequencePointers.enumerated() {
            let creator = sequencePointerPrivateCreators.indices.contains(index) ? sequencePointerPrivateCreators[index] : nil
            levels = levels.flatMap { elements in
                HangingMatch.items(HangingMatch.element(pointer, creator: creator, in: elements)).map(\.elements)
            }
        }
        return levels.compactMap { HangingMatch.element(attribute, creator: privateCreator, in: $0) }
    }

    /// Whether an image holds a value of the attribute equal to one of the selector's: any value of the
    /// attribute when Selector Value Number is 0 or absent, else that value. Texts are compared trimmed of
    /// their padding, decimal and integer strings as numbers, codes by their value and scheme.
    /// - Returns: nil when the image lacks the attribute or a value to compare, as for a selector without values.
    public func matches(_ dataSet: DataSet, frame: Int = 0) -> Bool? {
        let found = HangingMatch.values(of: elements(in: dataSet, frame: frame), number: valueNumber)
        guard !found.isEmpty, let values else { return nil }
        return found.contains { HangingMatch.equal($0, toAnyOf: values) }
    }
}

extension DICOMHangingProtocol.ImageSet {
    /// Whether an image belongs to the image set: each selector matches it. An image without the attribute
    /// of a selector is kept when its Image Set Selector Usage Flag is MATCH, not when it is NO_MATCH
    /// (PS3.3 C.23.2.1.1).
    /// - Parameters:
    ///   - dataSet: the image.
    ///   - frame: the frame of a multi-frame image, from 0.
    public func contains(_ dataSet: DataSet, frame: Int = 0) -> Bool {
        selectors.allSatisfy { selector in
            selector.selector.matches(dataSet, frame: frame) ?? (selector.usage == .match)
        }
    }
}

extension DICOMHangingProtocol.TimeBasedImageSet.Selection {
    /// Whether a study is the one the selection chooses.
    /// - Parameters:
    ///   - prior: nil for the current study, else the rank of a prior, 1 for the most recent.
    ///   - count: the number of priors there are.
    ///   - age: the time from the prior to the current study, in seconds; nil when a date lacks.
    public func selects(prior: Int?, of count: Int, age: TimeInterval? = nil) -> Bool {
        switch self {
        case .relativeTime(let start, let end, let units):
            let (low, high) = (min(start, end), max(start, end))
            guard let prior else { return low <= 0 }
            // 0 to 0: the current study only.
            guard high > 0, let age else { return false }
            let elapsed = age / units.seconds
            return elapsed >= Double(low) - 1e-9 && elapsed <= Double(high) + 1e-9 && prior > 0
        case .abstractPrior(let start, let end):
            // 1 the most recent prior, −1 the oldest; 0 the current study.
            func rank(_ value: Int) -> Int { value < 0 ? count + 1 + value : value }
            guard let prior else { return start == 0 || end == 0 }
            let (low, high) = (min(rank(start), rank(end)), max(rank(start), rank(end)))
            return (max(1, low)...max(1, high)).contains(prior)
        case .abstractPriorCode(let code):
            // CID 31 Abstract Priors, read by their meaning.
            guard let prior else { return false }
            let meaning = code.meaning.lowercased()
            if meaning.contains("oldest") { return prior == count }
            if meaning.contains("most recent") || meaning.contains("latest") { return prior == 1 }
            return meaning.contains("any") || meaning.contains("all")
        }
    }
}

extension DICOMHangingProtocol.TimeBasedImageSet.Units {
    /// The length of one unit in seconds; a month 30.44 days and a year 365.25.
    public var seconds: TimeInterval {
        switch self {
        case .seconds: 1
        case .minutes: 60
        case .hours: 3600
        case .days: 86_400
        case .weeks: 604_800
        case .months: 2_630_016
        case .years: 31_557_600
        }
    }
}

// MARK: - Filter and sorting operations (C.23.3.1)

extension DICOMHangingProtocol.FilterOperation {
    /// Whether an image passes the filter: by the presence of the attribute, by its values against the
    /// selector's with the operator, or by the category IMAGE_PLANE (AXIAL, SAGITTAL, CORONAL, OBLIQUE, from
    /// the orientation of the image). An image lacking what is compared passes when the Usage Flag is MATCH.
    /// - Parameters:
    ///   - dataSet: the image.
    ///   - frame: the frame of a multi-frame image, from 0.
    public func keeps(_ dataSet: DataSet, frame: Int = 0) -> Bool {
        if category == "IMAGE_PLANE" {
            guard let plane = HangingMatch.plane(of: dataSet, frame: frame) else { return usage == .match }
            let wanted = HangingMatch.texts(of: selector.values)
            let member = wanted.contains(plane)
            return filterOperator == .notMemberOf ? !member : member
        }
        let found = HangingMatch.values(of: selector.elements(in: dataSet, frame: frame), number: selector.valueNumber)
        if let presence {
            return presence == .present ? !found.isEmpty : found.isEmpty
        }
        guard !found.isEmpty, let values = selector.values, let filterOperator else { return usage == .match }
        switch filterOperator {
        case .memberOf: return found.contains { HangingMatch.equal($0, toAnyOf: values) }
        case .notMemberOf: return !found.contains { HangingMatch.equal($0, toAnyOf: values) }
        case .rangeIncluded, .rangeExcluded:
            let bounds = HangingMatch.comparable(values)
            guard bounds.count >= 2 else { return usage == .match }
            let (low, high) = bounds[0] < bounds[1] ? (bounds[0], bounds[1]) : (bounds[1], bounds[0])
            let inside = found.contains { value in
                HangingMatch.comparable(value).map { !($0 < low) && !(high < $0) } ?? false
            }
            return filterOperator == .rangeIncluded ? inside : !inside
        case .greaterOrEqual, .lessOrEqual, .greaterThan, .lessThan:
            guard let bound = HangingMatch.comparable(values).first else { return usage == .match }
            return found.contains { value in
                guard let value = HangingMatch.comparable(value) else { return false }
                switch filterOperator {
                case .greaterOrEqual: return !(value < bound)
                case .lessOrEqual: return !(bound < value)
                case .greaterThan: return bound < value
                default: return value < bound
                }
            }
        }
    }
}

extension DICOMHangingProtocol.SortingOperation {
    /// Images ordered by sorting operations, the first deciding first: by the values of an attribute, along
    /// the normal of their plane (ALONG_AXIS), or by their acquisition date and time (BY_ACQ_TIME). Images
    /// without a key come after those with one; ties keep their order.
    /// - Parameters:
    ///   - images: what to order.
    ///   - operations: the Sorting Operations Sequence of a display set.
    ///   - image: the data set and frame of each.
    public static func sorted<Image>(_ images: [Image], by operations: [Self], image: (Image) -> (DataSet, Int)) -> [Image] {
        guard !operations.isEmpty else { return images }
        let keys = images.map { item -> [HangingMatch.SortKey?] in
            let (dataSet, frame) = image(item)
            return operations.map { $0.key(of: dataSet, frame: frame) }
        }
        let order = images.indices.sorted { a, b in
            for (index, operation) in operations.enumerated() {
                switch (keys[a][index], keys[b][index]) {
                case (nil, nil): continue
                case (nil, _): return false
                case (_, nil): return true
                case (let x?, let y?):
                    if x < y { return operation.direction == .increasing }
                    if y < x { return operation.direction == .decreasing }
                }
            }
            return a < b
        }
        return order.map { images[$0] }
    }

    private func key(of dataSet: DataSet, frame: Int) -> HangingMatch.SortKey? {
        switch category {
        case "ALONG_AXIS":
            return HangingMatch.positionAlongNormal(of: dataSet, frame: frame).map(HangingMatch.SortKey.number)
        case "BY_ACQ_TIME":
            return HangingMatch.acquisitionTime(of: dataSet, frame: frame).map(HangingMatch.SortKey.text)
        default:
            let found = HangingMatch.values(of: selector.elements(in: dataSet, frame: frame), number: selector.valueNumber)
            return found.lazy.compactMap(HangingMatch.comparable).first
        }
    }
}

// MARK: - Display (C.23.3)

extension DICOMHangingProtocol.DisplaySet {
    /// The standard palette the display set asks for (PS3.3 C.23.3.1, PS3.6 B.1): the one its Pseudo-Color
    /// Palette Instance Reference Sequence names by its SOP Instance UID, else the one whose Content Label
    /// is its Pseudo-Color Type, such as HOT_IRON.
    /// - Returns: nil without a pseudo-color, or for a palette that is not a standard one.
    public var wellKnownPalette: DICOMColorPalette.WellKnown? {
        if let uid = pseudoColorPalette?.sopInstanceUID.trimmingCharacters(in: CharacterSet(charactersIn: " \0")),
           let known = DICOMColorPalette.WellKnown(rawValue: uid) {
            return known
        }
        guard let type = pseudoColorType?.trimmingCharacters(in: .whitespaces).uppercased(), !type.isEmpty else { return nil }
        return DICOMColorPalette.WellKnown.allCases.first { $0.contentLabel == type }
    }
}

extension DICOMHangingProtocol.ImageBox {
    /// Whether the box is a scrollable array of tiles, a frame each (TILED, PS3.3 C.23.3.1.1).
    public var isTiled: Bool { layoutType.trimmingCharacters(in: .whitespaces).uppercased() == "TILED" }

    /// The columns and rows of its tiles: those of a TILED box, at least 1 each; 1 × 1 for any other layout.
    public var tileGrid: (columns: Int, rows: Int) {
        guard isTiled else { return (1, 1) }
        return (max(1, tileColumns ?? 1), max(1, tileRows ?? 1))
    }

    /// The tile of the image shown at a rank in the box, from 0: the images fill the rows, left to right,
    /// when the box scrolls by row (VERTICAL, or no direction); the columns, top to bottom, when it scrolls
    /// by column (HORIZONTAL).
    /// - Parameter rank: the rank of the image among the images of the box, from 0.
    /// - Returns: the column and the row of its tile, from the top left; nil past the last tile.
    public func tile(ofRank rank: Int) -> (column: Int, row: Int)? {
        let (columns, rows) = tileGrid
        guard rank >= 0, rank < columns * rows else { return nil }
        return scrollDirection == .horizontal ? (rank / rows, rank % rows) : (rank % columns, rank / columns)
    }

    /// The images one increment of scrolling moves by: the pages, rows or columns, or images of its Small
    /// or Large Scroll Type, times its amount (PS3.3 C.23.3.1.1). A box of another layout moves by one image.
    /// - Parameters:
    ///   - large: the large increment rather than the small one.
    ///   - mixedTiles: the display set has boxes of other tile dimensions: only IMAGE scrolling applies.
    /// - Returns: nil when the scrolling is not specified (an empty Scroll Type).
    public func scrollStep(large: Bool = false, mixedTiles: Bool = false) -> Int? {
        guard isTiled else { return 1 }
        let (columns, rows) = tileGrid
        let type = mixedTiles ? .image : (large ? largeScrollType : smallScrollType)
        let amount = max(1, (large ? largeScrollAmount : smallScrollAmount) ?? 1)
        switch type {
        case .page?: return amount * columns * rows
        case .rowColumn?: return amount * (scrollDirection == .horizontal ? rows : columns)
        case .image?: return amount
        case nil: return nil
        }
    }
}

// MARK: - Choosing a protocol (PS3.4 U)

extension DICOMHangingProtocol {
    /// A criterion of a Hanging Protocol Definition a study meets.
    public enum Criterion: Sendable, Equatable, CustomStringConvertible {
        case modality(String)
        case anatomicRegion(DICOMCode)
        case laterality(String)
        case procedure(DICOMCode)
        case reason(DICOMCode)

        public var description: String {
            switch self {
            case .modality(let modality): return "modality \(modality)"
            case .anatomicRegion(let code): return "anatomic region \(code.meaning)"
            case .laterality(let laterality): return "laterality \(laterality)"
            case .procedure(let code): return "procedure \(code.meaning)"
            case .reason(let code): return "reason \(code.meaning)"
            }
        }
    }

    /// A study a protocol is for: the Definition Item it meets, from 0, and the criteria it meets there.
    public struct Match: Sendable, Equatable {
        public var definition: Int
        public var criteria: [Criterion]

        public init(definition: Int, criteria: [Criterion]) {
            self.definition = definition
            self.criteria = criteria
        }
    }

    /// Whether a study is one the protocol is for: one Item of its Hanging Protocol Definition Sequence
    /// whose every criterion the images meet, the Item meeting most criteria when several do.
    /// - Parameter images: the images of the study, one at least of each series.
    /// - Returns: nil when no Item is met, or the protocol has none.
    public func match(_ images: [DataSet]) -> Match? {
        definitions.enumerated().compactMap { index, definition in
            definition.criteria(metBy: images).map { Match(definition: index, criteria: $0) }
        }.max { $0.criteria.count < $1.criteria.count }
    }

    /// The protocols for a study, the one to apply first: those whose Number of Priors Referenced the priors
    /// there are can fill, the most priors first; then by Hanging Protocol Level, a user's before a group's,
    /// a site's and a manufacturer's; then the more criteria met; then by name.
    /// - Parameters:
    ///   - protocols: the protocols to choose from.
    ///   - images: the images of the current study, one at least of each series.
    ///   - priors: the number of prior studies available.
    public static func ranked(_ protocols: [DICOMHangingProtocol], for images: [DataSet],
                              priors: Int) -> [(hangingProtocol: DICOMHangingProtocol, match: Match)] {
        let matched = protocols.compactMap { hp in hp.match(images).map { (hangingProtocol: hp, match: $0) } }
        func levelRank(_ level: Level) -> Int {
            switch level {
            case .singleUser: 0
            case .userGroup: 1
            case .site: 2
            case .manufacturer: 3
            }
        }
        return matched.sorted { a, b in
            let fitsA = a.hangingProtocol.numberOfPriorsReferenced <= priors, fitsB = b.hangingProtocol.numberOfPriorsReferenced <= priors
            if fitsA != fitsB { return fitsA }
            if a.hangingProtocol.numberOfPriorsReferenced != b.hangingProtocol.numberOfPriorsReferenced {
                return fitsA ? a.hangingProtocol.numberOfPriorsReferenced > b.hangingProtocol.numberOfPriorsReferenced
                    : a.hangingProtocol.numberOfPriorsReferenced < b.hangingProtocol.numberOfPriorsReferenced
            }
            let levels = (levelRank(a.hangingProtocol.level), levelRank(b.hangingProtocol.level))
            if levels.0 != levels.1 { return levels.0 < levels.1 }
            if a.match.criteria.count != b.match.criteria.count { return a.match.criteria.count > b.match.criteria.count }
            return a.hangingProtocol.name.localizedStandardCompare(b.hangingProtocol.name) == .orderedAscending
        }
    }
}

extension DICOMHangingProtocol.Definition {
    /// The criteria of the definition the images meet; nil when one it gives is not met. The modality is
    /// that of an image or of Modalities in Study; the anatomic region that of an Anatomic Region Sequence
    /// or of Body Part Examined; laterality B asks for both sides, or an image of both; the procedure and
    /// the reason are found in Procedure Code Sequence and Reason for Requested Procedure Code Sequence,
    /// also in Request Attributes Sequence. Anatomic region modifiers are not compared.
    /// - Parameter images: the images of the study.
    public func criteria(metBy images: [DataSet]) -> [DICOMHangingProtocol.Criterion]? {
        var met: [DICOMHangingProtocol.Criterion] = []
        if let modality = modality?.trimmingCharacters(in: .whitespaces), !modality.isEmpty {
            let found = images.contains { image in
                HangingMatch.texts(of: image, 0x0008_0060).contains(modality) || HangingMatch.texts(of: image, 0x0008_0061).contains(modality)
            }
            guard found else { return nil }
            met.append(.modality(modality))
        }
        if let region = anatomicRegion {
            let found = images.contains { image in
                HangingMatch.codes(of: image, 0x0008_2218).contains { HangingMatch.same($0, region) }
                    || HangingMatch.texts(of: image, 0x0018_0015).contains { HangingMatch.bodyPart($0, is: region) }
            }
            guard found else { return nil }
            met.append(.anatomicRegion(region))
        }
        if let laterality = laterality?.trimmingCharacters(in: .whitespaces).uppercased(), !laterality.isEmpty {
            let sides = Set(images.compactMap { DICOMLaterality.of($0) })
            let found = laterality == "B" ? sides.contains("B") || (sides.contains("R") && sides.contains("L")) : sides.contains(laterality)
            guard found else { return nil }
            met.append(.laterality(laterality))
        }
        if !procedures.isEmpty {
            let codes = images.flatMap { HangingMatch.codes(of: $0, 0x0008_1032) }
            guard let found = procedures.first(where: { wanted in codes.contains { HangingMatch.same($0, wanted) } }) else { return nil }
            met.append(.procedure(found))
        }
        if !reasons.isEmpty {
            let codes = images.flatMap { image in
                HangingMatch.codes(of: image, 0x0040_100A)
                    + HangingMatch.items(HangingMatch.element(0x0040_0275, in: image.datasetElements)).flatMap { item in
                        HangingMatch.items(HangingMatch.element(0x0040_100A, in: item.elements)).compactMap(DICOMCode.init(item:))
                    }
            }
            guard let found = reasons.first(where: { wanted in codes.contains { HangingMatch.same($0, wanted) } }) else { return nil }
            met.append(.reason(found))
        }
        return met.isEmpty ? nil : met
    }
}

// MARK: - Values

/// The lookups and comparisons of matching.
enum HangingMatch {
    /// A value of an attribute, in the form its VR gives it.
    enum Value: Equatable {
        case text(String)
        case number(Double)
        case code(DICOMCode)
        case tag(UInt32)
    }

    /// What sorts and ranges compare: numbers as numbers, the rest as text.
    enum SortKey: Comparable {
        case number(Double)
        case text(String)

        static func < (a: SortKey, b: SortKey) -> Bool {
            switch (a, b) {
            case (.number(let x), .number(let y)): return x < y
            case (.text(let x), .text(let y)): return x < y
            case (.number, .text): return true
            case (.text, .number): return false
            }
        }
    }

    static func tag(of element: DataElement) -> UInt32? { UInt32(element.tagCode(), radix: 16) }

    /// The element of a tag among elements; a private one by its creator's block when a creator is given.
    static func element(_ tag: UInt32, creator: String? = nil, in elements: [DataElement]) -> DataElement? {
        let group = tag >> 16
        if group % 2 == 1, let creator = creator?.trimmingCharacters(in: CharacterSet(charactersIn: " \0")), !creator.isEmpty {
            // The block reserved by the creator: (gggg,00xx) holds its name, its elements are (gggg,xxee).
            let block = elements.first { element in
                guard let found = Self.tag(of: element), found >> 16 == group, (0x10...0xFF).contains(found & 0xFFFF) else { return false }
                return element.decodedTexts?.first?.trimmingCharacters(in: CharacterSet(charactersIn: " \0")) == creator
            }
            guard let block, let reserved = Self.tag(of: block) else { return nil }
            let wanted = group << 16 | (reserved & 0xFF) << 8 | (tag & 0xFF)
            return elements.first { Self.tag(of: $0) == wanted }
        }
        return elements.first { Self.tag(of: $0) == tag }
    }

    static func items(_ element: DataElement?) -> [DataItem] { (element as? DataSequence)?.items ?? [] }

    /// The values of elements, the one numbered (from 1) of each, or all for 0 or none.
    static func values(of elements: [DataElement], number: Int?) -> [Value] {
        elements.flatMap { element -> [Value] in
            var values: [Value]
            if let sequence = element as? DataSequence {
                values = sequence.items.compactMap(DICOMCode.init(item:)).map(Value.code)
            } else if element.vr == .AT {
                values = (element.attributeTagValues ?? []).compactMap { UInt32($0.code, radix: 16) }.map(Value.tag)
            } else if let texts = element.decodedTexts {
                values = texts.map { .text($0.trimmingCharacters(in: CharacterSet(charactersIn: " \0"))) }
                if [.DS, .IS].contains(element.decodingVR) {
                    values = values.map { value in
                        if case .text(let text) = value, let number = Double(text) { return .number(number) }
                        return value
                    }
                }
                if values.allSatisfy({ $0 == .text("") }) { values = [] }
            } else {
                values = element.decodedNumbers.map(Value.number)
            }
            guard let number, number > 0 else { return values }
            return values.indices.contains(number - 1) ? [values[number - 1]] : []
        }
    }

    /// Whether a value equals one of the selector's.
    static func equal(_ value: Value, toAnyOf values: DICOMHangingProtocol.Selector.Values) -> Bool {
        switch (value, values) {
        case (.text(let text), .texts(let wanted)):
            return wanted.contains { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \0")) == text }
        case (.number(let number), .texts(let wanted)):
            return wanted.contains { Double($0.trimmingCharacters(in: .whitespaces)).map { close($0, number) } ?? false }
        case (.number(let number), .integers(let wanted)):
            return wanted.contains { close(Double($0), number) }
        case (.number(let number), .reals(let wanted)):
            return wanted.contains { close($0, number) }
        case (.text(let text), .integers(let wanted)):
            return Double(text).map { number in wanted.contains { close(Double($0), number) } } ?? false
        case (.text(let text), .reals(let wanted)):
            return Double(text).map { number in wanted.contains { close($0, number) } } ?? false
        case (.code(let code), .codes(let wanted)):
            return wanted.contains { same($0, code) }
        case (.tag(let tag), .tags(let wanted)):
            return wanted.contains(tag)
        default:
            return false
        }
    }

    static func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) <= 1e-6 * max(1, abs(a), abs(b)) }

    /// Codes are the same by their value and scheme, whatever their meaning.
    /// The same code: its value under the same scheme, whatever its case, or under two designators of SNOMED RT
    /// (SRT, SNM3, 99SDM), which older files write for one another.
    static func same(_ a: DICOMCode, _ b: DICOMCode) -> Bool {
        guard a.value == b.value else { return false }
        return a.scheme.uppercased() == b.scheme.uppercased() || a.sameConcept(as: b)
    }

    static func comparable(_ value: Value) -> SortKey? {
        switch value {
        case .number(let number): .number(number)
        case .text(let text): Double(text).map(SortKey.number) ?? .text(text)
        case .tag(let tag): .number(Double(tag))
        case .code(let code): .text(code.value)
        }
    }

    static func comparable(_ values: DICOMHangingProtocol.Selector.Values) -> [SortKey] {
        switch values {
        case .texts(let texts): texts.map { Double($0).map(SortKey.number) ?? .text($0) }
        case .integers(let numbers): numbers.map { .number(Double($0)) }
        case .reals(let numbers): numbers.map(SortKey.number)
        case .tags(let tags): tags.map { .number(Double($0)) }
        case .codes(let codes): codes.map { .text($0.value) }
        }
    }

    static func texts(of values: DICOMHangingProtocol.Selector.Values?) -> [String] {
        if case .texts(let texts)? = values { return texts.map { $0.trimmingCharacters(in: .whitespaces).uppercased() } }
        return []
    }

    /// The texts of a top-level attribute.
    static func texts(of dataSet: DataSet, _ tag: UInt32) -> [String] {
        (element(tag, in: dataSet.datasetElements)?.decodedTexts ?? [])
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \0")) }.filter { !$0.isEmpty }
    }

    /// The codes of a top-level code sequence.
    static func codes(of dataSet: DataSet, _ tag: UInt32) -> [DICOMCode] {
        items(element(tag, in: dataSet.datasetElements)).compactMap(DICOMCode.init(item:))
    }

    /// The SNOMED CT and SNOMED RT codes of the Body Part Examined defined terms the definitions name most
    /// (PS3.16 Annex L), and the code meaning itself, without its spaces.
    static func bodyPart(_ text: String, is region: DICOMCode) -> Bool {
        let part = text.uppercased()
        let known: [String: Set<String>] = [
            "BREAST": ["76752008", "T-04000"], "CHEST": ["51185008", "816094009", "T-D3000"], "HEAD": ["69536005", "T-D1100"],
            "BRAIN": ["12738006", "T-A0100"], "ABDOMEN": ["818981001", "113345001", "T-D4000"], "PELVIS": ["816092008", "12921003", "T-D6000"],
            "ABDOMENPELVIS": ["818982008", "416949008"],
            "WHOLEBODY": ["38266002", "T-D0010"], "JAW": ["661005", "T-D1213"], "MOUTH": ["123851003", "T-51000"],
            "SPINE": ["421060004", "T-D04FF"], "CSPINE": ["122494005", "T-11501"], "TSPINE": ["122495006", "T-11502"],
            "LSPINE": ["122496007", "T-11503"], "NECK": ["45048000", "T-D1600"], "HEART": ["80891009", "T-32000"],
            "KNEE": ["72696002", "T-D9200"], "MANDIBLE": ["91609006", "T-11180"], "MAXILLA": ["70925003", "T-11170"],
            "TMJ": ["53620006", "T-15290"],
        ]
        if known[part]?.contains(region.value) == true { return true }
        return part == region.meaning.uppercased().replacingOccurrences(of: " ", with: "")
    }

    /// The orientation and the position of a frame: of its functional groups, else of the image.
    private static func plane(_ dataSet: DataSet, frame: Int) -> DICOMImagePlane? {
        let top = dataSet.datasetElements
        let perFrame = items(element(0x5200_9230, in: top))
        let groups = (perFrame.indices.contains(frame) ? [perFrame[frame].elements] : []) + items(element(0x5200_9229, in: top)).prefix(1).map(\.elements)
        func numbers(_ macro: UInt32, _ tag: UInt32) -> [Double]? {
            for group in groups {
                if let item = items(element(macro, in: group)).first, let values = element(tag, in: item.elements)?.decodedNumbers,
                   !values.isEmpty { return values }
            }
            let values = element(tag, in: top)?.decodedNumbers ?? []
            return values.isEmpty ? nil : values
        }
        guard let orientation = numbers(0x0020_9116, 0x0020_0037) else { return nil }
        return DICOMImagePlane(position: numbers(0x0020_9113, 0x0020_0032) ?? [0, 0, 0], orientation: orientation)
    }

    /// AXIAL, SAGITTAL or CORONAL by the axis the normal of the plane is nearest, within 30°; else OBLIQUE.
    static func plane(of dataSet: DataSet, frame: Int) -> String? {
        guard let normal = plane(dataSet, frame: frame)?.normal, normal.count == 3 else { return nil }
        let (axis, value) = normal.enumerated().map { ($0.offset, abs($0.element)) }.max { $0.1 < $1.1 } ?? (0, 0)
        guard value >= cos(30 * Double.pi / 180) else { return "OBLIQUE" }
        return ["SAGITTAL", "CORONAL", "AXIAL"][axis]
    }

    static func positionAlongNormal(of dataSet: DataSet, frame: Int) -> Double? {
        guard let plane = plane(dataSet, frame: frame), plane.normal.count == 3, plane.position.count == 3 else { return nil }
        return zip(plane.normal, plane.position).map { $0 * $1 }.reduce(0, +)
    }

    /// The acquisition date and time of a frame as text, to order: Frame Acquisition DateTime, Acquisition
    /// DateTime, Acquisition Date and Time, else Content Date and Time.
    static func acquisitionTime(of dataSet: DataSet, frame: Int) -> String? {
        let perFrame = items(element(0x5200_9230, in: dataSet.datasetElements))
        if perFrame.indices.contains(frame), let content = items(element(0x0020_9111, in: perFrame[frame].elements)).first,
           let found = element(0x0018_9074, in: content.elements)?.decodedTexts?.first?.trimmingCharacters(in: .whitespaces), !found.isEmpty {
            return found
        }
        if let found = texts(of: dataSet, 0x0008_002A).first { return found }
        if let day = texts(of: dataSet, 0x0008_0022).first { return day + (texts(of: dataSet, 0x0008_0032).first ?? "") }
        if let day = texts(of: dataSet, 0x0008_0023).first { return day + (texts(of: dataSet, 0x0008_0033).first ?? "") }
        return nil
    }
}
