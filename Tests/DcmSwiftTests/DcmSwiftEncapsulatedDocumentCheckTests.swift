import Foundation
import XCTest
@testable import DcmSwift

/// The checks of an Encapsulated Document (PS3.3 C.24.2, A.45, A.85; PS3.5 6.2, 7.1.1).
final class DcmSwiftEncapsulatedDocumentCheckTests: XCTestCase {
    private let pdf = Data("%PDF-1.4\n%%EOF\n".utf8)
    private let cda = Data(#"<?xml version="1.0"?><ClinicalDocument xmlns="urn:hl7-org:v3"><id root="2.16.840.1.113883.19"/></ClinicalDocument>"#.utf8)

    private func messages(_ dataSet: DataSet) throws -> [String] {
        try XCTUnwrap(DICOMEncapsulatedDocument.checks(of: dataSet)).map(\.description)
    }

    /// Replaces the Value of Encapsulated Document and, when given, its declared length.
    private func setValue(_ value: Data, length: UInt32?, in dataSet: DataSet) {
        dataSet.element(forTagName: "EncapsulatedDocument")?.data = value
        dataSet.element(forTagName: "EncapsulatedDocument")?.length = value.count
        if let length {
            let element = dataSet.element(forTagName: "EncapsulatedDocumentLength")
            element?.data = withUnsafeBytes(of: length.littleEndian) { Data($0) }
        } else {
            _ = dataSet.remove(elementForTagName: "EncapsulatedDocumentLength")
        }
    }

    func testDocumentsMadeByDcmSwiftHaveNoFinding() throws {
        for (kind, document) in [(DICOMEncapsulatedDocument.Kind.pdf, pdf), (.cda, cda),
                                 (.stl, Data(count: 80) + Data([0, 0, 0, 0])), (.obj, Data("v 0 0 0\n".utf8)), (.mtl, Data("newmtl a\n".utf8))] {
            let dataSet = DICOMEncapsulatedDocument(kind: kind, document: document).dataSet()
            XCTAssertEqual(try messages(dataSet), [], "\(kind)")
        }
        XCTAssertNil(DICOMEncapsulatedDocument.checks(of: DcmSwiftIODValidationTests.secondaryCaptureImage()))
    }

    func testMIMEType() throws {
        let dataSet = DICOMEncapsulatedDocument(kind: .cda, document: cda).dataSet()
        _ = dataSet.set(value: "text/xml", forTagName: "MIMETypeOfEncapsulatedDocument")
        XCTAssertEqual(try messages(dataSet), ["warning (0042,0012): MIME Type of Encapsulated Document is text/xml, the IOD requires text/XML [PS3.3 A.45.2.4]"])
        _ = dataSet.set(value: "application/pdf", forTagName: "MIMETypeOfEncapsulatedDocument")
        XCTAssertEqual(try DICOMEncapsulatedDocument.checks(of: dataSet)?.first?.severity, .error)
        _ = dataSet.remove(elementForTagName: "MIMETypeOfEncapsulatedDocument")
        XCTAssertTrue(try messages(dataSet).first?.hasPrefix("error (0042,0012): MIME Type of Encapsulated Document is missing") == true)
    }

    func testLengthAndPadding() throws {
        // 15 bytes, padded with 00H, the length declared.
        let dataSet = DICOMEncapsulatedDocument(kind: .pdf, document: pdf).dataSet()
        XCTAssertEqual(pdf.count, 15)

        // A padding byte other than 00H.
        setValue(pdf + Data([0x20]), length: 15, in: dataSet)
        XCTAssertEqual(try messages(dataSet), ["warning (0042,0011): the padding byte is 20H, not 00H [PS3.5 6.2]"])

        // A length longer than the Value: truncated.
        setValue(pdf + Data([0]), length: 40, in: dataSet)
        XCTAssertTrue(try messages(dataSet).contains { $0.contains("40 bytes, more than the 16 bytes of the Value") })

        // Bytes past the length beyond one byte of padding.
        setValue(pdf + Data(count: 5), length: 15, in: dataSet)
        XCTAssertTrue(try messages(dataSet).contains { $0.contains("the Value holds 5 more") })

        // An odd Value.
        setValue(pdf, length: 15, in: dataSet)
        XCTAssertTrue(try messages(dataSet).contains { $0.hasPrefix("error (0042,0011): the Value of Encapsulated Document has an odd length, 15 bytes") })

        // No length: a trailing 00H cannot be told from the document.
        setValue(pdf + Data([0]), length: nil, in: dataSet)
        XCTAssertEqual(try DICOMEncapsulatedDocument.checks(of: dataSet)?.map(\.severity), [.notice])
    }

    func testContentOfItsType() throws {
        let notPDF = DICOMEncapsulatedDocument(kind: .pdf, document: Data("<html></html>".utf8)).dataSet()
        let checks = try messages(notPDF)
        XCTAssertTrue(checks.contains { $0.contains("does not start with %PDF-") })
        XCTAssertTrue(checks.contains { $0.contains("no %%EOF") })

        let notCDA = DICOMEncapsulatedDocument(kind: .cda, document: Data("<html></html>".utf8)).dataSet()
        XCTAssertTrue(try messages(notCDA).contains { $0.contains("no ClinicalDocument element") })
        let prefixed = DICOMEncapsulatedDocument(kind: .cda, document: Data("<v3:ClinicalDocument xmlns:v3=\"urn:hl7-org:v3\"/>".utf8)).dataSet()
        XCTAssertEqual(try messages(prefixed), [])

        let ascii = DICOMEncapsulatedDocument(kind: .stl, document: Data("solid t\nendsolid t\n".utf8)).dataSet()
        XCTAssertTrue(try messages(ascii).contains { $0.contains("ASCII STL") })
        let short = DICOMEncapsulatedDocument(kind: .stl, document: Data(count: 80) + Data([2, 0, 0, 0]) + Data(count: 50)).dataSet()
        XCTAssertTrue(try messages(short).contains { $0.contains("declares 2 triangles, 184 bytes, but holds 134") })
    }
}
