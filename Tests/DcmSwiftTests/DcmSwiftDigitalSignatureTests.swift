import Crypto
import Foundation
import SwiftASN1
import X509
import XCTest
import _CryptoExtras
@testable import DcmSwift

/// Digital Signatures (PS3.3 C.12.1.1.3, PS3.15 Annex C).
final class DcmSwiftDigitalSignatureTests: XCTestCase {
    /// An RSA key and a self-signed certificate for it, as PEM.
    private static let credentials: (key: String, certificate: String) = {
        let key = try! _RSA.Signing.PrivateKey(keySize: .bits2048)
        let privateKey = Certificate.PrivateKey(key)
        let name = try! DistinguishedName { CommonName("DcmSwift Tests") }
        let now = Date()
        let certificate = try! Certificate(
            version: .v3, serialNumber: Certificate.SerialNumber(), publicKey: privateKey.publicKey,
            notValidBefore: now.addingTimeInterval(-3600), notValidAfter: now.addingTimeInterval(86400),
            issuer: name, subject: name, signatureAlgorithm: .sha256WithRSAEncryption, extensions: Certificate.Extensions(),
            issuerPrivateKey: privateKey)
        return (key.pemRepresentation, try! certificate.serializeAsPEM().pemString)
    }()

    private func signer(_ algorithm: DICOMMACAlgorithm = .sha256) throws -> DICOMDigitalSigner {
        try DICOMDigitalSigner(privateKeyPEM: Self.credentials.key, certificatePEM: Self.credentials.certificate,
                               algorithm: algorithm)
    }

