// SPDX-License-Identifier: Apache-2.0
import Foundation
import JSON
import MCPClient

/// The state of a task as the server last reported it (`Task` / `DetailedTask`).
public struct TaskSnapshot: Sendable {
    public enum Status: String, Sendable {
        case working, inputRequired = "input_required", completed, cancelled, failed
        public var isTerminal: Bool { self == .completed || self == .cancelled || self == .failed }
    }

    public let taskId: String
    public let status: Status
    public let statusMessage: String?
    public let createdAt: String
    public let lastUpdatedAt: String
    /// `nil` when the server keeps the task without a time limit.
    public let ttlMs: Int?
    /// The server's suggested polling interval.
    public let pollIntervalMs: Int?
    /// The final `CallToolResult` of a `completed` task.
    public let result: ToolResult?
    /// The JSON-RPC error of a `failed` task.
    public let error: (code: Int, message: String, data: JSON?)?
    /// Outstanding input requests of an `input_required` task, by key.
    public let inputRequests: JSONObject?
    public let raw: JSON

    public init(_ raw: JSON) throws {
        guard let object = raw.objectValue, let taskId = object["taskId"]?.stringValue, !taskId.isEmpty,
              let status = object["status"]?.stringValue.flatMap(Status.init(rawValue:)),
              let createdAt = object["createdAt"]?.stringValue, let lastUpdatedAt = object["lastUpdatedAt"]?.stringValue
        else { throw ClientError.invalidResponse("task") }
        self.taskId = taskId; self.status = status; self.createdAt = createdAt; self.lastUpdatedAt = lastUpdatedAt
        statusMessage = object["statusMessage"]?.stringValue
        ttlMs = try? object["ttlMs"]?.numberValue?.integer(as: Int.self)
        pollIntervalMs = try? object["pollIntervalMs"]?.numberValue?.integer(as: Int.self)
        result = object["result"].map(ToolResult.init)
        if let error = object["error"]?.objectValue, let code = try? error["code"]?.numberValue?.integer(as: Int.self) {
            self.error = (code, error["message"]?.stringValue ?? "", error["data"])
        } else { error = nil }
        inputRequests = object["inputRequests"]?.objectValue
        self.raw = raw
    }
}

/// The outcome of a `tools/call` made through `TasksClient`.
public enum ToolCallOutcome: Sendable {
    /// The server answered inline.
    case completed(ToolResult)
    /// The server created a task.
    case task(TaskSnapshot)
}

public enum TasksClientError: Error, Sendable, Equatable {
    /// The client configuration does not declare `io.modelcontextprotocol/tasks`, so the
    /// server would never create tasks for it.
    case extensionNotDeclared
}

/// The client side of the Tasks extension (`io.modelcontextprotocol/tasks`, 2026-07-28).
///
/// Declare the extension in the client configuration (`TasksClient.declaration`). Tool
/// calls may then return a task; `wait` polls it at the server's `pollIntervalMs`,
/// answers input requests with the client's handlers through `tasks/update`, and returns
/// the terminal state. `follow` receives `notifications/tasks` over `subscriptions/listen`
/// instead of polling. Cancelling a waiting call stops waiting; it does not cancel the
/// task on the server, which `cancel` does.
public struct TasksClient: Sendable {
    public static let extensionIdentifier = "io.modelcontextprotocol/tasks"
    /// Add to `ClientConfiguration.extensions` to declare the extension.
    public static var declaration: (String, JSON) { (extensionIdentifier, .object(try! JSONObject())) }

    public let client: Client
    /// Bounds for the server's suggested polling interval.
    public var pollingBounds: ClosedRange<Duration>

    public init(client: Client, pollingBounds: ClosedRange<Duration> = .milliseconds(50)...(.seconds(30))) {
        self.client = client; self.pollingBounds = pollingBounds
    }

    /// Whether the server declares the extension (from `server/discover`).
    public static func isSupported(by server: ServerDescription) -> Bool {
        server.extensionSettings(extensionIdentifier) != nil
    }

