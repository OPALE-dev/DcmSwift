import Foundation

/// Cleans the text of attributes for the C actions of the Clean Descriptors,
/// Clean Structured Content and Clean Graphics Options (PS3.15 E.3.3 to
/// E.3.5): every occurrence of an identifying value of the data set, its
/// patient's names and identifiers, birth date, accession number, the
/// names of the persons and, unless their identity is retained, of the
/// institution and the device, is replaced by ``replacement``.
///
/// A value is found as a whole word, without regard to case: "DOE" in
/// "Mr Doe's knee", not in "Doeskin". A name is looked for component by
/// component, of two characters or more. A birth date is looked for as
/// written in DICOM and in the common forms 1970-01-31, 31/01/1970,
/// 01/31/1970, 31.01.1970 and 31-01-1970.
///
/// What cannot be read as text is not cleaned: an Overlay Data or Curve
/// Data bitmap, or any binary value, is left to the Basic Profile's action.
/// Values of other kinds (numbers, codes, UIDs) hold no free text, and are
/// kept as they are; those listed in Table E.1-1 inside a Sequence keep
/// their own action.
public struct DICOMTextCleaner: Sendable {
    /// The text an identifying value is replaced with.
    public static let replacement = "XXXX"

    /// The identifying values looked for, longest first.
    public let terms: [String]
    private let expressions: [NSRegularExpression]

    /// The identifying values of `dataSet`, read before it is de-identified.
    public init(dataSet: DataSet, options: DICOMDeidentificationOptions = []) {
        let names: Set<String> = ["PatientName", "OtherPatientNames", "PatientBirthName", "PatientMotherBirthName",
                     "ReferringPhysicianName", "PerformingPhysicianName", "NameOfPhysiciansReadingStudy",
                     "PhysiciansOfRecord", "OperatorsName", "RequestingPhysician", "ScheduledPerformingPhysicianName",
                     "PersonName", "ResponsiblePerson", "ContentCreatorName", "VerifyingObserverName"]
        var identifiers: Set<String> = ["PatientID", "OtherPatientIDs", "AccessionNumber", "MedicalRecordLocator",
                           "PatientAddress", "PatientTelephoneNumbers", "MilitaryRank", "StudyID",
                           "AdmissionID", "RequestedProcedureID", "PerformedProcedureStepID"]
        if !options.contains(.retainInstitutionIdentity) {
            identifiers.formUnion(["InstitutionName", "InstitutionAddress", "InstitutionalDepartmentName"])
        }
        if !options.contains(.retainDeviceIdentity) {
            identifiers.formUnion(["StationName", "DeviceSerialNumber"])
        }
        var found: Set<String> = []
        // In Items too: the Patient ID of the Other Patient IDs Sequence, the
        // Person Name of an observer of a report.
        for element in Self.elements(of: dataSet) {
            guard let values = element.textValues else { continue }
            if names.contains(element.name) {
                for value in values {
                    // Family^Given^Middle^Prefix^Suffix, in up to three groups.
                    for component in value.split(whereSeparator: { "^=".contains($0) }) {
                        for word in component.split(separator: " ") where word.count >= 2 { found.insert(String(word)) }
                        let whole = component.trimmingCharacters(in: .whitespaces)
                        if whole.count >= 2 { found.insert(whole) }
                    }
                }
            } else if identifiers.contains(element.name) {
                for value in values {
                    let trimmed = value.trimmingCharacters(in: CharacterSet(charactersIn: " \0"))
                    if trimmed.count >= 2 { found.insert(trimmed) }
                }
            } else if element.name == "PatientBirthDate", let value = values.first {
                found.formUnion(Self.dateForms(value))
            }
        }
        terms = found.sorted { $0.count != $1.count ? $0.count > $1.count : $0 < $1 }
        expressions = terms.compactMap { term in
            let escaped = NSRegularExpression.escapedPattern(for: term)
            return try? NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}])\(escaped)(?![\\p{L}\\p{N}])",
                                            options: [.caseInsensitive])
        }
    }

    /// The elements of a data set and of its Items, its File Meta Information excluded.
    private static func elements(of dataSet: DataSet) -> [DataElement] {
        var result: [DataElement] = []
        func walk(_ elements: [DataElement]) {
            for element in elements {
                result.append(element)
                if let sequence = element as? DataSequence, !(element is PixelSequence) {
                    for item in sequence.items { walk(item.elements) }
                }
            }
        }
        walk(dataSet.datasetElements)
        return result
    }

    /// A date YYYYMMDD in the forms a text may write it.
    static func dateForms(_ value: String) -> [String] {
        let digits = value.trimmingCharacters(in: CharacterSet(charactersIn: " \0"))
        guard digits.count == 8, digits.allSatisfy(\.isNumber) else { return [] }
        let year = digits.prefix(4), month = digits.dropFirst(4).prefix(2), day = digits.suffix(2)
        return [digits, "\(year)-\(month)-\(day)", "\(year)/\(month)/\(day)", "\(day)/\(month)/\(year)",
                "\(month)/\(day)/\(year)", "\(day).\(month).\(year)", "\(day)-\(month)-\(year)"]
    }

    /// A text with its identifying values replaced.
    public func clean(_ text: String) -> String {
        var result = text
        for expression in expressions {
            let range = NSRange(result.startIndex..., in: result)
            result = expression.stringByReplacingMatches(in: result, range: range,
                                                         withTemplate: NSRegularExpression.escapedTemplate(for: Self.replacement))
        }
        return result
    }

    /// Cleans an element in place, its Items included; false when it
    /// cannot be read as text, to leave it to the Basic Profile's action.
    public func clean(_ element: DataElement) -> Bool {
        if element is PixelSequence { return false }
        if let sequence = element as? DataSequence {
            for item in sequence.items {
                for inner in item.elements { _ = clean(inner) }
            }
            return true
        }
        switch element.vr {
        case .LO, .SH, .ST, .LT, .UT, .UC, .PN:
            guard let values = element.textValues else { return true }
            let cleaned = values.map(clean)
            if cleaned != values {
                _ = element.setTextValues(cleaned)
                element.recalculateLengthsOfParents()
            }
            return true
        case .OB, .OW, .OD, .OF, .OL, .OV, .UN:
            return false
        default:
            return true
        }
    }
}
