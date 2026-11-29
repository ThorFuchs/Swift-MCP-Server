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
