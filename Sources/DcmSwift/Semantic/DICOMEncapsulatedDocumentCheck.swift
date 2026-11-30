import Foundation

/// A finding on the Encapsulated Document of an instance: its MIME type,
/// its declared length, its padding, or a content that does not match its
/// type (PS3.3 C.24.2, A.45.1.4, A.85.1.4; PS3.5 6.2, 7.1.1).
public struct DICOMEncapsulatedDocumentCheck: Sendable, Equatable, CustomStringConvertible {
    public enum Severity: String, Sendable, Comparable {
        case notice, warning, error

        public static func < (a: Severity, b: Severity) -> Bool {
            let order: [Severity] = [.notice, .warning, .error]
            return order.firstIndex(of: a)! < order.firstIndex(of: b)!
        }
    }

    public var severity: Severity
    /// The attribute, such as "(0042,0012)".
    public var tag: String
    /// The message, with its template, for an application to translate.
    public var diagnostic: DICOMDiagnostic
    /// The part and section of the Standard.
    public var reference: String

    /// The English message.
    public var message: String { diagnostic.description }

    public init(_ severity: Severity, _ tag: String, _ diagnostic: DICOMDiagnostic, reference: String) {
        self.severity = severity
        self.tag = tag
        self.diagnostic = diagnostic
        self.reference = reference
    }

    public var description: String { "\(severity.rawValue) \(tag): \(message) [\(reference)]" }
}

extension DICOMEncapsulatedDocument {
    static let mimeTag = "(0042,0012)"
    static let documentTag = "(0042,0011)"
    static let lengthTag = "(0042,0015)"

    /// Checks the Encapsulated Document of an instance of the Encapsulated
    /// Document IODs; empty when nothing is wrong, nil when the data set is
    /// not one of them.
    ///
    /// - Parameter dataSet: An instance of Encapsulated PDF, CDA, STL, OBJ or MTL Storage.
    /// - Returns: The findings, the most severe first.
    public static func checks(of dataSet: DataSet) -> [DICOMEncapsulatedDocumentCheck]? {
        guard let sopClass = dataSet.string(forTag: "SOPClassUID"), let kind = Kind(sopClassUID: sopClass) else { return nil }
        var checks: [DICOMEncapsulatedDocumentCheck] = []

        // MIME Type of Encapsulated Document (0042,0012), Type 1, fixed by the IOD.
        let mime = dataSet.string(forTag: "MIMETypeOfEncapsulatedDocument")?.trimmingCharacters(in: .whitespaces) ?? ""
        let iod = "PS3.3 " + constraints(kind)
        if mime.isEmpty {
            checks.append(.init(.error, mimeTag, .init(.encapsulatedMIMEMissing, kind.mimeType),
                                reference: iod))
        } else if mime != kind.mimeType {
            let caseOnly = mime.lowercased() == kind.mimeType.lowercased()
            checks.append(.init(caseOnly ? .warning : .error, mimeTag,
                                .init(.encapsulatedMIMEMismatch, mime, kind.mimeType), reference: iod))
        }

        // Encapsulated Document (0042,0011), OB: an even length.
        guard let element = dataSet.element(forTagName: "EncapsulatedDocument"), let value = element.data else {
            checks.append(.init(.error, documentTag, .init(.encapsulatedDocumentMissing), reference: "PS3.3 C.24.2"))
            return checks.sorted { $0.severity > $1.severity }
        }
        if value.count % 2 == 1 {
            checks.append(.init(.error, documentTag, .init(.encapsulatedOddValue, String(value.count)),
                                reference: "PS3.5 7.1.1"))
        }

        // Encapsulated Document Length (0042,0015), Type 3: the length before padding.
        let declared = dataSet.unsignedInteger32(forTag: "EncapsulatedDocumentLength").map(Int.init)
        var document = value
        if let declared {
            if declared > value.count {
                checks.append(.init(.error, lengthTag, .init(.encapsulatedTruncated, String(declared), String(value.count)),
                                    reference: "PS3.3 C.24.2"))
            } else if declared < value.count - 1 {
                checks.append(.init(.error, lengthTag, .init(.encapsulatedExtraBytes, String(declared), String(value.count - declared)),
                                    reference: "PS3.3 C.24.2"))
                document = value.prefix(declared)
            } else if declared == value.count - 1 {
                if value.last != 0 {
                    checks.append(.init(.warning, documentTag, .init(.encapsulatedPaddingByte, String(format: "%02X", value.last ?? 0)),
                                        reference: "PS3.5 6.2"))
                }
                document = value.prefix(declared)
            }
        } else if value.count % 2 == 0, value.last == 0, kind != .stl {
            checks.append(.init(.notice, lengthTag, .init(.encapsulatedLengthAbsent),
                                reference: "PS3.3 C.24.2"))
            if kind == .pdf { document = value.dropLast() }
        }

        checks += content(Data(document), kind: kind)
        return checks.sorted { $0.severity > $1.severity }
    }

    /// Whether the bytes are what their type says.
    static func content(_ document: Data, kind: Kind) -> [DICOMEncapsulatedDocumentCheck] {
        switch kind {
        case .pdf:
            var checks: [DICOMEncapsulatedDocumentCheck] = []
            if !document.starts(with: Data("%PDF-".utf8)) {
                checks.append(.init(.error, documentTag, .init(.encapsulatedNotPDF, "%PDF-"), reference: "ISO 32000-1 7.5.2"))
            }
            if document.suffix(1024).range(of: Data("%%EOF".utf8)) == nil {
                checks.append(.init(.warning, documentTag, .init(.encapsulatedNoPDFTrailer, "%%EOF"),
                                    reference: "ISO 32000-1 7.5.5"))
            }
            return checks
        case .cda:
            let text = String(decoding: document.prefix(65536), as: UTF8.self)
            if text.range(of: #"<([A-Za-z_][\w.-]*:)?ClinicalDocument[\s>]"#, options: .regularExpression) == nil {
                return [.init(.error, documentTag, .init(.encapsulatedNotCDA),
                              reference: "PS3.3 A.45.2")]
            }
            return []
        case .stl:
            if isASCIISTL(document) {
                return [.init(.error, documentTag, .init(.encapsulatedASCIISTL), reference: "PS3.3 A.85.1.4.1")]
            }
            if document.count >= 84 {
                let count = document[document.startIndex + 80 ..< document.startIndex + 84].enumerated()
                    .reduce(0) { $0 | Int($1.element) << ($1.offset * 8) }
                if document.count != 84 + 50 * count {
                    return [.init(.error, documentTag, .init(.encapsulatedSTLSize, String(count), String(84 + 50 * count), String(document.count)),
                                  reference: "PS3.3 A.85.1.4.1")]
                }
                return []
            }
            return [.init(.error, documentTag, .init(.encapsulatedSTLShort), reference: "PS3.3 A.85.1.4.1")]
        case .obj, .mtl:
            if String(data: document, encoding: .utf8) == nil {
                return [.init(.warning, documentTag, .init(.encapsulatedNotText, kind == .obj ? "OBJ" : "MTL"),
                              reference: "PS3.3 " + constraints(kind))]
            }
            return []
        }
    }

    /// The section of the IOD's content constraints (PS3.3 A.45, A.85).
    static func constraints(_ kind: Kind) -> String {
        switch kind {
        case .pdf: "A.45.1.4"
        case .cda: "A.45.2.4"
        case .stl: "A.85.1.4"
        case .obj: "A.85.2.4"
        case .mtl: "A.85.3.4"
        }
    }
}
