# A2.2b.3c — real native server teardown, slice 1

Status: TEST-FIRST PREPARED; native execution NOT_RUN.

## Qualified foundation

[A2.2b.2 final post-merge receipt](https://github.com/ThorFuchs/Swift-MCP-Server/pull/64#issuecomment-7254556206):
main 1b44c3c91d9f1ce128401e3ba2679555c11ab700, tree
0e48f0d522a45115f7acfa6b38c45d0742ffa082, all scoped gates passed
(3414 cumulative Core executions plus external HTTP).
[A2.2b.3b native GREEN2](https://github.com/ThorFuchs/Swift-MCP-Server/issues/29#issuecomment-7245119799):
768f2511ba2248837c02867c1e931a95ea2989fb, tree
c7432a472f210e9168a121c515a180328db42b9e, 460/460 native.
New branch test/core29-a22b3c-real-server-teardown rooted on the
integrated main. Replayed exactly the five B3b changed file blobs.
Reconciled commit 5d584fd0a010c383a28494e50a5b7ad5d861d37c has
the identical complete B3b qualified tree c7432a472f210e9168a121c515a180328db42b9e.
Preserve the original branch and evidence. Tree equivalence is a
source identity bridge, not a fresh native execution.

## Source audit and gap

Actual reviewed source: StdioTransport.swift blob
912ecfad7ab87ccef00847de340b9fe28d15a17c, SubscriptionHub.swift
c68ebf95dbec85e9207888fe71028fa151dcc285, Server.swift
6819f80d3d23f4b5808ad806753dd08b6910a1a3; client transport
6efe79d158be63d630b8453abef55872d63c76d5.
Existing RealStdioSubprocesses (raw peer) test server-side
cancellation, EOF, backpressure and zero activity. Existing
StdioClientCases and StdioClientEdgeCases exercise the actual
fixture, local cancellation and recovery. B3a/b shell peers
prove precise correlation and retirement, but cannot observe
actual provider exit or SubscriptionHub release before shutdown.
New tests use the real MCP_STDIO_FIXTURE executable through
StdioClientTransport, with Client for typed tool calls and raw
OutgoingRequest for fixed-ID subscription wire assertions.

## Additive fixture and contracts

Fixture commit b09126ecbf7f5abb840b897a5d1baee43e1cf7da,
blob 62cc1a3a51e1fad468a367adb2b1b85ef72ceda3.
Opt-in mode teardown only: instrument slow provider with
entry, caught CancellationError and defer exit/counter; register
teardown-observe tool returning active observed providers and
actual Server.activity.subscriptions. Reference to fixture server
cleared at fixture main unwind; no public SDK API, production
policy, deadlines or dependencies changed. Existing normal
fixture catalog and diagnostics retained. Final fixture receipt
requires providers, active, queued, requests, leases, buffered,
inspections, queuedInspections, subscriptions, events and writer
all zero after actual transport.run returns. Counters are logical
public observations, not an allocator or FD-leak proof.

Three public-path test functions (test blob
135ca7e820445392ccc86f63b9917b67cd766adf):
- realProviderCancellationExitsWhileChannelRemainsOpen:
  positive READY and provider entry, live count one, unrelated
  echo succeeds, cancel/join caller, provider CancellationError
  then defer exit count zero, live observation and echo while
  process still running, final clean receipt. Provider-exit
  marker is not alone a remote join proof; run and final counters
  supply additional lifecycle evidence.
- clientListenCancellationReleasesHubBeforeProcessShutdown:
  raw request ID 71 with actual ACK/filter and subscriptionId,
  live subscriptions one, caller cancellation and join, bounded
  live query until zero before shutdown, echo recovery, trace ACK
  only and final clean receipt. This callback trace is not proof
  that the peer sent no suppressed late frames; existing raw
  subprocess wire tests are preserved.
- realServerEOFClosesListenWithExactCancellationAndTerminal:
  raw request ID 73, actual ACK and live count one, explicitly
  close stdin through transport.shutdown inside ACK receiver.
  Require ordered ACK/cancel/terminal callbacks, exact
  requestId/subscriptionId and terminal result metadata, clean
  process join and zero final counters.

All three are positive contract hypotheses, not observed PASS
or RED. Test-only guards: 180 s cold start, 10 s rendezvous,
5 s live cleanup polling, suite 5 minute guard. Success requires
actual observations, not elapsed sleeps. No production timeouts
relaxed. Two test/fixture files independently reconstructed and
Git-blob hashed locally, both match above; Swift 6.2.1 x86_64
frontend parse and Swift-language-6 typechecks with substituted
API stubs passed. This is not a pinned SwiftPM build or execution.

## Native gate

Exact immutable detached candidate, actual Swift 6.4.2 Darwin arm64,
strict resolution and matching Debug/Release fixture builds using
Scripts/test.sh. Focused inventory: 33 prior functions + 3 new = 36
per configuration. Full locked Debug expected 397 (394 + 3).
469 cumulative successful executions expected, not unique tests.
Require all named outcomes, preserved 29 historical outcome
markers and wire inventories, three new outcome markers and three
real fixture READY / all-zero FINAL / CLEAN sequences per stage.
Check fixture and test blobs, eight preserved Swift source blobs,
contracts, actual server transport/hub/server source, six dependency
file pairs, clean source. No pass based on log markers alone;
all test commands and tee exits must succeed. Preserve failures,
including unexpected native build failures; stop further stages
if gate fails. No production fix before reviewing native evidence.

## Remaining A2.2b.3c and later gates

Second slice: controlled abrupt actual server exit during active
exchange/listen, typed client serverExited versus unsuccessful
process termination, no fabricated graceful terminal; join and
fresh-run identity reset. Include receiver failure and host-run
cancellation/cleanup where supported, distinguish cooperative
cleanup from forced process kill (cannot require a killed
provider to execute defer). Re-evaluate same-process reuse,
real provider and subscription lifecycle coverage. Then normal/
optimized Core CI and external HTTP on exact combined candidate
before authorized integration. Aggregate I/O limits A2.2b.4,
HTTP ownership A2.2b.5, AMD64 and final API/RC gates remain separate.
No production changes relative to reconciled B3b, no PR, merge,
tag or release decision.
