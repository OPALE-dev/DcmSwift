import Foundation
import Logging
import NIOConcurrencyHelpers

/// Observes the duration and outcome of each DIMSE operation. Default is no-op.
/// Implementations must be `Sendable` and must not block the event loop.
public protocol DIMSETiming: Sendable {
    /// - Parameters:
    ///   - operation: one of `c-echo`, `c-store`, `c-find`, `c-move`, `c-get`, `n-action`, `n-event-report`, `n-create`, `n-set`, `n-get`, `n-delete`.
    ///   - outcome: `success`, `refused`, or `failed`.
    ///   - seconds: monotonic duration from request arrival to final response.
    func record(operation: String, outcome: String, seconds: Double)
}

public struct NoopDIMSETiming: DIMSETiming {
    public init() {}
    public func record(operation: String, outcome: String, seconds: Double) {}
}

extension DICOMCommand.Field {
    /// Stable, closed label for metrics. Unknown fields map to `"unknown"`.
    var metricLabel: String {
        switch self {
        case .cEchoRequest, .cEchoResponse: return "c-echo"
        case .cStoreRequest, .cStoreResponse: return "c-store"
        case .cFindRequest, .cFindResponse: return "c-find"
        case .cMoveRequest, .cMoveResponse: return "c-move"
        case .cGetRequest, .cGetResponse: return "c-get"
        case .nActionRequest, .nActionResponse: return "n-action"
        case .nEventReportRequest, .nEventReportResponse: return "n-event-report"
        case .nCreateRequest, .nCreateResponse: return "n-create"
        case .nSetRequest, .nSetResponse: return "n-set"
        case .nGetRequest, .nGetResponse: return "n-get"
        case .nDeleteRequest, .nDeleteResponse: return "n-delete"
        default: return "unknown"
        }
    }
}

extension DICOMStatus {
    /// Closed outcome label for metrics. Pending is never final.
    /// Warning and cancel count as success/refused respectively.
    var metricOutcome: String {
        switch category {
        case .success, .warning: return "success"
        case .cancel: return "refused"
        case .pending, .failure: return "failed"
        }
    }
}

/// Performs the requests a peer sends on an association: C-ECHO, C-STORE,
/// C-FIND, C-MOVE, C-GET, and DIMSE-N, through the configured services. A
/// service error becomes a failure status; it never ends the association.
struct DICOMRequestDispatcher: Sendable {
    var verification = true
    var storage: DICOMStorageService?
    var query: DICOMQueryService?
    /// Answers C-FIND on the Modality Worklist Information Model.
    var worklist: DICOMQueryService?
    /// Answers C-FIND on the UPS Query SOP Class.
    var upsQuery: DICOMQueryService?
    var relevantPatientInformation: DICOMQueryService?
    var retrieve: DICOMRetrieveService?
    /// DIMSE-N services, by abstract syntax.
    var normalized: [String: DICOMNormalizedService] = [:]
    var storageCommitment: DICOMStorageCommitmentService?
    var commitmentReceiver: DICOMStorageCommitmentReceiver?
    /// Keeps the Storage Commitment results that cannot be delivered.
    var commitmentOutbox: DICOMStorageCommitmentOutbox?
    /// Opens associations to C-MOVE destinations and Storage Commitment
    /// SCUs.
    var outgoingClient: DICOMClient?
    /// Observes duration and outcome of each DIMSE operation. Default is no-op.
    var timing: DIMSETiming = NoopDIMSETiming()

