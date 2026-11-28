// SPDX-License-Identifier: Apache-2.0
import Foundation
import Synchronization
import Testing
import JSON
import MCPClient
import MCPProtocol

private enum CancelFixtureError: Error, Equatable, Sendable { case unexpectedExchange, host, transport, deadline }
private func cancelJSON(_ text: String) throws -> JSON {
    try WireCodec.parse(Array(text.utf8), limits: .balanced).result
}
private func cancelObject(_ text: String) throws -> JSONObject {
    try #require(try cancelJSON(text).objectValue)
}
private let cancelRoots = #"{"method":"roots/list"}"#
private let cancelForm = #"{"method":"elicitation/create","params":{"message":"Name?","requestedSchema":{"type":"object","properties":{"name":{"type":"string"}},"required":["name"]}}}"#
private let cancelSample = #"{"method":"sampling/createMessage","params":{"messages":[],"maxTokens":8}}"#
private let cancelRaw = #"{"method":"example/input","params":{"value":"raw"}}"#
private let cancelDone = #"{"jsonrpc":"2.0","id":$ID,"result":{"resultType":"complete","content":[{"type":"text","text":"done"}]}}"#
private let cancelGeneric = #"{"jsonrpc":"2.0","id":$ID,"result":{"resultType":"complete","vendor":"raw"}}"#
private let cancelServer = #"{"jsonrpc":"2.0","id":$ID,"error":{"code":-32603,"message":"failed"}}"#
private let cancelVersion = #"{"jsonrpc":"2.0","id":$ID,"error":{"code":-32022,"message":"unsupported","data":{"supported":["2026-07-28"]}}}"#
private func cancelInput(_ batch: String) -> String {
    #"{"jsonrpc":"2.0","id":$ID,"result":{"resultType":"input_required","requestState":"opaque-cancel","inputRequests":\#(batch)}}"#
}
private func cancelHere() {
    withUnsafeCurrentTask { $0?.cancel() }
    #expect(Task.isCancelled)
}

/// The exchange delivers a terminal before cancelling the calling task, then
/// returns normally. This models the race at the client boundary, not routing
/// or a real transport's cancellation implementation. Plans are finite.
private final class CancelTransport: ClientTransport, Sendable {
    enum Action: Sendable { case reply(String, cancelAtReturn: Bool = false), throwCancelled, throwFailure }
    private let plans: [Action]
    private let rows = Mutex<[JSONObject]>([])
    private let cancelledReturns = Mutex(0)
    init(_ plans: [Action] = []) { self.plans = plans }
    var records: [JSONObject] { rows.withLock { $0 } }
    var returnSignals: Int { cancelledReturns.withLock { $0 } }
    func exchange(_ request: OutgoingRequest, receive: @escaping @Sendable (Data) async throws -> Void) async throws {
        let body = try cancelObject(String(decoding: request.body, as: UTF8.self))
        #expect(body["id"] == request.id.value && body["method"]?.stringValue == request.method)
        let index = rows.withLock { values in let n = values.count; values.append(body); return n }
        guard index < plans.count else { throw CancelFixtureError.unexpectedExchange }
        switch plans[index] {
        case .reply(let template, let cancelAtReturn):
            let id = String(decoding: try WireCodec.write(request.id.value, limits: .balanced).result, as: UTF8.self)
            let frame = template.replacingOccurrences(of: "$ID", with: id)
            if let batch = try cancelObject(frame)["result"]?.objectValue?["inputRequests"]?.objectValue {
                try #require(batch.members.map(\.key.string) == ["a", "b"])
            }
            try await receive(Data(frame.utf8))
            if cancelAtReturn { cancelHere(); cancelledReturns.withLock { $0 += 1 } }
        case .throwCancelled: throw CancellationError()
        case .throwFailure: throw CancelFixtureError.transport
        }
    }
}

