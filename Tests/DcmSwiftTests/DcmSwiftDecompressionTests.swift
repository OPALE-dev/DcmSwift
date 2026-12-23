import XCTest
import NIOConcurrencyHelpers
@testable import DcmSwift

/// Decompressing instances for a receiver that accepts only uncompressed
/// Transfer Syntaxes (PS3.4 B.4.1, PS3.5 8.2, PS3.3 C.7.6.1.1.5).
final class DcmSwiftDecompressionTests: XCTestCase {
    private func corpus(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Corpus/\(name)")
    }

    /// The frames of an instance as its decoder gives them.
    private func decodedFrames(_ url: URL) throws -> (Data, DICOMPixelDescription) {
        let item = try DICOMRetrieveItem(file: url)
        let dataSet = try DICOMDataSetCoding.decode(item.payload.data(), transferSyntax: item.transferSyntaxUID)
        dataSet.transferSyntax = TransferSyntax(item.transferSyntaxUID)
        let encapsulated = try DICOMEncapsulatedPixelData(dataset: dataSet)
        var data = Data()
        var description: DICOMPixelDescription?
        for frame in 0..<encapsulated.description.numberOfFrames {
            let decoded = try encapsulated.decodedFrame(frame)
            description = description ?? decoded.description
            data.append(decoded.data)
        }
        return (data, try XCTUnwrap(description))
    }

    func testDecompressedInstancesHoldTheDecodedFrames() throws {
        for name in ["US_JPEGBaseline_SINGLE_YBR_FULL_422_8.dcm", "US_JPEGBaseline_MULTI_YBR_FULL_422_8.dcm",
                     "US_RLELossless_MULTI_PALETTE_COLOR_8.dcm", "MR_JPEGLossless_SINGLE_MONOCHROME2_16.dcm",
                     "CT_JPEGLosslessSV1_SINGLE_MONOCHROME2_16.dcm"] {
            let url = corpus(name)
            let item = try DICOMRetrieveItem(file: url)
            XCTAssertTrue(DICOMDecompression.canDecompress(item.transferSyntaxUID), name)
            let (frames, description) = try decodedFrames(url)
            let decompressed = try DICOMDecompression.decompressed(item)
            XCTAssertEqual(decompressed.transferSyntaxUID, TransferSyntax.explicitVRLittleEndian)
            XCTAssertEqual(decompressed.sopInstanceUID, item.sopInstanceUID)
            let dataSet = try DICOMDataSetCoding.decode(decompressed.payload.data(), transferSyntax: decompressed.transferSyntaxUID)
            var pixels = try XCTUnwrap(dataSet.element(forTagName: "PixelData")?.data, name)
            if pixels.count == frames.count + 1 { pixels.removeLast() }
            XCTAssertEqual(pixels, frames, name)
            XCTAssertEqual(dataSet.string(forTag: "PhotometricInterpretation"), description.photometricInterpretation.rawValue, name)
            let lossy = name.contains("Baseline")
            XCTAssertEqual(dataSet.string(forTag: "LossyImageCompression"), lossy ? "01" : nil, name)
            if lossy { XCTAssertEqual(dataSet.string(forTag: "LossyImageCompressionMethod"), "ISO_10918_1") }
        }
        // JPEG Baseline in YBR_FULL_422 comes out RGB.
        let ybr = try DICOMDecompression.decompressed(try DICOMRetrieveItem(file: corpus("US_JPEGBaseline_SINGLE_YBR_FULL_422_8.dcm")))
        let dataSet = try DICOMDataSetCoding.decode(ybr.payload.data(), transferSyntax: ybr.transferSyntaxUID)
        XCTAssertEqual(dataSet.string(forTag: "PhotometricInterpretation"), "RGB")
        XCTAssertFalse(DICOMDecompression.canDecompress(TransferSyntax.explicitVRLittleEndian))
        XCTAssertThrowsError(try DICOMDecompression.decompressed(try DICOMRetrieveItem(file: corpus("CT_ExplicitVRLittleEndian_SINGLE_MONOCHROME2_16.dcm"))))
    }

