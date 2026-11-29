# A2.3 — Public-consumer contracts (Core #29)

Status 2026-11-27: source audit and first test-only candidate prepared;
native qualification NOT_RUN. No production fix or API freeze decision.
Baseline `415f62594e87a573ebea1f2bb701d5c24ad92cc1`, tree
`c6b300777f6ba9d4d26c3d88df861a7b56f65c91`.
Branch `test/core29-a23-consumer-contracts`. Independent from A2.2b/c/d.

## Authority and existing execution evidence

- [Accepted CS3 A1–A11, B1–B5, C and D](../Plans/CS3-CLIENT-API-REVIEW.md),
  blob `057aec8ec16fe811ade8c542aa9a58a84a359764` at baseline.
- [Core client guide](../CLIENT.md) and the public DocC catalogs of
  MCPClient, MCPTasksClient and MCPSkillsClient.
- Frozen [2026-07-28 schema](../../Reference/Protocol/schema/2026-07-28/schema.json)
  and Resources, Prompts and Completion specification pages in Reference/Protocol.
  Frozen extension overviews: Reference/Protocol/docs/extensions/tasks/overview.mdx
  and skills/overview.mdx. These are the locally retained extension descriptions,
  not a separately fetched latest extension-specification claim.
- [Issue #29](https://github.com/ThorFuchs/Swift-MCP-Server/issues/29) and
  [API/release contract #30](https://github.com/ThorFuchs/Swift-MCP-Server/issues/30).
- [Baseline post-merge CI 46062633342](https://github.com/ThorFuchs/Swift-MCP-Server/actions/runs/46062633342):
  macOS job 140720307091 and Linux job 140720307360 checked out the exact
  baseline, Swift 6.4.2, ARM64, 16 passing bundle summaries, 368/368
  functions each. Both verify all six dependency files; macOS 15/15 DocC.
  Reviewed raw logs: the 15 existing consumer witnesses named below
  each passed exactly once on each platform. This is baseline evidence,
  not a pass of the new 27 tests.

Public API under review: Client, its configuration/views/errors/transport
interface, TasksClient and SkillsClient. Physical transports (Stdio, HTTP)
are separate owners. No change to Reference, manifests, dependencies,
public signatures, existing tests or source in this batch.

## CS3 decision inventory

Status vocabulary: BASELINE_PASS = specific pre-existing test passed in
both baseline CI legs; SOURCE_PRESENT = declaration/implementation inspected,
not complete behavioral qualification; PROBE = new test not executed;
FREEZE_REVIEW = ambiguity for #30 rather than an authorized breaking change;
DEFERRED = separately owned contract. Source and test paths below refer
to the immutable baseline unless explicitly labeled new.

| CS3 | Existing source / execution evidence | Acceptance for A2.3 | Status |
| --- | --- | --- | --- |
| A1 resources/read typed contents | Client.readResource; ClientTypes.ResourceContents; ClientCases.discoverListAndCallPreserveWhatTheServerSent; ClientTypeViews.resourceContentsRequireTextOrValidBase64 | Ordered multiple text/blob entries, exact decoded bytes, missing/optional fields handled, valid empty contents distinct from typed not-found, malformed content rejected. Raw retention question below. | BASELINE_PASS + PROBE + FREEZE_REVIEW |
| A2 PromptResult / messages | Client.getPrompt, ClientTypes.PromptResult; ClientTypeViews.promptsCompletionsTemplatesAndServerInfo | Both roles, typed content union, exact argument encoding and omitted empty arguments, raw envelope and original message metadata retained; malformed role rejected. | BASELINE_PASS + PROBE |
| A3 Content / ToolResult | ClientViews.ToolResult; ClientTypes.Content; ClientTypeViews.contentBlocksDecodeAndUnknownOnesPassThrough | Typed known blocks and text projection, preserve structuredContent, error flag and raw; direct raw view preserves unknown. Do not silently weaken frozen standard wire schema. | BASELINE_PASS + PROBE + FREEZE_REVIEW |
| A4 Completion / references | Client.complete, ClientTypes.CompletionReference and Completion; ClientTypeViews.promptsCompletionsTemplatesAndServerInfo | Both ref discriminators, exact argument/context values, omission vs empty, optional total/hasMore and raw, accept 100 values and reject 101. | BASELINE_PASS + PROBE |
| A5 ResourceTemplate / typed page | Client.listResourceTemplates, ClientTypes.ResourceTemplate; same ClientTypeViews witness | Preserve unexpanded URI template, advertised metadata and raw, opaque cursor incl empty, reject invalid template. | BASELINE_PASS + PROBE |
| A6 RejectedTool | Client.rejectedTools, ClientTypes.RejectedTool; ClientTypeViews.errorsCompareAndExposeCodes; ToolCatalogInvariantCases (A2.1) | Typed Sendable/Equatable representation, previously admitted catalog lifecycle remains intact. | BASELINE_PASS + PROBE for public type shape; retention A2.2d |
| A7 LoggingLevel | ClientConfiguration.logLevel, ClientViews.LogMessage, ClientTypes.LoggingLevel; ClientTypeViews.errorsCompareAndExposeCodes | Eight severity cases, typed configuration and delivered level; public compile witness. Further callback lifetime owned by A2.2b. | BASELINE_PASS + PROBE |
| A8 Implementation / ServerDescription | Client.discover, ClientViews.ServerDescription, ClientTypes.Implementation; ClientTypeViews.promptsCompletionsTemplatesAndServerInfo, ClientCases.discoverListAndCallPreserveWhatTheServerSent | Typed identity name/version/title, raw extra fields and declared extension settings remain available. | BASELINE_PASS + PROBE |
| A9 SubscriptionFilter | Client.listen, ClientTypes.SubscriptionFilter; ClientTypeViews.filtersAndHandlerAnswersEncodeAsTheSchemaExpects; ClientListenInvariantCases and ClientListenBoundaryCases (A2.2a) | Public typed filter and extension members; preserve already qualified admission behavior. Tasks-specific extension membership is A2.3, general identity/retention A2.2d. | BASELINE_PASS + PROBE; physical delivery DEFERRED A2.2b |
| A10 ClientError | ClientError.swift; ClientTypeViews.errorsCompareAndExposeCodes | Match typed code/message/data, required extension names, modern and legacy resource not-found; no message-string parsing. | BASELINE_PASS + PROBE |
| A11 typed handlers | ClientConfiguration and ClientTypes; ClientTypeViews.inputRequestsDecode, filtersAndHandlerAnswersEncodeAsTheSchemaExpects; ClientCases.inputRoundsAreAnsweredByTheConfiguredHandlers | Public Sendable typed signatures for elicitation, sampling, roots, raw additional handlers. Behavior across rounds, cancellation and handler failures owned by A2.2c. | BASELINE_PASS + PROBE for public shape; MRTR DEFERRED |

CS3 B1 pagination helpers, B2 typed Tool annotations/execution, B3 shared
transport retryability, B4 generic typed structured decoding and B5 OAuth
authorization-state stream are additive roadmap items, not A2.3 requirements.

CS3 C: Client actor, calling-task ownership, validation and limits are
documented; current catalog state is more detailed than the original CS3
description. A2.1 covers catalog lifecycle; A2.2b covers physical
ownership/cancellation; A2.2c covers MRTR; A2.2d covers retained schema,
resource identity and authorization isolation. A2.3 verifies the consumer
shape and standard result validation without rewriting these subsystems.
Generic Client.request validates only the JSON-RPC/result-object contract,
so extension wrappers own their additional semantics (also stated in
MCPClient DocC). Do not interpret CS3's standard validation promise as
automatic validation of arbitrary extension schemas.

CS3 D: Core DocC catalogs present and 15/15 build receipts at baseline.
Existing real fixture and ResearchExplorer client are evidence; a fresh
external package consumer, canonical README/example and final symbol
inventory belong to #30. No new manifest or example in this first batch.
HTTP client and authorization products belong to the separate HTTP audit.

## New public-wire probes

Files: Tests/MCPClientTests/PublicConsumerContractTests.swift (13 functions),
Tests/MCPTasksClientTests/PublicTasksConsumerContractTests.swift (7),
Tests/MCPSkillsClientTests/PublicSkillsConsumerContractTests.swift (7).
No internal imports. Finite scripted ClientTransport uses the actual request
ID, independently authored response frames, exact method, routing name,
params/cursor, version metadata and call counts. Each receive is awaited.
These are consumer/protocol tests, not physical transport or race proof.

### Resources / Prompts / Completion / shared types

| Test function | Acceptance and predicted baseline |
| --- | --- |
| resourcePagesPreserveRawMetadataAndEmptyCursor | PASS expected: list metadata, raw title/size/_meta, empty cursor forwarded exactly, terminal nil |
| resourceTemplatesPreserveOriginalTemplateAndOpaqueCursor | PASS expected: template/title/description/MIME/raw; opaque continuation unchanged |
| resourceReadReturnsAllTextAndBinaryEntriesInOrder | PASS expected: multiple URIs allowed, UTF-8 text and binary incl 0xff, empty text and optional MIME |
| existingEmptyResourceIsNotConvertedToNotFound | PASS expected: successful empty contents |
| resourceNotFoundPreservesModernAndLegacyTypedErrors | PASS expected: -32602 and -32002 retain code/message/data |
| resourceReadRejectsInvalidBlobAndMissingRequiredMetadata | PASS expected: malformed base64, absent cache fields, missing URI each reject before typed content |
| promptPagesPreserveArgumentsAndRawMetadata | PASS expected: raw argument definitions/title/meta and exact empty cursor |
| promptGetEncodesArgumentsAndPreservesMixedContent | PASS expected: exact name/arguments incl newline, omitted empty arguments; text/image/audio/link/embedded bytes, order, role, raw and empty message result |
| malformedPromptAndTemplateResultsDoNotReachConsumer | PASS expected: invalid role and missing URI template reject |
| completionEncodesBothReferencesAndOptionalContext | PASS expected: prompt and resource reference, prior arguments, omission, nil vs false, raw |
| completionAccepts100ValuesAndRejects101 | PASS expected: exact frozen maxItems boundary, no truncation |
| discoveryAndToolResultsKeepPublicRawViews | PASS expected: server identity/extensions, typed error result and structured payload without losing raw |
| publicViewsHandlersAndTypedErrorsNeedNoTestableImport | PASS expected: public Sendable witnesses, typed handler configuration, filter, error codes, direct non-validating raw unknown view |

These extend baseline internal view tests to actual public SDK calls.
Never introduce a new requirement that resource response URIs all equal
the request URI: the frozen Resources page explicitly permits multiple
contents. Empty successful contents are not proof of a nonexistent resource.
Completion debounce/cache is a host policy, not a speculative SDK addition.

### Tasks extension

Baseline actual witnesses in TasksClientCases: toolCallsBecomeTasksAndCompleteThroughPolling,
inputRequestsAreAnsweredOncePerKeyThroughUpdate, failedAndCancelledTasksSurfaceAsErrors,
followReceivesStatusNotificationsUntilEveryTaskIsTerminal, requestsRequireTheExtensionDeclaration.

| Test function | Acceptance and predicted baseline |
| --- | --- |
| tasksConsumerInlineAndDeferredOutcomesPreserveResult | PASS expected: inline vs task discriminator, raw state/result, working to completed polling, no extra exchange |
| tasksConsumerExplicitCancelAndTypedServerFailure | PASS expected: explicit cancel on wire, failed terminal result mapped to code/message/data |
| tasksConsumerAllRequestEntrypointsRequireDeclarationBeforeWire | PASS expected: call/get/update/cancel/follow reject missing declaration with no request |
| tasksConsumerGetCannotReturnDifferentTaskIdentity | RED predicted: reject mismatched taskId as ClientError.invalidResponse |
| tasksConsumerFollowAgreedSubsetCompletesWithoutPolling | PASS expected: only agreed task reaches terminal; no tasks/get or tasks/cancel |
| tasksConsumerFollowDoesNotExposeUnacknowledgedTask | RED predicted: valid stream ID but unagreed taskId must not reach callback or final map. Ignore or reject invalidResponse before exposure; choose/document exact policy before fix |
| tasksConsumerFollowCannotReturnSuccessWithMissingAgreedFinal | RED predicted: graceful listen completion with missing agreed terminal state is invalidResponse, not successful partial result |

Source evidence: TasksClient.get constructs TaskSnapshot directly without
matching the requested taskId. TasksClient.follow invokes onUpdate before
FollowState.record; record stores any terminal task and finals is returned
without filtering or checking completeness after a normal stream close.
The public method explicitly promises all agreed terminal states and excludes
unknown/foreign IDs. These are testable API invariants, not proven defects
until native evidence arrives. Extension-level membership belongs to
MCPTasksClient; do not modify general Core SubscriptionAdmission or transports.
Additional source audit candidates, not yet native-test decisions:
ACK containing an unrequested task ID, invalid task status/result combinations,
malformed task state/error/inputRequests, repeated terminal events, and identity
of polling updates. Existing input-key-once witness remains required.
Local wait/follow cancellation vs remote tasks/cancel is documented and
coordinated with A2.2b/c; durable persistence/approval remains host-owned.

### Skills extension

Baseline actual witnesses in SkillsClientCases: listsWithoutFetchingThenLoadsAndVerifiesFilesOnDemand,
tamperedSkillFilesAreRejectedBeforeUse, frontmatterComparisonIsFieldByField.

| Test function | Acceptance and predicted baseline |
| --- | --- |
| skillsConsumerDirectLookupLoadsOnlyExplicitlyRequestedFiles | PASS expected: discover then get by URI without list, preserve entry, fetch SKILL.md then explicitly requested binary, no read for unlisted URI |
| skillsConsumerPagesRetainRawCacheHintsAndOpaqueCursorWithoutPrefetch | PASS expected: cache hints and raw entries preserved, exact empty cursor, no content fetch |
| skillsConsumerRejectsContentForDifferentURI | PASS expected: no matching contents for manifest URI throws typed missingContent |
| skillsConsumerGetCannotSubstituteAnotherSkillURI | RED predicted: requested URI cannot silently become another skill; invalidResponse |
| skillsConsumerListAndGetRejectMissingRequiredCacheFields | RED predicted: frozen overview requires ttlMs/cacheScope; both methods reject absent fields |
| skillsConsumerRejectsNonStringContinuationInsteadOfSilentlyEnding | RED predicted: malformed cursor cannot look like a valid terminal page; invalidResponse |
| skillsConsumerFixedManifestProfileDeclinesDynamicWithoutFetching | PASS expected: existing fixed-manifest profile declines dynamic, which the frozen overview permits; no speculative new support |

Source evidence: SkillsClient.get accepts any SkillEntry returned in skill;
list/get use Client.request and check selected member shapes, not the
required cache fields; list converts wrong-type cursor to nil. The retained
Skills overview requires complete/ttlMs/cacheScope and cursor forwarding,
and binds skill identity to originating server and URI. The proposed typed
rejection is an SDK consumer policy. For tests other than explicit discovery,
the scripted peer is assumed to be an already-known supported server;
the SDK is not required to add stateful discovery or cache policy here.
Additional validation follow-up: invalid cacheScope/negative or unrepresentable
TTL and extension resultType, duplicate/missing manifest paths, digest grammar,
identity comparisons on byte-distinct Unicode. Audit existing notListed,
missingContent, sizeMismatch, digestMismatch, unsupportedDigest,
invalidFrontmatter and frontmatterMismatch behavior. Fixed manifest integrity
does not establish content trust or execution permission. Dynamic skill support
and directoryRead convenience API are not required by this batch.

## Freeze decisions and ownership boundaries

1. CS3 principles say every typed view retains raw, and A1 explicitly
   mentions raw for ResourceContents. Actual public enum ResourceContents
   has only typed text/blob cases and bytes/uri/mimeType. readResource
   returns an array, not the result envelope. The raw cache fields and per-item
   _meta cannot be recovered through that typed call. Other parent views
   (PromptResult, ToolResult) retain their full raw envelope, even when nested
   Content/PromptMessage does not. Explicitly resolve the A1/documentation
   divergence in #30; do not invent a new public representation or silently
   assert that all raw fields are preserved. Generic request is a separate,
   less-validated raw path, not equivalent to typed read.
2. CS3 says no public tuples; A6 RejectedTool implements the specific
   promised replacement. Remaining public tuples observed in
   OutgoingRequest.parameterHeaders, ToolHeaders.headers(for:),
   TasksClient.declaration and TaskSnapshot.error. Record exception or
   separately approved ADR before freeze; no test-only API redesign.
3. Content.unknown exists and raw ToolResult initialization supports it.
   The frozen standard ContentBlock schema enumerates the five known types.
   Preserve the distinction between direct raw view and validated wire
   calls; decide any documentation mismatch at #30 without weakening schema.
4. SkillsClient currently requires skill:// in SkillEntry while the retained
   overview says servers SHOULD use that scheme but MAY use another. This
   is a fixed-profile interoperability limitation to decide explicitly
   before freeze; not a mandate to add dynamic skills or directory APIs.
   Origin binding, retained-manifest authorization and byte-exact URI equality
   need coordination with A2.2d/host policy.
5. A2.2c owns host handler runtime/round execution; A2.2b owns physical
   stream cancellation and receiver lifetime. A2.2d owns catalog/schema
   retention and cross-context identity. Keep production changes, if
   supported by native RED, in the owning wrapper or agreed localized
   function. No shared Client.swift changes without coordination.
6. API-freeze application consumer feasibility (MF1/MF2/MF3): typed values,
   raw schemas/results, host sampling and typed errors are inputs to #30;
   no FoundationModels import/product, new adapters, OAuth or API freeze
   decision here.

## Next native gate and acceptance

27 new functions: 13 Core, 7 Tasks, 7 Skills. Static expectation 21 PASS
and 6 RED functions, not actual test results. Some functions contain
multiple scenarios; never count those as independent function receipts.
First three focused Debug legs on exact test-only commit:
   
    swift test --force-resolved-versions --jobs 2 -c debug --filter PublicConsumerContractCases
    swift test --force-resolved-versions --jobs 2 -c debug --filter PublicTasksConsumerContractCases
    swift test --force-resolved-versions --jobs 2 -c debug --filter PublicSkillsConsumerContractCases

Preserve each exit and raw log even if a prior leg fails. Accept only
specific named assertions after successful native compilation and valid
fixture/control receipts; a timeout, unexpected fixture failure, compile
error or unknown error is not a proved RED. If existing behavior passes,
document evidence, do not manufacture RED. Review exact failing assertion
and contract before smallest authorized production correction. All original
baseline tests remain unchanged. Additional follow-up test slices may be
needed for the source-review candidates and freeze decisions above.

After corrected candidate: same tests Debug/Release, complete Scripts/test.sh
on macOS/Linux and matching optimized fixtures, existing full HTTP
interoperability against immutable compatible graph, then sequential
integration against newest main (other A2.2 branches may have advanced).
Expected full population 395 functions only if exactly these 27 tests and
no concurrent additions are admitted. Record actual inventory; no double
counting or extrapolation. CI is canonical release evidence (ADR-0001).
No PR until required local full run, no merge, tag, or final RC1 GO.

Authoring: remote blobs verified; 74 static raw JSON literal occurrences
parse after substituting numeric request-ID placeholder where present;
dynamic interpolation/fragments excluded from that check. Two known skill
byte/digest vectors independently recomputed (53 UTF-8 bytes; 4 binary
bytes). Native SwiftPM typecheck and tests not yet executed. Launcher
performs exact source syntax checks before native testing. No new
dependency or test transport in shipping products.


## GREEN1 — Tasks consumer integrity (2026-11-28)

Native RED2 [review](https://github.com/ThorFuchs/Swift-MCP-Server/issues/29#issuecomment-7245322808):
`ecec890aa9be57ac8b95145c1d731ea9e7e90a85`, tree `c84614eb068d4d165476a5c31496a02150211cb5`.
Original return SHA-256 `bc1aa620ea22acc888de3308fc33fd5ec8f750e972ca44ad71f8a424aeefab0b`.
All 27 named functions ran; 21 PASS and exactly six predicted RED
functions (eight issues). Core 13/13; Tasks 4 PASS/3 RED; Skills 4
PASS/3 RED. RED1 remains BUILD_BLOCKED. No production change was made
before this accepted RED. All four archived blobs and dependency
receipts rechecked; six hashes equal, clean working tree.

### Scoped production correction and policy

[Boundary tests first](https://github.com/ThorFuchs/Swift-MCP-Server/commit/a5db4af8866e3d8af3e607fddab2e0df77c4b015),
then [TasksClient implementation](https://github.com/ThorFuchs/Swift-MCP-Server/commit/7f3ea45849f4c55f1a704679238bdad7bdcc8c3b).
Original seven RED2 Tasks tests are preserved as a byte-identical file
prefix (not an unchanged whole blob). Five new functions exercise the
chosen boundary policy. They have not had a separate native RED run.
Only `Sources/MCPTasksClient/TasksClient.swift` changes in production,
blob `6618b114f1dc03ccbcd78bd600fb4d94c26f08d1`.

- T1: `get` rejects a returned ID not exactly equal in UTF-8 to the
  requested ID, before returning or advancing a polling chain.
- T2: the per-follow actor retains the exact requested/acknowledged ID
  sets. An acknowledgement must contain only requested nonempty string
  IDs; omitted or empty taskIds means no agreement (the existing server
  omits an empty extension filter). Reject wrong type or expanded
  membership. Identical duplicate IDs are set members; two byte-distinct
  IDs which would collide as public Swift String dictionary keys are
  rejected rather than silently overwritten. This is a fail-closed SDK
  policy, not a new wire requirement or public API change.
- Admit a decoded task event against the acknowledged byte-exact set
  before either invoking onUpdate or recording a final snapshot.
  No generic Core subscription, transport or other extension changes.
- T3: a normal listen return is successful only when all agreed IDs
  have terminal snapshots. Preserve the existing owned child task and
  cancel it locally once done. Preserve invalid-response errors even
  if observed after all finals arrived; other post-completion teardown
  errors retain the prior tolerated behavior. Recheck caller
  cancellation before returning the final map. No remote tasks/cancel
  is sent by follow; the explicit cancel API and wait behavior unchanged.

Boundary suite `PublicTasksConsumerBoundaryCases`: exact get identity;
expanded/malformed ACK (three cases); omitted/empty ACK (two controls);
byte-exact event membership; unrepresentable public dictionary agreement.
No new API, dependency, detached task or deadline. Terminal transition
semantics, full extension task-shape validation, local wait/remote
cancellation races and broader transport ownership remain separate
boundary audits; no claim of general Task conformance.

Authoring: exact augmented test blob `786ed46409cb333de374a9dd31e1a18dd34e1bfa`
reconstructed from archived original and parsed with Swift 6.2.1 Linux.
Copied new FollowState and follow sections matched remote lengths and
FNV-1a checksums, then compiled in Swift language mode 6 with stub
JSON/client/snapshot types. Ten isolated scripted controls passed
(agreed subset, foreign event, incomplete, omitted/empty agreement,
expanded/malformed agreement, byte-distinct event, unrepresentable
agreement, late invalid event). This is not a complete SDK compile,
native execution, or real-transport evidence.

### Native scoped gate

Five separately logged locked Debug legs, exact new candidate:
Core public 13/13, original Tasks 7/7, boundary Tasks 5/5, existing
TasksClientCases 5/5, Skills public 4 PASS / same 3 RED. Total 37
functions (34 expected PASS, 3 retained RED); all 17 Tasks functions
must pass. Preserve raw assertions and exact source identities;
no new unexpected failure accepted. Keep Skills source and tests
unchanged; do not mark the overall audit GREEN. Native NOT_RUN.
Existing historical redundant #require diagnostics are outside this
fix; no assertion weakened. Proceed to Skills GREEN2 only after
scoped native review. Full Debug/Release, HTTP and integration gates
remain later requirements. No PR, merge, release or freeze decision.


## GREEN2 — Skills consumer integrity

[Native GREEN1 accepted](https://github.com/ThorFuchs/Swift-MCP-Server/issues/29#issuecomment-7245833755):
`0914b22fc329aee666c6e94cb510f88175d86dce`, tree `ad4b3c5cafe69bb597e9aa7e18051f0e1d3fe298`.
Original archive `core-a23-tasks-green1-lAAz3wvV.tar.gz`, SHA-256
`6cbedd057a560228cb49a8a0d4761fb6d3fcffdef5c0b2517a292e0e5d72fe52`.
37 named functions, 34 PASS, exactly the remaining three Skills RED
functions with four assertion issues. All 17 Tasks functions PASS.
The original accepted GREEN1 archive was reopened and its digest,
stage exits and integrity summary rechecked for this authoring step.
Keep the original isolated base for this correction: main has since
advanced with A2.2b.2 (`1b44c3c91d9f1ce128401e3ba2679555c11ab700`
observed at the start). A later integration candidate must include and
requalify the then-current main. No merge or rebase in GREEN2.

### Minimal correction, evidence, and explicit policy

- Boundary test commit [f93319c](https://github.com/ThorFuchs/Swift-MCP-Server/commit/f93319cf2db969a4829ed6aa53487d4ed6b64ae0)
  precedes production [2243a0e](https://github.com/ThorFuchs/Swift-MCP-Server/commit/2243a0eb4b4de18690cdd6edf2ce0792ebce7670).
  Seven additional functions; the original seven RED2 Skills tests are a
  byte-identical prefix, not an unchanged whole blob.
- The historical TamperingTransport list fixture lacked both cache
  fields. The separate [fixture-only commit 62b2114](https://github.com/ThorFuchs/Swift-MCP-Server/commit/62b2114c9175d6842049c322ca844efe03e5fe59)
  adds exactly `"ttlMs":0,"cacheScope":"private"` to its successful
  metadata response, one replaced line; inverse replacement recovers
  the original source. No assertion, digest, frontmatter, input or
  resource-fetch behavior changed. Original three integration test
  functions remain; real SkillCatalog.list/get already supply these
  cache fields.
- S1: SkillsClient.get checks returned entry URI against the requested
  string by exact UTF-8 equality before returning the typed entry.
  This is identifier correlation, not URI syntax validation or
  origin/approval enforcement. No scheme normalization, implicit
  substitution, new URI scheme support or resource fetching.
- S2: validate the complete result discriminator and mandatory cache
  fields before list/get projection. The retained Skills overview
  (blob `926b4c55719c47624d94eda3df34e2a1dc98e3d0`) requires
  resultType, ttlMs and cacheScope; the existing server SkillSchemas
  (SkillProtocol.swift blob `02a78e15a9808001a75fcd39ec5e0d905d55c374`)
  specifies complete, nonnegative integer ttlMs and public/private.
  Strict rejection is an explicit SDK policy for these typed
  extension results, not a claim that every MCP client MUST reject
  absent or negative cache hints (general caching guidance provides
  stale fallback). Client.request already normalizes a missing
  resultType to complete for compatibility; preserve that behavior.
  Explicit wrong type or non-complete terminal discriminators fail.
  The generic Core MRTR engine is unchanged.
- Use pinned Swift-JSON 1.9.0 (`f2a0d12da7028edfbcb0cb307f19a921a3a12d03`)
  public JSONNumber.isInteger and isNegative; no Int or Double
  conversion, no new limit beyond existing parsing budgets.
  Equivalent integer spellings including negative zero are valid,
  large integral values beyond UInt64 remain exact. Page.raw retains
  the admitted JSON value, not necessarily original wire spelling.
  No caching implementation added.
- S3: absent list nextCursor means nil; present must be a String,
  including empty, and remains opaque. Reject any nextCursor on
  skills/get, consistent with the existing SkillSchemas.getResult
  prohibition. Extra unknown fields otherwise remain in raw values.
  No pagination helpers, automatic fetching, or cross-page cache.
- Only MCPSkillsClient/SkillsClient.swift changes in production:
  shared private completeEnvelope helper plus list/get checks.
  Blob `e3ee9039abdf5ea5ab2d8de4bbb31c959870315a`.
  TasksClient and all Tasks tests are unchanged from GREEN1.
  Fixed-manifest behavior, load/file digest verification, raw views,
  origin/approval, Unicode manifest/file-membership identity and
  broader extension validation remain separate audit decisions.

### Additional public boundary tests

| Function | Acceptance |
| --- | --- |
| skillsGetRequiresByteExactURIIdentity | canonically equivalent but byte-distinct URI rejected before return |
| skillsRejectInvalidCacheFieldsForListAndGet | ten malformed field combinations each on list/get, exact typed cache error |
| skillsAcceptExactNonnegativeIntegralCacheHintsWithoutMachineIntegerLimit | six mathematical integer spellings incl -0, exponent and value above UInt64, both scopes, both methods, raw page and entry |
| skillsRejectExplicitNonCompleteResultDiscriminators | task, other, numeric, null, boolean discriminator cannot reach typed completion |
| skillsPreserveCoreLegacyResultTypeNormalization | absent discriminator remains normalized by Core, required cache hints still present |
| skillsListRejectsPresentNonStringCursorsAndGetRejectsPagination | five nonstring list cursor cases, three prohibited get cursor cases |
| skillsListPassesOpaqueCursorWithoutNormalizationOrPrefetch | exact returned Unicode and punctuation cursor, explicit second call only |

These additional functions have not had a separate native RED run.
The three primary defects have the prior accepted native RED2 and
retained GREEN1 RED evidence. No fabricated native outcome for the
additional tests.

Authoring: reconstructed modified production and extended public
test sources from the accepted GREEN1 archive, matching remote
Git blobs `e3ee9039abdf5ea5ab2d8de4bbb31c959870315a` and
`b37c5f003313ea512b8506ee76f6013d24c746ce`; both parse with
Swift 6.2.1 Linux x86_64. Eight static JSON literals in the added
test section parsed at authoring. Inspected the exact pinned
Swift-JSON number API and server cache schema. Historical fixture
remote blob `335d09a12a38a57a5908d746d87616ae7c5acf04` matches
the single anchored replacement. Full native SDK typecheck and
test execution NOT_RUN; syntax and source checks are not GREEN.

### Native scoped GREEN2 acceptance

Seven separately logged locked Debug legs on the exact candidate:
Core public 13, Tasks original 7, Tasks boundaries 5, existing Tasks
5, Skills original 7, Skills boundaries 7, existing Skills 3.
All 47 functions must execute and pass, no retained RED. Preserve
raw receipts, exact source and dependency integrity, original seven
Skills tests and all Tasks sources/tests; verify fixture-only diff.
The 47 are focused functions, not the complete Core test population
(407 functions expected on this isolated baseline if only the
27 original + 5 Tasks + 7 Skills additions are present). Any build
failure or missing receipt remains inconclusive. A native scoped
PASS will not finish A2.3: remaining boundary and API-freeze decisions,
full native Debug/Release, current-main requalification and external
HTTP gates remain. No PR, merge, release or public API change here.


## A2.3.6 — remaining extension boundary contracts (2026-11-29)

[Native GREEN2 accepted](https://github.com/ThorFuchs/Swift-MCP-Server/issues/29#issuecomment-7255257415):
`d1c6468216cefdbbecfa098298ed8c4cf81a2ff1`, tree `5efa711934120629f1974014b34eeb024daec2fe`.
Original archive `core-a23-skills-green2-prkUX2at.tar.gz`, 52,364 bytes,
SHA-256 `fbaaf648dd64cfd0c1467183b56bc1af6355de84c28099c29b41cace91d792b9`.
Reopened archive for this step: digest, seven zero command/tee exits
and integrity PASS summary match. Accepted focused 47/47, all six
original defects have native regression witnesses. Keep the isolated
baseline; main at preparation `1b44c3c91d9f1ce128401e3ba2679555c11ab700`
contains A2.2b.2, whose integration qualification is separate.

### Authority and scope

Use retained Tasks and Skills extension overviews (blobs
`323ef4abdb885e6a634ec06721203ea34b684ba8` and
`926b4c55719c47624d94eda3df34e2a1dc98e3d0`), server TaskSchemas
`f54bbc92c95780d67f959466f35558ebcfaf605f` and SkillProtocol
`02a78e15a9808001a75fcd39ec5e0d905d55c374`, public SDK contracts,
and exact Swift-JSON 1.9.0 APIs. The overviews are retained references,
not a claim to have audited every external extension revision.
The SDK must distinguish base Task handles from DetailedTask results
and notifications: do not require detailed payloads on an ordinary
creation handle. A detailed completed task has a tool result; failed
has JSON-RPC error; input_required has a map (empty allowed). Reject
inconsistent known fields and malformed optional values instead of
silently projecting them to nil. These typed rejection policies are
explicit local SDK policies. Keep Core's generic result handling and
legacy missing-resultType compatibility. Do not impose extra
requirements on unknown metadata or interpret arbitrary extensions.

TaskSnapshot currently checks taskId/status/createdAt/lastUpdatedAt
but silently projects malformed ttlMs/pollIntervalMs/statusMessage,
wraps arbitrary result as ToolResult and defaults missing error
message. get/update/cancel do not independently check complete
discriminator. FollowState checks membership but retains terminal
snapshots with no transition check; when another agreed task remains
pending, a later conflicting state can be exposed or overwrite a final.
Tests observe these paths through public API and finite transport
scripts; no production change before a native RED.

### A2.3.6a: Tasks state and terminal boundary suite

[Tests-first commit b655d7a](https://github.com/ThorFuchs/Swift-MCP-Server/commit/b655d7a369d6079980c3d26cf5e41a5da15f56ce).
All 12 GREEN1 public Tasks functions byte-identical prefix; existing
five Tasks integration tests unchanged.

| Function | Acceptance | Predicted baseline |
| --- | --- | --- |
| taskStateRejectsMalformedRequiredAndOptionalFields | missing/invalid ttl, invalid optional poll interval and status message rejected | RED |
| taskDetailedCompletedStateRejectsMissingOrMalformedResult | missing/null/scalar, missing/wrong content, wrong nested result discriminator | RED |
| taskDetailedFailedStateRejectsMissingOrMalformedError | required error object, integral code and string message; malformed variants rejected | RED |
| taskDetailedStateRejectsContradictoryPayloadsAndMalformedInputMap | reject state-inconsistent payloads and absent/malformed detailed input map | RED |
| taskDetailedValidStatesRetainRawAndOptionalValues | all five detailed statuses including empty input map, null ttl and absent poll hint | PASS |
| taskCreationPreservesMinimalHandleWithoutDemandingDetailedFields | valid base Task remains a handle, no speculative poll | PASS |
| taskRequestsRejectNonCompleteExtensionAcknowledgements | get/update/cancel cannot interpret task result as completed extension response | RED |
| taskFollowRejectsMalformedDetailedEventBeforeHostCallback | null detailed terminal payload never reaches callback | RED |
| taskFollowRejectsTerminalRegressionBeforeCallbackWhileAnotherTaskIsPending | once t1 terminal, reject observed status rollback, other terminal status or conflicting result; t2 still pending, no scheduling-based race | RED |
| taskFollowAllowsIdenticalTerminalReplayWhileAnotherTaskIsPending | identical repeated terminal frame is safe, both finals returned | PASS |

Scope: no global history across independent get calls, no polling
deadline changes or cross-context task retention. No requirement to
reject identical repeats or guarantee delivery of frames after local
completion cancels the listener. Full nested CallToolResult and
input-request schema admission beyond these tested shapes,
unrepresentable numeric fields in existing Int? public projections,
minimal terminal creation handle completion, input-key identity and
cancellation versus remote cancel remain explicit follow-up decisions;
do not claim blanket Task conformance from these functions alone.

### A2.3.6b: Skills manifest and file boundary suite

[Tests-first commit 62df1f1](https://github.com/ThorFuchs/Swift-MCP-Server/commit/62df1f14f8a543086962c8923ffc0829d4c86d4a).
SkillEntry currently accepts an absent root URI in the manifest,
duplicate file URI records and frontmatter lacking required name or
description. SkillsClient.fetch selects first String-equal entry and
first String-equal returned resource. Exact byte identity is necessary
for manifest membership; different canonical spellings may identify
different files. Refuse ambiguous duplicate exact matching contents
rather than selecting whichever one arrives first. Other valid
resource contents in the same read remain allowed. Root/digest
fixtures and no-prefetch counts distinguish actual public exposure
from exhausted fake transport. Do not move the existing typed
unsupportedDigest verification to a different error category or
stage by accident; original tampering witnesses remain.

| Function | Acceptance | Predicted baseline |
| --- | --- | --- |
| skillsManifestRejectsMissingRootBeforeReturningMetadata | list/get reject empty or missing exact root manifest without reads | RED |
| skillsManifestRejectsDuplicateExactFileURIs | reject identical or conflicting duplicate exact URIs in fixed manifest | RED |
| skillsMetadataRequiresStringNameAndDescriptionAndNonemptyFileURI | required frontmatter string fields and nonempty manifest URI | RED |
| skillsFileRejectsUnlistedCanonicalAliasBeforeWireRead | no read for byte-distinct unlisted alias even if digest would match | RED |
| skillsFileRejectsCanonicalAliasInResourceResponse | reject response that matches only under Swift String equality | RED |
| skillsManifestKeepsByteDistinctPathsWithIndependentDigests | correctly resolve both canonically equivalent but byte-distinct paths to their different digests | RED |
| skillsFileRejectsAmbiguousDuplicateMatchingContents | reject conflicting exact matching contents instead of selecting first | RED |
| skillsFileSelectsExactUniqueContentAmongOtherResources | valid multi-resource response, unique exact target verified | PASS |
| skillsRejectsVerifiedButInvalidUTF8OrMalformedFrontmatter | matching byte digest is insufficient; invalid UTF-8/YAML typed rejection | PASS |
| skillsMatchingDecimalFrontmatterUsesExistingYAMLJSONProjection | valid YAML 0.1 equals existing server's JSON decimal projection | RED |
| skillsDecimalFrontmatterDoesNotAcceptDistinctNumberRoundedToSameDouble | reject distinct admitted decimal even when binary64 rounding would coincide | PASS |

The Unicode fixtures test exact decoded string identity through
the existing SDK, not IRI syntax or normalization policy. An
upstream resource validation refusal does not demonstrate the
intended membership behavior. Retain raw logs and classify actual
error categories. The pinned Swift-JSON JSONValueEncoder.floating
uses String(describing: value) parsed as exact decimal, whereas
SkillsClient.matches uses JSONNumber.doubleValue() whose default
policy is exact mathematical conversion; a valid encoded 0.1 can
fail to round-trip through that comparison. Do not fix this by
arbitrary rounded equality; match the existing parser/encoder
representation, not an expanded YAML decimal precision promise.
No parser or Swift-JSON dependency change.

### Isolated frontmatter safety witness

`PublicSkillsFrontmatterSafetyCases.skillsRejectsByteDistinctTopLevelFrontmatterKeyWithoutTrapping`:
both supplied values include matching required name/description.
Declared top-level key is precomposed café; verified markdown
contains decomposed cafe + combining acute. Independent digest/size
fixtures ensure matching content bytes reach verification. Pinned
JSONObject subscript uses exact JSONKey identity, while
SkillsClient.mismatch compares key sets as Swift String then force
unwraps object[key]. Hypothesis: nil unwrap trap rather than typed
frontmatterMismatch. Require typed rejection without returning
content as GREEN. Execute separately, after all ordinary tests,
with core dumps disabled. Exact named start and stderr marker
A236_FRONTMATTER_KEY_WITNESS precede load. If it traps, preserve
the actual fatal diagnostic and stack evidence; only a reviewer
can accept a specific source-attributed trap as a defect witness.
A generic crash, absent marker, compile failure, timeout or unrelated
error is inconclusive; do not count this as an ordinary semantic RED.

### Test conservation and authoring

Four previously warned nested try #require cursor calls have been
hoisted into a local requiredCursor immediately before their original
call (three Core, one Skills), preserving every predicate, cursor and
request. Separate test-only commits 5858482 and 939ed92; inverse
substitution reconstructs the original GREEN2 test prefix. The last
commit also changes only the new safety witness marker to stderr.
All 47 previous function names and production/fixture blobs remain.
New test functions: 10 Tasks + 11 ordinary Skills + 1 isolated
Skills safety witness. 51 Task JSON literals/fragments and 27 static
Skills JSON literals parsed during authoring; five new known byte
vectors independently SHA-256 checked (canonical key, decimal,
malformed YAML, invalid UTF-8 and alternate binary). Remote test
sources read back after each commit. Native SwiftPM compilation
and execution NOT_RUN. Container cannot resolve GitHub; no full
local checkout or full SDK typecheck claimed.

### Native RED3 gate

Seven retained GREEN2 Debug legs (47 expected PASS), new
PublicTasksStateClosureCases (10), new PublicSkillsManifestClosureCases
(11), separate PublicSkillsFrontmatterSafetyCases (1).
69 planned functions total; 68 ordinary functions with static
expectation 53 PASS / 15 RED, plus one separately evaluated safety
witness. Predictions are not measurements. Each ordinary function
must have its own start and terminal receipt, builds complete,
and stage exits must match actual failures. All seven retained
GREEN2 legs must still pass. Record actual outcomes even when they
differ from prediction. Runner never calls a crash GREEN or
silently converts a compile failure into semantic RED. Require
exact source hashes, clean state and six dependency verifications
after every leg and at finish. Native test-only candidate; no
production/transport/API/dependency/reference edits, PR, merge,
tag or release authorization. Further boundary/ownership questions
(e.g. originating-client binding for LoadedSkill, exact frontmatter
key sets and numeric projection at nested levels, scheme/profile
policy, digest grammar and maximum-size admission) remain explicit
scope decisions; coordinate A2.2d and #30. Review native evidence
then make only demonstrated or specifically authorized fixes.


## GREEN3a — exact frontmatter mapping safety

[Native RED3 review](https://github.com/ThorFuchs/Swift-MCP-Server/issues/29#issuecomment-7260249828):
`d9075d5d608e2ac2907e31548c43bc0d4cd56d41`, tree `aadf64ac1a6a6c20f415b9c4fb5b9f4dc6f2b5f7`.
Archive `core-a236-boundary-red3-rIoQybxE.tar.gz`, 93,673 bytes,
SHA-256 `2316011d42d4b7493b8ff930c9586dab3cf7c1dee65ca701b88ea649e9009110`.
Reopened the original archive: digest, stage ledger, equal dependency
hash receipts and integrity PASS match; isolated witness started and
emitted its marker, fatal diagnostic at SkillsClient.swift:184 (nil
unwrap), unexpected signal 5. Full stack evidence missing; do not
retroactively claim complete safety qualification. 68 ordinary
functions: 53 PASS, 15 expected RED (72 issues). Prior 47 GREEN2
regressions all PASS. Source-located trap justifies the narrow repair.

### Test-first boundary additions and correction

[Five new tests](https://github.com/ThorFuchs/Swift-MCP-Server/commit/355d1ba761bcc7459f116e3857f92b4654392f0e)
precede [production correction](https://github.com/ThorFuchs/Swift-MCP-Server/commit/05c36e12bd7493569d98c1e2c288e9ae1f0b8243).
All 69 RED3 functions remain byte-identical, including the original
isolated trap witness. Only appended tests in
PublicSkillsConsumerContractTests.swift (blob
`c6dd444e37929c35cbb4863e2cde5ead51c5dd3b`):

| Function | Acceptance |
| --- | --- |
| skillsRejectsExtraCanonicalAliasAtTopLevel | refuse extra exact JSON key even when Swift String equality merges it with an existing key; verify the reported field's UTF-8 bytes in both member orders |
| skillsAcceptsExactTopLevelKeysAndPresentNull | exact mapping, order-independent, present null differs from absent; returned bytes equal verified fixture |
| skillsReportsExactMissingOrExtraKeysDeterministically | missing null key and two extra keys, deterministic diagnostic (UTF-8 lexicographic differing key) in both orders |
| skillsRejectsByteDistinctOrAdditionalNestedKeys | reject nested canonical substitution, extra alias or replaced null key; outer top-level mismatch field remains metadata |
| skillsAcceptsExactNestedMappingsRegardlessOfMemberOrder | valid deeply nested mapping, null, sequence and boolean; raw verified markdown bytes unchanged |

The extra-alias test is a new predicted RED on the old root comparator
(all original parsed lookups exist, but Swift String key sets collapse
the extra key); no separate native run of these five tests at the
test-only commit. The actual original native trap witness is conserved.

Only production change: SkillsClient.swift, blob
`6ea4ab6156c9747778b7dfd2f9eaecdbfffab4e6`.
Root and nested mappings use one private mappingMismatch helper with
Set<JSONKey> (the pinned Swift-JSON exact decoded key identity).
Defensively reject repeated exact parsed keys; compare the exact
symmetric difference, select the first differing key in UTF-8
lexicographic order, then checked lookup and existing recursive value
matching in parser author order. No force unwrap in this comparison.
A present JSON null is a value, not an absent member. Nested mismatch
still surfaces its containing top-level field. No parser grammar or
normalization change; the YAML parser retains its existing duplicate
key policy. No numeric conversion change (decimal 0.1 RED deliberately
retained), manifest/file policy, Tasks, transport, public API, pins,
or host authorization changes. No claim of general YAML or stack-depth
safety.

### Authoring and native gate

Reconstructed production and appended test source from archived
RED3 and verified exact Git blobs against remote; both parse with
local Swift 6.2.1 Linux x86_64. Twelve new static JSON literals parse.
Two byte/size/SHA-256 vectors independently checked (80, 149 bytes).
The exact new mismatch/mappingMismatch/matches implementation
compiled in Swift language mode 6 with narrow stub JSONKey, JSONObject,
JSON and FrontmatterValue types. Ten isolated checks pass:
original alias mismatch, extra alias, present and absent null,
deterministic differences, reordered keys, nested alias and extra
alias, nested mapping inside sequence, defensive duplicate parsed
key. This is not the SDK, parser or real dependency build.
Native SwiftPM typecheck/execution NOT_RUN.

Eleven independently logged locked Debug legs: the seven retained
GREEN2 legs (47 PASS expected), Task state (3 PASS/7 retained RED),
Skills manifest (3 PASS/8 retained RED), five new exact mapping tests
(5 PASS expected), original isolated safety witness (1 PASS expected,
no trap). Total 74 named functions: 59 PASS / 15 retained RED.
The runner exit remains nonzero for the unresolved REDs; require
actual exact start/terminal receipts, successful builds, expected
stage exits, unchanged dependency hashes and clean source. No crash
or missing receipt is acceptable on GREEN3a, particularly the
unchanged isolated witness. The prior missing stack trace remains
a documented historical limitation. These are predicted native
outcomes, not a measured GREEN3a result. Follow with separate
GREEN3b Task state and GREEN3c Skills manifest/numeric work only
after reviewing this gate. Preserve isolated A2.3 baseline until
current-main qualification; full optimized, cross-platform and
HTTP gates still open. No PR, merge, tag, or release authorization.


## GREEN3b — Task state and terminal admission

[Native GREEN3a accepted](https://github.com/ThorFuchs/Swift-MCP-Server/issues/29#issuecomment-7260910624):
`283659162f96a9c7a69d9303fe898fc7858d02b1`, tree `c0d26a0a0fd8a8a9b810561afaeeefdfdf7c6e76`.
Reopened original archive `core-a236-frontmatter-green3a-EKVfpQF3.tar.gz`;
SHA-256 `a36fa4817f43a6d9ea8fd2c1e6fa07634de6bb2d728292e65e0ed0239b47f13b`,
eleven stage exits and summary match the accepted 59 PASS / 15 RED
matrix. GREEN3a safety witness passed. Task state has seven RED
functions / 46 issues, Skills manifest/numeric eight / 26.
The isolated A2.3 base remains unchanged.

### Scoped admission correction

[Test-first commit bbfdd43](https://github.com/ThorFuchs/Swift-MCP-Server/commit/bbfdd432958be220d63bd3a9ba6621403d1bef7f)
appends six tests to the byte-identical existing Tasks suite.
[Production commit ed613dd](https://github.com/ThorFuchs/Swift-MCP-Server/commit/ed613ddee4609dd96d24699c7c12bfba624b1128)
modifies only TasksClient.swift, blob
`55eca96ee20cba9ba283517652bca26a3af0d2ce`.

- TaskSnapshot's existing public initializer admits the base Task
  and validates every known detailed field present. Required ttlMs
  distinguishes explicit null from absence; optional statusMessage
  and pollIntervalMs must have their declared types when present.
  Integer projections require exact mathematical integral values;
  TTL and polling interval are nonnegative. The existing Int?
  properties and error code use Int: an unrepresentable integer is
  explicitly rejected with invalidResponse rather than silently
  becoming nil or a fabricated error code. This is an SDK projection
  policy, not a new maximum in the protocol. Conversion cancellation
  is rechecked before translating conversion failure.
- DetailedTask admission at tasks/get and notifications/tasks also
  requires the appropriate payload for completed, failed and
  input_required. Base creation handles may omit these fields; if
  present, they must be valid and consistent with the status.
  A completed payload is an object with content array, a complete
  discriminator if present, and a boolean isError if present.
  Keep the legacy absent resultType interpretation and arbitrary
  structuredContent JSON; no outputSchema/content-block schema
  expansion. A failure requires integral representable error code
  and string message; preserve data. Input requests must be an
  object, including empty. Contradictory known payloads are rejected.
- tasks/get/update/cancel require a complete result envelope after
  Core's existing missing-resultType normalization. A notification
  may not carry resultType (retained TaskSchemas.notification).
  Validate detailed events before membership checks, host callbacks
  and state retention.
- Within one follow, after retaining a terminal snapshot, reject
  any admitted later event with different known state fields,
  including changed status or result. Compare exact JSON values of
  status, timestamps, statusMessage, ttlMs, pollIntervalMs, result,
  error and inputRequests; do not compare the outer _meta or unknown
  envelope fields. Identical state replay, including changed
  subscription metadata, remains allowed. This relies on the
  existing ClientTransport ordered awaited receive contract; no
  new cross-call history, detached tasks or transport behavior.
- Keep public signatures, raw views, exact identity checks,
  wait/cancel ownership and callback order. Minimal terminal creation
  handle completion (wait/callToolToCompletion), full nested
  CallToolResult/content and input-request schema admission, exact
  input-key bookkeeping, cancellation races and cross-context
  retained-state ownership remain separate explicit audit decisions.
  No Skills, dependencies or reference changes.

### Additional Task admission tests

| Function | Acceptance |
| --- | --- |
| taskStateRejectsUnrepresentableIntegerProjections | TTL/poll/error-code overflow rejected |
| taskStatePreservesRepresentableIntegralValuesAndLegacyCompletion | zero represented as decimal, Int.max, Core missing resultType normalization |
| taskCreationAllowsMinimalHandlesButRejectsMalformedPresentDetails | minimal handles for four states accepted, malformed/contradictory present details rejected |
| taskDetailedToolResultPreservesLegacyDiscriminatorAndArbitraryStructuredJSON | legacy nested result, array structuredContent and true isError; reject null flag |
| taskFollowRejectsResultDiscriminatorOnDetailedNotification | reject before host callback |
| taskFollowAcceptsTerminalReplayWithDifferentEnvelopeMetadata | same terminal state with changed outer trace metadata accepted while another task remains pending |

All 74 prior functions preserved. Six additional tests were authored
before production, not separately run natively on GREEN3a. Primary
seven Task RED groups already have native RED3 and retained GREEN3a
evidence. Both changed Swift sources reconstructed from archived
GREEN3a, independently matching remote Git blobs
`55eca96ee20cba9ba283517652bca26a3af0d2ce` and
`421b849a294e7d4875c68d0ff7b5ab6388ed91ed`.
Swift 6.2.1 Linux syntax checks pass; exact extracted TaskSnapshot and
FollowState typecheck under Swift language mode 6 with stub types.
No full SDK typecheck or native execution claimed.

### Native scoped gate

Twelve separate locked Debug legs: retain the eleven GREEN3a legs,
add six PublicTasksAdmissionCases functions before the isolated
frontmatter safety witness. Expected total 80 named functions:
72 PASS / eight retained Skills manifest/numeric RED. All 33
Task functions (7+5+5+10+6) must pass; original 47 GREEN2 controls,
five exact-mapping controls and isolated safety witness must pass.
Exact observed RED names must be the remaining eight Skills
functions, with no new unexpected failure or trap. These are
predictions, not native measurements. Maintain source and dependency
integrity, original test conservation and raw receipts. Runner
nonzero due only to remaining REDs; review required. Full nested
validation, release, current-main, optimized, cross-platform and
external HTTP gates are not evaluated. No PR, merge or tag.


## GREEN3c — Skills fixed-manifest and numeric integrity

[Native GREEN3b accepted](https://github.com/ThorFuchs/Swift-MCP-Server/issues/29#issuecomment-7264508524):
`bbda6cd193c01db665516eafc793f05afae635bc`, tree `dcdc28ee96d310b0779040e72d5cc5d9f3c633ee`.
Reopened original uploaded archive
`core-a236-task-state-green3b-j0qFJWkC.tar(1).gz`, 109,929 bytes,
SHA-256 `04598cef4f8cfb0ef7961d02a9caf1bbe5ac2a6598ff327027ba5ac513c352ca`.
Rechecked all eight archived current Git blobs, stage exits, summary,
named-receipt report (80 functions, 72 PASS / 8 RED), equal dependency
hash receipts. Accepted eight Skills groups / 26 issues; all 33
Task functions and the original frontmatter safety witness passed.
Keep the isolated base for this correction.

### Test-first scope and production correction

[Tests e8e6bc4](https://github.com/ThorFuchs/Swift-MCP-Server/commit/e8e6bc423625908c7947c1e7a0a647ef830fb299)
precede [production 37b9d57](https://github.com/ThorFuchs/Swift-MCP-Server/commit/37b9d57d810fd72ac2f46abda7718a20e93121de).
Only SkillsClient.swift changes in production, exact blob
`b4287f579cb263a978bdb250b80ba81fb64641e7`. Preserve all original 80
functions; append five tests to the exact existing Skills test prefix
(new blob `838f7f1cfac99cf136370b349285ca98d90e7ec9`).

- Metadata admission: require string name and description in
  frontmatter, nonempty file URI, exactly one root manifest entry
  matching the skill URI by exact decoded bytes, no duplicate exact
  URI entries. Use the existing Swift-JSON JSONKey identity for the
  manifest set. Preserve file order, original raw fields, valid
  distinct canonical spellings and fixed-manifest policy. This is not
  URI syntax/path normalization or a new scheme/size policy. Do not
  move existing unsupportedDigest rejection from load/file into
  metadata admission. The historical tampering tests remain unchanged.
- File selection: before readResource, require exact UTF-8 manifest
  membership. No listed identity => the existing notListed error
  without a wire read. Select exactly one matching returned resource
  by its URI bytes; zero => existing missingContent; more than one =>
  ClientError.invalidResponse("ambiguous skill resource contents"),
  even if contents are identical. Other distinct resource entries
  may coexist; no fallback to a canonically equivalent alias.
  Size, digest, UTF-8 and YAML verification remain unchanged.
  This is correlation within the retained manifest, not host approval
  or server-origin authentication.
- Numeric comparison: the existing Frontmatter parser represents a
  decimal as Double. Convert that already-projected value with pinned
  Swift-JSON 1.9.0 JSONNumber.fromFiniteDouble, then compare the
  exact admitted JSONNumber values. The pinned converter parses
  String(value) and the native JSONValueEncoder.floating parses
  String(describing: value). Match the existing encoder projection,
  not the original unbounded YAML lexeme, and never round received
  JSON to binary64 for equality. Nonfinite projection fails closed.
  Keep the existing integer and recursive exact-key comparisons.
  Do not claim arbitrary-precision YAML parsing or change the parser.

### Additional public admission controls

| Function | Acceptance |
| --- | --- |
| skillsRejectsCanonicalAliasInPlaceOfExactManifestRoot | reject root alias on list/get without prefetch |
| skillsFileRejectsEvenIdenticalDuplicateExactResourceContents | reject duplicate exact matches even if bytes agree |
| skillsSelectsExactContentEvenWhenCanonicalAliasArrivesFirst | choose the unique exact resource rather than earlier alias |
| skillsComparesNestedDecimalProjectionsExactlyWithoutBinaryRounding | accept six equivalent decimal projections in a nested array, reject distinct decimal with same binary64 rounding |
| skillsRejectsNonfiniteYAMLNumericProjectionWithoutTrapping | reject nonfinite YAML projection with typed verification error |

Five appended functions not separately executed natively on GREEN3b;
the primary eight failure groups have accepted RED3/GREEN3a/GREEN3b
evidence. Both changed Swift files reconstructed from archived GREEN3b,
matching their remote Git blob identities independently. Swift 6.2.1
Linux syntax checks PASS. Eleven static JSON literals parse.
Two new byte/digest vectors independently checked (123 and 67 bytes).
Local Swift Double string-projection controls for six values agree
with an independent Python exact Decimal comparison; the adjacent
decimal counterexample rounds to the same Double yet differs as a
decimal; nonfinite exponent detected. These are isolated authoring
checks, not Swift-JSON package execution, full SDK typecheck or native
test evidence.

### Native scoped gate

Thirteen separately logged locked Debug legs: all twelve GREEN3b
groups plus five PublicSkillsManifestAdmissionCases before the isolated
frontmatter witness. Expect 85 named functions, 85 PASS / zero RED,
including all 33 Task functions, original 47 GREEN2 controls and
the original safety witness. Preserve exact source and dependency
integrity, original assertions and fixture bytes. No crash or missing
receipt acceptable. Native NOT_RUN. Runner exit zero only with
the complete expected focused matrix; reviewer acceptance still required.
This is the final planned correction of currently reproduced failure
groups, not release closure. Remaining scope decisions (including
full nested schemas, exact input-key ownership, terminal creation
completion, origin/approval, public Equatable and API-freeze contracts)
must be accounted for separately; do not silently close them.
Current-main integration, complete Debug/Release, native cross-platform
and HTTP gates remain open. No production changes outside SkillsClient,
no dependency, public signature, parser, transport, reference or main
changes, no PR, merge, tag or release authorization.
