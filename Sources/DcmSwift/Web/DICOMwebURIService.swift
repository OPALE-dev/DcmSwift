import Foundation

/// A request of the URI Service (WADO-URI, PS3.18 9): one object, named by
/// the Query Parameters of a GET on the service's URL.
public struct DICOMwebURIRequest: Equatable, Sendable {
    /// A region of the image, in fractions of its width and height from the
    /// top left corner (PS3.18 9.1.2.2.4 "region").
    public struct Region: Equatable, Sendable {
        public var xMin: Double
        public var yMin: Double
        public var xMax: Double
        public var yMax: Double

        /// - Parameters:
        ///   - xMin: The left edge, from 0 to 1.
        ///   - yMin: The top edge, from 0 to 1.
        ///   - xMax: The right edge, from 0 to 1, greater than `xMin`.
        ///   - yMax: The bottom edge, from 0 to 1, greater than `yMin`.
        public init(xMin: Double, yMin: Double, xMax: Double, yMax: Double) {
            self.xMin = xMin
            self.yMin = yMin
            self.xMax = xMax
            self.yMax = yMax
        }
    }

    /// Study Instance UID (`studyUID`).
    public var studyUID: String
    /// Series Instance UID (`seriesUID`).
    public var seriesUID: String
    /// SOP Instance UID (`objectUID`).
    public var objectUID: String
    /// The media types accepted, in order of preference (`contentType`);
    /// empty for the default of the object: image/jpeg for an image,
    /// text/html for a Structured Report, application/dicom otherwise.
    public var contentType: [DICOMwebMediaType]
    /// The Transfer Syntax of an application/dicom response
    /// (`transferSyntax`); nil for Explicit VR Little Endian.
    public var transferSyntax: String?
    /// The frame rendered, one-based (`frameNumber`).
    public var frameNumber: Int?
    /// The most rows and columns of a rendered image; its aspect ratio is kept.
    public var rows: Int?
    public var columns: Int?
    /// The region rendered (`region`).
    public var region: Region?
    /// The window of a rendered grayscale image; both are given, or neither.
    public var windowCenter: Double?
    public var windowWidth: Double?
    /// 1 to 100, for image/jpeg (`imageQuality`).
    public var imageQuality: Int?
    /// Query Parameters this implementation does not act upon, such as
    /// `anonymize`, `annotation`, `presentationUID`, or `charset`.
    public var otherParameters: [(name: String, value: String)] = []

    /// - Parameters:
    ///   - studyUID: The Study Instance UID of the object.
    ///   - seriesUID: The Series Instance UID of the object.
    ///   - objectUID: The SOP Instance UID of the object.
    ///   - contentType: The media types accepted, in order of preference.
    ///   - transferSyntax: The Transfer Syntax of an application/dicom response.
    ///   - frameNumber: The frame rendered, one-based.
    ///   - rows: The most rows of a rendered image.
    ///   - columns: The most columns of a rendered image.
    ///   - region: The region rendered.
    ///   - windowCenter: The center of the window of a rendered image.
    ///   - windowWidth: The width of the window of a rendered image.
    ///   - imageQuality: The quality of a JPEG image, from 1 to 100.
    public init(studyUID: String, seriesUID: String, objectUID: String, contentType: [DICOMwebMediaType] = [],
                transferSyntax: String? = nil, frameNumber: Int? = nil, rows: Int? = nil, columns: Int? = nil,
                region: Region? = nil, windowCenter: Double? = nil, windowWidth: Double? = nil, imageQuality: Int? = nil) {
        self.studyUID = studyUID
        self.seriesUID = seriesUID
        self.objectUID = objectUID
        self.contentType = contentType
        self.transferSyntax = transferSyntax
        self.frameNumber = frameNumber
        self.rows = rows
        self.columns = columns
        self.region = region
        self.windowCenter = windowCenter
        self.windowWidth = windowWidth
        self.imageQuality = imageQuality
    }

    public static func == (lhs: DICOMwebURIRequest, rhs: DICOMwebURIRequest) -> Bool { lhs.queryString == rhs.queryString }

    /// The largest `rows` or `columns` accepted.
    public static let maximumDimension = 16384

