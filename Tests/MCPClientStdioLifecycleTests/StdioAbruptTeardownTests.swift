// SPDX-License-Identifier: Apache-2.0
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import Synchronization
import Testing
import JSON
import MCPClient
import MCPClientStdio
import MCPProtocol
import Subprocess

private enum AbruptProbeError: Error { case missingFixture, deadline, unexpectedSuccess, receiver }
private let abruptZero = "A22B3C_FINAL providers=0 active=0 queued=0 requests=0 leases=0 buffered=0 inspections=0 queuedInspections=0 subscriptions=0 events=0 writer=0"
private let largeToken = 9007199254740993

private final class AbruptTrace: Sendable {
    private let storage = Mutex<[String]>([])
    var lines: [String] { storage.withLock { $0 } }
    func append(_ value: String) { storage.withLock { $0.append(value) } }
    func clear() { storage.withLock { $0.removeAll() } }
}
private final class AbruptLog: Sendable {
    private struct State: Sendable { var label = ""; var lines: [String] = [] }
    private let state = Mutex(State())
    var lines: [String] { state.withLock { $0.lines } }
    func begin(_ label: String) { state.withLock { $0 = State(label: label) } }
    func append(_ line: String) {
        let label = state.withLock { s in s.lines.append(line); return s.label }
        print("A22B3C2_PEER \(label) \(line)")
    }
}
private func waitFor(_ duration: Duration = .seconds(10), _ predicate: @Sendable () -> Bool) async throws {
    let end = ContinuousClock.now.advanced(by: duration)
    while !predicate() {
        guard ContinuousClock.now < end else { throw AbruptProbeError.deadline }
        try await Task.sleep(for: .milliseconds(10))
    }
}
private func abruptTransport(_ log: AbruptLog) throws -> StdioClientTransport {
    guard let path = ProcessInfo.processInfo.environment["MCP_STDIO_FIXTURE"],
          FileManager.default.isExecutableFile(atPath: path) else { throw AbruptProbeError.missingFixture }
    return StdioClientTransport(configuration: .init(executable: .path(.init(path)), arguments: ["teardown-abrupt"],
        maximumPendingRequests: 4, standardError: { log.append($0) }))
}
private func toolRequest(_ name: String, id: Int, token: Int? = nil) -> OutgoingRequest {
    let progress = token.map { #", "progressToken":\#($0)"# } ?? ""
    let body = #"{"jsonrpc":"2.0","id":\#(id),"method":"tools/call","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}\#(progress)},"name":"\#(name)"}}"#
    return .init(id: .integer(JSONNumber(integer: id)), method: "tools/call", name: name, body: Data(body.utf8))
}
private func abruptListen(_ id: Int) -> OutgoingRequest {
    let body = #"{"jsonrpc":"2.0","id":\#(id),"method":"subscriptions/listen","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}},"notifications":{"toolsListChanged":true}}}"#
    return .init(id: .integer(JSONNumber(integer: id)), method: "subscriptions/listen", name: nil, body: Data(body.utf8))
}
private func exactACK(_ bytes: Data, id: Int) throws {
    let value = try WireCodec.parse(Array(bytes), limits: .balanced).result
    let object = try #require(value.objectValue)
    let params = object["params"]?.objectValue
    try #require(object["method"]?.stringValue == "notifications/subscriptions/acknowledged")
    try #require(object["id"] == nil)
    try #require(params?["_meta"]?.objectValue?["io.modelcontextprotocol/subscriptionId"] == .number(JSONNumber(integer: id)))
    try #require(params?["notifications"]?.objectValue?["toolsListChanged"]?.booleanValue == true)
}
private func requireTransportError(_ expected: StdioClientTransportError, _ operation: @Sendable () async throws -> Void) async throws {
    do { try await operation() }
    catch let error as StdioClientTransportError {
        try #require(error == expected)
        return
    }
    throw AbruptProbeError.unexpectedSuccess
}
private func requireCancelled(_ operation: @Sendable () async throws -> Void) async throws {
    do { try await operation() }
    catch is CancellationError { return }
    throw AbruptProbeError.unexpectedSuccess
}
private func observe(_ client: Client) async throws -> String { try await client.callTool("teardown-observe").text }
private func waitForZero(_ client: Client) async throws {
    let end = ContinuousClock.now.advanced(by: .seconds(5))
    while try await observe(client) != "providers=0 subscriptions=0" {
        guard ContinuousClock.now < end else { throw AbruptProbeError.deadline }
        try await Task.sleep(for: .milliseconds(10))
    }
}
private func echo(_ client: Client) async throws {
    let text = try await client.callTool("echo").text
    try #require(text == "世界\nhello")
}
private func requireStopped(_ transport: StdioClientTransport) async throws {
    try await requireTransportError(.notRunning) {
        try await transport.exchange(toolRequest("echo", id: 991)) { _ in throw AbruptProbeError.receiver }
    }
}

// The run owner is an independent task. Every exit path joins it; exchange tasks
// are children of lexical task groups. A successful body must explicitly check
// the run outcome before returning. ESRCH is a supplementary owned-PID witness,
// not a general OS descriptor or allocator leak proof.
private func withAbruptRun(
    _ transport: StdioClientTransport, _ log: AbruptLog, label: String,
    _ body: @Sendable (Task<Void, Error>) async throws -> Void
) async throws {
    log.begin(label)
    print("A22B3C2_START \(label)")
    let run = Task { try await transport.run() }
    do {
        try await waitFor(.seconds(180)) { log.lines.contains("READY") && log.lines.contains { $0.hasPrefix("A22B3C2_PID ") } }
        let pids = log.lines.filter { $0.hasPrefix("A22B3C2_PID ") }
        try #require(pids.count == 1)
        let pid = try #require(Int32(pids[0].dropFirst("A22B3C2_PID ".count)))
        try #require(pid > 0)
        try #require(kill(pid, 0) == 0)
        try await body(run)
        // A body that forgets to terminate the run cannot pass: it must
        // have observed run.value (or its exact error) and the child must be gone.
        let signalResult = kill(pid, 0)
        let signalError = errno
        try #require(signalResult == -1 && signalError == ESRCH)
        try await requireStopped(transport)
        print("A22B3C2_JOIN \(label) pid=\(pid) gone=true stopped=true")
    } catch {
        run.cancel()
        transport.shutdown()
        _ = await run.result
        throw error
    }
    _ = await run.result
}
private func requireAbort(_ transport: StdioClientTransport, _ run: Task<Void, Error>, _ log: AbruptLog) async throws {
    try await requireTransportError(.serverExited) {
        try await transport.exchange(toolRequest("teardown-abort", id: 89)) { _ in throw AbruptProbeError.receiver }
    }
    try await requireTransportError(.unsuccessfulTermination(.exited(47))) { try await run.value }
    try #require(log.lines.filter { $0 == "A22B3C2_ABORT status=47" }.count == 1)
    try #require(!log.lines.contains { $0.hasPrefix("CLEAN ") || $0.hasPrefix("A22B3C_FINAL ") })
}
private func requireClean(_ transport: StdioClientTransport, _ run: Task<Void, Error>, _ log: AbruptLog) async throws {
    transport.shutdown()
    try await run.value
    try #require(log.lines.filter { $0 == abruptZero }.count == 1)
    try #require(log.lines.last?.hasPrefix("CLEAN ") == true)
    try #require(!log.lines.contains { $0.hasPrefix("STOP ") || $0.hasPrefix("FAIL ") || $0.hasPrefix("A22B3C2_ABORT ") })
}

@Suite(.serialized, .timeLimit(.minutes(5))) struct StdioAbruptTeardownCases {
    @Test func abnormalExitFailsActiveProviderAndListenWithoutGracefulTerminal() async throws {
        let log = AbruptLog(), trace = AbruptTrace(), slow = AbruptTrace()
        let transport = try abruptTransport(log)
        try await withAbruptRun(transport, log, label: "abnormal") { run in
            let client = Client(transport: transport)
            try await withThrowingTaskGroup(of: Void.self) { calls in
                calls.addTask {
                    try await requireTransportError(.serverExited) {
                        try await transport.exchange(toolRequest("slow", id: 81, token: largeToken)) { _ in slow.append("unexpected") }
                    }
                }
                calls.addTask {
                    try await requireTransportError(.serverExited) {
                        try await transport.exchange(abruptListen(82)) { bytes in
                            try exactACK(bytes, id: 82)
                            trace.append("ack")
                        }
                    }
                }
                try await waitFor { log.lines.contains("A22B3C_PROVIDER_ENTER") && trace.lines == ["ack"] }
                let active = try await observe(client)
                try #require(active == "providers=1 subscriptions=1")
                try await echo(client)
                try await requireAbort(transport, run, log)
                try await calls.waitForAll()
            }
            try #require(trace.lines == ["ack"] && slow.lines.isEmpty)
        }
        print("A22B3C2_ABNORMAL exit=47 provider=serverExited listen=serverExited trigger=serverExited trace=ack joined=true")
    }

    @Test func receiverFailureReleasesRealSubscriptionAndRecovers() async throws {
        let log = AbruptLog(), trace = AbruptTrace()
        let transport = try abruptTransport(log)
        try await withAbruptRun(transport, log, label: "receiver") { run in
            let client = Client(transport: transport)
            do {
                try await transport.exchange(abruptListen(83)) { bytes in
                    try exactACK(bytes, id: 83)
                    trace.append("ack")
                    let active = try await observe(client)
                    try #require(active == "providers=0 subscriptions=1")
                    throw AbruptProbeError.receiver
                }
                throw AbruptProbeError.unexpectedSuccess
            } catch AbruptProbeError.receiver {}
            try #require(trace.lines == ["ack"])
            try await waitForZero(client)
            try await echo(client)
            try await requireClean(transport, run, log)
        }
        print("A22B3C2_RECEIVER original-error=true released-live=true recovery=true joined=true")
    }

    @Test func hostRunCancellationJoinsChildAndEndsIndependentExchange() async throws {
        let log = AbruptLog(), trace = AbruptTrace()
        let transport = try abruptTransport(log)
        try await withAbruptRun(transport, log, label: "host") { run in
            let client = Client(transport: transport)
            try await withThrowingTaskGroup(of: Void.self) { calls in
                calls.addTask {
                    try await requireTransportError(.serverExited) {
                        try await transport.exchange(toolRequest("slow", id: 84, token: largeToken)) { _ in trace.append("unexpected") }
                    }
                }
                try await waitFor { log.lines.contains("A22B3C_PROVIDER_ENTER") }
                let active = try await observe(client)
                try #require(active == "providers=1 subscriptions=0")
                // Cancel only the run owner; the exchange owner is independent.
                // No synthetic graceful terminal or remote defer is required.
                run.cancel()
                try await requireCancelled { try await run.value }
                try await calls.waitForAll()
            }
            try #require(trace.lines.isEmpty)
        }
        print("A22B3C2_HOST run=CancellationError exchange=serverExited joined=true")
    }

    @Test func sameTransportReusesRetiredExactIdentityOnlyAfterAbnormalRunJoins() async throws {
        let log = AbruptLog(), old = AbruptTrace(), fresh = AbruptTrace()
        let transport = try abruptTransport(log)
        try await withAbruptRun(transport, log, label: "identity-old") { run in
            let client = Client(transport: transport)
            try await withThrowingTaskGroup(of: Void.self) { calls in
                calls.addTask {
                    try await requireCancelled {
                        try await transport.exchange(toolRequest("slow", id: 85, token: largeToken)) { _ in old.append("unexpected") }
                    }
                }
                try await waitFor { log.lines.contains("A22B3C_PROVIDER_ENTER") }
                let active = try await observe(client)
                try #require(active == "providers=1 subscriptions=0")
                calls.cancelAll()
                try await calls.waitForAll()
            }
            try await waitFor { log.lines.contains("A22B3C_PROVIDER_EXIT remaining=0") }
            try await waitForZero(client)
            try await requireTransportError(.busy) {
                try await transport.exchange(toolRequest("echo", id: 85)) { _ in old.append("reused-id") }
            }
            try await requireTransportError(.busy) {
                try await transport.exchange(toolRequest("echo", id: 86, token: largeToken)) { _ in old.append("reused-token") }
            }
            try await echo(client)
            print("A22B3C2_IDENTITY_OLD id=85 token=9007199254740993 refused-id=true refused-token=true live-recovery=true")
            try await requireAbort(transport, run, log)
        }
        try #require(old.lines.isEmpty)
        // Same transport object, not a newly constructed client transport.
        try await withAbruptRun(transport, log, label: "identity-new") { run in
            let client = Client(transport: transport)
            let initial = try await observe(client)
            try #require(initial == "providers=0 subscriptions=0")
            try await transport.exchange(toolRequest("publish", id: 85, token: largeToken)) { bytes in
                let value = try WireCodec.parse(Array(bytes), limits: .balanced).result
                let object = try #require(value.objectValue)
                if object["method"]?.stringValue == "notifications/progress" {
                    let params = try #require(object["params"]?.objectValue)
                    try #require(object["id"] == nil)
                    try #require(params["progressToken"] == .number(JSONNumber(integer: largeToken)))
                    let progress = try JSONNumber(parsing: "0.25")
                    try #require(params["progress"] == .number(progress))
                    fresh.append("progress")
                } else {
                    try #require(object["method"] == nil && object["error"] == nil)
                    try #require(object["id"] == .number(JSONNumber(integer: 85)))
                    try #require(object["result"]?.objectValue?["resultType"]?.stringValue == "complete")
                    fresh.append("terminal")
                }
            }
            try #require(fresh.lines == ["progress", "terminal"] && old.lines.isEmpty)
            try await echo(client)
            try await requireClean(transport, run, log)
        }
        try #require(old.lines.isEmpty)
        print("A22B3C2_IDENTITY same-transport=true id=85 token=9007199254740993 trace=progress,terminal old-callbacks=0 joined=true")
    }
}
