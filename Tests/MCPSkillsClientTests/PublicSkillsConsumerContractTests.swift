// SPDX-License-Identifier: Apache-2.0
import Foundation
import Synchronization
import Testing
import JSON
import MCPClient
import MCPProtocol
import MCPSkillsClient

private func skillConsumerJSON(_ text: String) throws -> JSON {
    try WireCodec.parse(Array(text.utf8), limits: .balanced).result
}

private struct SkillConsumerStep: Sendable {
    let method: String
    let params: String
    let result: String
    let name: String?
    init(_ method: String, _ params: String, _ result: String, name: String? = nil) {
        self.method = method; self.params = params; self.result = result; self.name = name
    }
}

private final class SkillConsumerScript: ClientTransport, Sendable {
    let steps: [SkillConsumerStep]
    private let position = Mutex(0)
    init(_ steps: [SkillConsumerStep]) { self.steps = steps }
    var count: Int { position.withLock { $0 } }
    func exchange(_ request: OutgoingRequest, receive: @escaping @Sendable (Data) async throws -> Void) async throws {
        let index = position.withLock { n in let i = n; n += 1; return i }
        let step = try #require(steps.indices.contains(index) ? steps[index] : nil)
        let body = try #require(try skillConsumerJSON(String(decoding: request.body, as: UTF8.self)).objectValue)
        let params = try #require(body["params"]?.objectValue)
        let expected = try #require(try skillConsumerJSON(step.params).objectValue)
        let meta = try #require(params["_meta"]?.objectValue)
        #expect(request.method == step.method && body["method"]?.stringValue == step.method && request.name == step.name)
        #expect(body["id"] == request.id.value && body["jsonrpc"]?.stringValue == "2.0")
        #expect(meta["io.modelcontextprotocol/protocolVersion"]?.stringValue == "2026-07-28")
        #expect(params.count == expected.count + 1)
        for member in expected { #expect(params[member.key.string] == member.value) }
        let reply = JSON.object(try JSONObject(members: [
            JSONMember("jsonrpc", value: .string("2.0")), JSONMember("id", value: request.id.value),
            JSONMember("result", value: try skillConsumerJSON(step.result))
        ]))
        try await receive(try WireCodec.write(reply, limits: .balanced).result)
    }
}

private let skillURI = "skill://demo/SKILL.md"
private let supportURI = "skill://demo/data.bin"
private let skillMarkdown = "---\nname: demo\ndescription: A demo skill\n---\n\nHello.\n"
// Independent known-byte vectors: the markdown is 53 UTF-8 bytes,
// supporting binary is [0,1,2,255], four bytes.
private let skillEntry = #"{"uri":"skill://demo/SKILL.md","frontmatter":{"name":"demo","description":"A demo skill"},"resources":[{"uri":"skill://demo/SKILL.md","size":53,"digest":"sha256:c754fc4d6fb2ab00364240592f63a8dc6b00881ba201a117c918bd9094eed013"},{"uri":"skill://demo/data.bin","size":4,"digest":"sha256:3d1f57c984978ef98a18378c8166c1cb8ede02c03eeb6aee7e2f121dfeee3e56"}]}"#
private let skillGet = #"{"resultType":"complete","ttlMs":30,"cacheScope":"private","skill":\#(skillEntry)}"#
private let skillRead = #"{"resultType":"complete","ttlMs":0,"cacheScope":"private","contents":[{"uri":"skill://demo/SKILL.md","mimeType":"text/markdown","text":"---\nname: demo\ndescription: A demo skill\n---\n\nHello.\n"}]}"#

@Suite(.serialized) struct PublicSkillsConsumerContractCases {
    @Test func skillsConsumerDirectLookupLoadsOnlyExplicitlyRequestedFiles() async throws {
        let discover = #"{"resultType":"complete","ttlMs":0,"cacheScope":"private","supportedVersions":["2026-07-28"],"capabilities":{"resources":{},"extensions":{"io.modelcontextprotocol/skills":{"directoryRead":true}}}}"#
        let binary = #"{"resultType":"complete","ttlMs":0,"cacheScope":"private","contents":[{"uri":"skill://demo/data.bin","blob":"AAEC/w=="}]}"#
        let script = SkillConsumerScript([.init("server/discover","{}",discover),
            .init("skills/get", #"{"uri":"skill://demo/SKILL.md"}"#, skillGet),
            .init("resources/read", #"{"uri":"skill://demo/SKILL.md"}"#, skillRead, name: skillURI),
            .init("resources/read", #"{"uri":"skill://demo/data.bin"}"#, binary, name: supportURI)])
        let client = Client(transport: script)
        let description = try await client.discover()
        #expect(SkillsClient.isSupported(by: description))
        let skills = SkillsClient(client: client)
        let entry: SkillEntry = try await skills.get(skillURI)
        #expect(entry.uri == skillURI && entry.name == "demo" && entry.description == "A demo skill")
        #expect(entry.files.map(\.uri) == [skillURI,supportURI])
        let expectedRaw1 = try skillConsumerJSON(skillEntry)
        #expect(entry.files.map(\.size) == [53,4] && entry.raw == expectedRaw1)
        #expect(script.count == 2) // no list or speculative content read
        let loaded: LoadedSkill = try await skills.load(entry)
        #expect(loaded.markdown == skillMarkdown && loaded.entry.raw == entry.raw && script.count == 3)
        await #expect(throws: SkillVerificationError.notListed(uri: "skill://demo/unlisted")) {
            _ = try await skills.file("skill://demo/unlisted", of: loaded)
        }
        #expect(script.count == 3)
        #expect(try await skills.file(supportURI, of: loaded) == [0,1,2,255])
        #expect(script.count == 4)
    }

    @Test func skillsConsumerPagesRetainRawCacheHintsAndOpaqueCursorWithoutPrefetch() async throws {
        let first = #"{"resultType":"complete","ttlMs":30,"cacheScope":"private","nextCursor":"","skills":[\#(skillEntry)]}"#
        let last = #"{"resultType":"complete","ttlMs":0,"cacheScope":"public","skills":[]}"#
        let script = SkillConsumerScript([.init("skills/list","{}",first),
            .init("skills/list", #"{"cursor":""}"#, last)])
        let skills = SkillsClient(client: Client(transport: script))
        let page: Page<SkillEntry> = try await skills.list()
        let expectedRaw2 = try skillConsumerJSON(first)
        #expect(page.items.count == 1 && page.nextCursor == "" && page.raw == expectedRaw2)
        #expect(page.items.first?.raw == (try skillConsumerJSON(skillEntry)))
        let end = try await skills.list(cursor: try #require(page.nextCursor))
        let expectedRaw3 = try skillConsumerJSON(last)
        #expect(end.items.isEmpty && end.nextCursor == nil && end.raw == expectedRaw3 && script.count == 2)
    }

    @Test func skillsConsumerRejectsContentForDifferentURI() async throws {
        let other = skillRead.replacingOccurrences(of: skillURI, with: "skill://other/SKILL.md")
        let script = SkillConsumerScript([.init("skills/get", #"{"uri":"skill://demo/SKILL.md"}"#, skillGet),
            .init("resources/read", #"{"uri":"skill://demo/SKILL.md"}"#, other, name: skillURI)])
        let skills = SkillsClient(client: Client(transport: script))
        let entry = try await skills.get(skillURI)
        await #expect(throws: SkillVerificationError.missingContent(uri: skillURI)) {
            _ = try await skills.load(entry)
        }
        #expect(script.count == 2)
    }

    @Test func skillsConsumerGetCannotSubstituteAnotherSkillURI() async throws {
        let other = skillGet.replacingOccurrences(of: "skill://demo/", with: "skill://other/")
        let script = SkillConsumerScript([.init("skills/get", #"{"uri":"skill://demo/SKILL.md"}"#, other)])
        do {
            _ = try await SkillsClient(client: Client(transport: script)).get(skillURI)
            Issue.record("skills/get returned an entry for another URI")
        } catch ClientError.invalidResponse(_) {}
        catch { Issue.record("unexpected error category: \(error)") }
        #expect(script.count == 1)
    }

    @Test func skillsConsumerListAndGetRejectMissingRequiredCacheFields() async throws {
        let malformedList = #"{"resultType":"complete","skills":[\#(skillEntry)]}"#
        let malformedGet = #"{"resultType":"complete","skill":\#(skillEntry)}"#
        let script = SkillConsumerScript([.init("skills/list","{}",malformedList),
            .init("skills/get", #"{"uri":"skill://demo/SKILL.md"}"#, malformedGet)])
        let skills = SkillsClient(client: Client(transport: script))
        do { _ = try await skills.list(); Issue.record("skills/list accepted missing required cache fields") }
        catch ClientError.invalidResponse(_) {}
        catch { Issue.record("unexpected list error: \(error)") }
        do { _ = try await skills.get(skillURI); Issue.record("skills/get accepted missing required cache fields") }
        catch ClientError.invalidResponse(_) {}
        catch { Issue.record("unexpected get error: \(error)") }
        #expect(script.count == 2)
    }

    @Test func skillsConsumerRejectsNonStringContinuationInsteadOfSilentlyEnding() async throws {
        let malformed = #"{"resultType":"complete","ttlMs":0,"cacheScope":"private","nextCursor":7,"skills":[\#(skillEntry)]}"#
        let script = SkillConsumerScript([.init("skills/list","{}",malformed)])
        do { _ = try await SkillsClient(client: Client(transport: script)).list(); Issue.record("malformed continuation looked like terminal page") }
        catch ClientError.invalidResponse(_) {}
        catch { Issue.record("unexpected error category: \(error)") }
        #expect(script.count == 1)
    }

    @Test func skillsConsumerFixedManifestProfileDeclinesDynamicWithoutFetching() async throws {
        let dynamic = #"{"resultType":"complete","ttlMs":0,"cacheScope":"private","skill":{"uri":"skill://demo/SKILL.md","frontmatter":{"name":"demo","description":"A demo skill"},"resources":"dynamic"}}"#
        let script = SkillConsumerScript([.init("skills/get", #"{"uri":"skill://demo/SKILL.md"}"#, dynamic)])
        do { _ = try await SkillsClient(client: Client(transport: script)).get(skillURI); Issue.record("unsupported dynamic manifest was accepted as fixed") }
        catch ClientError.invalidResponse(_) {}
        catch { Issue.record("unexpected error category: \(error)") }
        #expect(script.count == 1)
    }
}

// GREEN2 boundary witnesses. The original seven RED2 functions above
// remain a byte-identical prefix of this file.
@Suite(.serialized) struct PublicSkillsConsumerBoundaryCases {
    @Test func skillsGetRequiresByteExactURIIdentity() async throws {
        // Identity at the SDK string boundary; not a URI syntax conformance test.
        let requested = "skill://caf\u{65}\u{301}/SKILL.md"
        let other = "skill://caf\u{E9}/SKILL.md"
        #expect(requested == other)
        #expect(!requested.utf8.elementsEqual(other.utf8))
        let result = skillGet.replacingOccurrences(of: skillURI, with: other)
        let script = SkillConsumerScript([.init("skills/get",
            #"{"uri":"skill://cafe\u0301/SKILL.md"}"#, result)])
        let skills = SkillsClient(client: Client(transport: script))
        await #expect(throws: ClientError.invalidResponse("skill URI does not match request")) {
            _ = try await skills.get(requested)
        }
        #expect(script.count == 1)
    }

    @Test func skillsRejectInvalidCacheFieldsForListAndGet() async throws {
        let invalid = [
            #""cacheScope":"private""#,
            #""ttlMs":0"#,
            #""ttlMs":-1,"cacheScope":"private""#,
            #""ttlMs":1.5,"cacheScope":"private""#,
            #""ttlMs":"0","cacheScope":"private""#,
            #""ttlMs":null,"cacheScope":"private""#,
            #""ttlMs":true,"cacheScope":"private""#,
            #""ttlMs":0,"cacheScope":"shared""#,
            #""ttlMs":0,"cacheScope":null"#,
            #""ttlMs":0,"cacheScope":true"#
        ]
        for fields in invalid {
            let list = #"{"resultType":"complete",\#(fields),"skills":[\#(skillEntry)]}"#
            let get = #"{"resultType":"complete",\#(fields),"skill":\#(skillEntry)}"#
            let script = SkillConsumerScript([.init("skills/list", "{}", list),
                .init("skills/get", #"{"uri":"skill://demo/SKILL.md"}"#, get)])
            let skills = SkillsClient(client: Client(transport: script))
            await #expect(throws: ClientError.invalidResponse("skills/list cache metadata")) {
                _ = try await skills.list()
            }
            await #expect(throws: ClientError.invalidResponse("skills/get cache metadata")) {
                _ = try await skills.get(skillURI)
            }
            #expect(script.count == 2)
        }
    }

    @Test func skillsAcceptExactNonnegativeIntegralCacheHintsWithoutMachineIntegerLimit() async throws {
        for ttl in ["0", "-0", "30", "1.0", "1e3", "18446744073709551616"] {
            for scope in ["public", "private"] {
                let list = #"{"resultType":"complete","ttlMs":\#(ttl),"cacheScope":"\#(scope)","skills":[\#(skillEntry)],"_meta":{"example.org/marker":7}}"#
                let get = #"{"resultType":"complete","ttlMs":\#(ttl),"cacheScope":"\#(scope)","skill":\#(skillEntry)}"#
                let script = SkillConsumerScript([.init("skills/list", "{}", list),
                    .init("skills/get", #"{"uri":"skill://demo/SKILL.md"}"#, get)])
                let skills = SkillsClient(client: Client(transport: script))
                let expectedPage = try skillConsumerJSON(list)
                let expectedEntry = try skillConsumerJSON(skillEntry)
                let page = try await skills.list()
                #expect(page.raw == expectedPage)
                #expect(page.items.count == 1 && page.nextCursor == nil)
                #expect(page.items.first?.raw == expectedEntry)
                let entry = try await skills.get(skillURI)
                #expect(entry.raw == expectedEntry && script.count == 2)
            }
        }
    }

    @Test func skillsRejectExplicitNonCompleteResultDiscriminators() async throws {
        // Core may reject these itself; the public extension wrapper must not
        // project any of them as a completed Skill result.
        for discriminator in [#""task""#, #""other""#, "7", "null", "true"] {
            let list = #"{"resultType":\#(discriminator),"ttlMs":0,"cacheScope":"private","skills":[\#(skillEntry)]}"#
            let get = #"{"resultType":\#(discriminator),"ttlMs":0,"cacheScope":"private","skill":\#(skillEntry)}"#
            let script = SkillConsumerScript([.init("skills/list", "{}", list),
                .init("skills/get", #"{"uri":"skill://demo/SKILL.md"}"#, get)])
            let skills = SkillsClient(client: Client(transport: script))
            do { _ = try await skills.list(); Issue.record("non-complete list result accepted") }
            catch ClientError.invalidResponse(_) {}
            catch { Issue.record("unexpected list error: \(error)") }
            do { _ = try await skills.get(skillURI); Issue.record("non-complete get result accepted") }
            catch ClientError.invalidResponse(_) {}
            catch { Issue.record("unexpected get error: \(error)") }
            #expect(script.count == 2)
        }
    }

    @Test func skillsPreserveCoreLegacyResultTypeNormalization() async throws {
        let list = #"{"ttlMs":0,"cacheScope":"private","skills":[\#(skillEntry)]}"#
        let get = #"{"ttlMs":0,"cacheScope":"private","skill":\#(skillEntry)}"#
        let script = SkillConsumerScript([.init("skills/list", "{}", list),
            .init("skills/get", #"{"uri":"skill://demo/SKILL.md"}"#, get)])
        let skills = SkillsClient(client: Client(transport: script))
        let page = try await skills.list()
        let expected = try skillConsumerJSON(#"{"resultType":"complete","ttlMs":0,"cacheScope":"private","skills":[\#(skillEntry)]}"#)
        #expect(page.raw == expected)
        #expect(page.items.count == 1)
        let entry = try await skills.get(skillURI)
        #expect(entry.uri == skillURI && script.count == 2)
    }

    @Test func skillsListRejectsPresentNonStringCursorsAndGetRejectsPagination() async throws {
        for cursor in ["null", "false", "0", "[]", "{}"] {
            let result = #"{"resultType":"complete","ttlMs":0,"cacheScope":"private","nextCursor":\#(cursor),"skills":[]}"#
            let script = SkillConsumerScript([.init("skills/list", "{}", result)])
            await #expect(throws: ClientError.invalidResponse("skills/list nextCursor")) {
                _ = try await SkillsClient(client: Client(transport: script)).list()
            }
            #expect(script.count == 1)
        }
        // The retained SDK getResult schema explicitly forbids nextCursor.
        for cursor in [#""""#, #""opaque""#, "null"] {
            let result = #"{"resultType":"complete","ttlMs":0,"cacheScope":"private","nextCursor":\#(cursor),"skill":\#(skillEntry)}"#
            let script = SkillConsumerScript([.init("skills/get", #"{"uri":"skill://demo/SKILL.md"}"#, result)])
            await #expect(throws: ClientError.invalidResponse("skills/get nextCursor")) {
                _ = try await SkillsClient(client: Client(transport: script)).get(skillURI)
            }
            #expect(script.count == 1)
        }
    }

    @Test func skillsListPassesOpaqueCursorWithoutNormalizationOrPrefetch() async throws {
        let first = #"{"resultType":"complete","ttlMs":10,"cacheScope":"private","nextCursor":"a+b/%2F=\u0065\u0301","skills":[\#(skillEntry)]}"#
        let last = #"{"resultType":"complete","ttlMs":0,"cacheScope":"private","skills":[]}"#
        let script = SkillConsumerScript([.init("skills/list", "{}", first),
            .init("skills/list", #"{"cursor":"a+b/%2F=\u0065\u0301"}"#, last)])
        let skills = SkillsClient(client: Client(transport: script))
        let page = try await skills.list()
        let cursor = try #require(page.nextCursor)
        #expect(cursor.utf8.elementsEqual("a+b/%2F=e\u{301}".utf8))
        #expect(script.count == 1)
        let end = try await skills.list(cursor: cursor)
        #expect(end.nextCursor == nil && end.items.isEmpty && script.count == 2)
    }
}