    /// The query component of the request, without "?", starting with
    /// `requestType=WADO` (PS3.18 9.1.2.1).
    public var queryString: String {
        func number(_ value: Double) -> String { value == value.rounded() ? String(Int(value)) : String(value) }
        var items: [(String, String)] = [("requestType", "WADO"), ("studyUID", studyUID), ("seriesUID", seriesUID),
                                         ("objectUID", objectUID)]
        if !contentType.isEmpty { items.append(("contentType", contentType.map(\.description).joined(separator: ","))) }
        if let transferSyntax { items.append(("transferSyntax", transferSyntax)) }
        if let frameNumber { items.append(("frameNumber", String(frameNumber))) }
        if let rows { items.append(("rows", String(rows))) }
        if let columns { items.append(("columns", String(columns))) }
        if let region { items.append(("region", [region.xMin, region.yMin, region.xMax, region.yMax].map(number).joined(separator: ","))) }
        if let windowCenter { items.append(("windowCenter", number(windowCenter))) }
        if let windowWidth { items.append(("windowWidth", number(windowWidth))) }
        if let imageQuality { items.append(("imageQuality", String(imageQuality))) }
        items += otherParameters.map { ($0.name, $0.value) }
        return items.map { "\($0.0)=\(DICOMwebSearchQuery.encode($0.1))" }.joined(separator: "&")
    }

    /// Parses the query component of a request; a missing or invalid
    /// parameter throws ``DICOMwebHTTPError`` with status 400.
    ///
    /// - Parameter query: The query component, without "?".
    public init(query: String) throws {
        var values: [String: String] = [:]
        var others: [(name: String, value: String)] = []
        let known: Set<String> = ["requestType", "studyUID", "seriesUID", "objectUID", "contentType", "transferSyntax",
                                  "frameNumber", "rows", "columns", "region", "windowCenter", "windowWidth", "imageQuality"]
        for parameter in query.split(separator: "&") {
            let pair = parameter.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let name = String(pair[0]).removingPercentEncoding ?? String(pair[0])
            let value = pair.count > 1 ? (String(pair[1]).replacingOccurrences(of: "+", with: "%20").removingPercentEncoding ?? "") : ""
            if known.contains(name) {
                guard values[name] == nil else { throw DICOMwebHTTPError(400, "\(name) is given more than once") }
                values[name] = value
            } else {
                others.append((name, value))
            }
        }
        guard values["requestType"] == "WADO" else { throw DICOMwebHTTPError(400, "requestType must be WADO") }
        func uid(_ name: String) throws -> String {
            guard let value = values[name], DICOMUniqueIdentifier.isValid(value) else {
                throw DICOMwebHTTPError(400, "\(name) must be a UID")
            }
            return value
        }
        func integer(_ name: String, _ range: ClosedRange<Int>) throws -> Int? {
            guard let text = values[name] else { return nil }
            guard let value = Int(text), range.contains(value) else {
                throw DICOMwebHTTPError(400, "\(name) must be an integer from \(range.lowerBound) to \(range.upperBound)")
            }
            return value
        }
        func decimal(_ name: String) throws -> Double? {
            guard let text = values[name] else { return nil }
            guard let value = Double(text), value.isFinite else { throw DICOMwebHTTPError(400, "\(name) must be a number") }
            return value
        }
        self.init(studyUID: try uid("studyUID"), seriesUID: try uid("seriesUID"), objectUID: try uid("objectUID"))
        if let list = values["contentType"] {
            contentType = try DICOMwebMediaType.split(list, on: ",").map {
                let text = $0.trimmingCharacters(in: .whitespaces)
                guard let type = DICOMwebMediaType(text) else { throw DICOMwebHTTPError(400, "contentType holds an invalid media type: \(text)") }
                return type
            }
        }
        if let syntax = values["transferSyntax"] {
            guard syntax == "*" || DICOMUniqueIdentifier.isValid(syntax) else {
                throw DICOMwebHTTPError(400, "transferSyntax must be a UID")
            }
            transferSyntax = syntax
        }
        frameNumber = try integer("frameNumber", 1...Int(Int32.max))
        rows = try integer("rows", 1...Self.maximumDimension)
        columns = try integer("columns", 1...Self.maximumDimension)
        imageQuality = try integer("imageQuality", 1...100)
        windowCenter = try decimal("windowCenter")
        windowWidth = try decimal("windowWidth")
        guard (windowCenter == nil) == (windowWidth == nil) else {
            throw DICOMwebHTTPError(400, "windowCenter and windowWidth are given together")
        }
        if let windowWidth, windowWidth < 1 { throw DICOMwebHTTPError(400, "windowWidth must be at least 1") }
        if let text = values["region"] {
            let numbers = text.split(separator: ",", omittingEmptySubsequences: false).map { Double($0) }
            guard numbers.count == 4, let xMin = numbers[0], let yMin = numbers[1], let xMax = numbers[2], let yMax = numbers[3],
                  xMin >= 0, yMin >= 0, xMax <= 1, yMax <= 1, xMin < xMax, yMin < yMax else {
                throw DICOMwebHTTPError(400, "region must be xmin,ymin,xmax,ymax between 0 and 1")
            }
            region = Region(xMin: xMin, yMin: yMin, xMax: xMax, yMax: yMax)
        }
        otherParameters = others
    }
}

