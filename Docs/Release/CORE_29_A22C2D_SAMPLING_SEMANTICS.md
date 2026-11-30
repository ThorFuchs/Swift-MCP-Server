# A2.2c.2d — Basic Sampling semantics (#29)

Status 2026-11-29: test-only preparation; native RED/control run NOT_RUN.

## Immutable baseline

[Accepted A2.2c.2c native GREEN](https://github.com/ThorFuchs/Swift-MCP-Server/issues/29#issuecomment-7260631135):
commit `2a8252d8b4efe41bce03690e36021a6f4f96d78c`, tree `1240b0a0e8b173253573c4ede01efd696d4b91a7`.
Original archive core-a22c2c-green-F1OUWknY.tar.gz (87,541 bytes),
SHA-256 7eb800bbb87e738ef0c876f56670459f6a0a467d37babad7d6b7c080e811eaea.
Reopened actual archive: summary and three stage exit receipts; raw
18/18/451 test totals, 31 cancellation markers each stage and full
54 batch/42 envelope markers; six manifest/lock bytes independently
SHA-256 checked against identical before/after/expected hash lists.
Six archived source blobs (Client.swift, ClientTypes.swift and the four
prior test files) independently Git-blob rehashed. The four prior
suites (83 functions) and production files are immutable in this slice.

## Frozen authority and scope

[Sampling](../../Reference/Protocol/docs/specification/2026-07-28/client/sampling.mdx)
(blob 2b1ed914ba8f8ccdc0ce093014954bd9e4ff562f),
[schema](../../Reference/Protocol/schema/2026-07-28/schema.json)
(blob 213c58f6d9a1c2ce6ad055afe90bbdb095a29ee8),
[MRTR](../../Reference/Protocol/docs/specification/2026-07-28/basic/patterns/mrtr.mdx)
and CS3 A11. Inspect ClientTypes.SamplingRequest/SamplingResponse,
ClientConfiguration.capabilities, and Client.answer at exact base.

Sampling is deprecated as of the frozen 2026-07-28 revision (SEP-2577).
This is qualification of existing Basic Sampling interoperability,
not new tool/context/provider integration. Configuration advertises
sampling:{} only when its handler is configured. It never declares
sampling.tools or sampling.context. The ordinary wire MRTR union
and direct known-entry path use frozen request validation.

Normative requirements: messages have user/assistant role and content;
maxTokens is a required integer, and the client must respect it.
Tool-enabled requests require advertised sampling.tools. The schema
explicitly requires an error when tools or toolChoice is provided
without that capability. Tool-result user messages must contain only
tool results; preceding assistant tool uses must be matched before
other messages. Result content schema includes tool_use and tool_result
as well as basic text/image/audio, and Role contains user/assistant.
stopReason is open, optional. Context inclusion values thisServer
and allServers are deprecated; the client may ignore/modify context,
model preferences, system prompt and optional sampling parameters.

Local SDK policy in this slice:
- Require exact representability of maxTokens in the existing typed
  Int field. Reject overflow before any prepared handler, rather than
  project it to the fallback 0. No new general positive-budget or
  provider-specific numeric policy; 64-bit Int.max control is a
  projection witness, not a promise to execute a real model at that
  budget. Model/token enforcement remains the host's responsibility.
- Treat tool_use/tool_result message history as requiring tools
  capability even without tools/toolChoice fields. Require
  unsupportedInput(method: sampling/createMessage) for structurally
  valid but undeclared tool feature requests; retain invalidResponse
  for malformed frozen request shapes. This is a conservative local
  Basic Sampling capability policy beyond the explicit field guards,
  not a claim the schema independently forbids every such history.
- Reject tool_use/tool_result host results as invalidResponse before
  returning any map or sending a continuation. Basic sampling does
  not execute or expose a tool loop. Balanced and malformed histories
  are capability-gate witnesses, NOT independent proof of role/
  tool-result matching semantics under an enabled tools capability.
  Such a validator and capability/API expansion are outside 1.0 scope.
- Preserve the existing schema's user-role non-tool result, optional
  stopReason, provider-specific stop strings and advisory raw context
  values without acquiring context or invoking a model. Do not
  interpret metadata, select a provider, enforce media decoding,
  invent temperature limits or add consent/rate-limit policies.

Source hypotheses: SamplingRequest.maxTokens uses a try?/0 fallback;
raw is otherwise retained, temperature uses rounded Double projection,
and messages preserve their content blocks. Client.answer only
guards explicit tools/toolChoice before building a prepared sampling
input. The host response is then checked by CreateMessageResult,
whose open content union includes tool blocks. These are hypotheses,
not observed native defects; retain all prior checks and correct
only actual reproducible failures.

## Test-first matrix

[ClientSamplingContractTests.swift](../../Tests/MCPClientTests/ClientSamplingContractTests.swift),
commit `a3e2fcec6e2ffcc36534e763525635f5d445ea49`, Git blob 9ed05f4c7a84eaf4b0abf6db15c7459f7822d6b3,
203 lines, 16 named functions. Each of 38 labels is executed on
ordinary MRTR and direct answerInputRequests (76 labelled receipts).
Static prediction 11 controls PASS, 5 RED functions; 26 predicted
RED labelled path cases. Actual native outcomes may differ.

| Function | Labels | Prediction |
| --- | ---: | --- |
| typedProjectionAndNestedRawPayloadArePreserved | 1 | PASS |
| absentOptionalFieldsAndRepresentableTokenLimits | 2 | PASS |
| deprecatedContextHintsRemainAdvisoryRawData | 3 | PASS |
| validMultimodalResultAndOpenStopReasonArePreserved | 2 | PASS |
| existingSchemaUserRoleResultWithoutToolsRemainsUsable | 1 | PASS |
| malformedMessagesAreRejectedBeforeHost | 4 | PASS |
| malformedOptionsAreRejectedBeforeHost | 5 | PASS |
| absentSamplingCapabilityPreventsHost | 1 | PASS |
| explicitToolsAndToolChoiceRequireCapability | 2 | PASS |
| unrepresentableTokenLimitCannotReachAnyPreparedHandler | 2 | RED |
| balancedToolHistoryRequiresToolsCapabilityEvenWithoutFields | 2 | RED |
| unadvertisedMalformedToolHistoryAlsoCannotReachHost | 3 | RED |
| hostToolUseCannotEscapeBasicSampling | 3 | RED |
| hostToolResultCannotEscapeBasicSampling | 3 | RED |
| invalidHostContentIsRejectedWithoutContinuation | 3 | PASS |
| hostErrorPropagatesWithoutContinuation | 1 | PASS |

Use a finite public transport script with actual IDs, outgoing request
body and capability receipts. Successful wire probes require exact
state, response key/content and fresh ID on the second exchange;
successful direct probes compare the exact returned response map.
Each probe records exact outcome, exchange count and ordered host
trace. For request rejection require zero host callbacks, one wire
exchange or zero direct; host-result rejection permits the single
synthetic sampling callback but no additional exchange or response
map. Overflow and balanced-tool history cases place a valid roots
request first and assert decoded fixture member order, exposing any
failure to preflight the entire batch. The order check is a fixture
witness, not a protocol guarantee of map ordering. The multimodal
fixtures contain opaque synthetic base64 bytes, not decoded media or
provider calls. No actual consent UI, model inference, tool execution,
network or production transport. Valid fixtures check raw/typed
projection and result serialization via assertions in addition to
the case receipts; inventory completeness is not assertion success.

Authoring checks: local exact test file parsed with Swift 6.2.1 Linux
x86_64 and typechecked in Swift language mode 6 against minimal
public-shape API stubs (including Testing macros and Sendable checks).
Remote exact test bytes match independently computed local Git blob.
No actual SDK compilation, frozen validator execution or native tests
were run in this preparation.

## Native RED gate

On reserved native Studio, exact clean detached candidate, Swift 6.4.2,
macOS 27 ARM64, locked graph:

    swift test --force-resolved-versions --jobs 2 -c debug --filter ClientSamplingContractCases

Preserve actual candidate/tree, source/dependency bytes and hashes,
static pins, raw log, command/tee exits, all 16 named starts and
terminal receipts plus all 76 unique label/path case receipts. Review
actual RED and controls, including raw/typed assertion diagnostics;
a missing case, build failure, fixture exhaustion or failed control
is not accepted RED. Do not accept RED from a nonzero exit alone.
Future full Debug expected 467 functions on this independent baseline
(451+16); 16 focused Debug + 16 focused Release + 467 full Debug =
499 cumulative test-function executions, if no further tests added.
No native run yet. Recheck both volumes; prior GREEN preflight
reported only 26 GiB Backup and 49 GiB internal. No automatic cleanup
of evidence or workspaces. Static pin receipts are not independently
hashed resolved checkouts or binaries.

No production, API, dependency, Reference, transport or shared CI
change. A2.2c.2e exact correlation, round budgets and version retry,
A2.2c.3 integrated cross-platform and physical transport qualification
remain open. A2.2b.2 already integrated in newer main; this scoped
audit intentionally retains the qualified independent baseline.
No PR/merge/tag/CI dispatch/RC1 GO. release_gate NOT_EVALUATED.


## Native RED1 — authority reconciliation HOLD (2026-11-29 CET)

[Reviewed receipt](https://github.com/ThorFuchs/Swift-MCP-Server/issues/29#issuecomment-7261693545).
Original immutable RED1 commit `616800eefec51ea57c6088ee562db6ed443a2c65`, tree
`d9902bc4a06beab843b366af33ca153b1444b088`, original test blob
`9ed05f4c7a84eaf4b0abf6db15c7459f7822d6b3`.
Original archive core-a22c2d-red-Zd0mDWSC.tar.gz (66,665 bytes),
SHA-256 `f15c36624f5ad2db66b5c6f43a02baf1aa2eaed1b77fdff30ca3d3305064b596`.
Reopened actual archive during R2: 14 source/document Git blobs and six
dependency SHA-256 hashes independently verified; 11 common source/doc
bytes match preceding native GREEN. 16 tests, 10 PASS/6 failed/58 issues,
76 path cases, 28 case violations. All 26 predicted RED path cases
reproduced; the two rich-projection control paths also failed, before
any host call. Original acceptance gate not met; do not relabel those
as passing or treat test failure exit alone as evidence.

### Open 1.0 authority decision — recursive JSONValue domain

The frozen schema.ts (Git blob
9b55feeb412bc3ae877f2eac10b5c01ba29a2eed) defines JSONValue to include
number and null recursively. Frozen schema.json (and the identical
bundled MCPProtocol/Resources/schema.json, Git blob
213c58f6d9a1c2ce6ad055afe90bbdb095a29ee8) limits scalar JSONValue to
string/integer/boolean. Sampling metadata references JSONObject and
thus that generated JSONValue domain. This is a discrepancy between
frozen authorities, not proof that a TypeScript-conforming request is
normatively malformed. Other JSONObject consumers may be affected;
their coverage and compatibility are separate. Record this as an
open release-checklist decision. R2 characterizes current executable
generated-schema behavior only. No normative authority is selected
by this test. No Reference edit, schema overlay relaxation, dependency
change or sampling-specific validation bypass. Any later authority
decision needs explicit review, impact analysis, independent witnesses
and separately qualified changes. The free-form content _meta is
distinct from metadata and is not tightened by R2.

## R2 — test-only isolation (2026-11-30 CET)

Test commit `f2057c5f3a261f4ce77c9f1a998220e34f823120`, new test blob
`b010e889a28cb9fe186fe258d50c41075dd544ec` (253 lines).
Compare against RED1: only the positive rich fixture and conditional
diagnostic instrumentation of the helper change; 15 other original
named test bodies, including all five RED witnesses, are byte-identical.
The original positive assertion still checks exact typed/raw content
and parameters. Its sole payload change is metadata.nested[0] null to
false; null inside the free-form content _meta remains. Preserve the
exact original rich payload in an explicit historical-compatibility
witness, not a silently dropped test. All four preceding audit suites
(83 functions) and production source files unchanged.

New named function samplingMetadataAuthorityIsolatedAcrossBothPaths
adds four labelled cases, each on wire and direct paths, and five
independent frozen-plan flags (includes the corrected rich-projection).
For each schema receipt, require agreement at all three actual public
WireDefinitionPlan validation levels:

| Label | JSONObject | CreateMessageRequest | InputRequiredResult |
| --- | --- | --- | --- |
| rich-projection | true | true | true |
| authority-rich-original-null | false | false | false |
| authority-minimal-common | true | true | true |
| authority-minimal-null | false | false | false |
| authority-minimal-fractional | false | false | false |

The minimal common fixture uses [false,1,{keep:true}]; the null and
fractional probes each differ from it in exactly one value. The public
FrozenWireSchema.read/parse checks bundled bytes and the public
definition plan API reports validity, not an instance/schema pointer.
Capture the exact ClientError.invalidResponse associated message
as a JSON string (or JSON null for accepted cases) separately on each
path for these five labels. No production diagnostics added. Compare
actual messages with the observed admission boundary in raw review;
do not claim an internal detailed validator path from the flag API.
Successful controls retain exact raw payload and response, reject cases
must have zero host callbacks, one wire exchange/zero direct.

Authoring checks: local exact candidate source derived from archived
RED1, independently Git-blob hashed and matched to remote readback.
Swift 6.2.1 x86_64 syntax parse and language-mode-6 typecheck with
public-shape stubs PASS. Rendered all five fixtures using their actual
Swift literals and Foundation JSONSerialization. Verified exact
one-value differences and preserved open _meta null. Independent
Draft202012Validator on the copied exact recursive metadata schema
fragment: five expected validity flags PASS. This is not SDK
compilation, whole-request validation or native execution.

### R2 native acceptance

17 named functions, 42 labels x two paths = 84 case receipts
(58 predicted compliant, 26 existing RED predictions). Require
five unique schema-flag receipts and ten diagnostic receipts; do not
count these as extra test functions. Reclassify the corrected rich
and isolated current-generated-schema witnesses as controls, without
weakening the original RED assertions. Expect 12 PASS / 5 RED
functions, original 26 RED path cases and no new control failure.
Inspect actual raw assertions and flags, messages and complete case
inventory. Keep RED1 immutable source bytes and exact old archive
identity; archive both old/new test bytes, frozen reference and bundled
schema bytes, six dependency files and receipts, actual candidate/tree,
raw log and exit codes. Any control/flag/diagnostic failure is HOLD,
not permission for production fixes. Native R2 NOT_RUN here.
After accepted R2, scope GREEN to the five reproduced RED functions
(numeric projection and request/result basic-sampling capability
admission). The separate normative authority decision remains open.
Full Debug expected 468 functions on independent baseline; future
17+17+468 = 502 cumulative executions if no further tests added.
No production edits, merge, PR, tag, dispatch or RC1 GO in R2.


## A2.2c.2d Power Wave — three scoped GREEN increments (2026-11-30)

Prepared on the accepted [R2 native RED candidate](https://github.com/ThorFuchs/Swift-MCP-Server/issues/29#issuecomment-7265689751)
`ae1fd5ffb81dabfc1e54d13682611ab4c8428d90`, tree
`5d280c9183a7e97977bf1f4cdbd0e4cc34e172bc`. The open normative
TypeScript-vs-generated-JSON-Schema JSONValue authority decision above
remains unchanged and unresolved. No Reference, schema, validator or
dependency changes are part of this Power Wave.

### Three sequential production commits

| Sprint | Commit | File/blob | Contract |
| --- | --- | --- | --- |
| GREEN I — Numeric Projection | [`79dfbff`](https://github.com/ThorFuchs/Swift-MCP-Server/commit/79dfbff0510aff92ef7fc94530aead2a8a1ee729) | ClientTypes.swift `82ebf34ff5467880c7ee1bebaa77208b87e404c8` | Require exact `Int` representation of maxTokens; missing, wrong or overflowing representation throws invalidResponse instead of fallback zero. Existing JSON Schema admission remains first. |
| GREEN II — Request Capability | [`1548461`](https://github.com/ThorFuchs/Swift-MCP-Server/commit/1548461a66d6039b6572ba8512537f2d1b726fc2) | Client.swift intermediate blob `83d911b7dc591aeb717711f079d3d53304ad7c25` | Add one shared, nonrecursive top-level block predicate. Reject tool_use/tool_result in SamplingMessage single blocks or block arrays as unsupportedInput before appending PreparedInput or running any host callback. Explicit tools/toolChoice guard remains. |
| GREEN III — Result Capability | [`fe3ee98`](https://github.com/ThorFuchs/Swift-MCP-Server/commit/fe3ee986ad8b4f2266fde3103a47bde6b45c11cd) | Client.swift `7cfbf03f888623c133f4798dd7e7eedf9952b2b6` | After normally returned sampling handler output, check Task cancellation, then reject top-level tool blocks before JSON projection/result validation/response map. Actually thrown host errors remain unwrapped. |

Final candidate Client.swift is only the combined result of II and III. Helper examines a single content object or the immediate elements of a content array. It deliberately does not recurse into `_meta`, metadata, tool input, structuredContent or arbitrary nested JSON. Basic Sampling still advertises `sampling: {}`, not `sampling.tools`; this sprint does not add tool-loop execution, provider selection, context acquisition, consent UI or a new public API.

GREEN III adds a post-sampling-handler cancellation checkpoint to preserve cancellation precedence over the new local result-capability rejection. This is a deliberate extension of the previously qualified cooperative cancellation boundary; it is covered by the additional control below. No hard preemption or rollback claim.

### Additional cancellation precedence control

New [ClientSamplingPowerWaveControlTests.swift](../../Tests/MCPClientTests/ClientSamplingPowerWaveControlTests.swift),
blob `2e5009a57b03955af34b47ea930af2e1415ec4f1`, one named function.
It self-cancels a structured child task from a normally returning
sampling handler that also returns tool_use, on both direct and wire
paths. Required result: CancellationError wins; exactly one handler;
zero direct exchanges and one initial wire exchange, no continuation.
This extra test is additive: all five prior test files, including the
R2 17-function suite, remain byte-identical. The six-file test inventory
therefore contains 101 audit functions: the prior 83, 17 sampling
contracts and one Power Wave cancellation control.

### Source-level checks and native qualification target

Final source blobs: ClientTypes.swift `82ebf34ff5467880c7ee1bebaa77208b87e404c8`;
Client.swift `7cfbf03f888623c133f4798dd7e7eedf9952b2b6`.
The two sequential Client.swift commits were separately reviewed;
their diffs are restricted to the helper/request gate and result gate.
The original five audit test files remain unchanged. The additional
control file is separate. Local Swift 6.2.1 Linux syntax parse of the
new control file and Swift language-mode-6 typecheck against public-shape
stubs for the control and changed production snippets passed. These
checks do not compile the complete SDK or execute the frozen validator.

Native target on reserved Studio, exact final commit/tree, locked
six-file dependency graph:
- Sampling contract focused filter: 17 functions Debug and 17 Release.
- Power Wave cancellation control: 1 function Debug and 1 Release.
- Full Debug: 469 functions in 16 test bundles.
- 505 cumulative test-function executions (18 + 18 + 469), not
  505 distinct functions.
- Per focused/full stage, preserve 84 sampling wire/direct case
  receipts, five schema receipts (15 flags), ten diagnostics.
- Full Debug additionally preserves 83 prior audit test outcomes,
  31 cancellation receipts, 54 batch receipts and 42 envelope receipts,
  plus the new cancellation control receipt.

The Power Wave launcher is expected to run both focused filters in
Debug and Release, then the full regression. It must compare the exact
R2 case/flag/diagnostic receipts, original RED source and all five
immutable test files; it must not declare GREEN solely from exit code
or checker inventory. Recheck Studio storage before builds; do not
delete existing evidence. Native Power Wave SDK compilation and tests
are NOT_RUN at preparation time. No production fix is considered
natively GREEN until the three-stage return is independently reviewed.

No change to the open JSONValue normative authority decision. No
tool-loop or sampling.tools capability declaration. No changes to
frozen schema, Reference, transport, dependency versions, CI policy
or public API. No PR, merge, CI dispatch, tag or RC1 GO. A2.2c.2e
correlation/limits and integrated current-main Stdio/HTTP qualification
remain open.