    // MARK: Requests

    /// `tools/call` that may create a task.
    public func callTool(_ name: String, arguments: JSON? = nil) async throws -> ToolCallOutcome {
        try requireDeclaration()
        let result = try await client.callTool(name, arguments: arguments)
        return result.resultType == "task" ? .task(try TaskSnapshot(result.raw)) : .completed(result)
    }

    /// `tasks/get`. Rejects a response whose task ID differs from the requested ID.
    public func get(_ taskId: String) async throws -> TaskSnapshot {
        try requireDeclaration()
        let snapshot = try TaskSnapshot(try await client.request("tasks/get", params: [JSONMember("taskId", value: .string(taskId))], name: taskId))
        guard snapshot.taskId.utf8.elementsEqual(taskId.utf8) else {
            throw ClientError.invalidResponse("task ID does not match request")
        }
        return snapshot
    }

    /// `tasks/update` with responses by input key.
    public func update(_ taskId: String, inputResponses: JSON) async throws {
        try requireDeclaration()
        _ = try await client.request("tasks/update", params: [JSONMember("taskId", value: .string(taskId)),
                                                              JSONMember("inputResponses", value: inputResponses)], name: taskId)
    }

    /// `tasks/cancel`.
    public func cancel(_ taskId: String) async throws {
        try requireDeclaration()
        _ = try await client.request("tasks/cancel", params: [JSONMember("taskId", value: .string(taskId))], name: taskId)
    }

    // MARK: Waiting

    /// Polls until the task is terminal and returns that state. Input requests are answered
    /// once per key with the client's handlers; `onUpdate` sees every polled state.
    public func wait(for task: TaskSnapshot, onUpdate: (@Sendable (TaskSnapshot) async -> Void)? = nil) async throws -> TaskSnapshot {
        var current = task
        var answered: Set<String> = []
        while true {
            await onUpdate?(current)
            if current.status.isTerminal { return current }
            if current.status == .inputRequired, let requests = current.inputRequests {
                let fresh = try JSONObject(members: requests.members.filter { !answered.contains($0.key.string) })
                if !fresh.isEmpty {
                    let responses = try await client.answerInputRequests(fresh)
                    try await update(current.taskId, inputResponses: responses)
                    answered.formUnion(fresh.members.map(\.key.string))
                }
            }
            try await Task.sleep(for: interval(current))
            current = try await get(current.taskId)
        }
    }

    /// Calls a tool and, if the server created a task, waits for its terminal state.
    /// A `failed` task throws `ClientError.server`; a `cancelled` one throws `CancellationError`.
    public func callToolToCompletion(_ name: String, arguments: JSON? = nil) async throws -> ToolResult {
        switch try await callTool(name, arguments: arguments) {
        case .completed(let result): return result
        case .task(let task):
            let final = try await wait(for: task)
            switch final.status {
            case .completed:
                guard let result = final.result else { throw ClientError.invalidResponse("completed task without result") }
                return result
            case .failed:
                let error = final.error
                throw ClientError.server(code: error?.code ?? -32603, message: error?.message ?? "task failed", data: error?.data)
            default: throw CancellationError()
            }
        }
    }

