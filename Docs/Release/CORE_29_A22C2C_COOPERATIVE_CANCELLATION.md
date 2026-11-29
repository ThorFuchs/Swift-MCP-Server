# A2.2c.2c — cooperative cancellation (#29)

Status 2026-11-28: test-only preparation; native RED/control run NOT_RUN.

## Immutable baseline

[Accepted A2.2c.2b native GREEN](https://github.com/ThorFuchs/Swift-MCP-Server/issues/29#issuecomment-7245548549):
commit `3336f5daa608525d5ed17c10bee6087ac9421206`, tree `3ae0b1dbc7b94535c660efe8316c4a000ea50adb`.
Original archive core-a22c2b-green-xjWyM3W6.tar.gz (79,983 bytes),
SHA-256 `38a9a2bb40fb6b57eb62599f0add5e90a1a62b6e02d69df9a7d33893222204ee`.
Reopened directly for this sprint: actual commit/tree, summary and three
stage exits, 17/17/433 raw test totals, 54 batch markers per stage,
all six dependency bytes against before/after hash receipts, and four
source Git blob hashes independently rechecked. Client.swift
`acf99b5662c492607a0bffa1a5e599b5f02620e9` and three original test
blobs (MRTR `1b62d295e3065090dc8eed79092f46ab757599ca`, envelope
`58fb0e6706dc51c700304c935acb9da8b8c2720b`, batch
`21c24c210175e79eebebd92bbd9ccff6c67482b5`) remain unchanged.

## Authority, policy and ownership boundary

Frozen [cancellation](../../Reference/Protocol/docs/specification/2026-07-28/basic/patterns/cancellation.mdx)
(blob b8db4c83d989bfe662eb47d74539c1cc19e4bf97),
[MRTR](../../Reference/Protocol/docs/specification/2026-07-28/basic/patterns/mrtr.mdx)
(blob a66d667094e73a65a202ed512bd4d398676c9287),
[CS3](../Plans/CS3-CLIENT-API-REVIEW.md) A11/C
(blob 057aec8ec16fe811ade8c542aa9a58a84a359764), and
[ClientTransport](../../Sources/MCPClient/ClientTransport.swift).
Frozen protocol: client SHOULD ignore responses to cancelled requests
that arrive afterward; transport-specific cancellation remains stdio
notification versus HTTP stream closure. MRTR retries are independent
requests; original state must not contaminate other calls. CS3 says
the calling task owns cancellation, handlers see Task.isCancelled,
and MRTR stops between rounds.

Local SDK policy for this slice: at a cancellation boundary where the
calling task is already cancelled, reject normally returned transport
or handler output with CancellationError before additional host
execution, result/error processing, successful return or retry. This
includes empty and raw-only direct batches, and a handler returning
normally with invalid accepted-form content after cancellation.
This precedence is a deliberate SDK contract, not an additional
wire requirement. Errors actually thrown by a host/transport retain
their existing propagation (controls without simultaneous competing
error and cancellation); no error wrapping, no global arbitration
policy for simultaneous failures. Preserve uncancelled form rejection,
ordinary server/version semantics, raw result compatibility, and
previously completed host effects. No partial response map, no extra
exchange. No rollback of host effects, no claim of hard preemption,
no guarantee against the race between a cancellation check and the
next instruction. Do not claim that a test of an observed checkpoint
covers all possible scheduling interleavings.

Source audit: perform checks cancellation at the start of each round.
WireValidator.validate checks before plan acquisition, after it and
after evaluation. Typed complete/input_required and version retry
therefore have existing protections. But successful transport return
has no immediate cancellation check; generic complete has no typed
result validator, and ordinary server error is interpreted directly.
answer prepares the whole batch then executes sequentially; direct
known entries use the cancellation-aware validator, raw entries and
empty maps do not. A cancelled raw-only direct call can enter a host
before its returned result reaches the validator. Elicitation checks
accepted-content shape before final frozen validation; cancellation
during a normally returning handler can be masked by that error.
WireValidator.conforms is synchronous actor-isolated schema evaluation
without explicit cancellation checks. Do not expand into cache
ownership or arbitrary validation semantics in this test batch.

## Test-first witnesses

[ClientCancellationContractTests.swift](../../Tests/MCPClientTests/ClientCancellationContractTests.swift),
test commit `3275707d02088e2e9e0915db621584e913c0ec46`, blob `d15e1aad89451842d5483a6761a0a4b6a12858c9`,
279 lines, 18 functions, 31 labelled case receipts. Predicted 13
controls PASS and five RED functions (seven failing case predictions).
These are static source hypotheses, not observed results.

| Test | Contract | Prediction |
| --- | --- | --- |
| preCancelledEmptyDirectBatchDoesNotReturnSuccess | pre-empty cancellation even with no work | RED |
| preCancelledRawOnlyDirectBatchCannotInvokeHost | pre-raw zero callbacks | RED |
| preCancelledKnownAndMixedDirectBatchesCannotInvokeHost | known/mixed preflight protects host | PASS |
| preCancelledWireCallStartsNoExchange | zero exchanges | PASS |
| cancellationAtTransportReturnSuppressesGenericCompletion | generic complete must not return success | RED |
| cancellationAtTransportReturnSuppressesServerError | typed and generic error after normal transport return | RED |
| cancellationAtTransportReturnSuppressesTypedCompletionAndInput | typed complete, input batch, state-only | PASS |
| cancelledVersionErrorCannotRetry | no next exchange | PASS |
| cancellationInFirstHandlerStopsRemainingPreparedInputs | direct raw/roots and wire sampling | PASS |
| cancellationAfterNormallyReturnedInvalidFormReplyPrecedesResultError | direct/wire, cancel wins over invalid returned content | RED |
| invalidFormWithoutCancellationStillRejectsResult | uncancelled invalid content still invalidResponse | PASS |
| uncancelledGenericCompletionRemainsUsable | compatible raw success | PASS |
| validFormReplyAfterCancellationStopsRemainingHandlers | direct/wire, normal valid reply after cancel | PASS |
| cancellationInLastHandlerPreventsResponseMapOrContinuation | no direct response or next wire round | PASS |
| explicitlyThrownHostErrorsAndCancellationPropagateUnchanged | exact fixture error/cancellation category, stop later handlers | PASS |
| explicitlyThrownTransportErrorsAndCancellationPropagateUnchanged | exact fixture error/cancellation category | PASS |
| externalCancellationWhileRawHandlerSuspendedStopsPreparedBatch | parent cancels joined task at explicit entry gate | PASS |
| cancelledInputRoundDoesNotPoisonIndependentCall | same client, fresh ID, no stale state/responses | PASS |

Finite public-API transport scripts record actual outgoing JSON and
ID, render terminal response using that ID, then optionally cancel the
calling task immediately before returning normally. The latter is a
controlled terminal-return race witness, not a real transport's
cancellation-signal behavior. Additional valid replies expose unwanted
continuation instead of masking it with harness exhaustion. Direct
paths have no transport plans. Self-cancellation uses a structured
child (withUnsafeCurrentTask only in tests, no stored task pointer);
test task itself stays uncancelled. A separate external cancellation
witness uses an AsyncStream entry signal and cancellable parked handler,
then explicitly cancels and joins the task; entry-wait deadline 10 s
and cleanup release/finish, no sleep chooses successful scheduling.
All relevant two-entry fixtures require decoded insertion order
before execution, not a semantic wire-order promise. Trace records
host entry state (active/cancelled), returned-transport cancellation
signals, and host cancellation signals. Each case checks exact outcome,
exchange count, host trace and signal counts; recovery also checks
fresh subsequent ID and no stale continuation fields. No model,
process, network, private API or production task changes.

Authoring checks: exact new test bytes parse with Swift 6.2.1 Linux
x86_64; Swift language-mode-6 typecheck with stub public JSON/MCP API
types including Testing macros and concurrency passed. Remote source
readback and independently computed Git blob match. No actual SDK
compilation, frozen validation or native execution in authoring.

## Native gate

Reserve Studio before running; last GREEN preflight reported Backup
32 GiB available/97% used and internal 67 GiB; recheck both volumes.
Do not remove old workspaces or evidence automatically. Exact detached
test-only candidate, native Apple Swift 6.4.2/macOS 27 ARM64, locked
graph, all prior test files and production Client.swift immutable.

    swift test --force-resolved-versions --jobs 2 -c debug --filter ClientCancellationContractCases

Preserve actual commit/tree, source/dependency bytes and hash receipts,
static pin inventory, raw log, command/tee exits, 18 named starts and
terminal outcomes plus all 31 A22C2C_CASE receipts. Inventory checker
must separate receipt completeness from observed contract agreement.
Review actual RED and controls before changing production; compile
failure, fixture exhaustion/deadline, missing result or failed control
is not accepted RED. Source predictions may differ from native results.
Future full Debug expected 451 functions (433+18); focused Debug and
Release plus full Debug = 487 cumulative executions. Do not count
individual case receipts as distinct test functions.

No production, public API, dependency, Reference, CI or transport
change in this increment. A2.2c.2d deeper sampling semantics and
2e exact key/round/retry interactions remain open. A2.2b owns physical
transport teardown/callback lifetime; A2.2d retained state; A2.3
consumer surfaces. Coordinate integration serially, no merge, PR,
tag, CI dispatch or RC1 GO before evidence. release_gate NOT_EVALUATED.


## Native RED reconciliation and scoped GREEN — 2026-11-29 CET

[Reviewed native RED findings](https://github.com/ThorFuchs/Swift-MCP-Server/issues/29#issuecomment-7254563253)
precede maintainer-authorized production corrections. Original archive
core-a22c2c-red-DDIwe7dK.tar(1).gz, SHA-256
b617c8e806c7d3be264d9f85e9d140af0679cee035abcf97a02cb03daef52356.
Reopened for this sprint; 11 source/document blobs independently rehashed,
31 unique raw case receipts match archived outcomes, 14 passed / four
failed test functions, six case violations (outcome only). All six
archived dependency bytes match their before/after/expected hash receipts
and the previous A2.2c.2b GREEN archive.

Revised native matrix, not original static predictions:
- RED: cancellationAtTransportReturnSuppressesGenericCompletion (one),
  cancellationAtTransportReturnSuppressesServerError (two),
  cancelledVersionErrorCannotRetry (one, formerly predicted PASS),
  cancellationAfterNormallyReturnedInvalidFormReplyPrecedesResultError
  (two).
- The pre-cancelled empty and raw-only direct tests unexpectedly pass.
  Do not claim a proven mechanism or introduce a speculative fix.
- All six deviations are outcome category only. No extra exchange,
  unintended host call or signal mismatch observed. No weakening of
  assertions. Error diagnostics were not captured in the case category
  receipts; do not infer the precise cause of invalidResponse.

| Increment | Commit | Client.swift blob |
| --- | --- | --- |
| I | `03e2ec19a295dfe40159c1643e50b1af96940a5c` | `b0777154d93fef5c69c1720340ada02face3e7a1` |
| II | `14da7082915df217e83f218b663c02065546767b` | `1a496dbad1b5d300816997a6125094ba883344aa` |

I: add exactly one Task.checkCancellation() immediately after normal
transport.exchange return, before reading final or interpreting error,
result or version retry. II: add exactly one Task.checkCancellation()
immediately after normally returned elicitation.handler result, before
mode-specific content validation. No catch/wrapping of thrown host or
transport errors. The checkpoint policy is scoped to normally returned
output and already observed cancellation, not a general simultaneous
error/cancellation ordering or preemption guarantee.

Only two added production lines relative to RED; exact original four
test files (83 functions) unchanged. Both intermediate full Client.swift
byte sequences independently derived from the original RED archive,
parsed by Swift 6.2.1 Linux x86_64, matched to exact remote readback
content and Git blob identities; parent chain and one-line per-commit
scope checked. These are source/syntax checks, not full SDK build or
native tests. No new task, public API, transport, cache, validator,
dependency, Reference or CI changes.

### Next scoped native gate

Exact detached candidate, reserved native Studio and locked graph.
18 focused Debug + 18 focused Release + 451 full Debug via
Scripts/test.sh (16 bundle summaries) = 487 expected executions.
All 31 cancellation case receipts per stage must match expected outcome,
exchange/return/signal counts and host trace (93 total). Full Debug
also requires 65 prior named audit tests, 54 previous batch and 42
envelope receipts. Keep actual stage exits, logs, source and original
RED bytes, archived dependency bytes and hash checks. No native
candidate execution here. Preserve incomplete evidence. Recheck both
disk volumes and do not delete existing workspaces or archives.

Main advanced independently through A2.2b.2 PR #64 to
1b44c3c91d9f1ce128401e3ba2679555c11ab700. Keep this scoped run on the
existing branch baseline; later integrated qualification must recalculate
the test inventory and exercise the actual new transport model.
No PR/merge/dispatch/tag/RC1 GO. A2.2c.2d–e and cross-platform/real
transport integration remain open. release_gate NOT_EVALUATED.
