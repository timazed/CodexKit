# Runtime verification

[Documentation index](index.md) · [SDK integration](sdk-integration.md)

For the current stable release, see the [2.0.0 changelog](../CHANGELOG.md#200---2026-10-23) and the [CI workflow](https://github.com/timazed/CodexKit/actions/workflows/ci.yml?query=branch%3Amain). Routine CI covers SDK correctness; scheduled/manual comprehensive CI provides exact-commit release evidence. Historical reports retain the checks that ran for their original revisions.

See [account metadata verification](account-metadata-verification.md) for the alpha.33 offline regression assertions and local evidence.

The 8 September deep-audit regressions are in `DeepAuditRegressionTests`, `CompactionTransportTests`, `PreparationCancellationTests`, and `OneShotValidationTests`. They cover conflicting/stale compaction, database reopen behavior, request and response image references, bounded compact bodies, session recovery, network cancellation, startup cancellation before/during persistence, strict root policy fields, and one-shot schema/Swift decoding before commit.

On 8 September 2026, the final package suite executed 527 tests with warnings treated as errors: 521 passed, six opt-in checks skipped, zero failures. The optimized release build and all 29 selected performance/SDK/storage checks passed separately, also with warnings treated as errors; the latter included 40 concurrency waves per disk adapter. The signed iOS 26.5 simulator verifier passed SQLite/Realm completion, reopening, and cancellation again after the cursor and Realm compiler fixes. The source guard passed all 211 production files (208 Swift files and three scripts). [Hosted CI](https://github.com/timazed/CodexKit/actions/runs/34195469609) also passed all four jobs on code revision `d75130c`, including macOS 14 / Swift 6.1.3 and actual iOS 17.0.1 execution. See [release readiness](release-readiness-2026-09-08.md) for evidence and remaining gates. Both explicitly enabled live tests skipped because no current SDK/demo session was saved on this Mac.

## Deterministic tests

Run `swift test` for the package suite. Most backend tests use a local URLProtocol fixture; database tests exercise in-memory, file, SQLite, and Realm stores. The optional live-provider and performance workloads skip during ordinary runs.

`ExternalSessionDiscoveryTests`, `ExternalSessionLifecycleTests`, and `ExternalSessionRuntimeTests` cover read-only discovery, safe failures, binding, rotation, renewal coalescing/timeouts, disconnect, and bounded recovery without replaying tools. `ScopedStorageTests` checks account-directory isolation and rejects host database files. These tests use synthetic credentials and local backend fixtures.

Run `python3 Scripts/verify_local_codex_session.py` for a signed native file/Keychain/auto discovery probe with disposable synthetic records. `python3 Scripts/verify_macos_demo.py` defaults to a short signed-app smoke check. Add `--mode full` for the full authentication, tools, memory, compaction, persistence, and dropped-connection scenarios. Both modes verify completed-result recovery in a second app process. The [macOS walkthrough](../DemoApp/README.md#macos-demo) documents separate, explicit live-session checks.

The audit follow-up adds coverage for provider injection, host session management, cross-account recovery cancellation, execution readiness before event consumption, ephemeral cancellation, observation cleanup/overflow, typed HTTP details, server retry delays, bounded image error ingestion, and the earlier auth/history/tool/streaming regressions.

`ToolResultValidationTests` additionally covers unsolicited, duplicate, mismatched, and late submissions, cancellation while waiting for out-of-order tool results, and persistence of executor identity errors under the original invocation.

`RealmHistoryWindowTests` compares every returned record, cursor, and paging flag with the reference store across both directions, sequence/date ordering, filters, redactions, compaction markers, restored histories, and sequence boundaries. `HistoryCursorEncodingTests` verifies canonical encoding for both cursor versions and compatibility with previously issued unsorted encodings. The compaction tests also cover exact response limits across 64 KiB buffers, interrupted downloads, and nested image-reference validation.

`StorageLockCancellationTests` and `StorageQueueCancellationTests` cover cancelled lock acquisition, an external lock owner, descriptor cleanup, partially acquired exclusive leases, queue ordering after cancellation, shared preparation, and runtime startup while file/SQLite/Realm storage is contended. Cancellation leaves commits already underway protected; runtime-owned pending writes and interruption records drain in order. The [lock audit](storage-lock-audit-2026-09-08.md) retains the original failing reproduction.

`RuntimeConcurrencyStressTests` exercises file, SQLite, and Realm stores with two runtimes owning three distinct threads each in the same store. Each wave gates six backend operations until they all overlap with a fresh database reader. Worker roles rotate through three completed turns, one interrupted turn, one completed compaction, and one cancelled compaction. Conflicting operations on the same thread must report busy. Capacity-one queues, slow consumers, and shared image bytes exercise event delivery and attachment reconciliation.

After every wave, a separately reopened store is compared with an independent expected transcript: message order/content, unique message IDs and history sequences, image bytes, streamed text, interruption records, compaction generations/markers, and idle status must agree. Activation must retain the latest completed reply; interrupted input must remain in the durable transcript. Both owning runtimes are replaced every four waves and at the end, then their threads are reactivated. The default six waves cover every role on every worker and continue work after reopening. `CODEXKIT_STRESS_ROUNDS` accepts 1–200; malformed or out-of-range values fail. A 30-second wave watchdog releases test gates with an error, and backend producer tasks are joined before cleanup. The workload uses temporary stores and a local custom backend; it does not contact a live provider or simulate abrupt process death.

Run the longer concurrency workload alone with:

```sh
CODEXKIT_STRESS_ROUNDS=40 swift test -c release -Xswiftc -warnings-as-errors \
  --filter RuntimeConcurrencyStressTests
```

`ExecutionCleanupTests` checks backend interruption after readiness when initial runtime events have not been consumed, including explicit cancellation for plain/structured executions, deadlines, and cleanup on ordinary completion.

`DefinitionValidationTests` covers malformed skill policy fields, UTF-8 byte-order marks, empty allowlists, optional policies, plain text, bounded file/remote loading, misleading response lengths, and cancellation. `ToolOutputFidelityTests` verifies every text block reaches the next provider request, fallback reply, and effective context, including after reopening SQLite and Realm stores; image cases cover HTTP errors, HTML, truncated bodies, actual image-type detection, byte preservation, size limits, and cancellation.

## Optimized pipeline checks

```sh
CODEXKIT_RUN_PERFORMANCE_TESTS=1 CODEXKIT_STRESS_ROUNDS=40 \
  swift test -c release -Xswiftc -warnings-as-errors \
  --filter 'RealisticPerformanceTests|RuntimeSystemBenchmarkTests|RuntimePerformanceTests|SDKDesignTests|StorageQueueCancellationTests|StorageLockCancellationTests|RuntimeConcurrencyStressTests'
```

This measures image-heavy request construction/compaction, large SQLite/Realm history paging and activation, cancellation with slow consumers, parsing, and a complete stubbed-HTTP-to-SQLite pipeline. It also checks SDK ownership, storage cancellation, and 720 overlapping lifecycle operations across the three disk adapters under optimization. Benchmarks report process CPU time and peak resident memory without asserting machine-dependent timing thresholds. See the [latest workload measurements](performance-2026-09-08.md) and [earlier parser/pipeline results](performance-2026-09-07.md).

## Live-provider checks on macOS

```sh
CODEXKIT_RUN_LIVE_TESTS=1 swift test --filter LiveProviderTests
```

These tests look for a current session in the known SDK (`CodexKit.ChatGPTSession` / `default`) and demo (`AssistantRuntimeDemoApp.ChatGPTSession` / `AssistantRuntimeDemoApp`) Keychain entries on this Mac. An explicit `CODEXKIT_LIVE_KEYCHAIN_SERVICE` or `CODEXKIT_LIVE_KEYCHAIN_ACCOUNT` override restricts lookup to the supplied entry. A missing/expired session skips the checks; no test initiates sign-in or refresh or prints credentials.

To compare reasoning summary delivery modes, set `CODEXKIT_RUN_LIVE_TESTS=1` and `CODEXKIT_LIVE_SUMMARIES=1` and run `swift test --filter LiveProviderTests.testLiveSummaryDelivery`. The probe makes up to two GPT-6.3 Astra requests, checks the request options and answer, and prints only summary event counts. Zero events means delivery could not be observed for that request. To use an authorized standard file-backed login on macOS, set `CODEXKIT_LIVE_SUMMARY_FILE_HOME` to the absolute Codex home under the same restrictions as the replay probe below.

For a separate two-request GPT-6.3 Astra replay check using the Mac demo session, run

```sh
CODEXKIT_RUN_LIVE_TESTS=1 CODEXKIT_LIVE_OUTPUT_REPLAY=1 \
  CODEXKIT_LIVE_KEYCHAIN_SERVICE=CodexKitMacDemo.ApplicationSession \
  CODEXKIT_LIVE_KEYCHAIN_ACCOUNT=demo \
  swift test --filter LiveProviderTests.testLiveOutputTokenReplay
```

For a file-backed local Codex login on macOS, use the following alternative only when the owner has explicitly authorized the two requests and the selected Codex home uses standard ChatGPT file storage without additional workspace restrictions. The read-only adapter never refreshes the login.

```sh
CODEXKIT_RUN_LIVE_TESTS=1 CODEXKIT_LIVE_OUTPUT_REPLAY=1 \
  CODEXKIT_LIVE_REPLAY_FILE_HOME="${CODEX_HOME:-$HOME/.codex}" \
  swift test --filter LiveProviderTests.testLiveOutputTokenReplay
```

The first request enables output token replay and checks for nonempty ciphertext on the assistant message. The second uses a fresh backend with default settings and a serialized round trip of the provider context. It checks that the original item survives and the model repeats a random marker. This verifies request acceptance and continuity. The client cannot tell how the server used the tokens internally. A skipped test gives no evidence of provider support.

The plain completion test sends a small plain request and a structured request with an in-memory transcript. The image test uses a generated red PNG and a random marker, then compacts remotely, reopens a temporary SQLite/Realm store, and asks the model to recall the marker and color. It exercises client-managed and server-managed state with each adapter. Passing requires retaining context; the later prompt/schema does not reveal the marker or color. Temporary database files are removed after the test. Tools, web search, and image generation remain disabled. Requests have one model pass and a 60-second runtime deadline; compact requests use a 45-second timeout. The image test permits up to 8 MiB per response.

A complete run uses up to 14 small provider requests, including four remote compactions. A session saved on an iPhone or simulator is not automatically available to a test process on the Mac. The demo's separate device verifier checks plain/structured completion; the full image/compaction matrix currently runs through the Mac package tests. A skipped or inaccessible-session check is not evidence of live-provider compatibility.

## CI and release promotion

Swift and Cloud CI run on pull requests targeting `main`, pushes to `main`, and manual dispatch. Feature-branch pushes no longer duplicate PR runs. All PRs, including legacy `codex/**` branches and forks, test GitHub's merge revision directly; no job waits for another workflow's result. Superseded PR runs are cancelled. Main, scheduled, and manual runs have separate concurrency groups, so a routine run cannot cancel comprehensive verification.

The separate root [Cloud CI workflow](../.github/workflows/cloud-ci.yml) runs `npm ci` and `npm run verify` in `packages/codexkit` on Node 22 and 24. Its npm cache uses that directory's lockfile. It verifies main/PR changes and is reusable by [Cloud Release](../.github/workflows/cloud-release.yml). Cloud tag pushes enter that release workflow, which validates package/lockfile versions and main ancestry, waits for both Node jobs, then publishes `@timazed/codexkit` from the verified commit to GitHub Packages. Stable releases use `latest`; prereleases use `next`. The publication job uses the `github-packages` environment and the built-in `GITHUB_TOKEN` with `packages: write`, and checks out the verified SHA again to detect moved tags. Swift's `v*` release workflow and verification evidence remain separate. See [cloud release setup](../packages/codexkit/docs/releases.md) and [packed-package verification](../packages/codexkit/README.md#development-and-verification).

Cloud verification also exercises the example local HTTP API with injected providers, including exact-byte forwarding, rejected tool requests, payload limits, cancellation, timeout, concurrency limits, idempotent jobs and simulated completion batching. Both comprehensive CI demo lanes run the signed Swift-to-TypeScript end-to-end check after their normal smoke/full verification. Run it locally with `python3 Scripts/verify_local_cloud.py` (macOS) or add `--platform ios` (disposable simulator). It verifies 16 remote jobs covering text, JSON, image generation/editing, all push preferences, lost-reply retries, conflicts, a mixed batch and legacy metadata. These checks require Node and save reports under `.build/local-cloud`; ordinary Swift package builds remain independent. See [local API setup](../packages/codexkit/docs/local-api.md).

The plan job runs the source-size guard and Python harness/gate tests, then selects a mode without network calls or Git history inspection. Every selected check executes freshly after cache restoration.

| Lane | Routine PR/main | Comprehensive nightly/manual |
| --- | --- | --- |
| SDK (current) | Full Debug suite on macOS 26 | Same full suite |
| SDK (optimized) | Optimized correctness/recovery checks, six concurrency rounds | 40 rounds plus larger image/storage benchmarks |
| SDK (minimum) | Omitted | Full Debug suite on macOS 15 / Swift 6.1.3 |
| Demo (iOS), Demo (macOS) | Omitted | Signed full-mode checks, second-process recovery, Swift-to-TypeScript end-to-end checks |
| Build iOS 17 verifier → Demo (iOS 17) | Omitted | Signed universal app built once with Xcode 16.4, executed on iOS 17.5 |

Routine verification uses two macOS jobs instead of seven. Demo execution and minimum-platform regressions are detected by comprehensive runs, so run manual CI with `extended: true` before merging changes that need that coverage. The daily run scheduled for 07:37 UTC always selects comprehensive checks.

If GitHub reports that a hosted runner could not acquire a scheduled job before
any steps started, Recover scheduled CI can rerun the full workflow once.
The retry requires a failed gate and no other failures, apart from the dependent
iOS 17 demo being skipped after a cancelled build. This can consume another full
run of macOS minutes. Push, PR and manual runs are excluded.

The current lanes use an explicit `macos-26` runner label to avoid automatic major-OS migration; installed tools can still change with runner-image updates.

Compatibility jobs use `macos-15` and Xcode 16.4. The minimum-compiler job still installs signed Swift 6.1.3. The simulator job downloads iOS 17.5 explicitly and requires that exact runtime; it never falls back to the newest installed iOS. Runtime installation has a 15-minute bound within a 25-minute job. Package deployment targets remain macOS 14 and iOS 17. Hosted execution now covers macOS 15 and iOS 17.5, not macOS 14 or iOS 17.0.1. This removes the retiring macOS 14 runner dependency while retaining minimum-compiler and iOS 17 runtime checks.

The iOS verifier waits up to three minutes for a temporary device to boot. If first-boot migration stalls, it shuts down and boots only that device once more, retaining both attempts in `boot.log`. A second timeout or any command failure fails the lane. App installation and verification begin only after a successful boot; app checks are never retried by this recovery.

`Verification gate v1` requires every selected lane to pass and requires deliberately omitted lanes to be skipped. A failed, cancelled, missing, or unexpectedly skipped selected job fails the gate. Both Debug suites retain the small image request/compaction smoke test. Comprehensive optimized benchmarks reuse that job's freshly compiled test bundle with `--skip-build`. No live accounts or model calls are enabled by CI.

The gate's name is preserved for existing branch protection. Release evidence separately requires successful execution of every original compatibility, optimized, and demo lane for the exact SHA. A green routine run cannot certify a release. Fork/PR runs, different commits/workflows, missing or skipped mandatory jobs, and a later completed failure cannot serve as release evidence. GitHub API errors block publication, but cannot affect routine CI planning.

Build caches are partitioned by lane, actual OS/architecture/Xcode/Swift versions, and dependency lockfiles. Each identity keeps one incremental build baseline instead of a multi-gigabyte snapshot for every commit. SwiftPM/Xcode must still rebuild changed inputs and tests always execute; a cache hit is never a passing test. GitHub's branch cache scopes still apply: new branches can use default-branch caches, while a cache made only on another feature branch is not shared automatically. Scheduled/manual comprehensive verification on main refreshes default-branch baselines when dependency or toolchain identities change. Dependency versions are locked during SwiftPM and Xcode builds. Current-runtime iOS builds compile only the host architecture; the portable iOS 17 artifact retains both architectures.

Release publication runs on Ubuntu, with no Swift build or simulator. It resolves the tag to a commit reachable from `origin/main`, validates the changelog entry, and checks GitHub CI evidence. If no verification exists, it can dispatch one comprehensive CI run for the tag (`extended: true`); if a run is already active, it waits for that run. It never automatically retries failed verification. The wait is bounded to 40 minutes and an unfinished run remains a failure to publish. Once verification finishes, manual release dispatch can retry publication without rebuilding. The publish job checks the tag still resolves to the verified SHA and uses only the validated changelog notes.

The release gate uses `actions: write` only to dispatch missing verification; it has read-only contents permission. Only the publisher has `contents: write`. Old tags whose workflows predate the new evidence policy cannot bypass it using an older passing job layout. They need compatible verification rather than the previous compilation-only legacy fallback.

### Timing goals and evidence

Publication of an already verified commit should take 1–2 minutes, subject to GitHub scheduling. Fresh routine CI targets less than ten minutes with compatible caches. Cold caches, extended workloads, and hosted-runner queues are measured separately; the timeout is not a mechanism for declaring unfinished tests successful. SDK Debug and portable-app build lanes retain a 15-minute limit. The optimized lane allows 35 minutes overall, with separate 15-minute compilation, 10-minute correctness/stress, and 5-minute benchmark limits. Demo lanes allow 30 minutes overall, with 15 minutes for the signed demo and 12 minutes for remote integration, which boots a second disposable simulator. These budgets include setup and log collection headroom; timeouts remain failures. The the release evidence wait allows up to 40 minutes for the full matrix, within a 45-minute job limit.

`Scripts/ci_timed.py` records SDK command duration and exit status. Demo `timings.json` files separate build, simulator setup, and app execution/relaunch. Optimized compilation and execution have separate timing records and logs; XCTest output is unbuffered so a timeout preserves test progress. Each timing is also added to the job summary. Artifacts retain logs, both process reports, and timings for 14 days (`sdk-current`, `sdk-minimum`, `sdk-optimized`, `demo-iOS`, `demo-macOS`, `minimum-simulator-build`, `minimum-simulator-verification`). The portable app and release-note transfer artifacts last one day.

[The streamlining evidence](verification-streamlining.md) distinguishes local measurements from hosted results and records the original alpha.30 baseline.

## Local demo verification

```sh
python3 Scripts/check_source_size.py
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s Tests/Verification
python3 Scripts/verify_ios_simulator.py --mode smoke
python3 Scripts/verify_macos_demo.py --mode smoke
```

Both harnesses default to `smoke`; use `--mode full` for the retained extensive app scenarios. SDK tests retain the detailed transport, budget, validation, and tool-side-effect permutations. Neither smoke nor full mode uses live credentials. The iOS script creates only its own temporary simulator and removes it on success/failure. A matching run ID, mode, and completed report are mandatory. Both harnesses launch a second app process and require a fresh successful receipt-recovery report; a first-process report cannot satisfy the reopen check.

Use `--output-dir` to choose the iOS report directory, `--derived-data` to choose its build directory, or `--runtime 17.0.1` to require a specific installed runtime. `--build-only` produces a portable signed app without simulator access. `--app /absolute/path/CodexKitIOSDemo.app` runs a prebuilt app without compilation. The macOS `--skip-build` option similarly runs an existing signed build.

Simulator boot readiness uses `bootstatus -b` with at most two 180-second attempts. After the first timeout, shutdown is attempted once; a shutdown timeout still permits the final boot-if-needed readiness check. A second timeout or nonzero command exit remains a failure.

Cold CoreSimulator runtime discovery retries only timed-out reads within 120 seconds. The iOS container lookup remains separately bounded: timed-out reads are retried within 180 seconds without reinstalling or relaunching. Failed commands, invalid paths, stale reports, and failed assertions are not retried. App report waits are also bounded to 180 seconds. The source guard enforces 600 physical lines per production Swift file and repository verification script.

## iOS simulator and physical device

Build and run the demo normally for a UI startup check. For automated checks, add `--verify-runtime` to the demo's Run arguments in Xcode. The argument is recognized in Debug builds only and leaves ordinary launches unchanged.

Use a signed app for runtime verification, including on the simulator. The CI script supplies ad-hoc signing; unsigned simulator builds omit the application identity needed by Keychain. For a local simulator build, use:

```sh
xcodebuild -project DemoApp/CodexKitDemo.xcodeproj \
  -scheme CodexKitIOSDemo \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- build
```

This uses local ad-hoc signing. Install that build and launch it with `--verify-runtime`, or run the scheme through Xcode with signing enabled.

The verifier creates temporary, uniquely identified test threads in each managed SQLite/Realm adapter, verifies plain/structured completion, reopens each database, checks cancellation, and deletes those test threads. Unless `--verify-local-only` is supplied, it also attempts the two plain/structured live-provider checks using the demo's existing current session, with ephemeral requests and an in-memory transcript. It never initiates sign-in or refresh. Existing conversations are not used as test input.

Results are written to `Documents/CodexKitVerification.json` in the demo's app container. Retrieve that report using Xcode's container download or the simulator/device tools. It includes timestamps, a run ID, individual `sqlite` / `realm` outcomes, and aggregate `localAdapters` / `liveProvider` outcomes; errors contain codes rather than credentials or provider response content. `skipped: no_current_session` or a Keychain failure requires signing in or correcting the host's Keychain/signing setup before retrying live checks.

On 7 September 2026, before the final cancellation cleanup fix, a signed build installed and launched on the connected iPhone. Its verification report passed the local SQLite, Realm, structured-completion, and cancellation checks. The locally signed iOS 18.6 simulator build passed the same checks and resolved the earlier `keychain_read_failed` result from the unsigned build. The signed simulator build was repeated successfully after the cleanup and definition/tool-output fixes. Both runtime reports returned `skipped: no_current_session` for live-provider checks; the documented Mac SDK and demo Keychain entries also had no current session. Live-provider compatibility still requires sign-in and a completed live check. No physical-device energy measurement has been claimed.

## Dedicated image endpoint (alpha.35)

```sh
swift test --force-resolved-versions -Xswiftc -warnings-as-errors \
  --filter 'CodexImages|AgentImageGeneration|HTTPFailure|RuntimeError|RateLimit|ImageReferences'
```

`CodexImagesClientTests` assert the production URL, headers, exact JSON body,
opaque/transparent backgrounds, reference encoding, complete PNG decoding,
actual dimensions, correlation IDs, quota body/header reset handling, unsupported
options, malformed/partial/failed output, and bounded response ingestion.
`CodexImagesCancellationTests` cover cancellation before headers, during JSON/error
ingestion, and after complete JSON arrives while the connection remains open.
A result cannot succeed before the HTTP body completes. Existing Responses image
tests explicitly select the compatibility configuration and retain terminal SSE,
caller-model, nil image-model, low-quality, and format coverage.

Both demo verifiers run the shared image presentation checks. All fixtures use
synthetic sessions and local transport stubs. Verification covers the
authenticated Codex Images endpoint contract:

- ChatGPT authentication selects `https://chatgpt.com/backend-api/codex`.
- POST requests to `images/generations` and `images/edits` return complete JSON responses.
- Requests use `gpt-image-2`, automatic quality/size, transparent or opaque backgrounds, and inline edit references.
- Responses preserve image turn/request correlation headers.

The default-client regression asserts the complete ChatGPT Codex URL, shared
session authentication headers, and exact JSON body. This exercises Codex's
authenticated backend contract; it does not use the public API's `/v1` host.
The SDK deliberately retains caller-owned retry policy rather than copying
upstream transport retries.

Local verification on 29 September 2026 passed the signed macOS and iOS 27 smoke
checks, including shared image controls and second-process recovery. The API audit
against alpha.34 found no removed or changed declarations, and no CodexKitUI API
changes; it reported the two added error-code enum cases. The source-size guard
passed for 311 production files, and the verification harness passed 38 tests.
Evidence is retained in `.build/codex-images-macos.log`,
`.build/codex-images-ios-verification/`, `.build/codex-images-api-review/`, and
`.build/codex-images-harness.log`. These are offline results, not live generation
confirmation.

The final full package run passed 753 SDK tests (seven expected opt-in skips) and
17 recovery integration tests, with warnings treated as errors and zero failures.
The focused image/Responses regression run passed 98 SDK tests and one integration
test. Logs: `.build/codex-images-package-tests.log` and
`.build/codex-images-final-focused-tests.log`.

### Live macOS confirmation, 29 September 2026

With the user's approval, the signed macOS demo restored its existing session and
completed these two independent requests through the default SDK client:

| Check | Result | Actual decoded output |
| --- | --- | --- |
| Edit a synthetic JPEG with a transparent background | Passed, one attempt | PNG, 1254 × 1254; transparent pixels present |
| Generate from a prompt with an opaque background | Passed, one attempt | PNG, 1254 × 1254; no transparent pixels found |

Both returned image request IDs and generation IDs. ImageIO decoded the PNGs, the
verifier inspected alpha pixels, and both saved outputs were visually inspected.
The dimensions are observations, not a requested size or a future guarantee.
Reports and synthetic inputs/outputs are retained locally in
`.build/codex-images-live/edit/` and `.build/codex-images-live/generate/`.

The live-check launch was also fixed to start from the app delegate when macOS
restores the app without a window. The signed macOS smoke and second-process
checks passed again afterward (`.build/codex-images-macos-startup-fix.log`). All
13 dedicated endpoint tests passed after strengthening the full-URL assertion
(`.build/codex-images-source-parity-tests.log`).

Quota exhaustion, cancellation, interrupted responses, and malformed output were
verified with offline fixtures, not deliberately triggered against the live
account. Multiple-reference editing and iOS live generation remain unverified;
the signed iOS demo passed offline verification using the same SDK and shared
presentation model.

### Scheduled simulator cold-relaunch recovery

Scheduled runs [40589801483](https://github.com/timazed/CodexKit/actions/runs/40589801483)
and [40230402120](https://github.com/timazed/CodexKit/actions/runs/40230402120)
failed when `simctl terminate` timed out after a successful initial verification
report. The intervening schedule passed on the same revision as the latest failure.

The iOS harness now handles that specific timeout by shutting down its own
disposable simulator and waiting for it to boot again before cold recovery. It
keeps the installed app and its data, and does not repeat the initial verification
or replace failed checks with retries. Shutdown and boot must succeed; command
errors and missing/failed recovery reports still fail the job. A stale reopen
report is removed before launch so it cannot satisfy the second-process check.

Artifacts include `relaunch.log`, `reopen-stdout.log`, `reopen-stderr.log`, and a
`cold_relaunch` timing, in addition to both validated reports. The normal path
still terminates only the verifier app. Recovery and cleanup never target other
simulators or restart the shared CoreSimulator service.


### Simulator installation and release verification

An iOS 17 hosted run timed out in `simctl install` before the verifier started.
The harness now recovers a timed-out installation once by confirming shutdown
of its own disposable simulator, booting it again, and reinstalling before the
first launch. It retains `install.log` and an `installation` timing. A second
install timeout, failed shutdown/boot, or nonzero install exit fails verification.
The recovery never erases app data or repeats app checks; reports still require
fresh run IDs and a successful cold reopen.

Release verification dispatches comprehensive CI on `main` when its SHA matches
the tagged release, keeping the README's branch-specific badge in sync. If `main`
has advanced, it dispatches the tag instead. The release gate validates the
resulting run's exact SHA regardless of the dispatched ref; a branch movement
cannot certify the wrong commit. Do not cancel routine `main` CI to free runners:
its result also drives the branch badge. A green tag run does not update that
badge.

When a newer same-commit verification is pending, the release gate waits instead
of stopping at an older failure or cancellation. It cannot use a pass older than
that failure; the newer run must finish successfully with every required job.
A completed latest failure still blocks publication and is not automatically
retried. The release tag remains immutable.
