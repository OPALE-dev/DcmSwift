import Foundation
import NIOCore
import NIOHTTP1
import NIOPosix
import NIOSSL
import NIOWebSocket

/// An event report of a UPS-RS notification connection (PS3.18 8.10.4,
/// PS3.4 CC.2.4): the workitem, the kind of event and what it says.
public struct DICOMUPSEventReport: Sendable {
    /// Affected SOP Instance UID (0000,1000): the workitem.
    public let workitemUID: String
    /// Event Type ID (0000,1002): 1 state report, 2 cancel requested, 3 progress, 4 SCP status change, 5 assigned.
    public let eventType: UInt16
    /// The JSON as it came.
    public let json: Data

    /// The Event Information, with the command attributes the report carries.
    public func dataSet() throws -> DataSet {
        let parsed = try JSONSerialization.jsonObject(with: json)
        guard let object = (parsed as? [String: Any]) ?? (parsed as? [[String: Any]])?.first else {
            throw DICOMJSONError("an event report is not a DICOM JSON object")
        }
        return try DICOMJSON.dataSet(object)
    }
}

/// The notification connection of a subscriber of a UPS-RS origin server
/// (PS3.18 8.10.4, 11.10): a WebSocket (RFC 6455) opened at
/// `{base}/subscribers/{AE}`, which the server requires before it accepts
/// the subscriptions of that AE, and on which it sends their event reports.
@available(macOS 13, iOS 16, tvOS 16, watchOS 9, *)
public final class DICOMwebNotificationConnection: Sendable {
    public struct Failure: Error, CustomStringConvertible, Equatable {
        public let description: String
    }

    /// The event reports, until the connection closes; it ends with an
    /// error when the connection is lost rather than closed.
    public let events: AsyncThrowingStream<DICOMUPSEventReport, Error>
    /// The URL of the connection, ws or wss.
    public let url: String
    private let outgoing: AsyncStream<WebSocketFrame>.Continuation

    private enum Upgrade: Sendable {
        case websocket(NIOAsyncChannel<WebSocketFrame, WebSocketFrame>)
        case refused
    }

    private init(url: String, events: AsyncThrowingStream<DICOMUPSEventReport, Error>,
                 outgoing: AsyncStream<WebSocketFrame>.Continuation) {
        self.url = url
        self.events = events
        self.outgoing = outgoing
    }

