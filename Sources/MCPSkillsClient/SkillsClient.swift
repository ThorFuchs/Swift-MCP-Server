// SPDX-License-Identifier: Apache-2.0
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation
import JSON
import MCPClient
import MCPSkillsFormat

/// One skill a server lists (`skills/list`, `skills/get`), before anything is fetched.
public struct SkillEntry: Sendable {
    /// The `SKILL.md` URI, for example `skill://pdf-processing/SKILL.md`.
    public let uri: String
    /// The frontmatter as the server declared it.
    public let frontmatter: JSON
    /// Every file of the skill with its expected digest and size, `SKILL.md` included.
    public let files: [SkillFileEntry]
    public let raw: JSON

    public var name: String? { frontmatter.objectValue?["name"]?.stringValue }
    public var description: String? { frontmatter.objectValue?["description"]?.stringValue }

    init(_ value: JSON) throws {
        guard let object = value.objectValue, let uri = object["uri"]?.stringValue, uri.hasPrefix("skill://"),
              let frontmatter = object["frontmatter"], let fields = frontmatter.objectValue,
              fields["name"]?.stringValue != nil, fields["description"]?.stringValue != nil,
              let resources = object["resources"]?.arrayValue else { throw ClientError.invalidResponse("skill entry") }
        let manifest = try resources.map(SkillFileEntry.init)
        // File identities are exact decoded strings. Do not collapse distinct
        // Unicode spellings or pick one of several declarations for a URI.
        var identities = Set<JSONKey>()
        for file in manifest {
            guard identities.insert(JSONKey(file.uri)).inserted else {
                throw ClientError.invalidResponse("duplicate skill manifest URI")
            }
        }
        guard identities.contains(JSONKey(uri)) else {
            throw ClientError.invalidResponse("skill manifest missing exact SKILL.md URI")
        }
        self.uri = uri; self.frontmatter = frontmatter; raw = value
        files = manifest
    }
}

/// One file of a skill as the server listed it.
public struct SkillFileEntry: Sendable, Equatable {
    public let uri: String
    /// `sha256:` followed by 64 lowercase hex digits.
    public let digest: String
    /// The size in bytes.
    public let size: Int

    init(_ value: JSON) throws {
        guard let object = value.objectValue, let uri = object["uri"]?.stringValue, !uri.isEmpty,
              let digest = object["digest"]?.stringValue,
              let size = try? object["size"]?.numberValue?.integer(as: Int.self), size >= 0 else {
            throw ClientError.invalidResponse("skill resource entry")
        }
        self.uri = uri; self.digest = digest; self.size = size
    }
}

/// A skill whose `SKILL.md` was fetched and verified.
public struct LoadedSkill: Sendable {
    public let entry: SkillEntry
    /// The verified `SKILL.md`, frontmatter included.
    public let markdown: String
}

/// Why fetched skill content was rejected. Rejected content is never returned.
public enum SkillVerificationError: Error, Sendable, Equatable {
    /// The URI is not a file of this skill's entry, so it cannot be verified.
    case notListed(uri: String)
    /// The server returned no content for the URI.
    case missingContent(uri: String)
    /// The byte length differs from the entry's `size`.
    case sizeMismatch(uri: String, expected: Int, actual: Int)
    /// The SHA-256 digest differs from the entry's `digest`.
    case digestMismatch(uri: String)
    /// The entry's digest is not `sha256:` plus 64 lowercase hex digits.
    case unsupportedDigest(uri: String)
    /// `SKILL.md` is not UTF-8 or its frontmatter does not parse.
    case invalidFrontmatter(uri: String, reason: String)
    /// The parsed frontmatter differs from the entry's frontmatter in this top-level field.
    case frontmatterMismatch(uri: String, field: String)
}

/// The client side of the Skills extension (`io.modelcontextprotocol/skills`, SEP-2640).
///
/// Nothing is fetched ahead of need: `list` and `get` return entries only; `load` fetches
/// `SKILL.md`; `file` fetches one supporting file when the host needs it. Every fetched
/// file is checked against its entry's size and SHA-256 digest, and `SKILL.md`'s
/// frontmatter is compared field by field with the entry's, before anything is returned.
public struct SkillsClient: Sendable {
    public static let extensionIdentifier = "io.modelcontextprotocol/skills"
    public let client: Client

    public init(client: Client) { self.client = client }

    /// Whether the server declares the extension (from `server/discover`).
    public static func isSupported(by server: ServerDescription) -> Bool {
        server.extensionSettings(extensionIdentifier) != nil
    }

    /// `skills/list`: one page of entries with validated cache metadata and an opaque cursor.
    public func list(cursor: String? = nil) async throws -> Page<SkillEntry> {
        let params = cursor.map { [JSONMember("cursor", value: .string($0))] } ?? []
        let result = try await client.request("skills/list", params: params)
        let object = try Self.completeEnvelope(result, method: "skills/list")
        guard let skills = object["skills"]?.arrayValue else { throw ClientError.invalidResponse("skills/list result") }
        let nextCursor: String?
        if let value = object["nextCursor"] {
            guard let cursor = value.stringValue else { throw ClientError.invalidResponse("skills/list nextCursor") }
            nextCursor = cursor
        } else { nextCursor = nil }
        return Page(items: try skills.map(SkillEntry.init), nextCursor: nextCursor, raw: result)
    }

    /// `skills/get`: the entry of one skill by its exact `SKILL.md` URI.
    /// Rejects a mismatched URI or invalid completion/cache metadata.
    public func get(_ uri: String) async throws -> SkillEntry {
        let result = try await client.request("skills/get", params: [JSONMember("uri", value: .string(uri))])
        let object = try Self.completeEnvelope(result, method: "skills/get")
        guard object["nextCursor"] == nil else { throw ClientError.invalidResponse("skills/get nextCursor") }
        guard let skill = object["skill"] else { throw ClientError.invalidResponse("skills/get result") }
        let entry = try SkillEntry(skill)
        guard entry.uri.utf8.elementsEqual(uri.utf8) else {
            throw ClientError.invalidResponse("skill URI does not match request")
        }
        return entry
    }

