// SPDX-License-Identifier: Apache-2.0
import Foundation
import Synchronization
import Testing
import JSON
import MCPClient
import MCPProtocol
import MCPTasksClient

private func taskConsumerJSON(_ text: String) throws -> JSON {
    try WireCodec.parse(Array(text.utf8), limits: .balanced).result
}

private struct TaskConsumerStep: Sendable {
    let method: String
    let name: String?
    let params: String
    // Complete wire frames; @ID@ is replaced by the actual request ID.
    let frames: [String]
    init(_ method: String, name: String? = nil, params: String, frames: [String]) {
        self.method = method; self.name = name; self.params = params; self.frames = frames
    }
}

private final class TaskConsumerScript: ClientTransport, Sendable {
    let steps: [TaskConsumerStep]
    private let position = Mutex(0)
    init(_ steps: [TaskConsumerStep]) { self.steps = steps }
    var count: Int { position.withLock { $0 } }
    func exchange(_ request: OutgoingRequest, receive: @escaping @Sendable (Data) async throws -> Void) async throws {
        let index = position.withLock { n in let i = n; n += 1; return i }
        let step = try #require(steps.indices.contains(index) ? steps[index] : nil)
        let body = try #require(try taskConsumerJSON(String(decoding: request.body, as: UTF8.self)).objectValue)
        let params = try #require(body["params"]?.objectValue)
        let expected = try #require(try taskConsumerJSON(step.params).objectValue)
        let meta = try #require(params["_meta"]?.objectValue)
        #expect(request.method == step.method && body["method"]?.stringValue == step.method && request.name == step.name)
        #expect(body["id"] == request.id.value && body["jsonrpc"]?.stringValue == "2.0")
        #expect(meta["io.modelcontextprotocol/protocolVersion"]?.stringValue == "2026-07-28")
        #expect(meta["io.modelcontextprotocol/clientCapabilities"]?.objectValue?["extensions"]?.objectValue?[TasksClient.extensionIdentifier] == (try taskConsumerJSON("{}")))
        #expect(params.count == expected.count + 1)
        for member in expected { #expect(params[member.key.string] == member.value) }
        let id = String(decoding: try WireCodec.write(request.id.value, limits: .balanced).result, as: UTF8.self)
        for frame in step.frames {
            try await receive(Data(frame.replacingOccurrences(of: "@ID@", with: id).utf8))
        }
    }
}

private func taskConsumerClient(_ transport: TaskConsumerScript) -> TasksClient {
    let (key, value) = TasksClient.declaration
    return TasksClient(client: Client(transport: transport, configuration: .init(extensions: [key:value])),
                       pollingBounds: .zero ... .zero)
}

private func taskReply(_ result: String) -> String {
    #"{"jsonrpc":"2.0","id":@ID@,"result":\#(result)}"#
}

private func snapshot(_ id: String, status: String, resultType: String = "complete", extra: String = "") -> String {
    #"{"resultType":"\#(resultType)","taskId":"\#(id)","status":"\#(status)","createdAt":"2026-07-28T00:00:00Z","lastUpdatedAt":"2026-07-28T00:00:01Z","ttlMs":null,"pollIntervalMs":50\#(extra)}"#
}

private let taskConsumerResult = #""result":{"resultType":"complete","content":[{"type":"text","text":"finished"}],"structuredContent":{"count":1}}"#
private func taskAck(_ ids: String) -> String {
    #"{"jsonrpc":"2.0","method":"notifications/subscriptions/acknowledged","params":{"_meta":{"io.modelcontextprotocol/subscriptionId":@ID@},"notifications":{"taskIds":\#(ids)}}}"#
}
private func taskEvent(_ id: String, status: String, extra: String = "") -> String {
    #"{"jsonrpc":"2.0","method":"notifications/tasks","params":{"_meta":{"io.modelcontextprotocol/subscriptionId":@ID@},"taskId":"\#(id)","status":"\#(status)","createdAt":"2026-07-28T00:00:00Z","lastUpdatedAt":"2026-07-28T00:00:01Z","ttlMs":null,"pollIntervalMs":50\#(extra)}}"#
}
private let taskClose = #"{"jsonrpc":"2.0","id":@ID@,"result":{"resultType":"complete","_meta":{"io.modelcontextprotocol/subscriptionId":@ID@}}}"#

@Suite(.serialized) struct PublicTasksConsumerContractCases {
    @Test func tasksConsumerInlineAndDeferredOutcomesPreserveResult() async throws {
        let inline = #"{"resultType":"complete","content":[{"type":"text","text":"inline"}],"isError":false,"structuredContent":{"count":0}}"#
        let created = snapshot("t1", status: "working", resultType: "task")
        let final = snapshot("t1", status: "completed", extra: "," + taskConsumerResult)
        let script = TaskConsumerScript([
            .init("tools/call", name: "inline", params: #"{"name":"inline"}"#, frames: [taskReply(inline)]),
            .init("tools/call", name: "deferred", params: #"{"name":"deferred","arguments":{"x":1}}"#, frames: [taskReply(created)]),
            .init("tasks/get", name: "t1", params: #"{"taskId":"t1"}"#, frames: [taskReply(final)])
        ])
        let tasks = taskConsumerClient(script)
        guard case .completed(let result) = try await tasks.callTool("inline") else { Issue.record("expected inline completion"); return }
        let expectedRaw1 = try taskConsumerJSON(inline)
        #expect(result.raw == expectedRaw1 && result.text == "inline" && !result.isError)
        guard case .task(let task) = try await tasks.callTool("deferred", arguments: taskConsumerJSON(#"{"x":1}"#)) else {
            Issue.record("expected task"); return
        }
        #expect(task.taskId == "t1" && task.status == .working && task.ttlMs == nil && task.pollIntervalMs == 50)
        #expect(task.raw == (try taskConsumerJSON(created)))
        let updates = Mutex<[TaskSnapshot.Status]>([])
        let terminal = try await tasks.wait(for: task) { update in updates.withLock { $0.append(update.status) } }
        #expect(updates.withLock { $0 } == [.working,.completed])
        #expect(terminal.raw == (try taskConsumerJSON(final)))
        let expectedRaw2 = try taskConsumerJSON(#"{"count":1}"#)
        #expect(terminal.result?.text == "finished" && terminal.result?.structuredContent == expectedRaw2)
        #expect(script.count == 3)
    }

    @Test func tasksConsumerExplicitCancelAndTypedServerFailure() async throws {
        let failed = snapshot("t1", status: "failed", resultType: "task", extra: #","error":{"code":-32001,"message":"job failed","data":{"reason":"fixture"}}"#)
        let script = TaskConsumerScript([
            .init("tasks/cancel", name: "t0", params: #"{"taskId":"t0"}"#, frames: [taskReply(#"{"resultType":"complete"}"#)]),
            .init("tools/call", name: "fail", params: #"{"name":"fail"}"#, frames: [taskReply(failed)])
        ])
        let tasks = taskConsumerClient(script)
        try await tasks.cancel("t0")
        let expected = ClientError.server(code: -32001, message: "job failed", data: try taskConsumerJSON(#"{"reason":"fixture"}"#))
        await #expect(throws: expected) { _ = try await tasks.callToolToCompletion("fail") }
        #expect(script.count == 2)
    }

    @Test func tasksConsumerAllRequestEntrypointsRequireDeclarationBeforeWire() async throws {
        let script = TaskConsumerScript([])
        let tasks = TasksClient(client: Client(transport: script))
        await #expect(throws: TasksClientError.extensionNotDeclared) { _ = try await tasks.callTool("x") }
        await #expect(throws: TasksClientError.extensionNotDeclared) { _ = try await tasks.get("t") }
        await #expect(throws: TasksClientError.extensionNotDeclared) { try await tasks.update("t", inputResponses: taskConsumerJSON("{}")) }
        await #expect(throws: TasksClientError.extensionNotDeclared) { try await tasks.cancel("t") }
        await #expect(throws: TasksClientError.extensionNotDeclared) { _ = try await tasks.follow(["t"]) }
        #expect(script.count == 0)
    }

    @Test func tasksConsumerGetCannotReturnDifferentTaskIdentity() async throws {
        let script = TaskConsumerScript([.init("tasks/get", name: "requested", params: #"{"taskId":"requested"}"#,
            frames: [taskReply(snapshot("foreign", status: "working"))])])
        do {
            _ = try await taskConsumerClient(script).get("requested")
            Issue.record("tasks/get returned another task")
        } catch ClientError.invalidResponse(_) {}
        catch { Issue.record("unexpected error category: \(error)") }
        #expect(script.count == 1)
    }

    @Test func tasksConsumerFollowAgreedSubsetCompletesWithoutPolling() async throws {
        let script = TaskConsumerScript([.init("subscriptions/listen", params: #"{"notifications":{"taskIds":["t1","unknown"]}}"#,
            frames: [taskAck(#"["t1"]"#), taskEvent("t1", status: "working"),
                     taskEvent("t1", status: "completed", extra: "," + taskConsumerResult), taskClose])])
        let updates = Mutex<[String]>([])
        let finals = try await taskConsumerClient(script).follow(["t1","unknown"]) { task in updates.withLock { $0.append(task.taskId + ":" + task.status.rawValue) } }
        #expect(updates.withLock { $0 } == ["t1:working","t1:completed"])
        #expect(Set(finals.keys) == ["t1"] && finals["t1"]?.result?.text == "finished")
        #expect(script.count == 1)
    }

    @Test func tasksConsumerFollowDoesNotExposeUnacknowledgedTask() async throws {
        let script = TaskConsumerScript([.init("subscriptions/listen", params: #"{"notifications":{"taskIds":["t1","t2"]}}"#,
            frames: [taskAck(#"["t1"]"#), taskEvent("t2", status: "completed", extra: "," + taskConsumerResult),
                     taskEvent("t1", status: "completed", extra: "," + taskConsumerResult), taskClose])])
        let updates = Mutex<[String]>([])
        do {
            let finals = try await taskConsumerClient(script).follow(["t1","t2"]) { task in updates.withLock { $0.append(task.taskId) } }
            // Ignore an unsolicited extension member or reject it before callback;
            // either policy must never expose or retain the unagreed task.
            #expect(Set(finals.keys) == ["t1"])
            #expect(finals["t1"]?.status == .completed)
        } catch ClientError.invalidResponse(_) {}
        catch { Issue.record("unexpected error category: \(error)") }
        #expect(!updates.withLock { $0 }.contains("t2"))
        #expect(script.count == 1)
    }

    @Test func tasksConsumerFollowCannotReturnSuccessWithMissingAgreedFinal() async throws {
        let script = TaskConsumerScript([.init("subscriptions/listen", params: #"{"notifications":{"taskIds":["t1","t2"]}}"#,
            frames: [taskAck(#"["t1","t2"]"#), taskEvent("t1", status: "completed", extra: "," + taskConsumerResult), taskClose])])
        do {
            _ = try await taskConsumerClient(script).follow(["t1","t2"])
            Issue.record("follow returned success without every agreed terminal state")
        } catch ClientError.invalidResponse(_) {}
        catch { Issue.record("unexpected error category: \(error)") }
        #expect(script.count == 1)
    }
}

// Additional GREEN1 boundary witnesses. The seven RED2 tests above are
// retained byte-for-byte; these test the precise admission policy.
@Suite(.serialized) struct PublicTasksConsumerBoundaryCases {
    @Test func tasksGetRequiresByteExactIdentity() async throws {
        let requested = "\u{65}\u{301}"
        let other = "\u{E9}"
        #expect(requested == other)
        #expect(!requested.utf8.elementsEqual(other.utf8))
        let script = TaskConsumerScript([.init("tasks/get", name: requested,
            params: #"{"taskId":"e\u0301"}"#,
            frames: [taskReply(snapshot(other, status: "working"))])])
        await #expect(throws: ClientError.invalidResponse("task ID does not match request")) {
            _ = try await taskConsumerClient(script).get(requested)
        }
        #expect(script.count == 1)
    }

    @Test func tasksFollowRejectsExpandedOrMalformedAcknowledgement() async throws {
        for ids in [#"["t1","foreign"]"#, #"["t1",7]"#, #""t1""#] {
            let script = TaskConsumerScript([.init("subscriptions/listen",
                params: #"{"notifications":{"taskIds":["t1"]}}"#,
                frames: [taskAck(ids), taskClose])])
            let updates = Mutex<[String]>([])
            do {
                _ = try await taskConsumerClient(script).follow(["t1"]) { task in
                    updates.withLock { $0.append(task.taskId) }
                }
                Issue.record("invalid task acknowledgement was accepted")
            } catch ClientError.invalidResponse(_) {}
            catch { Issue.record("unexpected error category: \(error)") }
            #expect(updates.withLock { $0 }.isEmpty)
            #expect(script.count == 1)
        }
    }

    @Test func tasksFollowAllowsEmptyAgreementWithoutPollingOrRemoteCancel() async throws {
        let omitted = #"{"jsonrpc":"2.0","method":"notifications/subscriptions/acknowledged","params":{"_meta":{"io.modelcontextprotocol/subscriptionId":@ID@},"notifications":{}}}"#
        for ack in [omitted, taskAck("[]")] {
            let script = TaskConsumerScript([.init("subscriptions/listen",
                params: #"{"notifications":{"taskIds":["unknown"]}}"#,
                frames: [ack, taskClose])])
            let updates = Mutex(0)
            let finals = try await taskConsumerClient(script).follow(["unknown"]) { _ in
                updates.withLock { $0 += 1 }
            }
            #expect(finals.isEmpty)
            #expect(updates.withLock { $0 } == 0)
            #expect(script.count == 1)
        }
    }

    @Test func tasksFollowRequiresByteExactEventMembership() async throws {
        let requested = "\u{65}\u{301}"
        let foreign = "\u{E9}"
        let script = TaskConsumerScript([.init("subscriptions/listen",
            params: #"{"notifications":{"taskIds":["e\u0301"]}}"#,
            frames: [taskAck(#"["e\u0301"]"#),
                     taskEvent(foreign, status: "completed", extra: "," + taskConsumerResult),
                     taskClose])])
        let updates = Mutex<[String]>([])
        await #expect(throws: ClientError.invalidResponse("task event outside acknowledged IDs")) {
            _ = try await taskConsumerClient(script).follow([requested]) { task in
                updates.withLock { $0.append(task.taskId) }
            }
        }
        #expect(updates.withLock { $0 }.isEmpty)
        #expect(script.count == 1)
    }

    @Test func tasksFollowRejectsAgreementNotRepresentableByPublicDictionary() async throws {
        let requested = ["\u{65}\u{301}", "\u{E9}"]
        let script = TaskConsumerScript([.init("subscriptions/listen",
            params: #"{"notifications":{"taskIds":["e\u0301","\u00e9"]}}"#,
            frames: [taskAck(#"["e\u0301","\u00e9"]"#), taskClose])])
        await #expect(throws: ClientError.invalidResponse("acknowledged task IDs collide in the public result")) {
            _ = try await taskConsumerClient(script).follow(requested)
        }
        #expect(script.count == 1)
    }
}

// A2.3.6a — validate detailed state before projecting or delivering it.
// Creation returns a Task, not necessarily a DetailedTask.
private func taskClosureInvalid(_ label: String, _ body: () async throws -> Void) async {
    do { try await body(); Issue.record("accepted invalid task state: \(label)") }
    catch ClientError.invalidResponse(_) {}
    catch { Issue.record("unexpected task error (\(label)): \(error)") }
}

private func taskClosureGet(_ result: String) -> TaskConsumerScript {
    TaskConsumerScript([.init("tasks/get", name: "t1", params: #"{"taskId":"t1"}"#,
        frames: [taskReply(result)])])
}

@Suite(.serialized) struct PublicTasksStateClosureCases {
    @Test func taskStateRejectsMalformedRequiredAndOptionalFields() async throws {
        let valid = snapshot("t1", status: "working")
        let cases: [(String, String)] = [
            ("missing ttl", valid.replacingOccurrences(of: #","ttlMs":null"#, with: "")),
            ("negative ttl", valid.replacingOccurrences(of: #""ttlMs":null"#, with: #""ttlMs":-1"#)),
            ("fractional ttl", valid.replacingOccurrences(of: #""ttlMs":null"#, with: #""ttlMs":1.5"#)),
            ("string ttl", valid.replacingOccurrences(of: #""ttlMs":null"#, with: #""ttlMs":"0""#)),
            ("boolean ttl", valid.replacingOccurrences(of: #""ttlMs":null"#, with: #""ttlMs":true"#)),
            ("negative poll", valid.replacingOccurrences(of: #""pollIntervalMs":50"#, with: #""pollIntervalMs":-1"#)),
            ("fractional poll", valid.replacingOccurrences(of: #""pollIntervalMs":50"#, with: #""pollIntervalMs":1.5"#)),
            ("null poll", valid.replacingOccurrences(of: #""pollIntervalMs":50"#, with: #""pollIntervalMs":null"#)),
            ("numeric statusMessage", snapshot("t1", status: "working", extra: #","statusMessage":7"#)),
            ("null statusMessage", snapshot("t1", status: "working", extra: #","statusMessage":null"#))
        ]
        for (label, result) in cases {
            #expect(result != valid)
            let script = taskClosureGet(result)
            await taskClosureInvalid(label) { _ = try await taskConsumerClient(script).get("t1") }
            #expect(script.count == 1)
        }
    }

    @Test func taskDetailedCompletedStateRejectsMissingOrMalformedResult() async throws {
        for (label, extra) in [
            ("missing", ""), ("null", #","result":null"#),
            ("scalar", #","result":"done""#), ("missing content", #","result":{"resultType":"complete"}"#),
            ("wrong content type", #","result":{"resultType":"complete","content":"done"}"#),
            ("wrong result discriminator", #","result":{"resultType":"task","content":[]}"#)
        ] {
            let script = taskClosureGet(snapshot("t1", status: "completed", extra: extra))
            await taskClosureInvalid("completed result \(label)") { _ = try await taskConsumerClient(script).get("t1") }
            #expect(script.count == 1)
        }
    }

    @Test func taskDetailedFailedStateRejectsMissingOrMalformedError() async throws {
        for (label, extra) in [
            ("missing", ""), ("null", #","error":null"#),
            ("array", #","error":[]"#),
            ("missing code", #","error":{"message":"failed"}"#),
            ("fractional code", #","error":{"code":1.5,"message":"failed"}"#),
            ("string code", #","error":{"code":"-32603","message":"failed"}"#),
            ("missing message", #","error":{"code":-32603}"#),
            ("numeric message", #","error":{"code":-32603,"message":7}"#)
        ] {
            let script = taskClosureGet(snapshot("t1", status: "failed", extra: extra))
            await taskClosureInvalid("failed error \(label)") { _ = try await taskConsumerClient(script).get("t1") }
            #expect(script.count == 1)
        }
    }

    @Test func taskDetailedStateRejectsContradictoryPayloadsAndMalformedInputMap() async throws {
        let result = "," + taskConsumerResult
        let error = #","error":{"code":-32001,"message":"failed"}"#
        let inputs = #","inputRequests":{}"#
        for (status, extra) in [
            ("working", result), ("working", error),
            ("cancelled", result), ("cancelled", error),
            ("completed", result + error), ("failed", error + result),
            ("completed", result + inputs),
            ("input_required", ""), ("input_required", #","inputRequests":null"#),
            ("input_required", #","inputRequests":[]"#),
            ("input_required", inputs + result)
        ] {
            let script = taskClosureGet(snapshot("t1", status: status, extra: extra))
            await taskClosureInvalid("contradictory \(status): \(extra)") { _ = try await taskConsumerClient(script).get("t1") }
            #expect(script.count == 1)
        }
    }

    @Test func taskDetailedValidStatesRetainRawAndOptionalValues() async throws {
        let error = #","error":{"code":-32001,"message":"failed","data":{"reason":"fixture"}}"#
        let rows: [(TaskSnapshot.Status, String)] = [
            (.working, snapshot("t1", status: "working").replacingOccurrences(of: #","pollIntervalMs":50"#, with: "")),
            (.inputRequired, snapshot("t1", status: "input_required", extra: #","inputRequests":{}"#)),
            (.completed, snapshot("t1", status: "completed", extra: "," + taskConsumerResult)),
            (.failed, snapshot("t1", status: "failed", extra: error)),
            (.cancelled, snapshot("t1", status: "cancelled"))
        ]
        for (status, raw) in rows {
            let script = taskClosureGet(raw)
            let task = try await taskConsumerClient(script).get("t1")
            let expected = try taskConsumerJSON(raw)
            #expect(task.status == status && task.taskId == "t1")
            #expect(task.raw == expected)
            #expect(task.ttlMs == nil && script.count == 1)
            switch status {
            case .working: #expect(task.pollIntervalMs == nil)
            case .inputRequired: #expect(task.inputRequests?.isEmpty == true)
            case .completed: #expect(task.result?.text == "finished")
            case .failed:
                #expect(task.error?.code == -32001 && task.error?.message == "failed")
                #expect(task.error?.data?.objectValue?["reason"]?.stringValue == "fixture")
            case .cancelled: #expect(task.result == nil && task.error == nil)
            }
        }
    }

    @Test func taskCreationPreservesMinimalHandleWithoutDemandingDetailedFields() async throws {
        let raw = snapshot("t1", status: "working", resultType: "task")
        let script = TaskConsumerScript([.init("tools/call", name: "start", params: #"{"name":"start"}"#,
            frames: [taskReply(raw)])])
        guard case .task(let task) = try await taskConsumerClient(script).callTool("start") else {
            Issue.record("expected a minimal Task handle"); return
        }
        let expected = try taskConsumerJSON(raw)
        #expect(task.raw == expected && task.status == .working)
        #expect(task.result == nil && task.error == nil && task.inputRequests == nil)
        #expect(script.count == 1)
    }

    @Test func taskRequestsRejectNonCompleteExtensionAcknowledgements() async throws {
        let wrong = #"{"resultType":"task"}"#
        let script = TaskConsumerScript([
            .init("tasks/get", name: "t1", params: #"{"taskId":"t1"}"#,
                frames: [taskReply(snapshot("t1", status: "working", resultType: "task"))]),
            .init("tasks/update", name: "t1", params: #"{"taskId":"t1","inputResponses":{}}"#, frames: [taskReply(wrong)]),
            .init("tasks/cancel", name: "t1", params: #"{"taskId":"t1"}"#, frames: [taskReply(wrong)])
        ])
        let tasks = taskConsumerClient(script)
        await taskClosureInvalid("tasks/get discriminator") { _ = try await tasks.get("t1") }
        await taskClosureInvalid("tasks/update discriminator") { try await tasks.update("t1", inputResponses: taskConsumerJSON("{}")) }
        await taskClosureInvalid("tasks/cancel discriminator") { try await tasks.cancel("t1") }
        #expect(script.count == 3)
    }

    @Test func taskFollowRejectsMalformedDetailedEventBeforeHostCallback() async throws {
        let script = TaskConsumerScript([.init("subscriptions/listen", params: #"{"notifications":{"taskIds":["t1"]}}"#,
            frames: [taskAck(#"["t1"]"#), taskEvent("t1", status: "completed", extra: #","result":null"#), taskClose])])
        let updates = Mutex(0)
        await taskClosureInvalid("completed notification without result object") {
            _ = try await taskConsumerClient(script).follow(["t1"]) { _ in updates.withLock { $0 += 1 } }
        }
        #expect(updates.withLock { $0 } == 0)
        #expect(script.count == 1)
    }

    @Test func taskFollowRejectsTerminalRegressionBeforeCallbackWhileAnotherTaskIsPending() async throws {
        let completed = taskEvent("t1", status: "completed", extra: "," + taskConsumerResult)
        let later = [
            taskEvent("t1", status: "working"),
            taskEvent("t1", status: "failed", extra: #","error":{"code":-32001,"message":"changed"}"#),
            taskEvent("t1", status: "completed", extra: #","result":{"resultType":"complete","content":[{"type":"text","text":"changed"}]}"#)
        ]
        for invalid in later {
            let script = TaskConsumerScript([.init("subscriptions/listen",
                params: #"{"notifications":{"taskIds":["t1","t2"]}}"#,
                frames: [taskAck(#"["t1","t2"]"#), completed, invalid,
                         taskEvent("t2", status: "completed", extra: "," + taskConsumerResult), taskClose])])
            let updates = Mutex<[String]>([])
            await taskClosureInvalid("changed terminal task") {
                _ = try await taskConsumerClient(script).follow(["t1","t2"]) { task in
                    updates.withLock { $0.append(task.taskId + ":" + task.status.rawValue) }
                }
            }
            #expect(updates.withLock { $0 } == ["t1:completed"])
            #expect(script.count == 1)
        }
    }

    @Test func taskFollowAllowsIdenticalTerminalReplayWhileAnotherTaskIsPending() async throws {
        let completed = taskEvent("t1", status: "completed", extra: "," + taskConsumerResult)
        let script = TaskConsumerScript([.init("subscriptions/listen",
            params: #"{"notifications":{"taskIds":["t1","t2"]}}"#,
            frames: [taskAck(#"["t1","t2"]"#), completed, completed,
                     taskEvent("t2", status: "completed", extra: "," + taskConsumerResult), taskClose])])
        let result = try await taskConsumerClient(script).follow(["t1","t2"])
        #expect(Set(result.keys) == ["t1","t2"])
        #expect(result.values.allSatisfy { $0.status == .completed && $0.result?.text == "finished" })
        #expect(script.count == 1)
    }
}

// GREEN3b — public projection limits and base/detailed admission controls.
@Suite(.serialized) struct PublicTasksAdmissionCases {
    @Test func taskStateRejectsUnrepresentableIntegerProjections() async throws {
        let valid = snapshot("t1", status: "working")
        let huge = "9223372036854775808"
        for (label, result) in [
            ("ttl overflow", valid.replacingOccurrences(of: #""ttlMs":null"#, with: "\"ttlMs\":" + huge)),
            ("poll overflow", valid.replacingOccurrences(of: #""pollIntervalMs":50"#, with: "\"pollIntervalMs\":" + huge)),
            ("error code overflow", snapshot("t1", status: "failed", extra: #","error":{"code":\#(huge),"message":"failed"}"#))
        ] {
            let script = taskClosureGet(result)
            await taskClosureInvalid(label) { _ = try await taskConsumerClient(script).get("t1") }
            #expect(script.count == 1)
        }
    }

    @Test func taskStatePreservesRepresentableIntegralValuesAndLegacyCompletion() async throws {
        let raw = snapshot("t1", status: "working")
            .replacingOccurrences(of: #""resultType":"complete","#, with: "")
            .replacingOccurrences(of: #""ttlMs":null"#, with: #""ttlMs":0.0"#)
            .replacingOccurrences(of: #""pollIntervalMs":50"#, with: "\"pollIntervalMs\":" + String(Int.max))
        let script = taskClosureGet(raw)
        let state = try await taskConsumerClient(script).get("t1")
        #expect(state.ttlMs == 0)
        #expect(state.pollIntervalMs == Int.max)
        #expect(state.raw.objectValue?["resultType"]?.stringValue == "complete")
        #expect(script.count == 1)
    }

    @Test func taskCreationAllowsMinimalHandlesButRejectsMalformedPresentDetails() async throws {
        // A creation handle need not be a DetailedTask, even when already
        // terminal or input_required. Do not manufacture details.
        for status in [TaskSnapshot.Status.completed, .failed, .inputRequired, .cancelled] {
            let raw = snapshot("t1", status: status.rawValue, resultType: "task")
            let script = TaskConsumerScript([.init("tools/call", name: "start", params: #"{"name":"start"}"#,
                frames: [taskReply(raw)])])
            guard case .task(let task) = try await taskConsumerClient(script).callTool("start") else {
                Issue.record("expected minimal task handle"); continue
            }
            #expect(task.status == status)
            #expect(task.result == nil && task.error == nil && task.inputRequests == nil)
            #expect(script.count == 1)
        }
        for (status, extra) in [
            ("completed", #","result":null"#),
            ("failed", #","error":{"code":-32001}"#),
            ("input_required", #","inputRequests":null"#),
            ("working", "," + taskConsumerResult)
        ] {
            let raw = snapshot("t1", status: status, resultType: "task", extra: extra)
            let script = TaskConsumerScript([.init("tools/call", name: "start", params: #"{"name":"start"}"#,
                frames: [taskReply(raw)])])
            await taskClosureInvalid("malformed creation detail") { _ = try await taskConsumerClient(script).callTool("start") }
            #expect(script.count == 1)
        }
    }

    @Test func taskDetailedToolResultPreservesLegacyDiscriminatorAndArbitraryStructuredJSON() async throws {
        // Core's compatibility rule for absent resultType also applies to
        // the embedded ToolResult view; structuredContent may be any JSON.
        let extra = #","result":{"content":[],"isError":true,"structuredContent":[1,null,false]}"#
        let script = taskClosureGet(snapshot("t1", status: "completed", extra: extra))
        let state = try await taskConsumerClient(script).get("t1")
        let expected = try taskConsumerJSON("[1,null,false]")
        #expect(state.result?.resultType == "complete")
        #expect(state.result?.isError == true)
        #expect(state.result?.structuredContent == expected)
        #expect(script.count == 1)
        let invalid = taskClosureGet(snapshot("t1", status: "completed", extra: #","result":{"resultType":"complete","content":[],"isError":null}"#))
        await taskClosureInvalid("invalid tool error flag") { _ = try await taskConsumerClient(invalid).get("t1") }
        #expect(invalid.count == 1)
    }

    @Test func taskFollowRejectsResultDiscriminatorOnDetailedNotification() async throws {
        let script = TaskConsumerScript([.init("subscriptions/listen", params: #"{"notifications":{"taskIds":["t1"]}}"#,
            frames: [taskAck(#"["t1"]"#), taskEvent("t1", status: "completed", extra: "," + taskConsumerResult + #","resultType":"complete""#), taskClose])])
        let updates = Mutex(0)
        await taskClosureInvalid("notification discriminator") {
            _ = try await taskConsumerClient(script).follow(["t1"]) { _ in updates.withLock { $0 += 1 } }
        }
        #expect(updates.withLock { $0 } == 0)
        #expect(script.count == 1)
    }

    @Test func taskFollowAcceptsTerminalReplayWithDifferentEnvelopeMetadata() async throws {
        let first = taskEvent("t1", status: "completed", extra: "," + taskConsumerResult)
        let replay = first.replacingOccurrences(of: #""io.modelcontextprotocol/subscriptionId":@ID@"#,
            with: #""io.modelcontextprotocol/subscriptionId":@ID@,"example.org/trace":"replay""#)
        #expect(first != replay)
        let script = TaskConsumerScript([.init("subscriptions/listen",
            params: #"{"notifications":{"taskIds":["t1","t2"]}}"#,
            frames: [taskAck(#"["t1","t2"]"#), first, replay,
                     taskEvent("t2", status: "completed", extra: "," + taskConsumerResult), taskClose])])
        let updates = Mutex<[String]>([])
        let finals = try await taskConsumerClient(script).follow(["t1","t2"]) { task in
            updates.withLock { $0.append(task.taskId) }
        }
        #expect(Set(finals.keys) == ["t1","t2"])
        #expect(finals.values.allSatisfy { $0.status == .completed && $0.result?.text == "finished" })
        #expect(updates.withLock { $0 } == ["t1","t1","t2"])
        #expect(script.count == 1)
    }
}