    /// The WebSocket URL of an AE under a Base URI: http becomes ws, https wss.
    public static func url(baseURI: String, aeTitle: String) -> String? {
        var base = baseURI
        while base.hasSuffix("/") { base.removeLast() }
        guard var components = URLComponents(string: base), let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return nil }
        components.scheme = scheme == "https" ? "wss" : "ws"
        components.query = nil
        guard let url = components.string else { return nil }
        let ae = aeTitle.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? aeTitle
        return url + "/subscribers/" + ae
    }

    /// Opens the notification connection of `aeTitle`: the HTTP request
    /// upgraded to a WebSocket of the « dicom » subprotocol, with the header
    /// fields given (Authorization) and an Origin, as servers require.
    public static func open(baseURI: String, aeTitle: String, headers: [(name: String, value: String)] = [],
                            tls: DICOMTLSConfiguration? = nil, timeout: TimeAmount = .seconds(30),
                            group: EventLoopGroup = MultiThreadedEventLoopGroup.singleton) async throws -> DICOMwebNotificationConnection {
        guard let url = url(baseURI: baseURI, aeTitle: aeTitle), let components = URLComponents(string: url),
              let host = components.host else {
            throw Failure(description: "not an HTTP Base URI: \(baseURI)")
        }
        let secure = components.scheme == "wss"
        let port = components.port ?? (secure ? 443 : 80)
        let path = components.percentEncodedPath.isEmpty ? "/" : components.percentEncodedPath
        let sslContext = try secure ? NIOSSLContext(configuration: (tls ?? .client()).configuration) : nil

        var requestHeaders = HTTPHeaders()
        requestHeaders.add(name: "Host", value: components.port.map { "\(host):\($0)" } ?? host)
        requestHeaders.add(name: "Origin", value: (secure ? "https://" : "http://") + host + (components.port.map { ":\($0)" } ?? ""))
        requestHeaders.add(name: "Sec-WebSocket-Protocol", value: "dicom")
        requestHeaders.add(name: "Content-Length", value: "0")
        for header in headers { requestHeaders.add(name: header.name, value: header.value) }
        let head = HTTPRequestHead(version: .http1_1, method: .GET, uri: path, headers: requestHeaders)

        let negotiated: EventLoopFuture<Upgrade> = try await ClientBootstrap(group: group)
            .connectTimeout(timeout)
            .channelOption(ChannelOptions.tcpOption(.tcp_nodelay), value: 1)
            .connect(host: host, port: port) { channel in
                channel.eventLoop.makeCompletedFuture {
                    if let sslContext {
                        try channel.pipeline.syncOperations.addHandler(
                            try NIOSSLClientHandler(context: sslContext, serverHostname: host.first?.isNumber == true ? nil : host))
                    }
                    let upgrader = NIOTypedWebSocketClientUpgrader<Upgrade>(maxFrameSize: 16 << 20) { channel, _ in
                        channel.eventLoop.makeCompletedFuture {
                            .websocket(try NIOAsyncChannel<WebSocketFrame, WebSocketFrame>(wrappingChannelSynchronously: channel))
                        }
                    }
                    let configuration = NIOTypedHTTPClientUpgradeConfiguration<Upgrade>(
                        upgradeRequestHead: head, upgraders: [upgrader],
                        notUpgradingCompletionHandler: { channel in
                            channel.eventLoop.makeCompletedFuture {
                                channel.close(promise: nil)
                                return .refused
                            }
                        })
                    return try channel.pipeline.syncOperations.configureUpgradableHTTPClientPipeline(
                        configuration: .init(upgradeConfiguration: configuration))
                }
            }
        guard case .websocket(let channel) = try await negotiated.get() else {
            throw Failure(description: "the server did not open the notification connection of \(aeTitle)")
        }

        let (events, continuation) = AsyncThrowingStream<DICOMUPSEventReport, Error>.makeStream()
        let (frames, outgoing) = AsyncStream<WebSocketFrame>.makeStream()
        let task = Task {
            do {
                try await channel.executeThenClose { inbound, outbound in
                    try await withThrowingTaskGroup(of: Void.self) { group in
                        group.addTask {
                            for await frame in frames {
                                try await outbound.write(frame)
                                if frame.opcode == .connectionClose { return }
                            }
                        }
                        group.addTask {
                            var message = ByteBuffer()
                            for try await frame in inbound {
                                switch frame.opcode {
                                case .text, .continuation, .binary:
                                    var data = frame.unmaskedData
                                    message.writeBuffer(&data)
                                    guard frame.fin else { continue }
                                    let bytes = Data(message.readableBytesView)
                                    message.clear()
                                    if let report = try? report(bytes) { continuation.yield(report) }
                                case .ping:
                                    outgoing.yield(Self.frame(.pong, frame.unmaskedData))
                                case .connectionClose:
                                    outgoing.yield(Self.frame(.connectionClose, frame.unmaskedData))
                                    outgoing.finish()
                                    return
                                default:
                                    break
                                }
                            }
                            throw Failure(description: "the notification connection was lost")
                        }
                        // Whichever ends first ends the connection.
                        _ = try await group.next()
                        group.cancelAll()
                    }
                }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { @Sendable _ in
            var code = ByteBuffer()
            code.writeInteger(UInt16(1000))
            outgoing.yield(Self.frame(.connectionClose, code))
            outgoing.finish()
            Task { try? await Task.sleep(for: .seconds(2)); task.cancel() }
        }
        return DICOMwebNotificationConnection(url: url, events: events, outgoing: outgoing)
    }

    /// Closes the connection (1000, normal closure): the server then forgets it.
    public func close() {
        var code = ByteBuffer()
        code.writeInteger(UInt16(1000))
        outgoing.yield(Self.frame(.connectionClose, code))
        outgoing.finish()
    }

    /// A frame of the client: masked, as RFC 6455 5.3 requires.
    private static func frame(_ opcode: WebSocketOpcode, _ data: ByteBuffer) -> WebSocketFrame {
        WebSocketFrame(fin: true, opcode: opcode, maskKey: .random(), data: data)
    }

    /// An event report from the JSON of a message: an object, or an array of one.
    static func report(_ json: Data) throws -> DICOMUPSEventReport {
        let parsed = try JSONSerialization.jsonObject(with: json)
        guard let object = (parsed as? [String: Any]) ?? (parsed as? [[String: Any]])?.first else {
            throw Failure(description: "an event report is not a DICOM JSON object")
        }
        let uid = (object["00001000"] as? [String: Any]).flatMap { ($0["Value"] as? [Any])?.first as? String } ?? ""
        let type = (object["00001002"] as? [String: Any]).flatMap { ($0["Value"] as? [Any])?.first as? Int } ?? 0
        return DICOMUPSEventReport(workitemUID: uid, eventType: UInt16(clamping: type), json: json)
    }
}

extension DICOMwebClient {
    /// Opens the notification connection of a subscriber under the Base URI
    /// of this client, with its header fields and its TLS configuration.
    @available(macOS 13, iOS 16, tvOS 16, watchOS 9, *)
    public func openNotificationConnection(_ aeTitle: String) async throws -> DICOMwebNotificationConnection {
        try await DICOMwebNotificationConnection.open(baseURI: baseURI, aeTitle: aeTitle, headers: headers, tls: tls,
                                                      timeout: timeout)
    }
}
