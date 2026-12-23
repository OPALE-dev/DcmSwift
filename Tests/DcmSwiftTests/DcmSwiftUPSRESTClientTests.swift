import XCTest
@testable import DcmSwift

/// The UPS-RS calls of DICOMwebClient against DICOMwebServer over loopback HTTP (PS3.18 11).
final class DcmSwiftUPSRESTClientTests: XCTestCase {
    private var serverTask: Task<Void, Error>!
    private var client: DICOMwebClient!
    private var steps: DICOMUnifiedProcedureStepService!

    override func setUp() async throws {
        steps = DICOMUnifiedProcedureStepService()
        let server = try DICOMwebServer(
            origin: DICOMwebOriginServer(configuration: .init(basePath: "/dicomweb"), worklist: DICOMUPSRESTService(steps: steps)),
            network: .init(host: "127.0.0.1", port: 0))
        let (ports, continuation) = AsyncStream<Int>.makeStream()
        serverTask = Task { try await server.run { continuation.yield($0) } }
        var iterator = ports.makeAsyncIterator()
        let bound = await iterator.next()
        client = DICOMwebClient(baseURI: "http://127.0.0.1:\(try XCTUnwrap(bound))/dicomweb")
    }

    override func tearDown() async throws {
        serverTask.cancel()
        _ = try? await serverTask.value
    }

    private func value(_ vr: String, _ text: String) -> [String: Any] { ["vr": vr, "Value": [text]] }

    private func scheduled() throws -> DataSet {
        var object: [String: Any] = ["00741200": value("CS", "MEDIUM"), "00741204": value("LO", "Read"),
            "00404005": value("DT", "20261203120000+0100"), "00404041": value("CS", "READY"),
            "00741000": value("CS", "SCHEDULED"), "00100020": value("LO", "UPSRS-CLIENT")]
        for (tag, vr) in [("00081195", "UI"), ("00741202", "LO"), ("00400400", "LT"), ("00100010", "PN"),
                          ("00100021", "LO"), ("00100030", "DA"), ("00100040", "CS"), ("00380010", "LO"), ("00081080", "LO")] {
            object[tag] = ["vr": vr]
        }
        for tag in ["00741210", "00404025", "00404026", "00404027", "00404018", "00404021", "00100024", "00101002",
                    "00380014", "00081084", "0040A370", "00741002", "00741216"] { object[tag] = ["vr": "SQ"] }
        return try DICOMJSON.dataSet(object)
    }

    func testCreateSearchRetrieveUpdateAndChangeState() async throws {
        let uid = "2.25.202612031200"
        let location = try await client.createWorkitem(try scheduled(), uid: uid)
        XCTAssertEqual(location.map { $0.hasSuffix("/workitems/" + uid) }, true)
        // The same UID again: the server's error.
        do {
            try await client.createWorkitem(try scheduled(), uid: uid)
            XCTFail("a second creation is refused")
        } catch let error as DICOMwebClientError {
            XCTAssertEqual(error.status, 409)
        }

        var query = DICOMwebSearchQuery()
        query.match("PatientID", "UPSRS-CLIENT")
        let found = try await client.searchWorkitems(query: query)
        XCTAssertEqual(found.matches.map { $0.string(forTag: "SOPInstanceUID") }, [uid])
        let read = try await client.workitem(uid)
        XCTAssertEqual(read.string(forTag: "ProcedureStepState"), "SCHEDULED")

        let transaction = "2.25.7"
        try await client.changeWorkitemState(uid, to: "IN PROGRESS", transactionUID: transaction)
        let changes = DataSet()
        _ = changes.set(value: "INCOMPLETE", forTagName: "InputReadinessState")
        // Without its Transaction UID, a workitem IN PROGRESS is not changed.
        do {
            try await client.updateWorkitem(uid, changes: changes)
            XCTFail("an update without the Transaction UID is refused")
        } catch let error as DICOMwebClientError {
            XCTAssertEqual(error.status, 400)
        }
        try await client.updateWorkitem(uid, changes: changes, transactionUID: transaction)
        XCTAssertNil(changes.string(forTag: "TransactionUID"), "the data set given is not changed")
        let current = try await steps.get(uid)
        XCTAssertEqual(current.dataSet?.string(forTag: "ProcedureStepState"), "IN PROGRESS")
        XCTAssertEqual(current.dataSet?.string(forTag: "InputReadinessState"), "INCOMPLETE")

        try await client.requestWorkitemCancellation(uid, requester: "READER 1")
        // Canceled with its reason (PS3.4 CC.2.5.1.3).
        let reason = try DICOMJSON.dataSet(["00741002": ["vr": "SQ", "Value": [["0074100E": ["vr": "SQ", "Value": [[
            "00080100": value("SH", "110513"), "00080102": value("SH", "DCM"), "00080104": value("LO", "Discontinued for unspecified reason"),
        ]]]]]]])
        try await client.updateWorkitem(uid, changes: reason, transactionUID: transaction)
        try await client.changeWorkitemState(uid, to: "CANCELED", transactionUID: transaction)
        let canceled = try await client.workitem(uid)
        XCTAssertEqual(canceled.string(forTag: "ProcedureStepState"), "CANCELED")
    }

