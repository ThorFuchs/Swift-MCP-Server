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
        let requiredCursor = try #require(page.nextCursor)
        let end = try await skills.list(cursor: requiredCursor)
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

// A2.3.6b — retained fixed manifest and file verification contracts.
private func skillClosureInvalid(_ label: String, _ body: () async throws -> Void) async {
    do { try await body(); Issue.record("accepted invalid skill state: \(label)") }
    catch ClientError.invalidResponse(_) {}
    catch { Issue.record("unexpected skill error (\(label)): \(error)") }
}

private func skillClosureGet(_ entry: String) -> String {
    #"{"resultType":"complete","ttlMs":0,"cacheScope":"private","skill":\#(entry)}"#
}
private func skillClosureList(_ entry: String) -> String {
    #"{"resultType":"complete","ttlMs":0,"cacheScope":"private","skills":[\#(entry)]}"#
}
private func skillClosureFile(_ uri: String, size: Int, digest: String) -> String {
    #"{"uri":"\#(uri)","size":\#(size),"digest":"sha256:\#(digest)"}"#
}
private func skillClosureEntry(_ frontmatter: String, files: [String]) -> String {
    let manifest = files.joined(separator: ",")
    return #"{"uri":"skill://demo/SKILL.md","frontmatter":\#(frontmatter),"resources":[\#(manifest)]}"#
}
private let skillClosureFrontmatter = #"{"name":"demo","description":"A demo skill"}"#
private let skillClosureRoot = skillClosureFile(skillURI, size: 53, digest: "c754fc4d6fb2ab00364240592f63a8dc6b00881ba201a117c918bd9094eed013")
private let skillClosureDigest = "3d1f57c984978ef98a18378c8166c1cb8ede02c03eeb6aee7e2f121dfeee3e56"
private let skillClosureSupport = skillClosureFile(supportURI, size: 4, digest: skillClosureDigest)

