// SPDX-License-Identifier: Apache-2.0
import Foundation
import Synchronization
import Testing
import JSON
import MCPClient
import MCPProtocol

private enum SamplingFixtureError: Error, Sendable { case unexpectedExchange, host }
private enum SamplingPath: String, CaseIterable, Sendable { case wire, direct }
private func sampleJSON(_ text: String) throws -> JSON {
    try WireCodec.parse(Array(text.utf8), limits: .balanced).result
}
private func sampleObject(_ text: String) throws -> JSONObject { try #require(try sampleJSON(text).objectValue) }
private let sampleText = #"{"type":"text","text":"question"}"#
private let sampleImage = #"{"type":"image","data":"AQID","mimeType":"image/png"}"#
private let sampleAudio = #"{"type":"audio","data":"BAUG","mimeType":"audio/wav"}"#
private let sampleUse = #"{"type":"tool_use","id":"call-1","name":"fixture","input":{"opaque":[1,null]}}"#
private let sampleResult = #"{"type":"tool_result","toolUseId":"call-1","content":[{"type":"text","text":"result"}],"structuredContent":{"value":[1,null]}}"#
private let sampleAnswer = #"{"role":"assistant","content":{"type":"text","text":"answer"},"model":"fixture","stopReason":"endTurn"}"#
private func sampleMessage(_ role: String, _ content: String) -> String { #"{"role":"\#(role)","content":\#(content)}"# }
private func sampleParams(_ messages: String = "[]", tokens: String = "8", extra: String = "") -> String {
    #"{"messages":\#(messages),"maxTokens":\#(tokens)\#(extra)}"#
}

/// Finite public-API script, with actual IDs and recorded outgoing bodies.
/// A valid second reply exposes an erroneously admitted continuation.
private final class SamplingScript: ClientTransport, Sendable {
    private let replies: [String]
    private let rows = Mutex<[JSONObject]>([])
    init(_ replies: [String]) { self.replies = replies }
    var records: [JSONObject] { rows.withLock { $0 } }
    func exchange(_ request: OutgoingRequest, receive: @escaping @Sendable (Data) async throws -> Void) async throws {
        let body = try sampleObject(String(decoding: request.body, as: UTF8.self))
        #expect(body["id"] == request.id.value && request.method == "tools/call" && request.name == "probe")
        let index = rows.withLock { records in let i = records.count; records.append(body); return i }
        guard index < replies.count else { throw SamplingFixtureError.unexpectedExchange }
        let id = String(decoding: try WireCodec.write(request.id.value, limits: .balanced).result, as: UTF8.self)
        try await receive(Data(#"{"jsonrpc":"2.0","id":\#(id),"result":\#(replies[index])}"#.utf8))
    }
}

/// Test both ordinary MRTR and direct extension-owned input dispatch.
/// Expected error and trace distinguish request admission from host-result rejection.
private func samplingCase(_ label: String, params: String, expected: String = "success",
                          hostExpected: [String] = ["sampling"], rootsFirst: Bool = false,
                          enabled: Bool = true, hostThrows: Bool = false,
                          response: SamplingResponse? = nil, expectedAnswer: String = sampleAnswer,
                          authorityProbe: Bool = false,
                          project: @escaping @Sendable (SamplingRequest) -> Void = { _ in }) async throws {
    let raw = try sampleJSON(params)
    let entry = #"{"method":"sampling/createMessage","params":\#(params)}"#
    let input = rootsFirst ? #"{"r":{"method":"roots/list"},"s":\#(entry)}"# : #"{"s":\#(entry)}"#
    let map = try sampleObject(input)
    try #require(map.members.map(\.key.string) == (rootsFirst ? ["r", "s"] : ["s"]))
    let reply = try response ?? SamplingResponse.text("answer", model: "fixture")
    let expectedJSON = try sampleJSON(#"{"s":\#(expectedAnswer)}"#)
    for path in SamplingPath.allCases {
        let transport = SamplingScript(path == .wire ? [#"{"resultType":"input_required","requestState":"sampling-state","inputRequests":\#(input)}"#,
            #"{"resultType":"complete","content":[{"type":"text","text":"done"}]}"#] : [])
        let trace = Mutex<[String]>([])
        var configuration = ClientConfiguration(sampling: { request in
            trace.withLock { $0.append("sampling") }
            #expect(request.raw == raw)
            project(request)
            if hostThrows { throw SamplingFixtureError.host }
            return reply
        }, roots: { trace.withLock { $0.append("roots") }; return [Root(uri: "file:///sampling-fixture")] })
        if !enabled { configuration.sampling = nil }
        let client = Client(transport: transport, configuration: configuration)
        var actual = "success"
        var invalidDiagnostic: String? = nil
        do {
            if path == .wire { #expect(try await client.callTool("probe").text == "done") }
            else {
                let answer = try await client.answerInputRequests(map)
                if expected == "success" { #expect(answer == expectedJSON) }
            }
        } catch ClientError.invalidResponse(let diagnostic) {
            actual = "invalid"; invalidDiagnostic = diagnostic
        }
        catch ClientError.unsupportedInput(let method) { actual = method == "sampling/createMessage" ? "unsupported" : "wrong-method" }
        catch SamplingFixtureError.host { actual = "host-error" }
        catch { actual = "unexpected"; Issue.record("\(label): unexpected error \(error)") }
        let records = transport.records, observed = trace.withLock { $0 }
        let exchanges = path == .direct ? 0 : (expected == "success" ? 2 : 1)
        #expect(actual == expected, "\(label): exact outcome")
        #expect(records.count == exchanges, "\(label): exchange count")
        #expect(observed == hostExpected, "\(label): host trace")
        if let first = records.first {
            let p = first["params"]?.objectValue
            let caps = p?["_meta"]?.objectValue?["io.modelcontextprotocol/clientCapabilities"]?.objectValue
            if enabled { #expect(caps?["sampling"]?.objectValue?.count == 0) }
            else { #expect(caps?["sampling"] == nil) }
            #expect(p?["requestState"] == nil && p?["inputResponses"] == nil)
        }
        if records.count == 2 && expected == "success" {
            let p = records[1]["params"]?.objectValue
            #expect(records[0]["id"] != records[1]["id"])
            #expect(p?["requestState"] == .string("sampling-state") && p?["inputResponses"] == expectedJSON)
        }
        print("A22C2D_CASE \(label) path=\(path.rawValue) outcome=\(actual) exchanges=\(records.count) host=\(observed)")
        if authorityProbe {
            #expect((invalidDiagnostic != nil) == (expected == "invalid"))
            if let invalidDiagnostic { #expect(!invalidDiagnostic.isEmpty) }
            let diagnosticJSON = try JSONEncoder().encode(invalidDiagnostic)
            print("A22C2D_R2_DIAGNOSTIC \(label) path=\(path.rawValue) message=\(String(decoding: diagnosticJSON, as: UTF8.self))")
        }
    }
}

@Suite(.serialized, .timeLimit(.minutes(1))) struct ClientSamplingContractCases {
    @Test func typedProjectionAndNestedRawPayloadArePreserved() async throws {
        let rich = #"[{"role":"user","content":{"type":"text","text":"question","_meta":{"vendor/opaque":{"values":[1,null,"e\u0301"]}}},"vendor":{"keep":true}},{"role":"assistant","content":[\#(sampleImage),\#(sampleAudio),\#(sampleText)]}]"#
        let expectedMessages = try #require(try sampleJSON(rich).arrayValue)
        let extra = #", "systemPrompt":"guidance","temperature":0.25,"stopSequences":["\n","END"],"modelPreferences":{"hints":[{"name":"first","vendor":1},{"name":"second"}],"costPriority":0.2,"speedPriority":0.5,"intelligencePriority":1},"metadata":{"nested":[false,{"keep":true}]},"vendor":{"nested":[1,2]}"#
        try await samplingCase("rich-projection", params: sampleParams(rich, tokens: "64", extra: extra), authorityProbe: true) { request in
            #expect(request.maxTokens == 64 && request.systemPrompt == "guidance" && request.temperature == 0.25 && request.stopSequences == ["\n", "END"])
            #expect(request.messages.map(\.role) == [.user, .assistant])
            #expect(request.messages.map(\.content) == expectedMessages.compactMap { $0.objectValue?["content"] })
            #expect(request.messages.first?.text == "question")
        }
    }
    @Test func absentOptionalFieldsAndRepresentableTokenLimits() async throws {
        for (label, tokens) in [("minimal", 8), ("int-max", Int.max)] {
            try await samplingCase(label, params: sampleParams(tokens: String(tokens))) { request in
                #expect(request.maxTokens == tokens && request.messages.isEmpty && request.systemPrompt == nil && request.temperature == nil && request.stopSequences.isEmpty)
            }
        }
    }
    @Test func deprecatedContextHintsRemainAdvisoryRawData() async throws {
        for context in ["none", "thisServer", "allServers"] {
            try await samplingCase("context-" + context, params: sampleParams(extra: #", "includeContext":"\#(context)""#)) { request in
                #expect(request.raw.objectValue?["includeContext"]?.stringValue == context)
            }
        }
    }
    @Test func validMultimodalResultAndOpenStopReasonArePreserved() async throws {
        let blocks = #"[\#(sampleText),\#(sampleImage),\#(sampleAudio)]"#
        let array = SamplingResponse(content: try sampleJSON(blocks), model: "fixture-v2", stopReason: "provider/custom")
        try await samplingCase("multimodal-result", params: sampleParams(), response: array,
            expectedAnswer: #"{"role":"assistant","content":\#(blocks),"model":"fixture-v2","stopReason":"provider/custom"}"#)
        let single = SamplingResponse(content: try sampleJSON(sampleImage), model: "image-provider")
        try await samplingCase("optional-stop-reason", params: sampleParams(), response: single,
            expectedAnswer: #"{"role":"assistant","content":\#(sampleImage),"model":"image-provider"}"#)
    }
    @Test func existingSchemaUserRoleResultWithoutToolsRemainsUsable() async throws {
        let response = SamplingResponse(role: .user, content: try sampleJSON(sampleText), model: "fixture")
        try await samplingCase("user-role-result", params: sampleParams(), response: response,
            expectedAnswer: #"{"role":"user","content":\#(sampleText),"model":"fixture"}"#)
    }
    @Test func malformedMessagesAreRejectedBeforeHost() async throws {
        for (label, message) in [("bad-role", sampleMessage("system", sampleText)), ("missing-content", #"{"role":"user"}"#),
                                 ("unknown-content", sampleMessage("user", #"{"type":"vendor"}"#)), ("missing-image-data", sampleMessage("user", #"{"type":"image","mimeType":"image/png"}"#))] {
            try await samplingCase(label, params: sampleParams("[" + message + "]"), expected: "invalid", hostExpected: [])
        }
    }
    @Test func malformedOptionsAreRejectedBeforeHost() async throws {
        for (label, params) in [("fractional-budget", sampleParams(tokens: "8.5")), ("string-budget", sampleParams(tokens: #""8""#)),
                                ("bad-temperature", sampleParams(extra: #", "temperature":"hot""#)),
                                ("bad-stop", sampleParams(extra: #", "stopSequences":[1]"#)),
                                ("bad-preference", sampleParams(extra: #", "modelPreferences":{"costPriority":1.5}"#))] {
            try await samplingCase(label, params: params, expected: "invalid", hostExpected: [])
        }
    }
    @Test func absentSamplingCapabilityPreventsHost() async throws {
        try await samplingCase("no-sampling", params: sampleParams(), expected: "unsupported", hostExpected: [], enabled: false)
    }
    @Test func explicitToolsAndToolChoiceRequireCapability() async throws {
        for (label, extra) in [("tools-field", #", "tools":[]"#), ("choice-field", #", "toolChoice":{"mode":"auto"}"#)] {
            try await samplingCase(label, params: sampleParams(extra: extra), expected: "unsupported", hostExpected: [])
        }
    }
    @Test func unrepresentableTokenLimitCannotReachAnyPreparedHandler() async throws {
        for (label, tokens) in [("overflow-int", "9223372036854775808"), ("overflow-uint", "18446744073709551615")] {
            try await samplingCase(label, params: sampleParams(tokens: tokens), expected: "invalid", hostExpected: [], rootsFirst: true)
        }
    }
    @Test func balancedToolHistoryRequiresToolsCapabilityEvenWithoutFields() async throws {
        let assistant = sampleMessage("assistant", sampleUse), user = sampleMessage("user", sampleResult)
        let assistantArray = sampleMessage("assistant", "[" + sampleUse + "]"), userArray = sampleMessage("user", "[" + sampleResult + "]")
        for (label, messages) in [("balanced-single", [assistant,user]), ("balanced-arrays", [assistantArray,userArray])] {
            try await samplingCase(label, params: sampleParams("[" + messages.joined(separator: ",") + "]"), expected: "unsupported", hostExpected: [], rootsFirst: true)
        }
    }
    @Test func unadvertisedMalformedToolHistoryAlsoCannotReachHost() async throws {
        // These are capability-gate witnesses, not proof of independent tool-loop validation.
        let assistant = sampleMessage("assistant", sampleUse)
        let mixed = sampleMessage("user", "[" + sampleResult + "," + sampleText + "]")
        let unmatched = sampleMessage("user", sampleResult.replacingOccurrences(of: "call-1", with: "foreign"))
        for (label, messages) in [("mixed-tool-result", [assistant,mixed]), ("unmatched-tool-result", [assistant,unmatched]), ("wrong-tool-role", [sampleMessage("user", sampleUse)])] {
            try await samplingCase(label, params: sampleParams("[" + messages.joined(separator: ",") + "]"), expected: "unsupported", hostExpected: [])
        }
    }
    @Test func hostToolUseCannotEscapeBasicSampling() async throws {
        for (label, content) in [("host-tool-use", sampleUse), ("host-tool-use-array", "[" + sampleUse + "]"), ("host-mixed-use", "[" + sampleText + "," + sampleUse + "]")] {
            try await samplingCase(label, params: sampleParams(), expected: "invalid", response: SamplingResponse(content: try sampleJSON(content), model: "fixture", stopReason: "toolUse"))
        }
    }
    @Test func hostToolResultCannotEscapeBasicSampling() async throws {
        for (label, role, content) in [("host-user-result", Role.user, sampleResult), ("host-assistant-result", .assistant, sampleResult), ("host-mixed-result", .user, "[" + sampleText + "," + sampleResult + "]")] {
            try await samplingCase(label, params: sampleParams(), expected: "invalid", response: SamplingResponse(role: role, content: try sampleJSON(content), model: "fixture"))
        }
    }
    @Test func invalidHostContentIsRejectedWithoutContinuation() async throws {
        for (label, content) in [("host-null", "null"), ("host-unknown", #"{"type":"vendor"}"#), ("host-missing-text", #"{"type":"text"}"#)] {
            try await samplingCase(label, params: sampleParams(), expected: "invalid", response: SamplingResponse(content: try sampleJSON(content), model: "fixture"))
        }
    }
    @Test func hostErrorPropagatesWithoutContinuation() async throws {
        try await samplingCase("host-error", params: sampleParams(), expected: "host-error", hostThrows: true)
    }

    // Scope: characterize the currently frozen generated schema, not select
    // the normative authority for 1.0. TypeScript JSONValue permits null and
    // fractional numbers that its generated JSON Schema excludes.
    @Test func samplingMetadataAuthorityIsolatedAcrossBothPaths() async throws {
        let rich = #"[{"role":"user","content":{"type":"text","text":"question","_meta":{"vendor/opaque":{"values":[1,null,"e\u0301"]}}},"vendor":{"keep":true}},{"role":"assistant","content":[\#(sampleImage),\#(sampleAudio),\#(sampleText)]}]"#
        let extra = #", "systemPrompt":"guidance","temperature":0.25,"stopSequences":["\n","END"],"modelPreferences":{"hints":[{"name":"first","vendor":1},{"name":"second"}],"costPriority":0.2,"speedPriority":0.5,"intelligencePriority":1},"metadata":{"nested":[null,{"keep":true}]},"vendor":{"nested":[1,2]}"#
        let richOriginal = sampleParams(rich, tokens: "64", extra: extra)
        let richCommon = sampleParams(rich, tokens: "64", extra: extra.replacingOccurrences(
            of: #""metadata":{"nested":[null,"#, with: #""metadata":{"nested":[false,"#))
        let probes: [(label: String, params: String, valid: Bool)] = [
            ("authority-rich-original-null", richOriginal, false),
            ("authority-minimal-common", sampleParams(extra: #", "metadata":{"nested":[false,1,{"keep":true}]}"#), true),
            ("authority-minimal-null", sampleParams(extra: #", "metadata":{"nested":[null,1,{"keep":true}]}"#), false),
            ("authority-minimal-fractional", sampleParams(extra: #", "metadata":{"nested":[false,1.25,{"keep":true}]}"#), false),
        ]
        // Use the public, hash-verified bundled frozen schema and the same
        // definition plan API as the SDK. This flag API does not expose an
        // instance/schema pointer; separately record the actual ClientError.
        let document = try FrozenWireSchema.parse(FrozenWireSchema.read(maximumBytes: 262_144), limits: .balanced).result
        let metadataPlan = try WireDefinitionPlan.compile(document.root(at: .JSONObject, limits: .balanced).result, limits: .balanced).result
        let requestPlan = try WireDefinitionPlan.compile(document.root(at: .CreateMessageRequest, limits: .balanced).result, limits: .balanced).result
        let inputPlan = try WireDefinitionPlan.compile(document.root(at: .InputRequiredResult, limits: .balanced).result, limits: .balanced).result
        for probe in [(label: "rich-projection", params: richCommon, valid: true)] + probes {
            let metadata = try #require(try sampleObject(probe.params)["metadata"])
            let entry = #"{"method":"sampling/createMessage","params":\#(probe.params)}"#
            let input = #"{"resultType":"input_required","requestState":"sampling-state","inputRequests":{"s":\#(entry)}}"#
            let metadataValid = try metadataPlan.validate(metadata, limits: .balanced).result
            let requestValid = try requestPlan.validate(sampleJSON(entry), limits: .balanced).result
            let inputValid = try inputPlan.validate(sampleJSON(input), limits: .balanced).result
            #expect(metadataValid == probe.valid, "\(probe.label): frozen JSONObject flag")
            #expect(requestValid == probe.valid, "\(probe.label): frozen CreateMessageRequest flag")
            #expect(inputValid == probe.valid, "\(probe.label): frozen InputRequiredResult flag")
            print("A22C2D_R2_SCHEMA \(probe.label) metadata=\(metadataValid) request=\(requestValid) input=\(inputValid)")
        }
        for probe in probes {
            try await samplingCase(probe.label, params: probe.params, expected: probe.valid ? "success" : "invalid",
                                   hostExpected: probe.valid ? ["sampling"] : [], authorityProbe: true)
        }
    }
}