/// The response of the URI Service: one representation of the object.
public struct DICOMwebURIResponse: Sendable {
    /// The media type of the payload, when the origin server gave one.
    public let contentType: DICOMwebMediaType?
    /// The payload: a Part 10 file, an image, or a document.
    public let data: Data

    /// The data set of an application/dicom response.
    public func dataSet() throws -> DataSet {
        let header = try DICOMPart10Header.parse(data, totalLength: UInt64(data.count), name: "an object")
        return try DICOMDataSetCoding.decode(data.dropFirst(Int(header.dataSetOffset)), transferSyntax: header.transferSyntaxUID)
    }
}

extension DICOMwebOriginServer {
    /// The path of the URI Service below the base path; the base path
    /// itself answers too.
    public static let uriServicePath = "wado"

    /// Whether a request is one of the URI Service: a GET or HEAD on the
    /// base path or on `wado` below it, with a `requestType` parameter on
    /// the former.
    func isURIRequest(_ request: DICOMwebHTTPRequest, relative: [String]) -> Bool {
        guard request.method == "GET" || request.method == "HEAD" else { return false }
        if relative == [Self.uriServicePath] { return true }
        return relative.isEmpty && request.query.split(separator: "&").contains { $0.hasPrefix("requestType=") }
    }

    /// The URI Service (WADO-URI, PS3.18 9): the object as a Part 10 file,
    /// a rendered image (image/jpeg, image/png), or, for a Structured
    /// Report, text/html or text/plain.
    func uriResponse(_ request: DICOMwebHTTPRequest, _ context: DICOMwebRequestContext) async throws -> DICOMwebHTTPResponse {
        guard let retrieve else { throw DICOMwebHTTPError(501, "Retrieve is not supported") }
        let parameters = try DICOMwebURIRequest(query: request.query)
        // What changes the object or its image and cannot be done is refused, not ignored.
        for other in parameters.otherParameters {
            switch other.name {
            case "anonymize" where other.value == "yes":
                throw DICOMwebHTTPError(501, "anonymize is not supported")
            case "presentationUID", "presentationSeriesUID":
                throw DICOMwebHTTPError(501, "Presentation States are not applied")
            default: break
            }
        }
        let items = try await retrieve.instances(study: parameters.studyUID, series: parameters.seriesUID,
                                                 instance: parameters.objectUID, context: context)
        guard let item = items.first else { throw DICOMwebHTTPError(404, "The object does not exist") }

        let dataSet = try DICOMwebTranscoding.dataSet(item)
        let report = dataSet.sequence(forTagName: "ContentSequence") != nil ? SRDocument(withDataset: dataSet) : nil
        var description: DICOMPixelDescription?
        do { description = try DICOMPixelDescription(dataset: dataSet) } catch let error as DICOMPixelDataError {
            if parameters.contentType.contains(where: { $0.type == "image" }), let refusal = Self.refusal(error) { throw refusal }
        }
        var supported: [DICOMwebMediaType] = [.dicom]
        if report != nil { supported = [.html, .plainText] + supported }
        if description != nil { supported = [.jpeg, .png] + supported }
        // The default depends on the object (PS3.18 9.1.2.3); a multi-frame
        // image has no default rendering here, and is returned as it is
        // unless a frame is named.
        var selected = supported[0]
        if parameters.contentType.isEmpty {
            if let description, description.numberOfFrames > 1, parameters.frameNumber == nil { selected = .dicom }
        } else {
            guard let match = parameters.contentType.lazy.compactMap({ asked in
                supported.first { $0.type == asked.type && $0.subtype == asked.subtype }
            }).first else {
                throw DICOMwebHTTPError(406, "Acceptable media types: " + supported.map(\.description).joined(separator: ", "))
            }
            selected = match
        }
        var headers = DICOMwebMultipart.Headers()
        let head = request.method == "HEAD"

        if selected == .dicom {
            let available = DICOMwebTranscoding.availableTransferSyntaxes(of: item)
            // The Transfer Syntax asked for when it can be produced, Explicit
            // VR Little Endian otherwise (PS3.18 9.1.2.2.2), and the stored
            // one for data that cannot be decompressed without loss.
            var syntax = available.first { $0 == TransferSyntax.explicitVRLittleEndian } ?? available.first ?? item.transferSyntaxUID
            if let asked = parameters.transferSyntax {
                if asked == "*", let stored = available.first { syntax = stored }
                if available.contains(asked) { syntax = asked }
            }
            let payload = try DICOMwebTranscoding.payload(item, in: syntax)
            let meta = DICOMPart10Header.encodeMetaInformation(
                sopClassUID: item.sopClassUID, sopInstanceUID: item.sopInstanceUID, transferSyntaxUID: syntax, sourceAETitle: nil)
            headers["Content-Type"] = DICOMwebMediaType.dicom.description
            return DICOMwebHTTPResponse(status: 200, headers: headers, body: head ? .empty
                : .stream(DICOMwebPayloadBody([(nil, meta, payload)], trailer: Data()).stream(), length: meta.count + payload.length))
        }
        if selected == .html || selected == .plainText, let report {
            headers["Content-Type"] = selected.with("charset", "utf-8").description
            let text = selected == .html ? report.html : report.description
            return DICOMwebHTTPResponse(status: 200, headers: headers, body: .data(head ? Data() : Data(text.utf8)))
        }

        guard let description else { throw DICOMwebHTTPError(406, "The object holds no image") }
        if description.isEncapsulated, DICOMCodecRegistry.decoder(for: item.transferSyntaxUID) == nil {
            throw Self.refusal(.encapsulatedPixelData(transferSyntax: item.transferSyntaxUID))!
        }
        let frame = parameters.frameNumber ?? 1
        guard frame <= description.numberOfFrames else { throw DICOMwebHTTPError(404, "Frame \(frame) does not exist") }
        headers["Content-Type"] = selected.description
        guard !head else { return DICOMwebHTTPResponse(status: 200, headers: headers, body: .data(Data())) }
        do {
            let renderer = try DICOMImageRenderer(dataset: dataSet)
            var options = DICOMRenderingOptions()
            if let center = parameters.windowCenter, let width = parameters.windowWidth {
                options.voi = .window(DICOMWindow(center: center, width: width, function: .linear))
            }
            var image = try renderer.render(frame: frame - 1, options: options)
            if parameters.rows != nil || parameters.columns != nil || parameters.region != nil {
                let width = Double(image.width), height = Double(image.height)
                let region = parameters.region ?? .init(xMin: 0, yMin: 0, xMax: 1, yMax: 1)
                let sourceWidth = max(1, (region.xMax - region.xMin) * width), sourceHeight = max(1, (region.yMax - region.yMin) * height)
                // Without rows or columns, the region keeps its size.
                let unbounded = parameters.rows == nil && parameters.columns == nil
                let viewport = DICOMwebRenderingParameters.Viewport(
                    width: parameters.columns ?? (unbounded ? Int(sourceWidth.rounded()) : Int(Int32.max)),
                    height: parameters.rows ?? (unbounded ? Int(sourceHeight.rounded()) : Int(Int32.max)),
                    sourceX: region.xMin * width, sourceY: region.yMin * height, sourceWidth: sourceWidth, sourceHeight: sourceHeight)
                // One of rows and columns alone could scale the other beyond the limit.
                let scale = min(Double(viewport.width) / sourceWidth, Double(viewport.height) / sourceHeight)
                guard max(sourceWidth, sourceHeight) * scale <= Double(DICOMwebURIRequest.maximumDimension) else {
                    throw DICOMwebHTTPError(400, "The image asked for exceeds \(DICOMwebURIRequest.maximumDimension) rows or columns")
                }
                image = DICOMwebRenderingParameters.apply(viewport, to: image)
            }
            let body = selected == .png ? try image.pngData() : try image.jpegData(quality: parameters.imageQuality ?? 90)
            return DICOMwebHTTPResponse(status: 200, headers: headers, body: .data(body))
        } catch let error as DICOMPixelDataError {
            throw Self.refusal(error) ?? error
        }
    }
}

extension DICOMwebClient {
    /// Retrieves an object from a URI Service (WADO-URI, PS3.18 9). The
    /// Base URI of the client is the URL of the service, such as
    /// `http://pacs.example.org/wado`; the parameters of `request` are
    /// added to its query component.
    ///
    /// - Parameter request: The object and the representation asked for.
    /// - Returns: The payload and its media type.
    /// - Throws: ``DICOMwebClientError`` with the status the origin server answered.
    public func retrieveURI(_ request: DICOMwebURIRequest) async throws -> DICOMwebURIResponse {
        let accept = request.contentType.isEmpty ? "*/*" : request.contentType.map(\.description).joined(separator: ", ")
        let response = try await get((baseURI.contains("?") ? "&" : "?") + request.queryString, accept: accept)
        let body = try await Self.collect(response.body)
        try Self.check(response, body)
        return DICOMwebURIResponse(contentType: response.headers["Content-Type"].first.flatMap(DICOMwebMediaType.init), data: body)
    }
}