private final class CancelHost: Sendable {
    private let trace = Mutex<[String]>([])
    private let signals = Mutex(0)
    var observed: [String] { trace.withLock { $0 } }
    var hostSignals: Int { signals.withLock { $0 } }
    func enter(_ label: String) {
        let state = Task.isCancelled ? "cancelled" : "active"
        trace.withLock { $0.append(label + ":" + state) }
    }
    func signal() { cancelHere(); signals.withLock { $0 += 1 } }
    func observedCancellation() { #expect(Task.isCancelled); signals.withLock { $0 += 1 } }
    func configuration(cancelAt: String? = nil, invalidForm: Bool = false,
                       throwAt: String? = nil, throwCancellation: Bool = false) -> ClientConfiguration {
        return .init(elicitation: .init { _ in
            self.enter("form")
            if cancelAt == "form" { self.signal() }
            if throwAt == "form" { if throwCancellation { throw CancellationError() }; throw CancelFixtureError.host }
            if invalidForm { return .accept(content: nil) }
            return .accept(content: try cancelObject(#"{"name":"answer"}"#))
        }, sampling: { _ in
            self.enter("sampling")
            if cancelAt == "sampling" { self.signal() }
            if throwAt == "sampling" { if throwCancellation { throw CancellationError() }; throw CancelFixtureError.host }
            return try .text("answer", model: "fixture")
        }, roots: {
            self.enter("roots")
            if cancelAt == "roots" { self.signal() }
            if throwAt == "roots" { if throwCancellation { throw CancellationError() }; throw CancelFixtureError.host }
            return [Root(uri: "file:///cancel")]
        }, additionalInputHandlers: ["example/input": { params in
            self.enter("raw")
            #expect(params.objectValue?["value"]?.stringValue == "raw")
            if cancelAt == "raw" { self.signal() }
            if throwAt == "raw" { if throwCancellation { throw CancellationError() }; throw CancelFixtureError.host }
            return try cancelJSON(#"{"resultType":"complete","vendor":"raw"}"#)
        }])
    }
}

private func cancelOutcome(_ operation: @Sendable () async throws -> Void) async -> String {
    do { try await operation(); return "success" }
    catch is CancellationError { return "cancelled" }
    catch CancelFixtureError.host { return "host-error" }
    catch CancelFixtureError.transport { return "transport-error" }
    catch ClientError.server(_, _, _) { return "server-error" }
    catch ClientError.invalidResponse(_) { return "invalid-response" }
    catch { Issue.record("unexpected cancellation fixture outcome: \(error)"); return "unexpected" }
}

/// Cancel only a structured child, never the Swift Testing task itself.
private func cancelChild(preCancelled: Bool = false, _ operation: @escaping @Sendable () async throws -> Void) async -> String {
    await withTaskGroup(of: String.self) { group in
        group.addTask {
            if preCancelled { cancelHere() }
            return await cancelOutcome(operation)
        }
        return await group.next() ?? "missing-child"
    }
}
private func cancelReceipt(_ label: String, actual: String, expected: String, transport: CancelTransport,
                           host: CancelHost, exchanges: Int, callbacks: [String] = [], returns: Int = 0, signals: Int = 0) {
    #expect(actual == expected, "\(label): exact outcome")
    #expect(transport.records.count == exchanges, "\(label): exchange count")
    #expect(host.observed == callbacks, "\(label): host trace")
    #expect(transport.returnSignals == returns && host.hostSignals == signals, "\(label): cancellation witness")
    print("A22C2C_CASE \(label) outcome=\(actual) exchanges=\(transport.records.count) returns=\(transport.returnSignals) signals=\(host.hostSignals) host=\(host.observed)")
}

private func directCase(_ label: String, _ input: String, pre: Bool = false, cancelAt: String? = nil,
                        invalidForm: Bool = false, throwAt: String? = nil, throwCancellation: Bool = false,
                        expected: String = "cancelled", callbacks: [String] = [], signals: Int = 0) async throws {
    let object = try cancelObject(input)
    if object.count == 2 { try #require(object.members.map(\.key.string) == ["a", "b"]) }
    let transport = CancelTransport(), host = CancelHost()
    let client = Client(transport: transport, configuration: host.configuration(cancelAt: cancelAt, invalidForm: invalidForm, throwAt: throwAt, throwCancellation: throwCancellation))
    let outcome = await cancelChild(preCancelled: pre) { _ = try await client.answerInputRequests(object) }
    cancelReceipt(label, actual: outcome, expected: expected, transport: transport, host: host, exchanges: 0, callbacks: callbacks, signals: signals)
}
private func wireCase(_ label: String, _ frame: String, atReturn: Bool = false, generic: Bool = false, pre: Bool = false,
                      cancelAt: String? = nil, invalidForm: Bool = false, throwAt: String? = nil, throwCancellation: Bool = false,
                      expected: String = "cancelled", callbacks: [String] = [], signals: Int = 0) async {
    let transport = CancelTransport([.reply(frame, cancelAtReturn: atReturn), .reply(cancelDone)])
    let host = CancelHost()
    let client = Client(transport: transport, configuration: host.configuration(cancelAt: cancelAt, invalidForm: invalidForm, throwAt: throwAt, throwCancellation: throwCancellation))
    let outcome = await cancelChild(preCancelled: pre) {
        if generic { _ = try await client.request("example/inspect") }
        else { _ = try await client.callTool("probe") }
    }
    cancelReceipt(label, actual: outcome, expected: expected, transport: transport, host: host, exchanges: pre ? 0 : 1, callbacks: callbacks, returns: atReturn ? 1 : 0, signals: signals)
    if let first = transport.records.first { #expect(first["params"]?.objectValue?["inputResponses"] == nil) }
}

private final class CancelGate: Sendable {
    private let entered = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    private let release = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    func park() async {
        entered.continuation.yield(()); entered.continuation.finish()
        var iterator = release.stream.makeAsyncIterator(); _ = await iterator.next()
    }
    func waitForEntry() async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                var iterator = self.entered.stream.makeAsyncIterator()
                guard await iterator.next() != nil else { throw CancelFixtureError.deadline }
            }
            group.addTask { try await Task.sleep(for: .seconds(10)); throw CancelFixtureError.deadline }
            defer { group.cancelAll() }
            _ = try await group.next()
        }
    }
    func finish() { entered.continuation.finish(); release.continuation.finish() }
}

@Suite(.serialized, .timeLimit(.minutes(1))) struct ClientCancellationContractCases {
    @Test func preCancelledEmptyDirectBatchDoesNotReturnSuccess() async throws {
        try await directCase("pre-empty", "{}", pre: true)
    }
    @Test func preCancelledRawOnlyDirectBatchCannotInvokeHost() async throws {
        try await directCase("pre-raw", #"{"a":\#(cancelRaw)}"#, pre: true)
    }
    @Test func preCancelledKnownAndMixedDirectBatchesCannotInvokeHost() async throws {
        try await directCase("pre-known", #"{"a":\#(cancelRoots)}"#, pre: true)
        try await directCase("pre-mixed", #"{"a":\#(cancelRaw),"b":\#(cancelRoots)}"#, pre: true)
    }
    @Test func preCancelledWireCallStartsNoExchange() async {
        await wireCase("pre-wire", cancelDone, pre: true)
    }
    @Test func cancellationAtTransportReturnSuppressesGenericCompletion() async {
        await wireCase("return-generic", cancelGeneric, atReturn: true, generic: true)
    }
    @Test func cancellationAtTransportReturnSuppressesServerError() async {
        await wireCase("return-error-typed", cancelServer, atReturn: true)
        await wireCase("return-error-raw", cancelServer, atReturn: true, generic: true)
    }
    @Test func cancellationAtTransportReturnSuppressesTypedCompletionAndInput() async {
        await wireCase("return-complete", cancelDone, atReturn: true)
        await wireCase("return-input", cancelInput(#"{"a":\#(cancelRoots),"b":\#(cancelSample)}"#), atReturn: true)
        await wireCase("return-state", #"{"jsonrpc":"2.0","id":$ID,"result":{"resultType":"input_required","requestState":"opaque"}}"#, atReturn: true)
    }
    @Test func cancelledVersionErrorCannotRetry() async {
        await wireCase("return-version", cancelVersion, atReturn: true)
    }
    @Test func cancellationInFirstHandlerStopsRemainingPreparedInputs() async throws {
        try await directCase("first-raw", #"{"a":\#(cancelRaw),"b":\#(cancelRoots)}"#, cancelAt: "raw", callbacks: ["raw:active"], signals: 1)
        try await directCase("first-roots", #"{"a":\#(cancelRoots),"b":\#(cancelRaw)}"#, cancelAt: "roots", callbacks: ["roots:active"], signals: 1)
        await wireCase("first-sampling", cancelInput(#"{"a":\#(cancelSample),"b":\#(cancelRoots)}"#), cancelAt: "sampling", callbacks: ["sampling:active"], signals: 1)
    }
    @Test func cancellationAfterNormallyReturnedInvalidFormReplyPrecedesResultError() async throws {
        let input = #"{"a":\#(cancelForm),"b":\#(cancelRoots)}"#
        try await directCase("invalid-form-direct", input, cancelAt: "form", invalidForm: true, callbacks: ["form:active"], signals: 1)
        await wireCase("invalid-form-wire", cancelInput(input), cancelAt: "form", invalidForm: true, callbacks: ["form:active"], signals: 1)
    }
    @Test func invalidFormWithoutCancellationStillRejectsResult() async throws {
        let input = #"{"a":\#(cancelForm),"b":\#(cancelRoots)}"#
        try await directCase("uncancelled-invalid-direct", input, invalidForm: true, expected: "invalid-response", callbacks: ["form:active"])
        await wireCase("uncancelled-invalid-wire", cancelInput(input), invalidForm: true, expected: "invalid-response", callbacks: ["form:active"])
    }
    @Test func uncancelledGenericCompletionRemainsUsable() async {
        await wireCase("uncancelled-generic", cancelGeneric, generic: true, expected: "success")
    }
    @Test func validFormReplyAfterCancellationStopsRemainingHandlers() async throws {
        let input = #"{"a":\#(cancelForm),"b":\#(cancelRoots)}"#
        try await directCase("valid-form-direct", input, cancelAt: "form", callbacks: ["form:active"], signals: 1)
        await wireCase("valid-form-wire", cancelInput(input), cancelAt: "form", callbacks: ["form:active"], signals: 1)
    }
    @Test func cancellationInLastHandlerPreventsResponseMapOrContinuation() async throws {
        try await directCase("last-raw", #"{"a":\#(cancelRoots),"b":\#(cancelRaw)}"#, cancelAt: "raw", callbacks: ["roots:active", "raw:active"], signals: 1)
        await wireCase("last-sampling", cancelInput(#"{"a":\#(cancelRoots),"b":\#(cancelSample)}"#), cancelAt: "sampling", callbacks: ["roots:active", "sampling:active"], signals: 1)
    }
    @Test func explicitlyThrownHostErrorsAndCancellationPropagateUnchanged() async throws {
        let input = #"{"a":\#(cancelRoots),"b":\#(cancelRaw)}"#
        try await directCase("host-error", input, throwAt: "roots", expected: "host-error", callbacks: ["roots:active"])
        try await directCase("host-cancellation", input, throwAt: "roots", throwCancellation: true, callbacks: ["roots:active"])
        await wireCase("host-error-wire", cancelInput(#"{"a":\#(cancelSample),"b":\#(cancelRoots)}"#), throwAt: "sampling", expected: "host-error", callbacks: ["sampling:active"])
    }
    @Test func explicitlyThrownTransportErrorsAndCancellationPropagateUnchanged() async {
        for (label, action, expected) in [("transport-cancellation", CancelTransport.Action.throwCancelled, "cancelled"), ("transport-error", .throwFailure, "transport-error")] {
            let transport = CancelTransport([action]), host = CancelHost()
            let client = Client(transport: transport, configuration: host.configuration())
            let outcome = await cancelChild { _ = try await client.callTool("probe") }
            cancelReceipt(label, actual: outcome, expected: expected, transport: transport, host: host, exchanges: 1)
        }
    }
    @Test func externalCancellationWhileRawHandlerSuspendedStopsPreparedBatch() async throws {
        let gate = CancelGate(), transport = CancelTransport(), host = CancelHost()
        var configuration = host.configuration()
        configuration.additionalInputHandlers["example/input"] = { _ in
            host.enter("raw")
            await gate.park()
            host.observedCancellation()
            return try cancelJSON(#"{"resultType":"complete"}"#)
        }
        let input = try cancelObject(#"{"a":\#(cancelRaw),"b":\#(cancelRoots)}"#)
        try #require(input.members.map(\.key.string) == ["a", "b"])
        let client = Client(transport: transport, configuration: configuration)
        let task = Task { await cancelOutcome { _ = try await client.answerInputRequests(input) } }
        do { try await gate.waitForEntry() }
        catch { task.cancel(); gate.finish(); _ = await task.value; throw error }
        task.cancel()
        let outcome = await task.value
        gate.finish()
        cancelReceipt("external-raw", actual: outcome, expected: "cancelled", transport: transport, host: host, exchanges: 0, callbacks: ["raw:active"], signals: 1)
    }
    @Test func cancelledInputRoundDoesNotPoisonIndependentCall() async throws {
        let transport = CancelTransport([.reply(cancelInput(#"{"a":\#(cancelRoots),"b":\#(cancelSample)}"#)), .reply(cancelDone)])
        let host = CancelHost()
        let client = Client(transport: transport, configuration: host.configuration(cancelAt: "roots"))
        let outcome = await cancelChild { _ = try await client.callTool("probe") }
        cancelReceipt("recovery-cancelled-round", actual: outcome, expected: "cancelled", transport: transport, host: host, exchanges: 1, callbacks: ["roots:active"], signals: 1)
        #expect(try await client.callTool("probe").text == "done")
        let records = transport.records
        try #require(records.count == 2)
        #expect(records[0]["id"] != records[1]["id"])
        #expect(records[1]["params"]?.objectValue?["requestState"] == nil && records[1]["params"]?.objectValue?["inputResponses"] == nil)
        #expect(host.observed == ["roots:active"])
    }
}