    func testRIPEMD160() {
        // The test vectors of the RIPEMD-160 specification.
        func hex(_ text: String) -> String {
            RIPEMD160.hash(Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        XCTAssertEqual(hex(""), "9c1185a5c5e9fc54612808977ee8f548b2258d31")
        XCTAssertEqual(hex("abc"), "8eb208f7e05d987a9b044a8e98c6b087f15a0bfc")
        XCTAssertEqual(hex("message digest"), "5d0689ef49d2fae572b881b123a85ffa21595f36")
        XCTAssertEqual(hex("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"),
                       "12a053384a9c0c88e405a06c27dcf49ada62eb2b")
    }

    func testRSAPublicOperationMatchesSwiftCrypto() throws {
        // A PKCS #1 v1.5 signature of swift-crypto, opened by the public
        // operation, is 00 01 FF..FF 00 DigestInfo.
        let key = try _RSA.Signing.PrivateKey(pemRepresentation: Self.credentials.key)
        let digest = SHA256.hash(data: Data("DcmSwift".utf8))
        let signature = try key.signature(for: digest, padding: .insecurePKCS1v1_5)
        let (modulus, exponent) = try XCTUnwrap(DICOMSignatureVerification.rsaComponents(Array(key.publicKey.pkcs1DERRepresentation)))
        let opened = try XCTUnwrap(RSAPublicOperation(modulus: modulus, exponent: exponent)?.apply(Array(signature.rawRepresentation)))
        XCTAssertEqual(Array(opened.prefix(2)), [0x00, 0x01])
        XCTAssertEqual(Array(opened.suffix(51)), DICOMMACAlgorithm.sha256.digestInfoPrefix + Array(digest))
    }

    func testSignAndVerify() throws {
        let dataSet = DcmSwiftIODValidationTests.secondaryCaptureImage()
        for algorithm in [DICOMMACAlgorithm.sha1, .sha256, .sha384, .sha512] {
            try signer(algorithm).sign(dataSet)
        }
        let results = DICOMSignatureVerification.verify(dataSet)
        XCTAssertEqual(results.map(\.status), Array(repeating: .valid, count: 4))
        XCTAssertEqual(results.map(\.algorithm), ["SHA1", "SHA256", "SHA384", "SHA512"])
        XCTAssertEqual(results.first?.signer, "CN=DcmSwift Tests")
        XCTAssertTrue(results.first?.signedTags.contains("7FE00010") ?? false)
        // The macro's own sequences are not signed.
        XCTAssertFalse(results.first?.signedTags.contains("4FFE0001") ?? true)
        let parameters = dataSet.datasetElements.first { $0.tagCode().uppercased() == "4FFE0001" } as? DataSequence
        XCTAssertEqual(parameters?.items.count, 4)

        // Changing a signed attribute breaks every signature.
        _ = dataSet.set(value: "Doe^John", forTagName: "PatientName")
        XCTAssertEqual(DICOMSignatureVerification.verify(dataSet).map(\.status), Array(repeating: .invalid, count: 4))
    }

    func testSignSomeTagsAndItems() throws {
        let dataSet = DcmSwiftIODValidationTests.secondaryCaptureImage()
        try signer().sign(dataSet, tags: ["00080016", "00080018", "7FE00010"])
        // Attributes outside the signed list may change.
        _ = dataSet.set(value: "Doe^John", forTagName: "PatientName")
        XCTAssertEqual(DICOMSignatureVerification.verify(dataSet).map(\.signedTags), [["00080016", "00080018", "7FE00010"]])
        XCTAssertEqual(DICOMSignatureVerification.verify(dataSet).map(\.status), [.valid])
        XCTAssertThrowsError(try signer().sign(dataSet, tags: ["00189999"]), "absent attribute")

        // A Sequence Item signed on its own, and the Sequence signed with
        // the data set: both cover the Item's attributes.
        let sequence = DataSequence(withTag: try XCTUnwrap(DicomSpec.shared.dataTag(forName: "ReferencedInstanceSequence")))
        sequence.vr = .SQ
        sequence.length = -1
        let item = DataItem(withTag: DataTag(withGroup: "fffe", element: "e000"), parent: sequence)
        item.length = -1
        let uid = try XCTUnwrap(DataElement(withTagName: "ReferencedSOPInstanceUID", dataset: dataSet, parent: item))
        uid.vr = .UI
        XCTAssertTrue(uid.setValue("1.2.3.4"))
        item.elements.append(uid)
        sequence.items.append(item)
        dataSet.add(element: sequence)
        try signer().sign(item, dataSet: dataSet)
        try signer().sign(dataSet, tags: ["0008114A"])
        let results = DICOMSignatureVerification.verify(dataSet)
        XCTAssertEqual(results.map(\.path), [[], [], ["0008114A"]])
        XCTAssertEqual(results.map(\.status), [.valid, .valid, .valid])
        XCTAssertTrue(uid.setValue("1.2.3.5"))
        XCTAssertEqual(DICOMSignatureVerification.verify(dataSet).map(\.status), [.valid, .invalid, .invalid])
    }

    func testDetails() throws {
        let dataSet = DcmSwiftIODValidationTests.secondaryCaptureImage()
        XCTAssertFalse(DICOMSignatureVerification.hasSignatures(dataSet))
        let purpose = DICOMCode("1", scheme: "ASTM-sigpurpose", meaning: "Author's Signature")
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        try signer().sign(dataSet, purpose: purpose, dateTime: date)
        XCTAssertTrue(DICOMSignatureVerification.hasSignatures(dataSet))
        let result = try XCTUnwrap(DICOMSignatureVerification.verify(dataSet).first)
        XCTAssertEqual(result.status, .valid)
        XCTAssertNil(result.problem)
        XCTAssertEqual(result.macID, 1)
        XCTAssertEqual(result.macTransferSyntax, TransferSyntax.explicitVRLittleEndian)
        XCTAssertEqual(result.certificateType, "X509_1993_SIG")
        XCTAssertEqual(result.purpose?.value, "1")
        XCTAssertEqual(result.purpose?.scheme, "ASTM-sigpurpose")
        XCTAssertEqual(try XCTUnwrap(result.date).timeIntervalSince1970, 1_800_000_000, accuracy: 0.001)
        XCTAssertFalse(result.hasCertifiedTimestamp)
        // Every attribute that may be signed is: Creator and Authorization RSA too.
        XCTAssertEqual(result.profiles, [.baseRSA, .creatorRSA, .authorizationRSA])
        let certificate = try XCTUnwrap(result.certificate)
        XCTAssertEqual(certificate.subject, "CN=DcmSwift Tests")
        XCTAssertEqual(certificate.issuer, "CN=DcmSwift Tests")
        XCTAssertTrue(certificate.isSelfSigned)
        XCTAssertEqual(certificate.keySize, 2048)
        XCTAssertEqual(certificate.validity(at: Date()), .valid)
        XCTAssertEqual(certificate.validity(at: date), .expired)
        XCTAssertEqual(certificate.trust, .notEvaluated)
        #if canImport(Security)
        // A self-signed certificate is not trusted, which leaves the signature valid.
        let evaluated = try XCTUnwrap(DICOMSignatureVerification.verify(dataSet, evaluatesTrust: true).first)
        XCTAssertEqual(evaluated.status, .valid)
        guard case .untrusted = evaluated.certificate?.trust else { return XCTFail("a self-signed certificate is trusted") }
        #endif
    }

    func testProblems() throws {
        let dataSet = DcmSwiftIODValidationTests.secondaryCaptureImage()
        try signer().sign(dataSet, tags: ["00080016", "00080018", "00100020"])
        func problem() -> DICOMSignatureVerification.Problem? { DICOMSignatureVerification.verify(dataSet).first?.problem }

        // A byte changed in a signed element: the MAC no longer matches.
        let uid = try XCTUnwrap(dataSet.element(forTagName: "SOPInstanceUID"))
        let original = try XCTUnwrap(uid.data)
        var changed = original
        changed[0] = changed[0] == 0x31 ? 0x32 : 0x31
        uid.data = changed
        let result = try XCTUnwrap(DICOMSignatureVerification.verify(dataSet).first)
        XCTAssertEqual(result.status, .invalid)
        XCTAssertEqual(result.problem, .macMismatch)
        XCTAssertTrue(result.signedTags.contains("00080018"))
        XCTAssertEqual(result.profiles, [.baseRSA])
        uid.data = original
        XCTAssertNil(problem())

        // An element outside the signed list may change.
        _ = dataSet.set(value: "Doe^John", forTagName: "PatientName")
        XCTAssertNil(problem())

        let signatures = try XCTUnwrap(dataSet.datasetElements.first { $0.tagCode().uppercased() == "FFFAFFFA" } as? DataSequence)
        let item = try XCTUnwrap(signatures.items.first)
        // Another key's certificate: the Signature does not open with it.
        let certificate = try XCTUnwrap(item.elements.first { $0.tagCode() == "04000115" })
        let saved = certificate.data
        let otherKey = Certificate.PrivateKey(try _RSA.Signing.PrivateKey(keySize: .bits2048))
        let name = try DistinguishedName { CommonName("Other") }
        let other = try Certificate(
            version: .v3, serialNumber: Certificate.SerialNumber(), publicKey: otherKey.publicKey,
            notValidBefore: Date().addingTimeInterval(-60), notValidAfter: Date().addingTimeInterval(3600), issuer: name,
            subject: name, signatureAlgorithm: .sha256WithRSAEncryption, extensions: Certificate.Extensions(),
            issuerPrivateKey: otherKey)
        var serializer = DER.Serializer()
        try serializer.serialize(other)
        certificate.data = Data(serializer.serializedBytes)
        XCTAssertEqual(problem(), .signatureMismatch)
        certificate.data = saved
        XCTAssertNil(problem())

        // An unknown MAC Algorithm: unverifiable, not invalid.
        let parameters = try XCTUnwrap((dataSet.datasetElements.first { $0.tagCode().uppercased() == "4FFE0001" } as? DataSequence)?.items.first)
        let algorithm = try XCTUnwrap(parameters.elements.first { $0.tagCode() == "04000015" })
        XCTAssertTrue(algorithm.setValue("SHA3"))
        XCTAssertEqual(problem(), .unsupportedAlgorithm("SHA3"))
        guard case .unverifiable = DICOMSignatureVerification.verify(dataSet).first?.status else { return XCTFail() }
        XCTAssertTrue(algorithm.setValue("SHA256"))

        // A signed element removed.
        let patientID = try XCTUnwrap(dataSet.element(forTagName: "PatientID"))
        _ = dataSet.remove(dataElement: patientID)
        XCTAssertEqual(problem(), .missingElements(["00100020"]))
        XCTAssertEqual(DICOMSignatureVerification.verify(dataSet).first?.status, .invalid)
    }

    func testDateTime() throws {
        let date = try XCTUnwrap(DICOMSignatureVerification.date(fromDateTime: "20270115103000.5+0100"))
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let expected = try XCTUnwrap(utc.date(from: DateComponents(year: 2027, month: 1, day: 15, hour: 9, minute: 30)))
        XCTAssertEqual(date.timeIntervalSince(expected), 0.5, accuracy: 0.001)
        XCTAssertEqual(DICOMSignatureVerification.date(fromDateTime: "2027")?.timeIntervalSince1970, 1_798_761_600)
        XCTAssertNil(DICOMSignatureVerification.date(fromDateTime: "garbage"))
        XCTAssertNil(DICOMSignatureVerification.date(fromDateTime: "20271340"))
    }

    func testRefusals() throws {
        XCTAssertThrowsError(try signer(.md5))
        XCTAssertThrowsError(try signer(.ripemd160))
        // A certificate that does not hold the key's public key.
        let other = try _RSA.Signing.PrivateKey(keySize: .bits2048).pemRepresentation
        XCTAssertThrowsError(try DICOMDigitalSigner(privateKeyPEM: other, certificatePEM: Self.credentials.certificate))
        // Without signatures, nothing to verify.
        XCTAssertTrue(DICOMSignatureVerification.verify(DcmSwiftIODValidationTests.secondaryCaptureImage()).isEmpty)
        XCTAssertTrue(DICOMSignatureVerification.verify(DataSet()).isEmpty)
    }
}
