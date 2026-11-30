// SPDX-License-Identifier: Apache-2.0
import Foundation
import Synchronization
import Testing
import JSON
import MCPClient
import MCPProtocol

private func powerWaveJSON(_ source: String) throws -> JSON {
    try WireCodec.parse(Array(source.utf8), limits: .balanced).result
}

private enum PowerWaveTransportError: Error, Sendable { case unexpectedExchange }

private final class PowerWaveTransport: ClientTransport, Sendable {
    private let replies: [String]
    private let count = Mutex(0)
    init(_ replies: [String] = []) { self.replies = replies }
    var exchanges: Int { count.withLock { $0 } }

    func exchange(_ request: OutgoingRequest, receive: @escaping @Sendable (Data) async throws -> Void) async throws {
        let index = count.withLock { value in let current = value; value += 1; return current }
        guard index < replies.count else { throw PowerWaveTransportError.unexpectedExchange }
        #expect(request.method == "tools/call" && request.name == "probe")
        let id = String(decoding: try WireCodec.write(request.id.value, limits: .balanced).result, as: UTF8.self)
        let frame = replies[index].replacingOccurrences(of: "$ID", with: id)
        try await receive(Data(frame.utf8))
    }
}

private func powerWaveOutcome(_ operation: @escaping @Sendable () async throws -> Void) async -> String {
    await withTaskGroup(of: String.self) { group in
        group.addTask {
            do {
                try await operation()
                return "success"
            } catch is CancellationError {
                return "cancelled"
            } catch ClientError.invalidResponse(_) {
                return "invalid-response"
            } catch {
                Issue.record("unexpected power-wave control error: \(error)")
                return "unexpected"
            }
        }
        return await group.next() ?? "missing-child"
    }
}

@Suite(.serialized, .timeLimit(.minutes(1)))
struct ClientSamplingPowerWaveControlCases {
    @Test func samplingCancellationWinsBeforeToolResultCapabilityRejection() async throws {
        let toolUse = try powerWaveJSON(#"{"type":"tool_use","id":"cancelled-call","name":"fixture","input":{}}"#)
        let input = try #require(try powerWaveJSON(#"{"s":{"method":"sampling/createMessage","params":{"messages":[],"maxTokens":8}}}"#).objectValue)

        let directCalls = Mutex(0)
        let directHandler: @Sendable (SamplingRequest) async throws -> SamplingResponse = { _ in
            directCalls.withLock { $0 += 1 }
            withUnsafeCurrentTask { $0?.cancel() }
            return SamplingResponse(content: toolUse, model: "fixture")
        }
        let directTransport = PowerWaveTransport()
        let directClient = Client(transport: directTransport, configuration: ClientConfiguration(sampling: directHandler))
        let directOutcome = await powerWaveOutcome {
            _ = try await directClient.answerInputRequests(input)
        }
        #expect(directOutcome == "cancelled")
        #expect(directCalls.withLock { $0 } == 1)
        #expect(directTransport.exchanges == 0)

        let wireCalls = Mutex(0)
        let wireHandler: @Sendable (SamplingRequest) async throws -> SamplingResponse = { _ in
            wireCalls.withLock { $0 += 1 }
            withUnsafeCurrentTask { $0?.cancel() }
            return SamplingResponse(content: toolUse, model: "fixture")
        }
        let terminal = #"{"jsonrpc":"2.0","id":$ID,"result":{"resultType":"input_required","requestState":"power-wave-cancel","inputRequests":{"s":{"method":"sampling/createMessage","params":{"messages":[],"maxTokens":8}}}}}"#
        let wireTransport = PowerWaveTransport([terminal])
        let wireClient = Client(transport: wireTransport, configuration: ClientConfiguration(sampling: wireHandler))
        let wireOutcome = await powerWaveOutcome {
            _ = try await wireClient.callTool("probe")
        }
        #expect(wireOutcome == "cancelled")
        #expect(wireCalls.withLock { $0 } == 1)
        #expect(wireTransport.exchanges == 1)
        print("A22C2D_POWER_WAVE_CASE sampling-cancellation-precedes-tool-result direct=cancelled directExchanges=0 directHost=1 wire=cancelled wireExchanges=1 wireHost=1")
    }
}