    /// An instance whose native Pixel Data would exceed the limit is refused before a frame is decoded, and the
    /// Extended Offset Table goes with the fragments it describes.
    func testLengthLimitAndExtendedOffsetTable() throws {
        let item = try DICOMRetrieveItem(file: corpus("US_RLELossless_MULTI_PALETTE_COLOR_8.dcm"))
        func dataSet() throws -> DataSet { try DICOMDataSetCoding.decode(item.payload.data(), transferSyntax: item.transferSyntaxUID) }
        let (frames, _) = try decodedFrames(corpus("US_RLELossless_MULTI_PALETTE_COLOR_8.dcm"))
        let refused = try dataSet()
        XCTAssertThrowsError(try DICOMDecompression.decompress(refused, from: item.transferSyntaxUID, maximumLength: frames.count - 1)) {
            guard case DICOMPixelDataError.limitExceeded = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertNotNil(refused.element(forTagName: "PixelData"))
        let huge = try dataSet()
        _ = huge.set(value: "200000", forTagName: "NumberOfFrames")
        _ = huge.set(value: UInt16(4096), forTagName: "Rows")
        _ = huge.set(value: UInt16(4096), forTagName: "Columns")
        XCTAssertThrowsError(try DICOMDecompression.decompress(huge, from: item.transferSyntaxUID))

        // Samples of 1 bit are packed: 8 to a byte.
        let segments = DataSet()
        for (name, value) in [("Rows", 16), ("Columns", 16), ("SamplesPerPixel", 1), ("BitsAllocated", 1), ("BitsStored", 1),
                              ("HighBit", 0), ("PixelRepresentation", 0)] {
            _ = segments.set(value: UInt16(value), forTagName: name)
        }
        _ = segments.set(value: "MONOCHROME2", forTagName: "PhotometricInterpretation")
        _ = segments.set(value: "2", forTagName: "NumberOfFrames")
        let bits = Data((0..<64).map { UInt8($0 * 3) })
        _ = segments.set(value: bits, forTagName: "PixelData")
        segments.transferSyntax = TransferSyntax(TransferSyntax.explicitVRLittleEndian)
        let deflated = "1.2.840.10008.1.2.8.1"
        let sequence = PixelSequence(withTag: DataTag(withGroup: "7fe0", element: "0010"))
        sequence.vr = .OB
        sequence.length = -1
        for value in try [Data()] + [bits.prefix(32), bits.suffix(32)].map({ try DICOMDeflate.compress(Data($0)) }) {
            let fragment = DataItem(withTag: DataTag(withGroup: "fffe", element: "e000"), parent: sequence)
            fragment.data = value.count % 2 == 1 ? value + Data([0]) : value
            fragment.length = fragment.data.count
            sequence.items.append(fragment)
        }
        if let native = segments.element(forTagName: "PixelData") { _ = segments.remove(dataElement: native) }
        sequence.dataset = segments
        segments.add(element: sequence)
        try DICOMDecompression.decompress(segments, from: deflated, maximumLength: bits.count)
        XCTAssertEqual(segments.element(forTagName: "PixelData")?.data, bits)

        let extended = try dataSet()
        try DICOMDecompression.decompress(extended, from: item.transferSyntaxUID, maximumLength: frames.count)
        _ = try DICOMCompression.compress(extended, from: TransferSyntax.explicitVRLittleEndian, to: .jpegLSLossless, offsetTable: .extended)
        XCTAssertNotNil(extended.element(forTagName: "ExtendedOffsetTable"))
        try DICOMDecompression.decompress(extended, from: "1.2.840.10008.1.2.4.80")
        XCTAssertNil(extended.element(forTagName: "ExtendedOffsetTable"))
        XCTAssertNil(extended.element(forTagName: "ExtendedOffsetTableLengths"))
    }

    func testStoreDecompressesWhenOnlyUncompressedIsAccepted() async throws {
        final class Storage: DICOMStorageService, @unchecked Sendable {
            let received = NIOLockedValueBox<[DICOMReceivedInstance]>([])
            func store(_ instance: DICOMReceivedInstance, context: DICOMServiceContext) async throws -> DICOMStatus {
                received.withLockedValue { $0.append(instance) }
                return .success
            }
        }
        let storage = Storage()
        var configuration = DICOMServerConfiguration(
            aeTitle: "SCP", host: "127.0.0.1", port: 0,
            timeouts: DICOMNetworkTimeouts(connect: .seconds(5), artim: .seconds(5), idle: .seconds(20)))
        configuration.storageTransferSyntaxes = [TransferSyntax.explicitVRLittleEndian, TransferSyntax.implicitVRLittleEndian]
        let server = try DICOMServer(configuration: configuration, storage: storage)
        let ready = AsyncStream<Int>.makeStream()
        let task = Task { try await server.run { ready.continuation.yield($0) } }
        defer { task.cancel() }
        var iterator = ready.stream.makeAsyncIterator()
        let next = await iterator.next()
        let port = try XCTUnwrap(next)
        let client = try DICOMClient(configuration: DICOMClientConfiguration(
            aeTitle: "SCU", timeouts: DICOMNetworkTimeouts(connect: .seconds(5), artim: .seconds(5), idle: .seconds(20))))
        let url = corpus("US_JPEGBaseline_SINGLE_YBR_FULL_422_8.dcm")
        let item = try DICOMRetrieveItem(file: url)
        try await client.withAssociation(
            to: DICOMRemoteNode(aeTitle: "SCP", host: "127.0.0.1", port: port),
            presentationContexts: DICOMPresentationContextProposal.proposals(for: [item])
        ) { association in
            // As stored: no context.
            do {
                _ = try await association.store(item)
                XCTFail("sent compressed")
            } catch DICOMNetworkError.noPresentationContext {}
            let result = try await association.send(item, decompressing: true)
            XCTAssertEqual(result.status, .success)
            XCTAssertTrue(result.decompressed)
            XCTAssertTrue([TransferSyntax.explicitVRLittleEndian, TransferSyntax.implicitVRLittleEndian].contains(result.transferSyntaxUID))
        }
        let received = try XCTUnwrap(storage.received.withLockedValue { $0 }.first)
        XCTAssertNotEqual(received.transferSyntaxUID, item.transferSyntaxUID)
        let dataSet = try DICOMDataSetCoding.decode(received.payload.data(), transferSyntax: received.transferSyntaxUID)
        let (frames, _) = try decodedFrames(url)
        var pixels = try XCTUnwrap(dataSet.element(forTagName: "PixelData")?.data)
        if pixels.count == frames.count + 1 { pixels.removeLast() }
        XCTAssertEqual(pixels, frames)
        XCTAssertEqual(dataSet.string(forTag: "LossyImageCompression"), "01")
    }
}