    func testSubscribeSuspendAndUnsubscribe() async throws {
        let uid = "2.25.202612031201"
        try await client.createWorkitem(try scheduled(), uid: uid)
        // A subscriber listens first: its notification connection (PS3.18 11.10).
        var listeners: [DICOMUPSEventHub.Connection] = []
        for ae in ["WATCHER", "EVERYONE", "FILTERED"] { listeners.append(await steps.eventHub.connect(ae: ae)) }
        try await client.subscribe("WATCHER", to: .workitem(uid), deletionLock: true)
        try await client.subscribe("EVERYONE", to: .global)
        var filter = DICOMwebSearchQuery()
        filter.match("PatientID", "UPSRS-CLIENT")
        try await client.subscribe("FILTERED", to: .filtered(filter))
        let subscribers = try await steps.index.documents(in: .unifiedProcedureStepSubscriptions, matching: DICOMQuery(identifier: [:]))
        XCTAssertEqual(Set(subscribers.compactMap { $0.metadata["ae"] }), ["WATCHER", "EVERYONE", "FILTERED"])
        try await client.suspendGlobalSubscription("EVERYONE")
        try await client.unsubscribe("WATCHER", from: .workitem(uid))
        let left = try await steps.index.documents(in: .unifiedProcedureStepSubscriptions, matching: DICOMQuery(identifier: [:]))
        XCTAssertFalse(left.contains { $0.metadata["ae"] == "WATCHER" && $0.metadata["uid"] == uid })
        for listener in listeners { await steps.eventHub.disconnect(listener.id) }
    }

    /// The notification connection over a real WebSocket (PS3.18 8.10.4, 11.10; RFC 6455): opened, it lets the
    /// AE subscribe; a change of state of the workitem arrives as an event report; closed, the server forgets it.
    @available(macOS 13, iOS 16, tvOS 16, watchOS 9, *)
    func testNotificationConnectionReceivesEvents() async throws {
        let uid = "2.25.202612031202"
        try await client.createWorkitem(try scheduled(), uid: uid)
        XCTAssertEqual(DICOMwebNotificationConnection.url(baseURI: "https://pacs.example/dicomweb/", aeTitle: "WS AE"),
                       "wss://pacs.example/dicomweb/subscribers/WS%20AE")
        // Not yet connected: the subscription is refused.
        do {
            try await client.subscribe("SOCKET", to: .workitem(uid))
            XCTFail("a subscriber with no notification connection is refused")
        } catch let error as DICOMwebClientError {
            XCTAssertEqual(error.status, 404)
        }

        let connection = try await client.openNotificationConnection("SOCKET")
        XCTAssertTrue(connection.url.hasPrefix("ws://127.0.0.1:"))
        var connected = false
        for _ in 0..<100 where !connected {
            connected = await steps.eventHub.isConnected("SOCKET")
            if !connected { try await Task.sleep(for: .milliseconds(20)) }
        }
        XCTAssertTrue(connected)
        try await client.subscribe("SOCKET", to: .workitem(uid))

        let received = Task { () -> [DICOMUPSEventReport] in
            var reports: [DICOMUPSEventReport] = []
            for try await report in connection.events {
                reports.append(report)
                if report.eventType == 1, (try? report.dataSet())?.string(forTag: "ProcedureStepState") == "IN PROGRESS" { break }
            }
            return reports
        }
        try await client.changeWorkitemState(uid, to: "IN PROGRESS", transactionUID: "2.25.8", requester: "READER 1")
        let timeout = Task { try await Task.sleep(for: .seconds(10)); received.cancel() }
        let reports = try await received.value
        timeout.cancel()
        let state = try XCTUnwrap(reports.last)
        XCTAssertEqual(state.workitemUID, uid)
        XCTAssertEqual(state.eventType, 1)
        XCTAssertEqual(try state.dataSet().string(forTag: "ProcedureStepState"), "IN PROGRESS")
        // The requester parameter becomes the Requesting AE of the report (PS3.18 Table 11.7.2.1-1).
        XCTAssertEqual(try state.dataSet().string(forTag: "RequestingAE"), "READER 1")

        connection.close()
        var gone = false
        for _ in 0..<150 where !gone {
            gone = await !steps.eventHub.isConnected("SOCKET")
            if !gone { try await Task.sleep(for: .milliseconds(20)) }
        }
        XCTAssertTrue(gone, "closed, the server forgets the connection")
    }
}