    /// Follows tasks through `notifications/tasks` until every task the server agreed to
    /// report is terminal, and returns their final states. Unknown and foreign IDs that the
    /// server omits from its acknowledgement are absent from the result. Invalid task-ID
    /// acknowledgements, events outside the agreed set, or incomplete normal completion
    /// throw `ClientError.invalidResponse`. IDs are compared without Unicode normalization.
    /// An agreement that cannot be represented by the String-keyed result is rejected.
    public func follow(_ taskIds: [String], onUpdate: (@Sendable (TaskSnapshot) async -> Void)? = nil) async throws -> [String: TaskSnapshot] {
        try requireDeclaration()
        let filter = SubscriptionFilter(extensions: ["taskIds": .array(taskIds.map(JSON.string))])
        let state = FollowState(requested: taskIds)
        let (done, signal) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        // The listen call runs as a child task; once every agreed task is terminal the
        // parent cancels it, which ends the subscription on the transport.
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { [client] in
                defer { signal.finish() }
                try await client.listen(filter) { event in
                    switch event {
                    case .acknowledged(let agreed):
                        if try await state.agree(agreed) { signal.finish() }
                    case .notification(let method, let params) where method == "notifications/tasks":
                        let snapshot = try TaskSnapshot(params)
                        try await state.admit(snapshot)
                        await onUpdate?(snapshot)
                        if await state.record(snapshot) { signal.finish() }
                    default: break
                    }
                }
            }
            for await _ in done {}
            if await state.isDone {
                // Every final state is in hand. Preserve invalid-response failures
                // observed during delivery, but tolerate the intentional transport teardown.
                group.cancelAll()
                do { try await group.waitForAll() }
                catch ClientError.invalidResponse(let reason) { throw ClientError.invalidResponse(reason) }
                catch {}
            } else {
                try await group.waitForAll()
            }
        }
        try Task.checkCancellation()
        return try await state.result()
    }

    // MARK: Helpers

    private func requireDeclaration() throws {
        guard client.configuration.extensions[Self.extensionIdentifier] != nil else { throw TasksClientError.extensionNotDeclared }
    }

    private func interval(_ task: TaskSnapshot) -> Duration {
        let suggested = Duration.milliseconds(task.pollIntervalMs ?? 1000)
        return min(max(suggested, pollingBounds.lowerBound), pollingBounds.upperBound)
    }
}

private actor FollowState {
    // String equality is canonically equivalent; protocol IDs are exact bytes.
    private let requested: Set<[UInt8]>
    private var agreed: Set<[UInt8]>?
    private var finals: [String: TaskSnapshot] = [:]

    init(requested: [String]) {
        self.requested = Set(requested.map { Array($0.utf8) })
    }

    /// Returns true when there is nothing (left) to follow.
    func agree(_ raw: JSON) throws -> Bool {
        guard agreed == nil, let object = raw.objectValue else {
            throw ClientError.invalidResponse("invalid task acknowledgement")
        }
        // The server omits taskIds when no requested task was agreed.
        var ids: [String] = []
        if let value = object["taskIds"] {
            guard let values = value.arrayValue else {
                throw ClientError.invalidResponse("invalid acknowledged task IDs")
            }
            for value in values {
                guard let id = value.stringValue, !id.isEmpty else {
                    throw ClientError.invalidResponse("invalid acknowledged task IDs")
                }
                ids.append(id)
            }
        }
        let exact = Set(ids.map { Array($0.utf8) })
        guard exact.isSubset(of: requested) else {
            throw ClientError.invalidResponse("acknowledged unrequested task ID")
        }
        // Do not silently collapse two distinct IDs in [String: TaskSnapshot].
        guard Set(ids).count == exact.count else {
            throw ClientError.invalidResponse("acknowledged task IDs collide in the public result")
        }
        agreed = exact
        return isDone
    }

    /// Admission precedes any host callback and any retained terminal state.
    func admit(_ snapshot: TaskSnapshot) throws {
        guard let agreed, agreed.contains(Array(snapshot.taskId.utf8)) else {
            throw ClientError.invalidResponse("task event outside acknowledged IDs")
        }
    }

    func record(_ snapshot: TaskSnapshot) -> Bool {
        if snapshot.status.isTerminal { finals[snapshot.taskId] = snapshot }
        return isDone
    }
    var isDone: Bool {
        guard let agreed else { return false }
        // Every recorded task was admitted; distinct agreed IDs are representable.
        return finals.count == agreed.count
    }

    func result() throws -> [String: TaskSnapshot] {
        guard isDone else {
            throw ClientError.invalidResponse("task follow ended before all agreed tasks were terminal")
        }
        return finals
    }
}
