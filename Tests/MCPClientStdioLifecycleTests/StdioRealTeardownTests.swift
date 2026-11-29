// SPDX-License-Identifier: Apache-2.0
import Foundation
import Synchronization
import Testing
import JSON
import MCPClient
import MCPClientStdio
import MCPProtocol
import Subprocess

private enum TeardownProbeFailure: Error { case missingFixture, deadline, unexpectedFrame }
private let cleanTeardown = "A22B3C_FINAL providers=0 active=0 queued=0 requests=0 leases=0 buffered=0 inspections=0 queuedInspections=0 subscriptions=0 events=0 writer=0"

private final class TeardownLog: Sendable {
    private let storage = Mutex<[String]>([])
    var lines: [String] { storage.withLock { $0 } }
    func append(_ line: String) {
        storage.withLock { $0.append(line) }
        print("A22B3C_PEER \(line)")
    }
    func wait(_ line: String, within duration: Duration = .seconds(10)) async throws {
        let end = ContinuousClock.now.advanced(by: duration)
        while !lines.contains(line) {
            guard ContinuousClock.now < end else { throw TeardownProbeFailure.deadline }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

private func withRealTeardownServer(
    _ body: @Sendable (StdioClientTransport, TeardownLog) async throws -> Void
) async throws -> TeardownLog {
    guard let path = ProcessInfo.processInfo.environment["MCP_STDIO_FIXTURE"],
          FileManager.default.isExecutableFile(atPath: path) else { throw TeardownProbeFailure.missingFixture }
    let log = TeardownLog()
    let transport = StdioClientTransport(configuration: .init(
        executable: .path(.init(path)), arguments: ["teardown"], maximumPendingRequests: 4,
        standardError: { log.append($0) }))
    try await withThrowingTaskGroup(of: Void.self) { group in
        group.addTask { try await transport.run() }
        do {
            // Cold schema preparation is outside the per-request deadline.
            try await log.wait("READY", within: .seconds(180))
            try await body(transport, log)
        } catch {
            transport.shutdown()
            group.cancelAll()
            throw error
        }
        transport.shutdown()
        try await group.waitForAll()
    }
    #expect(log.lines.filter { $0 == cleanTeardown }.count == 1)
    #expect(log.lines.last?.hasPrefix("CLEAN ") == true)
    #expect(!log.lines.contains { $0.hasPrefix("STOP ") || $0.hasPrefix("FAIL ") })
    return log
}

private func liveTeardown(_ client: Client) async throws -> String {
    try await client.callTool("teardown-observe").text
}

private func listenRequest(_ id: Int) -> OutgoingRequest {
    let body = #"{"jsonrpc":"2.0","id":\#(id),"method":"subscriptions/listen","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}},"notifications":{"toolsListChanged":true}}}"#
    return .init(id: .integer(JSONNumber(integer: id)), method: "subscriptions/listen",
                 name: nil, body: Data(body.utf8))
}

private func listenFrame(_ bytes: Data, id: Int) throws -> String {
    let value = try WireCodec.parse(Array(bytes), limits: .balanced).result
    let object = try #require(value.objectValue)
    let expected = JSON.number(JSONNumber(integer: id))
    let subscription = "io.modelcontextprotocol/subscriptionId"
    let params = object["params"]?.objectValue
    switch object["method"]?.stringValue {
    case "notifications/subscriptions/acknowledged":
        #expect(object["id"] == nil)
        #expect(params?["_meta"]?.objectValue?[subscription] == expected)
        #expect(params?["notifications"]?.objectValue?["toolsListChanged"]?.booleanValue == true)
        return "ack"
    case "notifications/cancelled":
        #expect(object["id"] == nil)
        #expect(params?["requestId"] == expected)
        #expect(params?["_meta"]?.objectValue?[subscription] == expected)
        return "cancel"
    case nil:
        #expect(object["method"] == nil && object["error"] == nil)
        #expect(object["id"] == expected)
        let result = object["result"]?.objectValue
        #expect(result?["resultType"]?.stringValue == "complete")
        #expect(result?["_meta"]?.objectValue?[subscription] == expected)
        return "terminal"
    default:
        throw TeardownProbeFailure.unexpectedFrame
    }
}

@Suite(.serialized, .timeLimit(.minutes(5))) struct StdioRealTeardownCases {
    @Test func realProviderCancellationExitsWhileChannelRemainsOpen() async throws {
        let log = try await withRealTeardownServer { transport, log in
            let client = Client(transport: transport)
            let initial = try await liveTeardown(client)
            #expect(initial == "providers=0 subscriptions=0")
            try await withThrowingTaskGroup(of: Void.self) { calls in
                calls.addTask { _ = try await client.callTool("slow") }
                try await log.wait("A22B3C_PROVIDER_ENTER")
                let active = try await liveTeardown(client)
                #expect(active == "providers=1 subscriptions=0")
                // This is a completed unrelated RPC while the slow provider owns
                // its request, not an assertion based on a guessed delay.
                let concurrent = try await client.callTool("echo").text
                #expect(concurrent == "世界\nhello")
                calls.cancelAll()
                do {
                    _ = try await calls.next()
                    Issue.record("cancelled slow call returned successfully")
                } catch is CancellationError {}
            }
            try await log.wait("A22B3C_PROVIDER_EXIT remaining=0")
            let ended = try await liveTeardown(client)
            #expect(ended == "providers=0 subscriptions=0")
            let recovered = try await client.callTool("echo").text
            #expect(recovered == "世界\nhello")
            print("A22B3C_PROVIDER exited=true live-recovery=true")
        }
        let provider = log.lines.filter { $0.hasPrefix("A22B3C_PROVIDER_") }
        #expect(provider == ["A22B3C_PROVIDER_ENTER", "A22B3C_PROVIDER_CANCELLED", "A22B3C_PROVIDER_EXIT remaining=0"])
    }

    @Test func clientListenCancellationReleasesHubBeforeProcessShutdown() async throws {
        let trace = Mutex<[String]>([])
        let (ack, signal) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        defer { signal.finish() }
        _ = try await withRealTeardownServer { transport, _ in
            let client = Client(transport: transport)
            let initial = try await liveTeardown(client)
            #expect(initial == "providers=0 subscriptions=0")
            try await withThrowingTaskGroup(of: Void.self) { calls in
                calls.addTask {
                    try await transport.exchange(listenRequest(71)) { bytes in
                        let frame = try listenFrame(bytes, id: 71)
                        trace.withLock { $0.append(frame) }
                        if frame == "ack" { signal.yield(()); signal.finish() }
                    }
                }
                // ACK is the positive admission witness. A bounded guard may
                // fail the test, but cannot select a successful result.
                try await withThrowingTaskGroup(of: Void.self) { ready in
                    ready.addTask {
                        var it = ack.makeAsyncIterator()
                        guard await it.next() != nil else { throw TeardownProbeFailure.deadline }
                    }
                    ready.addTask {
                        try await Task.sleep(for: .seconds(10))
                        throw TeardownProbeFailure.deadline
                    }
                    defer { ready.cancelAll() }
                    _ = try await ready.next()
                }
                let active = try await liveTeardown(client)
                #expect(active == "providers=0 subscriptions=1")
                calls.cancelAll()
                do {
                    _ = try await calls.next()
                    Issue.record("cancelled listen returned successfully")
                } catch is CancellationError {}
            }
            // Local caller completion is not evidence of remote teardown.
            // Query the real Server.activity over the still-live MCP channel.
            let end = ContinuousClock.now.advanced(by: .seconds(5))
            while true {
                let state = try await liveTeardown(client)
                if state == "providers=0 subscriptions=0" { break }
                guard ContinuousClock.now < end else { throw TeardownProbeFailure.deadline }
                try await Task.sleep(for: .milliseconds(10))
            }
            let recovery = try await client.callTool("echo").text
            #expect(recovery == "世界\nhello")
            print("A22B3C_SUBSCRIPTION released-before-shutdown=true recovery=true")
        }
        #expect(trace.withLock { $0 } == ["ack"])
    }

    @Test func realServerEOFClosesListenWithExactCancellationAndTerminal() async throws {
        let trace = Mutex<[String]>([])
        _ = try await withRealTeardownServer { transport, _ in
            let client = Client(transport: transport)
            let initial = try await liveTeardown(client)
            #expect(initial == "providers=0 subscriptions=0")
            try await transport.exchange(listenRequest(73)) { bytes in
                let frame = try listenFrame(bytes, id: 73)
                trace.withLock { $0.append(frame) }
                if frame == "ack" {
                    let active = try await liveTeardown(client)
                    #expect(active == "providers=0 subscriptions=1")
                    transport.shutdown()
                }
            }
        }
        let actual = trace.withLock { $0 }
        #expect(actual == ["ack", "cancel", "terminal"])
        print("A22B3C_GRACEFUL trace=\(actual)")
    }
}