    func perform(_ request: DICOMMessage, on association: DICOMAssociation) async {
        let started = DispatchTime.now().uptimeNanoseconds
        let operation = request.command.field.metricLabel
        let context = association.negotiated.presentationContexts[request.presentationContextID]
        association.runtime.logger.debug("DIMSE service started", metadata: ["event": "service.started",
            "dimse_command": .string(String(describing: request.command.field)),
            "message_id": .string(String(request.command.messageID ?? 0)),
            "context_id": .string(String(request.presentationContextID)),
            "sop_class": .string(context?.abstractSyntax ?? ""), "transfer_syntax": .string(context?.transferSyntax ?? "")])
        var finalOutcome = "failed"
        await handle(request, on: association, finalOutcome: &finalOutcome)
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds &- started) / 1e9
        association.runtime.logger.debug("DIMSE service handler finished", metadata: ["event": "service.finished",
            "dimse_command": .string(String(describing: request.command.field)),
            "message_id": .string(String(request.command.messageID ?? 0)),
            "context_id": .string(String(request.presentationContextID)),
            "duration_ms": .string(String(Int(elapsed * 1000)))])
        timing.record(operation: operation, outcome: finalOutcome, seconds: elapsed)
        await association.runtime.finishedPerforming(request.command.messageID ?? 0)
    }

    private func handle(_ request: DICOMMessage, on association: DICOMAssociation, finalOutcome: inout String) async {
        let runtime = association.runtime
        let command = request.command
        let id = command.messageID ?? 0
        guard let context = association.negotiated.presentationContexts[request.presentationContextID] else { return }
        // Requests come from the side allowed to be SCU on this context,
        // notifications from the SCP. A requestor that sends a notification
        // without having negotiated the SCP role is tolerated.
        let allowed: Bool
        if command.field == .nEventReportRequest {
            allowed = runtime.role == .acceptor || context.requestorIsSCU
        } else {
            allowed = runtime.role == .acceptor ? context.requestorIsSCU : context.requestorIsSCP
        }
        let serviceContext = DICOMServiceContext(
            callingAETitle: association.negotiated.callingAETitle, calledAETitle: association.negotiated.calledAETitle,
            remoteAddress: association.remoteAddress, userIdentity: association.negotiated.userIdentity,
            presentationContext: context, peerCertificate: runtime.peerCertificate,
            moveDestination: command.moveDestination,
            commonExtendedNegotiation: association.negotiated.commonExtendedNegotiations.first { $0.sopClassUID == context.abstractSyntax },
            queryRetrieveOptions: association.negotiated.queryRetrieveOptions(for: context.abstractSyntax), cancelled: { await runtime.isCancelled(id) })

        func respond(_ status: DICOMStatus, comment: String? = nil, dataSet: DICOMDataSetPayload? = nil,
                     progress: DICOMRetrieveProgress? = nil) async {
            if !status.isPending { finalOutcome = status.metricOutcome }
            var response = DICOMCommand(field: command.field.response, hasDataSet: dataSet != nil)
            response.messageIDBeingRespondedTo = id
            response.affectedSOPClassUID = command.affectedSOPClassUID ?? command.requestedSOPClassUID
            response.affectedSOPInstanceUID = command.affectedSOPInstanceUID
            response.status = status.code
            response.errorComment = comment.map { String($0.prefix(64)) }
            if let progress {
                if status.isPending { response.remainingSuboperations = UInt16(clamping: progress.remaining) }
                response.completedSuboperations = UInt16(clamping: progress.completed)
                response.failedSuboperations = UInt16(clamping: progress.failed)
                response.warningSuboperations = UInt16(clamping: progress.warning)
            }
            do {
                try await runtime.send(DICOMMessage(
                    presentationContextID: request.presentationContextID, command: response, dataSet: dataSet))
            } catch {
                runtime.logger.debug("cannot answer \(command.field): \(error)")
            }
        }
        func comment(_ error: Error) -> String { "\(error)" }

        guard allowed else {
            await respond(.unrecognizedOperation, comment: "role not negotiated for this SOP class")
            return
        }

        switch command.field {
        case .cEchoRequest where verification:
            await respond(.success)

        case .cStoreRequest:
            guard let storage, let payload = request.dataSet, let sopClass = command.affectedSOPClassUID,
                  let sopInstance = command.affectedSOPInstanceUID else {
                await respond(storage == nil ? .sopClassNotSupported : .storageCannotUnderstand)
                return
            }
            let instance = DICOMReceivedInstance(
                sopClassUID: sopClass, sopInstanceUID: sopInstance, transferSyntaxUID: context.transferSyntax,
                payload: payload, moveOriginatorAETitle: command.moveOriginatorAETitle,
                moveOriginatorMessageID: command.moveOriginatorMessageID,
                sourceAETitle: runtime.role == .acceptor
                    ? association.negotiated.callingAETitle : association.negotiated.calledAETitle)
            do {
                await respond(try await storage.store(instance, context: serviceContext))
            } catch {
                runtime.logger.warning("storing \(sopInstance) failed: \(error)")
                await respond(.storageCannotUnderstand, comment: comment(error))
            }

        case .cFindRequest:
            let query = context.abstractSyntax == DICOMSOPClass.modalityWorklistFind ? worklist
                : [DICOMSOPClass.upsQuery, DICOMSOPClass.upsPull, DICOMSOPClass.upsWatch]
                    .contains(context.abstractSyntax) ? upsQuery
                : DICOMRelevantPatientInformationService.models.contains(context.abstractSyntax) ? relevantPatientInformation : self.query
            guard let query, let payload = request.dataSet else {
                await respond(query == nil ? .sopClassNotSupported : .identifierDoesNotMatchSOPClass)
                return
            }
            do {
                let identifier = try DICOMDataSetCoding.decode(payload.data(), transferSyntax: context.transferSyntax)
                let matches = try await query.find(
                    identifier, informationModel: context.abstractSyntax, context: serviceContext)
                for try await match in matches {
                    if await serviceContext.isCancelled {
                        await respond(.cancel)
                        return
                    }
                    let encoded = try DICOMDataSetCoding.encode(match, transferSyntax: context.transferSyntax)
                    await respond(.pending, dataSet: DICOMDataSetPayload(data: encoded))
                }
                await respond(await serviceContext.isCancelled ? .cancel : .success)
            } catch let error as DICOMServiceError {
                await respond(error.status, comment: error.comment)
            } catch {
                runtime.logger.warning("C-FIND failed: \(error)")
                await respond(.unableToProcess, comment: comment(error))
            }

        case .cMoveRequest, .cGetRequest:
            guard let retrieve, let payload = request.dataSet else {
                await respond(retrieve == nil ? .sopClassNotSupported : .identifierDoesNotMatchSOPClass)
                return
            }
            do {
                let identifier = try DICOMDataSetCoding.decode(payload.data(), transferSyntax: context.transferSyntax)
                let retrieval = try await retrieve.retrieveItems(
                    identifier, informationModel: context.abstractSyntax, context: serviceContext)
                let state = SubOperations(count: retrieval.count)
                let cursor = RetrievalCursor(retrieval.items)
                if command.field == .cMoveRequest {
                    guard let destinationTitle = command.moveDestination,
                          let destination = await retrieve.destination(for: destinationTitle),
                          let outgoingClient else {
                        await respond(.moveDestinationUnknown)
                        return
                    }
                    let originator = (association.negotiated.callingAETitle, id)
                    /// The presentation contexts an instance needs, and the keys that count them.
                    func negotiation(_ item: DICOMRetrieveItem) async throws -> (offers: [DICOMRetrieveItem], keys: Set<String>) {
                        let syntaxes = try await retrieve.transferSyntaxes(for: item, context: serviceContext)
                        // Expand only negotiation metadata, never duplicate sub-operations.
                        let representations = (syntaxes.isEmpty ? [item.transferSyntaxUID] : syntaxes).map {
                            DICOMRetrieveItem(sopClassUID: item.sopClassUID, sopInstanceUID: item.sopInstanceUID,
                                transferSyntaxUID: $0, payload: .init(data: Data()))
                        }
                        var needed: Set<String> = [item.sopClassUID + " *"]
                        for rep in representations where !DICOMAssociation.isUncompressed(rep.transferSyntaxUID) {
                            needed.insert(item.sopClassUID + " " + rep.transferSyntaxUID)
                        }
                        guard needed.count <= 128 else { throw DICOMServiceError(status: .retrieveOutOfResourcesForSuboperations) }
                        return (representations, needed)
                    }
                    // The first instances, read ahead, choose the presentation contexts of
                    // a first association; the next ones go over it as they are read when
                    // it has their contexts, else wait for the associations that follow,
                    // at most 128 presentation contexts each.
                    var deferred: [DICOMRetrieveItem] = []
                    var first: [DICOMRetrieveItem] = [], offers: [DICOMRetrieveItem] = [], keys: Set<String> = []
                    while first.count < Self.moveLookahead, let item = await cursor.next(state) {
                        do {
                            let needs = try await negotiation(item)
                            if keys.union(needs.keys).count > 128 {
                                deferred.append(item)
                            } else {
                                first.append(item); offers += needs.offers; keys.formUnion(needs.keys)
                            }
                        } catch {
                            state.fail([item])
                        }
                    }
                    if !first.isEmpty {
                        do {
                            try await outgoingClient.withAssociation(
                                to: destination, presentationContexts: DICOMPresentationContextProposal.proposals(for: offers)
                            ) { outgoing in
                                for item in first {
                                    guard await subOperation(item, through: outgoing, moveOriginator: originator, state: state,
                                                             respond: respond, context: serviceContext) else { return }
                                }
                                while let item = await cursor.next(state) {
                                    guard let needs = try? await negotiation(item) else { state.fail([item]); continue }
                                    guard needs.keys.isSubset(of: keys) else { deferred.append(item); continue }
                                    guard await subOperation(item, through: outgoing, moveOriginator: originator, state: state,
                                                             respond: respond, context: serviceContext) else { return }
                                }
                            }
                        } catch {
                            runtime.logger.warning("C-MOVE to \(destinationTitle) failed: \(error)")
                            state.fail(first)
                            while let item = await cursor.next(state) { state.fail([item]) }
                        }
                    }
                    var plans: [(items: [DICOMRetrieveItem], offers: [DICOMRetrieveItem])] = []
                    var batch: [DICOMRetrieveItem] = []
                    offers = []; keys = []
                    for item in deferred where !state.cancelled {
                        guard let needs = try? await negotiation(item) else { state.fail([item]); continue }
                        if keys.union(needs.keys).count > 128 && !batch.isEmpty {
                            plans.append((batch, offers)); batch = []; offers = []; keys = []
                        }
                        batch.append(item); offers += needs.offers; keys.formUnion(needs.keys)
                    }
                    if !batch.isEmpty { plans.append((batch, offers)) }
                    for plan in plans {
                        let batch = plan.items
                        if state.cancelled { break }
                        do {
                            try await outgoingClient.withAssociation(
                                to: destination, presentationContexts: DICOMPresentationContextProposal.proposals(for: plan.offers)
                            ) { outgoing in
                                for item in batch {
                                    guard await subOperation(item, through: outgoing, moveOriginator: originator, state: state,
                                                             respond: respond, context: serviceContext) else { return }
                                }
                            }
                        } catch {
                            runtime.logger.warning("C-MOVE to \(destinationTitle) failed: \(error)")
                            state.fail(batch)
                        }
                    }
                } else {
                    while let item = await cursor.next(state) {
                        guard await subOperation(item, through: association, moveOriginator: nil, state: state,
                                                 respond: respond, context: serviceContext) else { break }
                    }
                }
                if let error = cursor.error { runtime.logger.warning("\(command.field) stopped reading its instances: \(error)") }
                state.settle()
                await finish(state, respond: respond, context: serviceContext)
            } catch let error as DICOMServiceError {
                await respond(error.status, comment: error.comment)
            } catch {
                runtime.logger.warning("\(command.field) failed: \(error)")
                await respond(.unableToProcess, comment: comment(error))
            }

        case _ where DICOMNormalizedOperation(command) != nil:
            await performNormalized(request, on: association, context: serviceContext, finalOutcome: &finalOutcome)

        default:
            await respond(.unrecognizedOperation)
        }
    }

    // MARK: DIMSE-N

    private func performNormalized(
        _ request: DICOMMessage, on association: DICOMAssociation, context: DICOMServiceContext,
        finalOutcome: inout String
    ) async {
        let runtime = association.runtime
        let command = request.command
        let operation = DICOMNormalizedOperation(command)!
        let rawCommitmentEvent = command.field == .nEventReportRequest
            && context.presentationContext.abstractSyntax == DICOMSOPClass.storageCommitmentPushModel
            && normalized[DICOMSOPClass.storageCommitmentPushModel] != nil
        let sopClass = command.affectedSOPClassUID ?? (rawCommitmentEvent ? nil : command.requestedSOPClassUID) ?? ""
        let sopInstance = command.affectedSOPInstanceUID ?? (rawCommitmentEvent ? nil : command.requestedSOPInstanceUID)
        let syntax = context.presentationContext.transferSyntax

        func respond(_ response: DICOMNormalizedResponse) async {
            finalOutcome = response.status.category == .failure ? "failed" : "success"
            var answer = DICOMCommand(field: command.field.response, hasDataSet: response.dataSet != nil)
            answer.messageIDBeingRespondedTo = command.messageID
            answer.affectedSOPClassUID = response.sopClassUID ?? sopClass
            answer.affectedSOPInstanceUID = response.sopInstanceUID ?? sopInstance
            answer.status = response.status.code
            answer.errorComment = response.errorComment.map { String($0.prefix(64)) }
            answer.errorID = response.errorID
            answer.attributeIdentifierList = response.attributes
            if response.status.category != .failure {
                switch operation {
                case .eventReport(let type): answer.eventTypeID = response.typeID ?? type
                case .action(let type): answer.actionTypeID = response.typeID ?? type
                default: break
                }
            }
            do {
                let payload = try response.dataSet.map {
                    DICOMDataSetPayload(data: try DICOMDataSetCoding.encode($0, transferSyntax: syntax))
                }
                answer.hasDataSet = payload != nil
                try await runtime.send(DICOMMessage(
                    presentationContextID: request.presentationContextID, command: answer, dataSet: payload))
            } catch {
                runtime.logger.debug("cannot answer \(command.field): \(error)")
            }
        }

        let normalizedRequest = DICOMNormalizedRequest(
            operation: operation, sopClassUID: sopClass, sopInstanceUID: sopInstance, payload: request.dataSet,
            transferSyntaxUID: syntax)
        do {
            if context.presentationContext.abstractSyntax == DICOMSOPClass.storageCommitmentPushModel {
                switch operation {
                case .action(1) where storageCommitment != nil:
                    await commitStorage(
                        normalizedRequest, on: association, context: context, respond: respond)
                    return
                case .eventReport where rawCommitmentEvent:
                    // An explicit DIMSE-N handler validates the original command and dataset.
                    // Do not go through the convenience result decoder, which normalizes them.
                    break
                case .eventReport(let type) where type == 1 || type == 2:
                    guard let dataSet = try normalizedRequest.dataSet() else {
                        await respond(DICOMNormalizedResponse(status: .missingAttribute, errorComment: "no Event Information"))
                        return
                    }
                    let result = try DICOMStorageCommitmentResult(dataSet: dataSet)
                    try await commitmentReceiver?.received(result, context: context)
                    // Answer before waking the operation waiting for the
                    // result, which may release the association at once.
                    await respond(DICOMNormalizedResponse(status: .success))
                    await runtime.deliverCommitment(result)
                    return
                default:
                    break
                }
            }
            guard let service = normalized[context.presentationContext.abstractSyntax] else {
                switch operation {
                case .eventReport: await respond(DICOMNormalizedResponse(status: .noSuchEventType))
                case .action: await respond(DICOMNormalizedResponse(status: .noSuchActionType))
                default: await respond(DICOMNormalizedResponse(status: .unrecognizedOperation))
                }
                return
            }
            await respond(try await service.perform(normalizedRequest, context: context))
        } catch let error as DICOMServiceError {
            await respond(DICOMNormalizedResponse(status: error.status, errorComment: error.comment))
        } catch {
            runtime.logger.warning("\(command.field) failed: \(error)")
            await respond(DICOMNormalizedResponse(status: .processingFailure, errorComment: "\(error)"))
        }
    }

    /// Storage Commitment SCP (PS3.4 J.3.2.2, J.3.3.2): answer the N-ACTION,
    /// then send the result once known.
    private func commitStorage(
        _ request: DICOMNormalizedRequest, on association: DICOMAssociation, context: DICOMServiceContext,
        respond: (DICOMNormalizedResponse) async -> Void
    ) async {
        guard request.sopInstanceUID == DICOMSOPClass.storageCommitmentPushModelInstance else {
            await respond(DICOMNormalizedResponse(status: .noSuchObjectInstance))
            return
        }
        let commitment: DICOMStorageCommitmentRequest
        do {
            guard let dataSet = try request.dataSet() else {
                await respond(DICOMNormalizedResponse(status: .missingAttribute, errorComment: "no Action Information"))
                return
            }
            commitment = try DICOMStorageCommitmentRequest(dataSet: dataSet)
        } catch {
            await respond(DICOMNormalizedResponse(status: .invalidArgumentValue, errorComment: "\(error)"))
            return
        }
        await respond(DICOMNormalizedResponse(status: .success))

        // The requestor may release as soon as it has the response: the
        // result is computed and sent outside the request, so that the
        // release does not wait for it.
        guard let service = storageCommitment else { return }
        let client = outgoingClient
        let outbox = commitmentOutbox
        let logger = association.runtime.logger
        // The N-ACTION is answered: nothing cancels the commitment.
        let context = DICOMServiceContext(
            callingAETitle: context.callingAETitle, calledAETitle: context.calledAETitle,
            remoteAddress: context.remoteAddress, userIdentity: context.userIdentity,
            presentationContext: context.presentationContext, peerCertificate: context.peerCertificate,
            cancelled: { false })
        Task {
            var result: DICOMStorageCommitmentResult
            do {
                result = try await service.commit(commitment, context: context)
                result.transactionUID = commitment.transactionUID
            } catch {
                logger.warning("Storage Commitment \(commitment.transactionUID) failed: \(error)")
                result = .failure(of: commitment, reason: DICOMStorageCommitmentResult.FailureReason.processingFailure)
            }
            await Self.report(result, on: association, client: client, service: service, outbox: outbox,
                              context: context)
        }
    }

    /// Sends a Storage Commitment result on the association if it is still
    /// open, else on a new one to the SCU, with the SCP role.
    static func report(
        _ result: DICOMStorageCommitmentResult, on association: DICOMAssociation, client: DICOMClient?,
        service: DICOMStorageCommitmentService, outbox: DICOMStorageCommitmentOutbox?, context: DICOMServiceContext
    ) async {
        let logger = association.runtime.logger
        @Sendable func send(on association: DICOMAssociation) async throws {
            let response = try await association.nEventReport(
                sopClassUID: DICOMSOPClass.storageCommitmentPushModel,
                sopInstanceUID: DICOMSOPClass.storageCommitmentPushModelInstance, eventTypeID: result.eventTypeID,
                information: result.dataSet())
            if response.status.category == .failure {
                logger.warning("the SCU answered the Storage Commitment result with \(response.status)")
            }
        }
        if await association.runtime.acceptsRequests {
            do {
                // The requestor may release at the same moment: a send caught in that release must
                // not hold the result, which then goes on a new association.
                try await bounded(seconds: sameAssociationSeconds) { try await send(on: association) }
                return
            } catch {
                logger.debug("Storage Commitment result not sent on the same association: \(error)")
            }
        }
        func keep(_ reason: String) async {
            guard let outbox else {
                logger.warning("Storage Commitment result \(result.transactionUID) not sent: \(reason)")
                return
            }
            do {
                try await outbox.enqueue(result, for: context.callingAETitle)
                logger.info("Storage Commitment result \(result.transactionUID) kept for retry: \(reason)")
            } catch {
                logger.warning("Storage Commitment result \(result.transactionUID) lost: \(error)")
            }
        }
        guard let client, let destination = await service.destination(for: context.callingAETitle) else {
            await keep("no address for \(context.callingAETitle)")
            return
        }
        do {
            try await deliver(result, to: destination, client: client)
        } catch {
            await keep("\(destination.aeTitle) unreachable: \(error)")
        }
    }

    /// How long a result may take on the requestor's own association before it goes on a new one.
    static let sameAssociationSeconds: UInt64 = 10

    /// Runs `body`, or throws once `seconds` have passed; `body` is not awaited after that.
    static func bounded(seconds: UInt64, _ body: @escaping @Sendable () async throws -> Void) async throws {
        let done = NIOLockedValueBox(false)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            @Sendable func finish(_ result: Result<Void, Error>) {
                let first = done.withLockedValue { finished -> Bool in
                    defer { finished = true }
                    return !finished
                }
                if first { continuation.resume(with: result) }
            }
            Task { do { try await body(); finish(.success(())) } catch { finish(.failure(error)) } }
            Task {
                try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
                finish(.failure(DICOMNetworkError.invalidState("no answer within \(seconds) s")))
            }
        }
    }

    /// Sends a result on a new association to the SCU, with the SCP role.
    static func deliver(_ result: DICOMStorageCommitmentResult, to destination: DICOMRemoteNode, client: DICOMClient) async throws {
        try await client.withAssociation(
            to: destination,
            presentationContexts: .proposals(abstractSyntaxes: [DICOMSOPClass.storageCommitmentPushModel]),
            roleSelections: [DICOMRoleSelection(
                sopClassUID: DICOMSOPClass.storageCommitmentPushModel, scuRole: false, scpRole: true)]
        ) { association in
            let response = try await association.nEventReport(
                sopClassUID: DICOMSOPClass.storageCommitmentPushModel,
                sopInstanceUID: DICOMSOPClass.storageCommitmentPushModelInstance, eventTypeID: result.eventTypeID,
                information: result.dataSet())
            if response.status.category == .failure {
                throw DICOMServiceError(status: response.status, comment: response.errorComment)
            }
        }
    }

    /// The progress of the sub-operations of a C-MOVE or C-GET, across
    /// the associations it uses.
    final class SubOperations: @unchecked Sendable {
        var progress: DICOMRetrieveProgress
        var failedInstances: [String] = []
        var attempted: Set<String> = []
        var cancelled = false
        let count: Int

        init(count: Int) {
            self.count = count
            progress = DICOMRetrieveProgress(remaining: count)
        }

        /// Counts the instances announced but never read as failed, unless
        /// the retrieval was cancelled.
        func settle() {
            guard !cancelled, progress.remaining > 0 else { return }
            progress.failed += progress.remaining
            progress.remaining = 0
        }

        /// Counts the instances of a batch not yet attempted as failed.
        func fail(_ batch: [DICOMRetrieveItem]) {
            for item in batch where !attempted.contains(item.sopInstanceUID) {
                attempted.insert(item.sopInstanceUID)
                progress.remaining = max(0, progress.remaining - 1)
                progress.failed += 1
                failedInstances.append(item.sopInstanceUID)
            }
        }
    }

    /// Instances read ahead of a C-MOVE to choose the presentation contexts
    /// of its first association.
    static let moveLookahead = 32

    /// The instances of a retrieval, read one at a time; an error ends them.
    final class RetrievalCursor: @unchecked Sendable {
        private var iterator: AsyncThrowingStream<DICOMRetrieveItem, Error>.AsyncIterator
        private(set) var error: Error?

        init(_ items: AsyncThrowingStream<DICOMRetrieveItem, Error>) {
            iterator = items.makeAsyncIterator()
        }

        /// The next instance, or nil once they are all read, the retrieval
        /// cancelled, or their reading failed.
        func next(_ state: SubOperations) async -> DICOMRetrieveItem? {
            guard error == nil, !state.cancelled else { return nil }
            do {
                return try await iterator.next()
            } catch {
                self.error = error
                return nil
            }
        }
    }

    /// Sends an instance by C-STORE, reporting progress after it (PS3.4
    /// C.4.2.3, C.4.3.3); false once the retrieval is cancelled.
    private func subOperation(
        _ item: DICOMRetrieveItem, through association: DICOMAssociation, moveOriginator: (String, UInt16)?,
        state: SubOperations, respond: (DICOMStatus, String?, DICOMDataSetPayload?, DICOMRetrieveProgress?) async -> Void,
        context: DICOMServiceContext
    ) async -> Bool {
        if await context.isCancelled {
            state.cancelled = true
            return false
        }
        state.attempted.insert(item.sopInstanceUID)
        state.progress.remaining = max(0, state.progress.remaining - 1)
        do {
            let accepted = association.negotiated.presentationContexts.values
                .filter { $0.abstractSyntax == item.sopClassUID && (association.runtime.role == .acceptor ? $0.requestorIsSCP : $0.requestorIsSCU) }
                .sorted { $0.id < $1.id }.map(\.transferSyntax)
            let selected = try await retrieve?.representation(for: item, acceptedTransferSyntaxes: accepted, context: context) ?? item
            guard selected.sopClassUID == item.sopClassUID, selected.sopInstanceUID == item.sopInstanceUID else {
                throw DICOMServiceError(status: .unableToProcess, comment: "Representation changed DICOM identity")
            }
            // Compressed in a syntax the receiver did not accept: decompressed rather than failed.
            let sent = try await association.send(selected, moveOriginator: moveOriginator, decompressing: true)
            if sent.decompressed {
                association.runtime.logger.info(
                    "\(item.sopInstanceUID) decompressed from \(selected.transferSyntaxUID) and sent in \(sent.transferSyntaxUID)")
            }
            switch sent.status.category {
            case .success: state.progress.completed += 1
            case .warning: state.progress.warning += 1
            default:
                state.progress.failed += 1
                state.failedInstances.append(item.sopInstanceUID)
            }
        } catch {
            state.progress.failed += 1
            state.failedInstances.append(item.sopInstanceUID)
        }
        if state.progress.remaining > 0 { await respond(.pending, nil, nil, state.progress) }
        return true
    }

    /// The final response of a C-MOVE or C-GET.
    private func finish(
        _ state: SubOperations, respond: (DICOMStatus, String?, DICOMDataSetPayload?, DICOMRetrieveProgress?) async -> Void,
        context: DICOMServiceContext
    ) async {
        if state.cancelled {
            await respond(.cancel, nil, failureList(state.failedInstances, context), state.progress)
            return
        }
        let progress = state.progress
        let status: DICOMStatus
        if progress.failed > 0, progress.failed == state.count {
            status = .retrieveOutOfResourcesForSuboperations
        } else if progress.failed + progress.warning > 0 {
            status = .suboperationsCompleteWithFailures
        } else {
            status = .success
        }
        await respond(status, nil, failureList(state.failedInstances, context), progress)
    }

    /// The Failed SOP Instance UID List (0008,0058) of a final response.
    private func failureList(_ uids: [String], _ context: DICOMServiceContext) -> DICOMDataSetPayload? {
        guard !uids.isEmpty else { return nil }
        let dataSet = DataSet()
        _ = dataSet.set(value: uids.joined(separator: "\\"), forTagName: "FailedSOPInstanceUIDList")
        return (try? DICOMDataSetCoding.encode(dataSet, transferSyntax: context.presentationContext.transferSyntax))
            .map(DICOMDataSetPayload.init(data:))
    }
}