    // Client.request validates the generic result object, not extension envelopes.
    // Keep its legacy resultType normalization; reject other discriminators here.
    private static func completeEnvelope(_ result: JSON, method: String) throws -> JSONObject {
        guard let object = result.objectValue, object["resultType"]?.stringValue == "complete" else {
            throw ClientError.invalidResponse("\(method) resultType")
        }
        // A cache hint is a mathematical nonnegative integer, not a Swift Int
        // or a floating-point duration. Preserve its exact admitted JSON value.
        guard let ttl = object["ttlMs"]?.numberValue, ttl.isInteger, !ttl.isNegative,
              let scope = object["cacheScope"]?.stringValue, scope == "public" || scope == "private" else {
            throw ClientError.invalidResponse("\(method) cache metadata")
        }
        return object
    }

    /// Fetches and verifies `SKILL.md`. Throws `SkillVerificationError` on any mismatch.
    public func load(_ entry: SkillEntry) async throws -> LoadedSkill {
        let bytes = try await fetch(entry.uri, of: entry)
        guard let markdown = String(validating: bytes, as: UTF8.self) else {
            throw SkillVerificationError.invalidFrontmatter(uri: entry.uri, reason: "not UTF-8")
        }
        let parsed: FrontmatterValue
        do { parsed = try Frontmatter.parse(markdown) }
        catch { throw SkillVerificationError.invalidFrontmatter(uri: entry.uri, reason: "line \(error.line): \(error.reason)") }
        if let field = Self.mismatch(parsed, entry.frontmatter) {
            throw SkillVerificationError.frontmatterMismatch(uri: entry.uri, field: field)
        }
        return LoadedSkill(entry: entry, markdown: markdown)
    }

    /// Fetches and verifies one file of a loaded skill.
    public func file(_ uri: String, of skill: LoadedSkill) async throws -> [UInt8] {
        try await fetch(uri, of: skill.entry)
    }

    // MARK: Verification

    private func fetch(_ uri: String, of entry: SkillEntry) async throws -> [UInt8] {
        guard let expected = entry.files.first(where: { $0.uri.utf8.elementsEqual(uri.utf8) }) else {
            throw SkillVerificationError.notListed(uri: uri)
        }
        let contents = try await client.readResource(uri)
        let matching = contents.filter { $0.uri.utf8.elementsEqual(uri.utf8) }
        guard matching.count <= 1 else { throw ClientError.invalidResponse("ambiguous skill resource contents") }
        guard let content = matching.first else { throw SkillVerificationError.missingContent(uri: uri) }
        let bytes = content.bytes
        try Self.verify(bytes, against: expected)
        return bytes
    }

    static func verify(_ bytes: [UInt8], against expected: SkillFileEntry) throws(SkillVerificationError) {
        guard bytes.count == expected.size else {
            throw .sizeMismatch(uri: expected.uri, expected: expected.size, actual: bytes.count)
        }
        let hex = expected.digest.dropFirst("sha256:".count)
        guard expected.digest.hasPrefix("sha256:"), hex.count == 64, hex.allSatisfy({ ("0"..."9").contains($0) || ("a"..."f").contains($0) }) else {
            throw .unsupportedDigest(uri: expected.uri)
        }
        let actual = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        guard actual == hex else { throw .digestMismatch(uri: expected.uri) }
    }

    /// The first top-level field where the parsed frontmatter and the entry's differ, or nil.
    static func mismatch(_ parsed: FrontmatterValue, _ declared: JSON) -> String? {
        guard case .mapping(let fields) = parsed, let object = declared.objectValue else { return "(root)" }
        return mappingMismatch(fields, object)
    }

    // Compare exact decoded keys at every mapping level, using the same
    // identity as JSONObject lookup. Swift String equality would merge
    // canonically equivalent but byte-distinct keys.
    private static func mappingMismatch(_ fields: [(key: String, value: FrontmatterValue)], _ object: JSONObject) -> String? {
        var parsedKeys = Set<JSONKey>()
        for (key, _) in fields {
            guard parsedKeys.insert(JSONKey(key)).inserted else { return key }
        }
        let declaredKeys = Set(object.members.map(\.key))
        if let key = parsedKeys.symmetricDifference(declaredKeys).min(by: {
            $0.string.utf8.lexicographicallyPrecedes($1.string.utf8)
        }) {
            return key.string
        }
        for (key, value) in fields {
            guard let declared = object[JSONKey(key)], matches(value, declared) else { return key }
        }
        return nil
    }

    static func matches(_ parsed: FrontmatterValue, _ declared: JSON) -> Bool {
        switch (parsed, declared) {
        case (.string(let a), .string(let b)): return a.unicodeScalars.elementsEqual(b.unicodeScalars)
        case (.boolean(let a), .boolean(let b)): return a == b
        case (.null, .null): return true
        case (.integer(let a), .number(let b)): return (try? b.integer(as: Int64.self)) == a
        case (.double(let a), .number(let b)):
            // Match the existing YAML Double -> native JSON encoder projection.
            // Never round the received exact decimal to binary64 for equality.
            guard let projected = try? JSONNumber.fromFiniteDouble(a) else { return false }
            return projected == b
        case (.sequence(let a), .array(let b)): return a.count == b.count && zip(a, b).allSatisfy { matches($0, $1) }
        case (.mapping(let fields), .object(let object)):
            return mappingMismatch(fields, object) == nil
        default: return false
        }
    }
}