private func skillClosureRead(_ uri: String, base64: String) -> String {
    #"{"resultType":"complete","ttlMs":0,"cacheScope":"private","contents":[{"uri":"\#(uri)","blob":"\#(base64)"}]}"#
}
private func skillClosureLoadSteps(_ entry: String) -> [SkillConsumerStep] {
    [.init("skills/get", #"{"uri":"skill://demo/SKILL.md"}"#, skillClosureGet(entry)),
     .init("resources/read", #"{"uri":"skill://demo/SKILL.md"}"#, skillRead, name: skillURI)]
}

private func checkMalformedSkillEntry(_ entry: String, label: String) async {
    let script = SkillConsumerScript([
        .init("skills/list", "{}", skillClosureList(entry)),
        .init("skills/get", #"{"uri":"skill://demo/SKILL.md"}"#, skillClosureGet(entry))
    ])
    let skills = SkillsClient(client: Client(transport: script))
    await skillClosureInvalid("\(label) list") { _ = try await skills.list() }
    await skillClosureInvalid("\(label) get") { _ = try await skills.get(skillURI) }
    #expect(script.count == 2) // Neither metadata call may prefetch.
}

@Suite(.serialized) struct PublicSkillsManifestClosureCases {
    @Test func skillsManifestRejectsMissingRootBeforeReturningMetadata() async throws {
        for files in [[], [skillClosureSupport]] as [[String]] {
            await checkMalformedSkillEntry(skillClosureEntry(skillClosureFrontmatter, files: files),
                                           label: "missing exact SKILL.md")
        }
    }

    @Test func skillsManifestRejectsDuplicateExactFileURIs() async throws {
        let conflicting = skillClosureFile(supportURI, size: 3,
            digest: "ae4b3280e56e2faf83f414a6e3dabe9d5fbe18976544c05fed121accb85b53fc")
        for files in [[skillClosureRoot, skillClosureRoot], [skillClosureRoot, skillClosureSupport, skillClosureSupport],
                      [skillClosureRoot, skillClosureSupport, conflicting]] {
            await checkMalformedSkillEntry(skillClosureEntry(skillClosureFrontmatter, files: files),
                                           label: "duplicate exact manifest URI")
        }
    }

    @Test func skillsMetadataRequiresStringNameAndDescriptionAndNonemptyFileURI() async throws {
        for frontmatter in [#"{"description":"A demo skill"}"#, #"{"name":"demo"}"#,
                            #"{"name":7,"description":"A demo skill"}"#, #"{"name":"demo","description":null}"#] {
            await checkMalformedSkillEntry(skillClosureEntry(frontmatter, files: [skillClosureRoot]),
                                           label: "invalid required frontmatter field")
        }
        let empty = skillClosureFile("", size: 4, digest: skillClosureDigest)
        await checkMalformedSkillEntry(skillClosureEntry(skillClosureFrontmatter, files: [skillClosureRoot, empty]),
                                       label: "empty manifest file URI")
    }

    @Test func skillsFileRejectsUnlistedCanonicalAliasBeforeWireRead() async throws {
        let listed = "skill://demo/caf\u{E9}.bin"
        let alias = "skill://demo/cafe\u{301}.bin"
        #expect(listed == alias)
        #expect(!listed.utf8.elementsEqual(alias.utf8))
        let entry = skillClosureEntry(skillClosureFrontmatter, files: [
            skillClosureRoot, skillClosureFile(listed, size: 4, digest: skillClosureDigest)])
        // Provide a successful third reply so baseline failure proves exposure,
        // not an exhausted synthetic transport.
        let script = SkillConsumerScript(skillClosureLoadSteps(entry) + [
            .init("resources/read", #"{"uri":"skill://demo/cafe\u0301.bin"}"#,
                  skillClosureRead(alias, base64: "AAEC/w=="), name: alias)])
        let skills = SkillsClient(client: Client(transport: script))
        let selected = try await skills.get(skillURI)
        let loaded = try await skills.load(selected)
        #expect(script.count == 2)
        await #expect(throws: SkillVerificationError.notListed(uri: alias)) {
            _ = try await skills.file(alias, of: loaded)
        }
        #expect(script.count == 2)
    }

    @Test func skillsFileRejectsCanonicalAliasInResourceResponse() async throws {
        let requested = "skill://demo/cafe\u{301}.bin"
        let alias = "skill://demo/caf\u{E9}.bin"
        let entry = skillClosureEntry(skillClosureFrontmatter, files: [
            skillClosureRoot, skillClosureFile(requested, size: 4, digest: skillClosureDigest)])
        let script = SkillConsumerScript(skillClosureLoadSteps(entry) + [
            .init("resources/read", #"{"uri":"skill://demo/cafe\u0301.bin"}"#,
                  skillClosureRead(alias, base64: "AAEC/w=="), name: requested)])
        let skills = SkillsClient(client: Client(transport: script))
        let selected = try await skills.get(skillURI)
        let loaded = try await skills.load(selected)
        await #expect(throws: SkillVerificationError.missingContent(uri: requested)) {
            _ = try await skills.file(requested, of: loaded)
        }
        #expect(script.count == 3)
    }

    @Test func skillsManifestKeepsByteDistinctPathsWithIndependentDigests() async throws {
        let first = "skill://demo/caf\u{E9}.bin"
        let second = "skill://demo/cafe\u{301}.bin"
        let entry = skillClosureEntry(skillClosureFrontmatter, files: [skillClosureRoot,
            skillClosureFile(first, size: 4, digest: skillClosureDigest),
            skillClosureFile(second, size: 3, digest: "ae4b3280e56e2faf83f414a6e3dabe9d5fbe18976544c05fed121accb85b53fc")])
        let script = SkillConsumerScript(skillClosureLoadSteps(entry) + [
            .init("resources/read", #"{"uri":"skill://demo/caf\u00e9.bin"}"#,
                  skillClosureRead(first, base64: "AAEC/w=="), name: first),
            .init("resources/read", #"{"uri":"skill://demo/cafe\u0301.bin"}"#,
                  skillClosureRead(second, base64: "AAEC"), name: second)])
        let skills = SkillsClient(client: Client(transport: script))
        let selected = try await skills.get(skillURI)
        let loaded = try await skills.load(selected)
        #expect(loaded.entry.files.map { Array($0.uri.utf8) } == [skillURI, first, second].map { Array($0.utf8) })
        #expect(script.count == 2)
        #expect(try await skills.file(first, of: loaded) == [0,1,2,255])
        #expect(try await skills.file(second, of: loaded) == [0,1,2])
        #expect(script.count == 4)
    }

    @Test func skillsFileRejectsAmbiguousDuplicateMatchingContents() async throws {
        let entry = skillClosureEntry(skillClosureFrontmatter, files: [skillClosureRoot, skillClosureSupport])
        let conflicting = #"{"resultType":"complete","ttlMs":0,"cacheScope":"private","contents":[{"uri":"skill://demo/data.bin","blob":"AAEC/w=="},{"uri":"skill://demo/data.bin","blob":"AAEC"}]}"#
        let script = SkillConsumerScript(skillClosureLoadSteps(entry) + [
            .init("resources/read", #"{"uri":"skill://demo/data.bin"}"#, conflicting, name: supportURI)])
        let skills = SkillsClient(client: Client(transport: script))
        let selected = try await skills.get(skillURI)
        let loaded = try await skills.load(selected)
        await skillClosureInvalid("ambiguous matching resource contents") {
            _ = try await skills.file(supportURI, of: loaded)
        }
        #expect(script.count == 3)
    }

    @Test func skillsFileSelectsExactUniqueContentAmongOtherResources() async throws {
        let entry = skillClosureEntry(skillClosureFrontmatter, files: [skillClosureRoot, skillClosureSupport])
        let multiple = #"{"resultType":"complete","ttlMs":0,"cacheScope":"private","contents":[{"uri":"skill://demo/other","blob":"AAEC"},{"uri":"skill://demo/data.bin","blob":"AAEC/w=="}]}"#
        let script = SkillConsumerScript(skillClosureLoadSteps(entry) + [
            .init("resources/read", #"{"uri":"skill://demo/data.bin"}"#, multiple, name: supportURI)])
        let skills = SkillsClient(client: Client(transport: script))
        let selected = try await skills.get(skillURI)
        let loaded = try await skills.load(selected)
        #expect(try await skills.file(supportURI, of: loaded) == [0,1,2,255])
        #expect(script.count == 3)
    }

    @Test func skillsRejectsVerifiedButInvalidUTF8OrMalformedFrontmatter() async throws {
        // Independently computed SHA-256 of the exact decoded bytes.
        let rows: [(Int, String, String)] = [
            (2, "b3d510ef04275ca8e698e5b3cbb0ece3949ef9252f0cdc839e9ee347409a2209", "//4="),
            (41, "e0be03554d84fa256d20c592b490e46a8802bffcedc733d685e5127199a5165e", "LS0tCm5hbWU6IGRlbW8KZGVzY3JpcHRpb246IEEgZGVtbyBza2lsbAo=")
        ]
        for (size, digest, base64) in rows {
            let entry = skillClosureEntry(skillClosureFrontmatter, files: [skillClosureFile(skillURI, size: size, digest: digest)])
            let script = SkillConsumerScript([
                .init("skills/get", #"{"uri":"skill://demo/SKILL.md"}"#, skillClosureGet(entry)),
                .init("resources/read", #"{"uri":"skill://demo/SKILL.md"}"#,
                      skillClosureRead(skillURI, base64: base64), name: skillURI)])
            let skills = SkillsClient(client: Client(transport: script))
            let selected = try await skills.get(skillURI)
            do { _ = try await skills.load(selected); Issue.record("invalid frontmatter reached host") }
            catch SkillVerificationError.invalidFrontmatter(let uri, _) { #expect(uri == skillURI) }
            catch { Issue.record("unexpected verification error: \(error)") }
            #expect(script.count == 2)
        }
    }

    @Test func skillsMatchingDecimalFrontmatterUsesExistingYAMLJSONProjection() async throws {
        // The existing parser represents this YAML scalar as Double, and its
        // native JSON encoder emits the decimal round-trip spelling 0.1.
        let markdown = "---\nname: demo\ndescription: A demo skill\nweight: 0.1\n---\n\nHello.\n"
        let fields = #"{"name":"demo","description":"A demo skill","weight":0.1}"#
        let entry = skillClosureEntry(fields, files: [skillClosureFile(skillURI, size: 65,
            digest: "c380f534f59422642dd5ecb3e6bed0cd5538ab873a1029ab224c0626e4b005dc")])
        let script = SkillConsumerScript([
            .init("skills/get", #"{"uri":"skill://demo/SKILL.md"}"#, skillClosureGet(entry)),
            .init("resources/read", #"{"uri":"skill://demo/SKILL.md"}"#,
                  skillClosureRead(skillURI, base64: "LS0tCm5hbWU6IGRlbW8KZGVzY3JpcHRpb246IEEgZGVtbyBza2lsbAp3ZWlnaHQ6IDAuMQotLS0KCkhlbGxvLgo="), name: skillURI)])
        let skills = SkillsClient(client: Client(transport: script))
        let selected = try await skills.get(skillURI)
        #expect(try await skills.load(selected).markdown == markdown)
        #expect(script.count == 2)
    }

    @Test func skillsDecimalFrontmatterDoesNotAcceptDistinctNumberRoundedToSameDouble() async throws {
        let fields = #"{"name":"demo","description":"A demo skill","weight":0.100000000000000001}"#
        let entry = skillClosureEntry(fields, files: [skillClosureFile(skillURI, size: 65,
            digest: "c380f534f59422642dd5ecb3e6bed0cd5538ab873a1029ab224c0626e4b005dc")])
        let script = SkillConsumerScript([
            .init("skills/get", #"{"uri":"skill://demo/SKILL.md"}"#, skillClosureGet(entry)),
            .init("resources/read", #"{"uri":"skill://demo/SKILL.md"}"#,
                  skillClosureRead(skillURI, base64: "LS0tCm5hbWU6IGRlbW8KZGVzY3JpcHRpb246IEEgZGVtbyBza2lsbAp3ZWlnaHQ6IDAuMQotLS0KCkhlbGxvLgo="), name: skillURI)])
        let skills = SkillsClient(client: Client(transport: script))
        let selected = try await skills.get(skillURI)
        await #expect(throws: SkillVerificationError.frontmatterMismatch(uri: skillURI, field: "weight")) {
            _ = try await skills.load(selected)
        }
        #expect(script.count == 2)
    }
}

// Isolate this single test in its own process/command. A source-level
// force-unwrap hypothesis is not a normal passing/failing RED receipt.
@Suite(.serialized) struct PublicSkillsFrontmatterSafetyCases {
    @Test func skillsRejectsByteDistinctTopLevelFrontmatterKeyWithoutTrapping() async throws {
        let declared = #"{"name":"demo","description":"A demo skill","caf\u00e9":"same"}"#
        let entry = skillClosureEntry(declared, files: [skillClosureFile(skillURI, size: 66,
            digest: "ebbefdc97efd8ac044ef116a71458b4b1721435fb0f693700cf253e4a19b3158")])
        let script = SkillConsumerScript([
            .init("skills/get", #"{"uri":"skill://demo/SKILL.md"}"#, skillClosureGet(entry)),
            .init("resources/read", #"{"uri":"skill://demo/SKILL.md"}"#,
                  skillClosureRead(skillURI, base64: "LS0tCm5hbWU6IGRlbW8KZGVzY3JpcHRpb246IEEgZGVtbyBza2lsbApjYWZlzIE6IHNhbWUKLS0tCgpIZWxsby4K"), name: skillURI)])
        let skills = SkillsClient(client: Client(transport: script))
        let selected = try await skills.get(skillURI)
        let object = try #require(selected.frontmatter.objectValue)
        #expect(object["caf\u{E9}"]?.stringValue == "same")
        #expect(object["cafe\u{301}"] == nil)
        #expect(script.count == 1)
        FileHandle.standardError.write(Data("A236_FRONTMATTER_KEY_WITNESS before verified load\n".utf8))
        do { _ = try await skills.load(selected); Issue.record("byte-distinct frontmatter key was accepted") }
        catch SkillVerificationError.frontmatterMismatch(let uri, _) { #expect(uri == skillURI) }
        catch { Issue.record("unexpected frontmatter key error: \(error)") }
        #expect(script.count == 2)
    }
}

// GREEN3a — exact mapping-key identity; no manifest/numeric policy changes.
private let safetyTopBytes = "LS0tCm5hbWU6IGRlbW8KZGVzY3JpcHRpb246IEEgZGVtbyBza2lsbApjYWbDqTogc2FtZQpvcHRpb25hbDogbnVsbAotLS0KCkhlbGxvLgo="
private let safetyTopDigest = "7342c137ca30d664953af67ea724ed1654bafc6f1c35e558262a29e28e3766fb"
private let safetyNestedBytes = "LS0tCm5hbWU6IGRlbW8KZGVzY3JpcHRpb246IEEgZGVtbyBza2lsbAptZXRhZGF0YToKICBuZXN0ZWQ6CiAgICBjYWZlzIE6IHNhbWUKICAgIG9wdGlvbmFsOiBudWxsCiAgbGFiZWxzOiBbYWxwaGEsIGJldGFdCiAgZW5hYmxlZDogdHJ1ZQotLS0KCkhlbGxvLgo="
private let safetyNestedDigest = "f45840ec6dd190d3f671ede7c7abdcb039e729dc01412bf7932554538c1658c1"

private func safetyMappingScript(_ fields: String, nested: Bool = false) -> SkillConsumerScript {
    let entry = skillClosureEntry(fields, files: [skillClosureFile(skillURI,
        size: nested ? 149 : 80, digest: nested ? safetyNestedDigest : safetyTopDigest)])
    return SkillConsumerScript([
        .init("skills/get", #"{"uri":"skill://demo/SKILL.md"}"#, skillClosureGet(entry)),
        .init("resources/read", #"{"uri":"skill://demo/SKILL.md"}"#,
              skillClosureRead(skillURI, base64: nested ? safetyNestedBytes : safetyTopBytes), name: skillURI)
    ])
}

private func expectSafetyMappingMismatch(_ fields: String, field expected: String, nested: Bool = false) async throws {
    let script = safetyMappingScript(fields, nested: nested)
    let skills = SkillsClient(client: Client(transport: script))
    let selected = try await skills.get(skillURI)
    #expect(script.count == 1)
    do {
        _ = try await skills.load(selected)
        Issue.record("mismatched mapping reached host")
    } catch SkillVerificationError.frontmatterMismatch(let uri, let field) {
        #expect(uri == skillURI)
        #expect(field.utf8.elementsEqual(expected.utf8))
    } catch {
        Issue.record("unexpected mapping verification error: \(error)")
    }
    #expect(script.count == 2)
}

@Suite(.serialized) struct PublicSkillsExactMappingCases {
    @Test func skillsRejectsExtraCanonicalAliasAtTopLevel() async throws {
        // Both distinct JSON keys exist. Every parsed key still has an exact
        // lookup, so the old implementation silently accepted the extra key.
        for fields in [
            #"{"name":"demo","description":"A demo skill","caf\u00e9":"same","cafe\u0301":"same","optional":null}"#,
            #"{"cafe\u0301":"different","optional":null,"caf\u00e9":"same","description":"A demo skill","name":"demo"}"#
        ] {
            try await expectSafetyMappingMismatch(fields, field: "cafe\u{301}")
        }
    }

    @Test func skillsAcceptsExactTopLevelKeysAndPresentNull() async throws {
        let fields = #"{"optional":null,"caf\u00e9":"same","description":"A demo skill","name":"demo"}"#
        let script = safetyMappingScript(fields)
        let skills = SkillsClient(client: Client(transport: script))
        let selected = try await skills.get(skillURI)
        let loaded = try await skills.load(selected)
        let bytes = try #require(Data(base64Encoded: safetyTopBytes))
        #expect(Array(loaded.markdown.utf8) == Array(bytes))
        #expect(script.count == 2)
    }

    @Test func skillsReportsExactMissingOrExtraKeysDeterministically() async throws {
        let missing = #"{"name":"demo","description":"A demo skill","caf\u00e9":"same"}"#
        try await expectSafetyMappingMismatch(missing, field: "optional")
        // Missing optional, two extra keys. The first differing UTF-8 key
        // must not depend on JSON member order or randomized hashing.
        for fields in [
            #"{"name":"demo","description":"A demo skill","caf\u00e9":"same","zz":0,"aa":0}"#,
            #"{"aa":0,"zz":0,"caf\u00e9":"same","description":"A demo skill","name":"demo"}"#
        ] {
            try await expectSafetyMappingMismatch(fields, field: "aa")
        }
    }

    @Test func skillsRejectsByteDistinctOrAdditionalNestedKeys() async throws {
        for fields in [
            #"{"name":"demo","description":"A demo skill","metadata":{"nested":{"caf\u00e9":"same","optional":null},"labels":["alpha","beta"],"enabled":true}}"#,
            #"{"name":"demo","description":"A demo skill","metadata":{"nested":{"cafe\u0301":"same","caf\u00e9":"same","optional":null},"labels":["alpha","beta"],"enabled":true}}"#,
            #"{"name":"demo","description":"A demo skill","metadata":{"nested":{"cafe\u0301":"same","foreign":null},"labels":["alpha","beta"],"enabled":true}}"#
        ] {
            try await expectSafetyMappingMismatch(fields, field: "metadata", nested: true)
        }
    }

    @Test func skillsAcceptsExactNestedMappingsRegardlessOfMemberOrder() async throws {
        let fields = #"{"metadata":{"enabled":true,"labels":["alpha","beta"],"nested":{"optional":null,"cafe\u0301":"same"}},"description":"A demo skill","name":"demo"}"#
        let script = safetyMappingScript(fields, nested: true)
        let skills = SkillsClient(client: Client(transport: script))
        let selected = try await skills.get(skillURI)
        let loaded = try await skills.load(selected)
        let bytes = try #require(Data(base64Encoded: safetyNestedBytes))
        #expect(Array(loaded.markdown.utf8) == Array(bytes))
        #expect(script.count == 2)
    }
}

// GREEN3c — exact fixed-manifest membership and decimal projection.
@Suite(.serialized) struct PublicSkillsManifestAdmissionCases {
    @Test func skillsRejectsCanonicalAliasInPlaceOfExactManifestRoot() async throws {
        let requested = "skill://cafe\u{301}/SKILL.md"
        let alias = "skill://caf\u{E9}/SKILL.md"
        #expect(requested == alias)
        #expect(!requested.utf8.elementsEqual(alias.utf8))
        let file = skillClosureFile(alias, size: 53, digest: "c754fc4d6fb2ab00364240592f63a8dc6b00881ba201a117c918bd9094eed013")
        let entry = skillClosureEntry(skillClosureFrontmatter, files: [file])
            .replacingOccurrences(of: skillURI, with: requested)
        let script = SkillConsumerScript([
            .init("skills/list", "{}", skillClosureList(entry)),
            .init("skills/get", #"{"uri":"skill://cafe\u0301/SKILL.md"}"#, skillClosureGet(entry))
        ])
        let skills = SkillsClient(client: Client(transport: script))
        await skillClosureInvalid("root alias list") { _ = try await skills.list() }
        await skillClosureInvalid("root alias get") { _ = try await skills.get(requested) }
        #expect(script.count == 2)
    }

    @Test func skillsFileRejectsEvenIdenticalDuplicateExactResourceContents() async throws {
        let entry = skillClosureEntry(skillClosureFrontmatter, files: [skillClosureRoot, skillClosureSupport])
        let response = #"{"resultType":"complete","ttlMs":0,"cacheScope":"private","contents":[{"uri":"skill://demo/data.bin","blob":"AAEC/w=="},{"uri":"skill://demo/data.bin","blob":"AAEC/w=="}]}"#
        let script = SkillConsumerScript(skillClosureLoadSteps(entry) + [
            .init("resources/read", #"{"uri":"skill://demo/data.bin"}"#, response, name: supportURI)])
        let skills = SkillsClient(client: Client(transport: script))
        let selected = try await skills.get(skillURI)
        let loaded = try await skills.load(selected)
        await skillClosureInvalid("identical duplicate matching contents") {
            _ = try await skills.file(supportURI, of: loaded)
        }
        #expect(script.count == 3)
    }

    @Test func skillsSelectsExactContentEvenWhenCanonicalAliasArrivesFirst() async throws {
        let requested = "skill://demo/cafe\u{301}.bin"
        let entry = skillClosureEntry(skillClosureFrontmatter, files: [
            skillClosureRoot, skillClosureFile(requested, size: 4, digest: skillClosureDigest)])
        let response = #"{"resultType":"complete","ttlMs":0,"cacheScope":"private","contents":[{"uri":"skill://demo/caf\u00e9.bin","blob":"AAEC"},{"uri":"skill://demo/cafe\u0301.bin","blob":"AAEC/w=="}]}"#
        let script = SkillConsumerScript(skillClosureLoadSteps(entry) + [
            .init("resources/read", #"{"uri":"skill://demo/cafe\u0301.bin"}"#, response, name: requested)])
        let skills = SkillsClient(client: Client(transport: script))
        let selected = try await skills.get(skillURI)
        let loaded = try await skills.load(selected)
        #expect(try await skills.file(requested, of: loaded) == [0,1,2,255])
        #expect(script.count == 3)
    }

    @Test func skillsComparesNestedDecimalProjectionsExactlyWithoutBinaryRounding() async throws {
        // Exact bytes contain six YAML Double values, including exponent,
        // negative zero and an adjacent representable binary64 value.
        let bytes = "LS0tCm5hbWU6IGRlbW8KZGVzY3JpcHRpb246IEEgZGVtbyBza2lsbAptZXRhZGF0YToKICB2YWx1ZXM6IFswLjEsIC0yLjUsIDFlLTcsIC0wLjAsIDFlMjAsIDEuMDAwMDAwMDAwMDAwMDAwMl0KLS0tCgpIZWxsby4K"
        let fields = #"{"name":"demo","description":"A demo skill","metadata":{"values":[0.10,-2.50,0.0000001,0,100000000000000000000,1.0000000000000002]}}"#
        let different = fields.replacingOccurrences(of: "1.0000000000000002", with: "1.00000000000000021")
        #expect(fields != different)
        for (declared, expectedMatch) in [(fields,true),(different,false)] {
            let entry = skillClosureEntry(declared, files: [skillClosureFile(skillURI, size: 123,
                digest: "9a14f175a92f37199bfa6593cc66eed831e48adaebd586b4c5325ed6714b7be4")])
            let script = SkillConsumerScript([
                .init("skills/get", #"{"uri":"skill://demo/SKILL.md"}"#, skillClosureGet(entry)),
                .init("resources/read", #"{"uri":"skill://demo/SKILL.md"}"#,
                      skillClosureRead(skillURI, base64: bytes), name: skillURI)])
            let skills = SkillsClient(client: Client(transport: script))
            let selected = try await skills.get(skillURI)
            if expectedMatch {
                let loaded = try await skills.load(selected)
                let expected = try #require(Data(base64Encoded: bytes))
                #expect(Array(loaded.markdown.utf8) == Array(expected))
            } else {
                await #expect(throws: SkillVerificationError.frontmatterMismatch(uri: skillURI, field: "metadata")) {
                    _ = try await skills.load(selected)
                }
            }
            #expect(script.count == 2)
        }
    }

    @Test func skillsRejectsNonfiniteYAMLNumericProjectionWithoutTrapping() async throws {
        // The existing parser can produce a nonfinite Double for this exponent.
        // Neither a trap nor a fabricated finite numeric match is acceptable.
        let fields = #"{"name":"demo","description":"A demo skill","weight":1e400}"#
        let entry = skillClosureEntry(fields, files: [skillClosureFile(skillURI, size: 67,
            digest: "810163a8192f51646a295b2193476eb0cc30332b3e857108f4865f82c9af8ee4")])
        let script = SkillConsumerScript([
            .init("skills/get", #"{"uri":"skill://demo/SKILL.md"}"#, skillClosureGet(entry)),
            .init("resources/read", #"{"uri":"skill://demo/SKILL.md"}"#,
                  skillClosureRead(skillURI, base64: "LS0tCm5hbWU6IGRlbW8KZGVzY3JpcHRpb246IEEgZGVtbyBza2lsbAp3ZWlnaHQ6IDFlNDAwCi0tLQoKSGVsbG8uCg=="), name: skillURI)])
        let skills = SkillsClient(client: Client(transport: script))
        let selected = try await skills.get(skillURI)
        do { _ = try await skills.load(selected); Issue.record("nonfinite YAML value matched") }
        catch SkillVerificationError.frontmatterMismatch(let uri, let field) {
            #expect(uri == skillURI && field == "weight")
        } catch SkillVerificationError.invalidFrontmatter(let uri, _) {
            #expect(uri == skillURI)
        } catch { Issue.record("unexpected numeric verification error: \(error)") }
        #expect(script.count == 2)
    }
}
