import XCTest
#if canImport(FoundationXML)
import FoundationXML
#endif
@testable import DcmSwift

/// The URI Service (WADO-URI, PS3.18 9): DICOMwebClient against
/// DICOMwebServer over loopback HTTP.
final class DcmSwiftWebURITests: XCTestCase {
    private var directory: URL!
    private var serverTask: Task<Void, Error>!
    private var client: DICOMwebClient!
    private var port = 0
    private let trace = Recorder()

    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [DICOMwebHTTPTraceRecord] = []
        func append(_ record: DICOMwebHTTPTraceRecord) { lock.withLock { stored.append(record) } }
        var records: [DICOMwebHTTPTraceRecord] { lock.withLock { stored } }
    }

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("dcmswift-weburi-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let services = DICOMArchiveServices(archive: DICOMArchive(directory: directory))
        let server = try DICOMwebServer(
            origin: DICOMwebOriginServer(configuration: .init(basePath: "/dicomweb"),
                                         search: services, retrieve: services, store: services),
            network: .init(host: "127.0.0.1", port: 0))
        let (ports, continuation) = AsyncStream<Int>.makeStream()
        serverTask = Task { try await server.run { continuation.yield($0) } }
        var iterator = ports.makeAsyncIterator()
        let bound = await iterator.next()
        port = try XCTUnwrap(bound)
        let recorder = trace
        client = DICOMwebClient(baseURI: "http://127.0.0.1:\(port)/dicomweb/wado", httpTrace: { recorder.append($0) })

        let mr = directory.appendingPathComponent("upload-mr.dcm")
        let ct = directory.appendingPathComponent("upload-ct.dcm")
        try DcmSwiftWebServerTests.mrPart10().write(to: mr)
        try DcmSwiftWebServerTests.ctPart10().write(to: ct)
        _ = try await DICOMwebClient(baseURI: "http://127.0.0.1:\(port)/dicomweb").store(files: [mr, ct])
    }

    override func tearDown() async throws {
        serverTask.cancel()
        _ = try? await serverTask.value
        try? FileManager.default.removeItem(at: directory)
    }

    private func mr(_ contentType: [DICOMwebMediaType] = []) -> DICOMwebURIRequest {
        DICOMwebURIRequest(studyUID: DcmSwiftWebServerTests.study, seriesUID: DcmSwiftWebServerTests.mrSeries,
                           objectUID: DcmSwiftWebServerTests.mrInstance, contentType: contentType)
    }

    private func ct(_ contentType: [DICOMwebMediaType] = []) -> DICOMwebURIRequest {
        DICOMwebURIRequest(studyUID: DcmSwiftWebServerTests.study, seriesUID: DcmSwiftWebServerTests.ctSeries,
                           objectUID: DcmSwiftWebServerTests.ctInstance, contentType: contentType)
    }

    private func status(_ request: DICOMwebURIRequest, on client: DICOMwebClient? = nil) async -> Int {
        do {
            _ = try await (client ?? self.client).retrieveURI(request)
            return 200
        } catch let error as DICOMwebClientError {
            return error.status
        } catch {
            return -1
        }
    }

    private func pngSize(_ data: Data) -> [Int] {
        func bigEndian(_ offset: Int) -> Int { data[offset..<(offset + 4)].reduce(0) { $0 << 8 | Int($1) } }
        return [bigEndian(16), bigEndian(20)]
    }

    func testTheQueryOfARequestIsWrittenAndReadBack() throws {
        var request = mr([.dicom, .jpeg])
        request.transferSyntax = TransferSyntax.explicitVRLittleEndian
        request.frameNumber = 2
        request.rows = 64
        request.columns = 32
        request.windowCenter = 40
        request.windowWidth = 400.5
        request.imageQuality = 80
        request.region = .init(xMin: 0, yMin: 0.25, xMax: 1, yMax: 0.75)
        XCTAssertEqual(request.queryString,
                       "requestType=WADO&studyUID=\(DcmSwiftWebServerTests.study)&seriesUID=\(DcmSwiftWebServerTests.mrSeries)"
                       + "&objectUID=\(DcmSwiftWebServerTests.mrInstance)&contentType=application/dicom%2Cimage/jpeg"
                       + "&transferSyntax=1.2.840.10008.1.2.1&frameNumber=2&rows=64&columns=32&region=0%2C0.25%2C1%2C0.75"
                       + "&windowCenter=40&windowWidth=400.5&imageQuality=80")
        let parsed = try DICOMwebURIRequest(query: request.queryString + "&charset=UTF-8")
        XCTAssertEqual(parsed.contentType, [.dicom, .jpeg])
        XCTAssertEqual(parsed.region, request.region)
        XCTAssertEqual(parsed.windowWidth, 400.5)
        XCTAssertEqual(parsed.otherParameters.map(\.name), ["charset"])

        for query in ["studyUID=1.2&seriesUID=1.3&objectUID=1.4", "requestType=WADO&studyUID=1.2&seriesUID=1.3",
                      "requestType=WADO&studyUID=x&seriesUID=1.3&objectUID=1.4",
                      "requestType=WADO&studyUID=1.2&seriesUID=1.3&objectUID=1.4&rows=0",
                      "requestType=WADO&studyUID=1.2&seriesUID=1.3&objectUID=1.4&windowCenter=40",
                      "requestType=WADO&studyUID=1.2&seriesUID=1.3&objectUID=1.4&region=0,0,2,1",
                      "requestType=WADO&studyUID=1.2&seriesUID=1.3&objectUID=1.4&imageQuality=101",
                      "requestType=WADO&studyUID=1.2&studyUID=1.2&seriesUID=1.3&objectUID=1.4"] {
            XCTAssertThrowsError(try DICOMwebURIRequest(query: query), query) {
                XCTAssertEqual(($0 as? DICOMwebHTTPError)?.status, 400)
            }
        }
    }

    func testAnObjectIsRetrievedAsAPart10File() async throws {
        let native = try await client.retrieveURI(mr([.dicom]))
        XCTAssertEqual(native.contentType, .dicom)
        XCTAssertEqual(native.data, try DcmSwiftWebServerTests.mrPart10())

        // Explicit VR Little Endian by default: the RLE frames are decompressed.
        let decompressed = try await client.retrieveURI(ct([.dicom]))
        XCTAssertEqual(try DICOMPart10Header.parse(decompressed.data, totalLength: UInt64(decompressed.data.count), name: "ct")
            .transferSyntaxUID, TransferSyntax.explicitVRLittleEndian)
        XCTAssertEqual(try decompressed.dataSet().string(forTag: "SOPInstanceUID"), DcmSwiftWebServerTests.ctInstance)

        // The stored Transfer Syntax when it is asked for.
        var stored = ct([.dicom])
        stored.transferSyntax = DICOMRLECodec.transferSyntaxUID
        let rle = try await client.retrieveURI(stored)
        XCTAssertEqual(rle.data, try DcmSwiftWebServerTests.ctPart10())
        stored.transferSyntax = "*"
        let asStored = try await client.retrieveURI(stored)
        XCTAssertEqual(asStored.data, try DcmSwiftWebServerTests.ctPart10())

        // One that cannot be produced falls back to Explicit VR Little Endian (PS3.18 9.1.2.2.2).
        stored.transferSyntax = "1.2.840.10008.1.2.4.50"
        let fallback = try await client.retrieveURI(stored)
        XCTAssertEqual(fallback.data, decompressed.data)

        // A multi-frame image has no default rendering: it comes as it is.
        let multiframe = try await client.retrieveURI(ct())
        XCTAssertEqual(multiframe.contentType, .dicom)
    }

    func testAnImageIsRendered() async throws {
        // image/jpeg is the default of a single-frame image.
        let jpeg = try await client.retrieveURI(mr())
        XCTAssertEqual(jpeg.contentType, .jpeg)
        XCTAssertTrue(jpeg.data.starts(with: [0xFF, 0xD8]))

        // The first acceptable media type of the list is used.
        var request = mr([DICOMwebMediaType(type: "image", subtype: "jp2"), .png])
        let png = try await client.retrieveURI(request)
        XCTAssertEqual(png.contentType, .png)
        XCTAssertEqual(pngSize(png.data), [2, 2])

        // rows and columns bound the image, its aspect ratio kept; one alone leaves the other free.
        request.rows = 8
        request.columns = 4
        request.windowCenter = 2048
        request.windowWidth = 4096
        let fitted = try await client.retrieveURI(request)
        XCTAssertEqual(pngSize(fitted.data), [4, 4])
        request.columns = nil
        let scaled = try await client.retrieveURI(request)
        XCTAssertEqual(pngSize(scaled.data), [8, 8])

        // The region is cut out of the image: here its right half.
        var region = mr([.png])
        region.region = .init(xMin: 0.5, yMin: 0, xMax: 1, yMax: 1)
        let half = try await client.retrieveURI(region)
        XCTAssertEqual(pngSize(half.data), [1, 2])

        // A frame of a multi-frame image.
        var frame = ct([.png])
        frame.frameNumber = 2
        let second = try await client.retrieveURI(frame)
        XCTAssertEqual(pngSize(second.data), [3, 2])
        var first = ct([.png])
        first.frameNumber = 1
        let other = try await client.retrieveURI(first)
        XCTAssertNotEqual(second.data, other.data)
    }

    func testRefusalsUseTheStatusOfTheirCause() async throws {
        var missing = mr([.dicom])
        missing.objectUID = "1.2.3.4"
        let notFound = await status(missing)
        XCTAssertEqual(notFound, 404)

        let unacceptable = await status(mr([DICOMwebMediaType(type: "video", subtype: "mpeg")]))
        XCTAssertEqual(unacceptable, 406)
        // A report is not asked for an image.
        var frame = ct([.png])
        frame.frameNumber = 3
        let noFrame = await status(frame)
        XCTAssertEqual(noFrame, 404)

        var anonymized = mr([.dicom])
        anonymized.otherParameters = [("anonymize", "yes")]
        let notImplemented = await status(anonymized)
        XCTAssertEqual(notImplemented, 501)
        var presented = mr()
        presented.otherParameters = [("presentationUID", "1.2.3")]
        let noPresentation = await status(presented)
        XCTAssertEqual(noPresentation, 501)

        var invalid = mr()
        invalid.rows = 0
        let badRequest = await status(invalid)
        XCTAssertEqual(badRequest, 400)
        do {
            _ = try await client.retrieveURI(invalid)
            XCTFail("expected 400")
        } catch let error as DICOMwebClientError {
            XCTAssertTrue(error.message.contains("rows must be an integer"), error.message)
        }
        var huge = mr([.png])
        huge.rows = DICOMwebURIRequest.maximumDimension
        huge.region = .init(xMin: 0, yMin: 0, xMax: 1, yMax: 0.5)
        let tooLarge = await status(huge)
        XCTAssertEqual(tooLarge, 400)
    }

    func testTheBasePathAnswersAndEachExchangeIsTraced() async throws {
        // The base path answers the URI Service too, beside its capabilities.
        let root = DICOMwebClient(baseURI: "http://127.0.0.1:\(port)/dicomweb")
        let object = try await root.retrieveURI(mr([.dicom]))
        XCTAssertEqual(object.data, try DcmSwiftWebServerTests.mrPart10())
        let wadl = try await root.capabilities()
        XCTAssertTrue(wadl.contains("<resource path=\"wado\"><method name=\"GET\" id=\"RetrieveURI\">"), wadl)
        // XMLDocument is not on iOS.
        let parser = XMLParser(data: Data(wadl.utf8))
        XCTAssertTrue(parser.parse(), parser.parserError.map(String.init(describing:)) ?? "not well formed")

        // A service whose URL has its own query keeps it.
        let withQuery = DICOMwebClient(baseURI: "http://127.0.0.1:\(port)/dicomweb/wado?site=1")
        let same = try await withQuery.retrieveURI(mr([.dicom]))
        XCTAssertEqual(same.data, object.data)

        _ = try await client.retrieveURI(mr([.dicom]))
        let targets = trace.records.compactMap { record -> String? in
            if case .request(_, let target, _) = record.event { return target }
            return nil
        }
        XCTAssertEqual(targets.count, 1)
        XCTAssertTrue(targets[0].hasPrefix("http://127.0.0.1:\(port)/dicomweb/wado?requestType=WADO&studyUID="), targets[0])
        XCTAssertTrue(trace.records.contains { if case .response(200, _, _) = $0.event { return true } else { return false } })
    }

    func testWithoutARetrieveServiceTheURIServiceIsNotImplemented() async throws {
        let server = DICOMwebOriginServer(configuration: .init(basePath: "/dicomweb"))
        let response = await server.respond(
            to: DICOMwebHTTPRequest(method: "GET", target: "/dicomweb/wado?" + mr().queryString, body: Data()),
            origin: "http://localhost")
        XCTAssertEqual(response.status, 501)
        let head = await DICOMwebOriginServer(configuration: .init(basePath: "/dicomweb")).respond(
            to: DICOMwebHTTPRequest(method: "POST", target: "/dicomweb/wado?" + mr().queryString, body: Data()),
            origin: "http://localhost")
        XCTAssertEqual(head.status, 404)
    }
}
