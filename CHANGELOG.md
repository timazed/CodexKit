# Changelog

All notable changes to this project will be documented in this file.

The format is based on Keep a Changelog and this project follows Semantic Versioning.

## [Unreleased]

## [2.8.0] - 2027-01-02

### Added

- Configure duration and streamed response bytes independently on each Swift `Request`. Each limit can inherit its default, set a finite value, or explicitly opt out.
- Inspect `AgentResponseInterruption.stream` for elapsed time, received body bytes, event counts and the last text delta offset. Network info logs include a content-free summary per Responses turn attempt.

### Upgrading

- Select Swift package version `2.8.0`. Existing requests preserve their defaults. No storage migration is required.
- Keep a finite turn deadline for continuously active streams. The idle timeout only detects gaps in incoming data. See [messaging](https://github.com/timazed/CodexKit/blob/v2.8.0/docs/messaging.md#per-request-limits).

### Fixed

- `AgentResponseInterruption.hasOutput` now reports text deltas with an item ID even when no progress event preceded them.

## [2.7.0] - 2026-12-29

### Added

- Expose reasoning summary sections through `AgentProgress.reasoningSummarySectionBreak` and separate them in CodexKitUI and the iOS demo.
- Support optional concurrent reasoning summaries on standard OpenAI routes. Enable both `enableReasoningSummaries` and `enableConcurrentReasoningSummaries` to receive completed sections instead of incremental text. Models can omit summaries.
- Add experimental encrypted output token replay to the Swift Responses backend. Set `enableOutputTokenReplay` to `true` to opt in. Existing configurations keep requesting reasoning ciphertext only.

### Upgrading

- Select Swift package version `2.7.0`. Summaries stay disabled by default. Enabling summaries alone preserves legacy incremental delivery.
- Update exhaustive `AgentProgress` switches to handle `.reasoningSummarySectionBreak(itemID:summaryIndex:)`.
- Concurrent delivery and encrypted output replay depend on provider support. No manual storage migration is required. The independently published Cloud package remains at `0.2.6`.

## [2.6.0] - 2026-12-29

### Added

- Use Responses catalog and per-model ETag headers to refresh stale account metadata on the next model lookup.
- Preserve ordered user text and images through requests, steering, history and compaction with `Request(parts:)`.
- Allow a single opt-in local structured repair after a completed response, with schema validation and repair provenance.
- Enable dimension-based estimates for original-detail images with `estimateOriginalImageTokens`.

### Changed

- Share identical image files within a thread. SQLite and Realm retain references and metadata. Existing sidecar paths remain readable.
- Include the effective originator in ChatGPT Responses client metadata before encoding prepared requests.

### Fixed

- Evict denied model catalogs and prevent older requests from restoring revoked metadata.
- Stop replay when the provider requires a stronger sign-in session.
- Bound Responses setup time per attempt, preserve failure headers on stalled bodies and collect late steering before continuation sends.

### Upgrading

- Select Swift package version `2.6.0`. Swift 6.1+, iOS 17+ and macOS 14+ remain supported.
- Existing request initializers still work. Local structured repair and dimension-based estimates are opt-in.
- No manual storage migration is required. Back up each SQLite or Realm database together with its adjacent `<database filename>.codexkit-state` directory.
- The separately published Cloud package remains at `0.2.6`.

## [2.5.0] - 2026-12-14

### Added

- Add GPT-6.3 Astra (`.gpt63Astra`) and update discovery to client version 0.177.4. The bundled context window is 272,000 tokens; model availability remains account-dependent.
- Add the persistent inference selection, encoded as `disabled`, and use GPT-6.3's model-specific `xhigh` mapping for Ultra. Update both demo pickers.
- Preserve bounded per-image backend metadata through generated images and file/SQLite/Realm history. Invalid or excessive metadata is discarded without losing images.
- Expose typed provider spending-limit scope, terminal gateway spending-cap errors, and persisted absolute retry deadlines.

### Fixed

- Finish failed Responses streams immediately, preserve retry advice, recognize statusless terminal provider errors, and prevent quota/policy failures from being replayed or converted to local compaction.
- Preserve native structured-output schemas and strictness during modern-model compaction, with upstream legacy-family exceptions.
- Honor the configured sampling retry budget during foreground compaction, including cancellation during backoff.
- Normalize provider request IDs across text, compaction, and image diagnostics.
- Recover one timed-out simulator installation and align release verification with branch CI status.

### Changed

- Negotiate upstream Responses payload exclusions while preserving explicit header overrides, request tools, and final reasoning ciphertext.

### Upgrading

- Select Swift package version `2.5.0`. Swift 6.1+, iOS 17+, and macOS 14+ remain supported. No storage migration is required.
- Applications with exhaustive switches over `ReasoningEffort`, `CodexModelInputModality`, or `AgentRuntimeErrorCode` must handle the new persistent, audio, and gateway-spend-limit cases.
- Audio is catalog metadata; this release does not introduce an audio request API. Persistent inference does not add upstream's long-running agent scheduler or provider pause/resume. Existing SDK model defaults and execution limits remain in effect. See [GPT-6.3 support](docs/gpt-63-astra.md).
- Custom compaction backends can opt into `AgentBackendStructuredContextCompacting`; existing conformances remain supported.
- The independently published Cloud package remains at `0.2.6`. Prompt-cache TTL and animated GIF generation remain excluded.

## [2.4.0] - 2026-11-20

### Added

- Add typed GPT-6.2 Sol and Astra model identifiers and bundled catalog entries. Both are available in the demo model pickers when supported by the account.

### Changed

- Update model discovery to client version 0.166.0 so the hosted catalog can advertise GPT-6.2 models.
- Use upstream default context windows of 500,000 tokens for GPT-6.2 Sol, 272,000 for GPT-6.2 Astra, and 500,000 for GPT-6.1 Sol.

### Fixed

- Cache only package sources for the iOS 17 verifier, preventing stale compiled modules from surviving runner SDK changes.

### Upgrading

- Select Swift package version `2.4.0`. Swift 6.1+, iOS 17+, and macOS 14+ remain supported.
- Select `.gpt62Sol` or `.gpt62Astra` to use the new models. Model availability remains account-dependent; the existing default and GPT-5.6 choices remain supported.
- No storage migration is required. The independently published Cloud package remains at `0.2.6`.

## [2.3.0] - 2026-11-09

### Added

- Port upstream image availability checks through `imageAvailabilityChecker`: check distinct provider file IDs concurrently, replace only confirmed-missing message/tool images in outbound generation and compaction requests, and retain references by default and on backend/access errors. Replaces the unreleased snapshot-based `missingImagePolicy` approximation.

### Fixed

- Include tool payloads and retained provider-only history in context estimates, preserving the last usable token-usage boundary when later responses omit token counts.
- Treat provider session budget exhaustion as terminal and expose policy-restricted capacity separately in Swift and sanitized Cloud diagnostics.

### Upgrading

- Select Swift package version `2.3.0`. Swift 6.1+, iOS 17+, and macOS 14+ remain supported.
- Image availability is opt-in through `imageAvailabilityChecker`; only authoritative absence produces a placeholder. The unreleased `missingImagePolicy` approximation is replaced. Local attachment-integrity failures remain errors.
- The coordinated Cloud package version is `0.2.6`, adding safe budget/capacity diagnostics. Swift consumers do not require Node.
- Prompt-cache TTL and animated GIF generation are excluded from this release.

## [2.2.0] - 2026-11-01

### Added

- Add Swift client session export and import through `AgentRuntime.exportSession()` and `importSession(_:)`. Clients can adopt supplied ChatGPT credentials without interactive sign-in or filesystem discovery.
- Add a versioned JSON transfer format containing the access token, account metadata, and required expiry, with typed validation errors and redacted diagnostics. Refresh and ID tokens are excluded.
- Add offline round-trip, malformed-input, expiry, redaction, session lifecycle, no-retry, and existing TypeScript authentication-conversion checks.

### Changed

- Imported sessions remain in memory and require explicit replacement after expiry or authentication rejection. The built-in text generation runner does not automatically retry with imported credentials; existing sign-in behavior remains unchanged.
- Increase comprehensive CI job timeouts so required verification can finish without premature cancellation.

### Upgrading

- Select Swift package version `2.2.0`. Session export/import is opt-in; existing integrations remain supported.
- Exported JSON contains sensitive plaintext credentials. Use authenticated transport and encrypted storage. Local validation does not verify provider acceptance. See [session transfer](docs/session-transfer.md) for the format, provider restrictions, and expiry behavior.
- Requires Swift 6.1+, iOS 17+, and macOS 14+.
- The independently published Cloud npm package remains at 0.2.5; no backend or TypeScript production API changes are included.

## [2.1.0] - 2026-10-28

### Added

- Add optional image-generation progress callbacks and elapsed-time percentage estimates, with progress presentation in the iOS and macOS demos. Percentages are local estimates, not backend completion measurements; completed images remain authoritative.
- Add GPT-6.1 Terra model support and preserve premium image quota information.
- Preserve structured safety-recourse information in Swift response interruptions and HTTP failures.

### Fixed

- Recover a timed-out simulator termination during CI cold-relaunch verification by restarting only the disposable simulator. Preserve app data and require a fresh successful recovery report; verification failures still fail CI.

### Changed

- Streamline CI verification and replace retiring macOS 14 runners while retaining iOS 17 compatibility checks and extended scheduled coverage.

### Upgrading

- Select Swift package version `2.1.0`. Existing image-generation call sites remain supported; progress reporting is optional.
- Requires Swift 6.1+, iOS 17+, and macOS 14+. Model availability and quota remain account-dependent.
- The independently published Cloud npm package remains at 0.2.5; changes to its repository sources are not included in that published package.

## [2.0.0] - 2026-10-23

The stable 2.0 release promotes the verified alpha.42 implementation. There are no additional runtime or persistence changes from alpha.42.

### Highlights since 1.x

- Typed structured requests and responses, turn-based streaming with provisional output and committed results, and explicit interruption and steering.
- Durable structured-request recovery, prepared requests, and remote execution with per-request completion preferences.
- Separate SQLite and Realm persistence products, bounded history activation, and resumable conversation state.
- Standalone image generation/editing, account model discovery, account metadata restoration, and expanded usage telemetry.
- Opt-in parallel tool execution with approval and skill-policy constraints.
- Improved streamed buffering and presentation, response decoding, image expansion, Realm lookups, and logging. See the [performance report](docs/performance-2026-10-23.md) for measured workloads and limitations.

### Upgrading

- Select Swift package version `2.0.0`. Alpha.42 consumers need only update their version selection.
- This is a major-version upgrade from 1.x. Review the [migration guide](docs/migration.md) for messaging, configuration, persistence product, and model identifier changes.
- Requires Swift 6.1+, iOS 17+, and macOS 14+; Xcode projects require Xcode 16.3+.
- The Cloud npm package is independently versioned and remains at 0.2.5. Account-dependent provider access and model availability remain unchanged.


## [2.0.0-alpha.42] - 2026-10-23

### Changed

- Improve streamed output accumulation by appending pending bytes in place. Coalesce `AgentRuntimeStore` answer and reasoning presentation updates at 33 ms, flush terminal events and errors, and cancel pending publication on thread/account changes. Runtime events remain lossless.
- Decode typed response items from existing JSON values while preserving validation and raw provider fields. Resolve only required image digests and reuse expanded image strings within each request.
- Use bounded indexed Realm relationship lookups for history activation and avoid allocating a date formatter for every log timestamp.
- Add reproducible optimized benchmarks and regression coverage for buffering, decoding, image expansion, presentation, history activation, and logging. See the [performance report](docs/performance-2026-10-23.md) for methodology and measurements; local benchmark gains do not imply equivalent model-turn or physical-device speedups.

### Compatibility

- Existing request behavior and public APIs remain unchanged. UI observers receive coalesced intermediate presentation updates; terminal output is flushed.
- The independently versioned Cloud npm package remains at 0.2.5.


## [cloud-0.2.5] - 2026-10-14

### Added

- Export synchronous `sanitizeCodexFailure(unknown)` and `SanitizedCodexFailure` for flat persisted SDK failures. Return a fresh allowlisted object or `undefined` for an invalid/missing SDK code; retain optional diagnostics and regenerate messages from static SDK labels.
- Share the SDK's value validators with error construction/serialization, including closed categories for stream/manual failures. Unknown optional diagnostics are omitted without changing error codes, requests, models, retries, or successful results.
- Add offline HTTP 400, JSON round-trip, legacy, unsafe-value, static-label, idempotence/immutability and packed consumer tests. Document [historical privacy limits and an mp-api migration](packages/codexkit/docs/failure-sanitizer.md); application codes and persistence remain outside the SDK. No mp-api deployment, production replay, or generation-defect fix is included.

## [cloud-0.2.4] - 2026-10-14

- Add privacy-safe HTTP diagnostics for text and image execution: validated provider code/type, rejected protocol parameter, provider correlation IDs and static rejection classifications. Preserve existing error codes, status/outcome semantics and the flat serialized error shape. Unknown/unsafe metadata is omitted; provider messages and raw bodies are never retained.
- Inspect bounded JSON errors even with missing/incorrect Content-Type, without letting malformed, oversized or broken bodies hide HTTP failures. Preserve cancellation, request bytes, models, validation and one-attempt behavior. Add offline fetch/native-HTTPS, redaction, bounds and packed-consumer fixtures; no live generation is performed.
- Release `@timazed/codexkit` 0.2.4 and document the [consumer contract and mp-api/Swift rollout](packages/codexkit/docs/http-errors.md). Published from the merged commit using `cloud-v0.2.4`. The Pocket POTUS incident's underlying request defect remains undetermined.

## [2.0.0-alpha.41] - 2026-10-09

### Fixed

- Preserve the iOS verifier’s bounded boot recovery when simulator shutdown times out. Use boot-if-needed status monitoring for the second attempt and require completed boot readiness; repeated timeouts and failed verification remain failures.

- Update both `CodexResponsesBackendConfiguration` discovery defaults from `0.153.0` to the verified `0.160.0`. The older `client_version` can omit GPT-6.1 Sol from account catalogs, causing library clients with a Sol-first preferred-available policy to select another available candidate. Explicit caller versions remain supported; the default generation model is unchanged.
- Add offline HTTP-boundary coverage for both initializer defaults and overrides, with synthetic version-dependent catalogs and preferred-available selection. Account isolation, cache freshness, discovery failure behavior, explicit model pins, and frozen recovery requests retain their existing behavior. Catalog access remains account- and server-dependent.

## [2.0.0-alpha.40] - 2026-10-08

This prerelease expands application-independent usage telemetry without changing generation requests, output, or retry policy. Existing usage initializers and numeric properties remain source compatible. Missing metrics are distinct from reported zeroes, and recovery receipt reads retain usage identities without new model spend.

### Added

- Preserve Codex Responses cache-write, reasoning, provider-total and fractional budget usage, with per-field availability and partial coverage. Existing numeric properties and initializer calls remain supported; historical reporting presence remains unknown.
- Add safe per-response usage observations, retry/pass identities, deduplicated turn totals, and persistent operation usage in recovery status/receipts. Saved observations retain their original identity and are marked as reuse on read. Optional metrics never reject valid content or trigger generation.
- Document [usage telemetry](docs/usage-telemetry.md), missing-value semantics, aggregation, safe logging and host integration. Add offline transport, persistence, cold-process recovery and TypeScript lossless-usage fixtures.

### Compatibility and verification

- Optional persisted fields preserve older File/SQLite/Realm records and recovery receipts. Historical presence is unknown; consumers should check per-field availability and deduplicate response observations by `usage_id` rather than adding aggregate logs.
- Local offline verification passed the full Swift suite, focused and optimized regressions, signed macOS/iOS simulator checks, public API comparison against alpha.39, source-size checks, and the verification harness. TypeScript's 202-test/package verification passed; its existing raw usage contract and package version remain unchanged.

## [cloud-0.2.3] - 2026-10-08

### Added

- Extend the packaged local API example with in-memory text/JSON and image jobs, default/silent/regular completion preferences, exact-envelope retry checks, changed-preference conflicts, result retrieval and simulated device completion batching.
- Add a 16-job remote execution walkthrough to both signed Swift demos and their CI lanes, plus Node coverage for job lifecycle, idempotency, metadata, failures and mixed preferences. The bridge provider API is unchanged; SNS/APNs delivery remains the production middleware's responsibility.

## [2.0.0-alpha.39] - 2026-10-08

This prerelease adds public Swift remote execution with per-request completion push preferences and a complete local demonstration. Existing callers retain silent behavior. Local verification uses synthetic provider responses and simulated completion events; production SNS/APNs delivery is not exercised.

### Added

- Public Swift `CodexRemoteExecution` and `CodexRemoteExecutionClient` for already-prepared text/JSON and image middleware submissions. Per-request `completionPush` defaults to `.silent` and supports `.regular`, outside the provider body and digest. Submission retries reuse the full encoded envelope; HTTP 409 conflicts stop immediately.
- Codable remote execution values retain the preference for host-managed retries. Submission/status job metadata exposes `completionPush`, with silent fallback for legacy records. Offline tests cover preferences, exact bytes/digests, retries, metadata, conflicts and cancellation; public docs and a Swift example describe device batching and middleware-owned SNS delivery.
- A Remote Execution panel in both Debug demos displays text/JSON/image generation/editing jobs, completion preferences, lost-reply retries and decoded results. Its 16-job end-to-end verification uses the public Swift client, real loopback HTTP and the TypeScript bridge, checks conflicts and regular-wins batching, and runs in both signed-demo CI lanes. Local completion events are explicitly simulated; SNS/APNs delivery stays with production middleware.

## [cloud-0.2.1] - 2026-10-07

### Added

- Export `nodeHttpsTransport`, an optional native Node HTTPS transport for long-running prepared requests. It uses the caller's cancellation signal without adding a shorter response-header timeout, sends exact bytes once, requests identity encoding, and does not follow redirects or retry. The default transport remains `fetch`.
- Verify transport forwarding, delayed headers, cancellation, interrupted bodies, bodyless responses, and unsupported inputs. Packed CommonJS, ESM and TypeScript consumers verify the new export.

### Integration

- `mp-api` now imports `CodexKitBridgeClient.executeImage`, image preflight and `nodeHttpsTransport` instead of maintaining its own image client, provider-response parser and PNG validator. The service retains its job queue, execution deadline, persistence, image delivery and notifications, including compatibility with existing stored generation requests. Swift remains at `v2.0.0-alpha.38`.
- Publication and registry import verification passed through the separate `cloud-v0.2.1` release workflow on Node 22 and 24. Image execution remains verified with synthetic providers; no live generation is claimed.

## [cloud-0.2.0] - 2026-10-07

### Added

- `CodexKitBridgeClient.executeImage` and image preflight for dedicated Codex image generation/editing, preserving Swift-prepared bytes, digest and routing headers. Supports automatic quality/dimensions, transparent or opaque backgrounds, and up to five inline references. General tool calling remains disabled.
- Complete PNG results with actual pixel dimensions, bounded image/JSON ingestion, integrity and scanline validation, cancellation, and typed image quota/reset diagnostics. Each call makes one POST with no automatic retry or credential refresh.
- A local `/v1/images/execute` endpoint, synthetic PNG fixture, image route example, and packed CommonJS/ESM/TypeScript verification. Public Swift image request export, app-to-cloud routing, persistence integration and durable job retrieval remain separate work. Swift remains at `v2.0.0-alpha.38`.

## [cloud-0.1.1] - 2026-10-06

### Changed

- Publish the TypeScript library as `@timazed/codexkit` and move its source to `packages/codexkit`. Update npm imports, examples, package verification, CI paths, and documentation for the new name. The bridge API and compatibility provenance remain unchanged.
- Existing `@timazed/codexkit-cloud@0.1.0` installs remain available. Consumers migrate by installing `@timazed/codexkit` and updating the module specifier; future releases use the new name and the established `cloud-v*` tag convention. Swift remains at `v2.0.0-alpha.38`.
- Verify CommonJS and ESM imports from the actual GitHub registry package after publishing, in addition to packed consumer checks on Node 22 and 24.

## [2.0.0-alpha.38] - 2026-10-06

This prerelease bounds structured recovery and preserves pending attempts when host authorization fails. It also introduces the independently packaged cloud bridge at `@timazed/codexkit-cloud@0.1.0`, released separately with `cloud-v0.1.0`. The local API and signed demos passed with synthetic provider responses; live provider execution, public Swift request export, normal conversation/history integration, and durable remote jobs remain separate work.

### Added

- Imported the independently versioned CodexKitCloud npm library (`0.1.0`) under `packages/codexkit-cloud`, preserving `CodexKitBridgeClient`, prepared-request authority, and tool-free single-request execution. Its package name is `@timazed/codexkit-cloud` to support GitHub Packages. Added separate Node 22/24 CI and the `cloud-v0.1.0` release-tag convention. Swift request export and durable API-service integration remain separate work.
- Added a separate cloud release workflow with tag/package/lockfile validation, main ancestry checks, Node 22/24 verification, and GitHub Packages publishing using the built-in `GITHUB_TOKEN`. Stable releases publish to `latest`; prereleases publish to `next`.
- Added a loopback development API with fixture/live modes and Debug demo cards that exercise Swift-prepared requests through the TypeScript bridge. Added HTTP failure/cancellation/limit checks and an opt-in signed-app integration harness; ordinary Swift builds remain independent of Node.

### Fixed

- Updated the imported cloud API route example to use `CodexKitBridgeClient` and verified the included example from the packed library.
- Bound structured-recovery execution and stop immediately when host attempt authorization throws. Preserve the original error, pending attempt ID, and remaining budget for an explicit resume; host callback errors no longer trigger provider credential renewal.

### Changed

- Use typed recovery operation, attempt, and receipt events internally, preserving existing telemetry names and metadata.

## [2.0.0-alpha.37] - 2026-10-01

This prerelease removes obsolete bundled model choices while preserving current GPT-6 and available GPT-5.6 models. GPT-5.5 is removed ahead of its October 14, 2026 retirement from ChatGPT-authenticated Codex; GPT-5.4, GPT-5.4 Mini, GPT-5.3 Codex Spark, and GPT-5.2 are already retired or deprecated. See the [migration notes](docs/migration.md#legacy-model-cleanup-alpha37).

### Changed

- Remove GPT-5.5, GPT-5.4, GPT-5.4 Mini, GPT-5.3 Codex Spark, and GPT-5.2 from bundled model metadata and fallback picker choices in both demos.
- **Breaking change:** remove the static `CodexModel.gpt55`, `.gpt54`, `.gpt54Mini`, `.gpt53CodexSpark`, and `.gpt52` identifiers. Callers must select an available replacement; explicit and persisted string identifiers still decode without substitution.
- Preserve account-discovered model choices, current model capabilities, existing defaults, and saved thread configurations. No storage migration is required.

### Fixed

- Prevent bundled offline fallbacks from advertising retired or retiring models. Regression coverage verifies catalog exclusion, identifier decoding, current model capabilities, and image-detail normalization.

## [2.0.0-alpha.36] - 2026-09-30

This prerelease updates typed model support and both demo model pickers for the current Codex catalog.

### Added

- Typed GPT-6.1 Sol, GPT-6 Sol, GPT-6 Luna, and hidden Daybreak Blue/Red model identifiers with upstream reasoning, context-window, and original-image capabilities.

### Changed

- Update bundled model metadata and fallback picker choices for the current model catalog. GPT-5.6 bundled context windows are 272,000 tokens; Auto Review supports `max`. Older typed identifiers remain supported, while models omitted or hidden upstream stay out of the fallback picker.
- Both demos expose the new visible models and their reasoning efforts. The macOS demo now starts with bundled picker choices before account discovery succeeds.

### Fixed

- Recover a stalled iOS simulator first-boot migration with one bounded restart of the temporary device before app installation. Preserve both boot attempts in CI diagnostics and fail verification if the second boot stalls.

## [2.0.0-alpha.35] - 2026-09-29

This prerelease uses the authenticated Codex Images endpoints for image generation. The default client now returns PNG with automatic quality and dimensions; explicit Responses configurations retain their existing behavior. Live macOS generation and transparent JPEG editing passed in one attempt each. See the [verification results](docs/verification.md#live-macos-confirmation-29-september-2026).

### Added

- Built-in Codex Images backend for standalone generation and editing, with transparent backgrounds and up to five reference images. Uses the bundled Codex tool's fixed image model, automatic quality/dimensions, and PNG contract.
- Typed image request/generation IDs on successful results and image diagnostics on errors, including image allowance reset times when supplied by the service.
- Matching standalone Images screens in both demos, with transparency, reference import, cancellation, previews, PNG saving, actual dimensions, and diagnostic details.
- Offline request-contract, complete-response, invalid-image, byte-limit, quota, and cancellation coverage, plus shared demo state verification on both platforms.

### Changed

- The default `AgentImageGenerationClient()` uses `/images/generations` and `/images/edits`. Non-auto quality and non-PNG options fail locally on that path. Existing explicit configurations retain Responses behavior; see the [migration notes](docs/migration.md#dedicated-image-generation-alpha35).
- The dedicated transport makes one request, shares authentication with Responses, waits for the entire JSON body and validates image bytes. No automatic retries, fallback requests, or generation deadline are added.

### Fixed

- The explicitly requested macOS live image verifier now starts even when macOS restores the app without a window. Separate generate/edit checks validate decoded PNG output and background transparency; both passed against the authenticated Codex backend.

## [2.0.0-alpha.34] - 2026-09-29

This prerelease fixes standalone image generation over the authenticated Codex streaming endpoint. **Breaking change:** remove `size:` arguments and `options.size` assignments from image requests; configure quality and read actual output dimensions instead. See the [migration notes](docs/migration.md#image-generation-alpha34).

### Added

- Read-only `pixelSize` on generated images and image attachments, decoded from image bytes independently of provider metadata.
- A macOS Images workspace for generate/edit requests with account model selection, quality, output format, reference images, cancellation, previews, and saving.
- Offline coverage of production image request construction, streamed completion, missing/failed/incomplete output, cancellation, and provider error correlation.

### Changed

- Removed the image generation size property and initializer argument entirely. The Codex backend chooses output dimensions; older serialized options ignore their obsolete size field and never transmit it. Both demos display actual decoded dimensions.

### Fixed

- Share the established Codex request builder and SSE transport for standalone image generation, including instructions, streaming headers, and explicit image-tool selection.
- Retain finalized streamed images when the terminal response has an empty output array, while requiring terminal success and rejecting partial, failed, incomplete, or disconnected results.
- Preserve caller model selection, nil image-model behavior, quality, action, output format, structured provider errors, and request/response IDs. Each image call makes one attempt; the application owns cancellation and retries, with no added generation deadline.
- Preserve quality and output-format options when resolving the automatic image action.

## [2.0.0-alpha.33] - 2026-09-25

This prerelease fixes ChatGPT account metadata for new and existing sessions. Existing unknown metadata is repaired locally during restoration without logout or reinstall. Update exhaustive plan switches for the nine new distinct cases; see the [migration notes](docs/migration.md#chatgpt-account-metadata-alpha33).

### Added

- Show resolved ChatGPT plan, name, email, and account ID in both demos, with explicit unknown/missing labels and no account data in authentication lifecycle logs.

### Fixed

- Preserve each persistence caller’s own write result when a newer batch finishes before the caller resumes from an older failed batch. A successful newer write no longer reports the older failure.
- Resolve namespaced ChatGPT account/plan/profile claims consistently across OAuth, device-code, refresh, and local-session discovery. Repair and persist missing app-owned account metadata during offline restoration, preserving valid metadata and rejecting conflicting identities.
- Preserve distinct upstream Go, Pro Lite, business, enterprise, and education plan variants; retain unknown for unsupported claims. See [compatibility and Pocket POTUS integration](docs/account-metadata-compatibility.md).

## [2.0.0-alpha.32] - 2026-09-23

This prerelease adds turn-based streaming output with locally validated text, native JSON Schema, JSON Lines, and XML/XSD formats. It also adds skill-policy-aware tool rounds and hosted-search restrictions. See the [streaming output guide](docs/streaming-output.md) and [migration notes](docs/migration.md) before upgrading.

### Added

- Added turn-based `output:` APIs for streaming text, native JSON Schema, JSON Lines records, and XML with attributes and XSD validation. Format events are provisional until the completed turn and its storage transaction succeed; typed results use a versioned persistence envelope.
- Added the value-oriented XML schema DSL, bounded push/SAX decoding, configurable semantic events, typed record failures, and a streaming adapter for existing `AgentStructuredOutput` types. See [streaming output](docs/streaming-output.md).
- Added shared iOS/macOS streaming examples and signed-app checks covering fresh-model restoration, validation failures, cancellation, and macOS host Stop/disconnect behavior.
- Policy-aware admission and bounded parallel execution of host-tool rounds. Skills can constrain `maxToolRounds`, `maxToolCallsByName`, and `maximumParallelToolCalls` without disabling independent parallel tools.
- `AgentToolRound` / `AgentBackendEvent.toolRoundRequested`, structured `ToolFailure` codes, and effective tool/search policy inspection through `resolvedInstructionsPreviewDetails`.
- Backend-bounded request and skill hosted-search restrictions (`disabled`, `cached`, `indexed`, `live`) and normalized, intersected domain allowlists. Unsupported backend restrictions fail explicitly.

### Changed

- The Responses backend gathers every response's host calls into one round, including serial tools. Tools execute after the response completes. Direct backend consumers must handle `toolRoundRequested`.
- Skill sequences compose as exact prefixes: the longest compatible prefix wins; conflicting prefixes fail instead of allowing the last skill to override earlier constraints.
- Model-visible tool context is invocation ordered, including after restoration. Activity/result audit history remains chronological. Both Parallel Lookups demos now exercise a constrained skill.

### Fixed

- Revalidate JSON Lines record bounds, per-record budgets, and schema when restoring saved collections; classify XML parser budget failures as `.limit` while retaining `.invalidOutput` for malformed XML.
- Isolated XSD preflight budgets from response depth/node limits, preserved record delivery/limit error types, and retained zero-based record indexes in validation failures.
- Made streaming demo operations host-owned, with explicit operation/result states and integration into the host's busy and cancellation controls.
- Skill budget checks reserve in request order before execution, and policy-rejected calls now persist normal tool-result records with stable failure codes.
- Remote compaction does not enable hosted web search. Tool-result output retains content alongside structured failure information.
- The macOS Parallel Lookups demo registers its skill at startup so saved lookup conversations remain usable after relaunch.

## [2.0.0-alpha.31] - 2026-09-11

This prerelease adds host-controlled request preparation and lifecycle-aware structured recovery through backend wrappers. It preserves local completed-result handoff and bounded replacement attempts; it does not resume provider streams or retrieve results that were never saved locally. See the [verification report](docs/release-readiness-alpha31-2026-09-11.md) for coverage and remaining live-provider validation limits, and the [migration guide](docs/migration.md#host-app-recovery-and-request-preparation) before upgrading.

### Added

- Added injectable request preparation and fixed, ordered account-aware, and custom model selectors on `CodexResponsesBackend`. Host-defined purpose routing and per-request overrides resolve before model-dependent runtime work; recovery freezes the effective configuration and canonical body before any generation.
- Added a narrowly scoped recovery adapter that backend wrappers can delegate without replacing the SDK's authentication, endpoint, attempt-authorization, or tool-safety gates.
- Added lifecycle suspension, durable cooldowns and attempt history, explicit idempotent manual retry with linked operations, actionable status, original-contract receipt access, account/scope cleanup, and structured recovery events through `AgentLogSink`.
- Added public-API integration coverage for independent concurrent jobs, dynamic selection, disconnects, account changes, persisted budgets, and actual process crashes around idempotent host commits and acknowledgement.
- Added `AgentImageMIMEType` and typed image constructors. The attachment MIME property is now typed; use `.rawValue` when a string is needed. Existing string constructor overloads and stored MIME strings remain supported.
- Optional input-image detail preferences, persisted through attachment storage, with model-aware `original` to `high` normalization on outgoing Responses requests.

### Changed

- Cancelling an owning structured-recovery task or exhausting background execution now suspends the operation. Explicit `cancelStructuredRecovery` remains terminal. Neither path publishes a result into the cancelled execution; hosts must also guard their own lifecycle and commit transaction.
- Recovery records now use version 2. Existing alpha.30 handles, attempt counts, saved receipts, and permanent cancellation remain supported; unknown versions and incompatible contracts fail without deleting records or generating replacements.
- Receipt acknowledgement removes sensitive content but retains a small disposition marker until explicit cleanup. Recovery expiry governs new attempt authorization, not access to a saved completion. See the [migration guide](docs/migration.md#host-app-recovery-and-request-preparation).
- Replaced string-based domain choices across runtime, storage, auth, schema validation, demos, and verification helpers with enums. Search progress status and memory-store implementation are now typed; use `.rawValue` when a string is required. Existing string constructors and serialized values remain supported.
- Remote compaction now streams `/responses` with a compaction trigger, validates the encrypted checkpoint and terminal event, and retains bounded recent user context locally. Transient compaction retries share the response budget.

### Fixed

- Exhausted quota, credit balances, and spending/usage limits now surface as `quota_exceeded` instead of retrying HTTP 429 as a temporary rate limit.
- Made recovery integration test setup and teardown asynchronous so actor-isolated fixtures compile with the supported Swift toolchains and warnings treated as errors. This does not change SDK session-restoration APIs.

## [2.0.0-alpha.30] - 2026-09-10

This prerelease adds local completed-result recovery and explicitly authorized replacement attempts for tool-free structured requests. It does not resume a remote provider stream. See the [verification report](docs/release-readiness-alpha30-2026-09-10.md).

### Added

- Added opt-in recovery for ephemeral, tool-free structured requests: frozen account-bound requests, durable attempt accounting, host authorization before each generation POST including authentication reissues, and local completed-result receipts that survive relaunch. This supports explicit replacement generations, not remote stream resumption. See [structured request recovery](docs/structured-request-recovery.md).
- Added typed Responses interruption metadata including provider response ID, sequence cursor, output/tool activity, and underlying transport error domain/code.
- Added signed iOS/macOS demo comparisons for dropped connections and receipt retrieval in a second app process with zero generation requests.

### Fixed

- Ignore repeated numbered stream events and repeated function-call IDs within a turn; reject conflicting repeated tool arguments. Tool deduplication does not extend across new requests or app restarts.

### Changed

- Responses transport URL failures now surface as `AgentRuntimeError` with typed interruption and retry information. Callers that catch only `URLError` should inspect `interruption.transportErrorCode`.

## [2.0.0-alpha.29] - 2026-09-10

This prerelease restricts the built-in Codex backend to the client-managed state supported by the authenticated endpoint. Existing client-managed integrations remain compatible. Server-managed configuration is removed; see the [migration notes](docs/migration.md#client-managed-state-only-alpha29). This release does not add interrupted-response retrieval or stream resumption.

### Changed

- Restricted `CodexResponsesStateManagement` to `.clientManaged`; `.serverManaged` is removed because the authenticated Codex endpoint rejects `store: true`. Requests always send local context with `store: false`, and compaction never uses `previous_response_id`. Legacy server-only contexts fail locally with `responses_server_state_unsupported`; existing client-managed calls and saved contexts remain supported.

### Added

- Added controlled transport coverage for request replay, lost terminal events, cold reopening, cancellation, repeated events, and tool effects, plus an opt-in authenticated endpoint capability probe and investigation report.

### Fixed

- Corrected documentation that still described retries after emitted text deltas; alpha.27 and alpha.28 already prevent that automatic replay.

## [2.0.0-alpha.28] - 2026-09-10

This prerelease adds read-only reuse of a locally authenticated Codex session on macOS and a native macOS demo alongside the iOS demo. Both demos now live in `DemoApp/CodexKitDemo.xcodeproj`. Swift 6.1, iOS 17, and macOS 14 remain the minimum versions. See the [migration notes](docs/migration.md#local-codex-sessions-alpha28) before adopting external credentials.

### Added

- Added `CodexLocalSessionSource` and a native macOS credential reader for selected file, direct Keychain, and auto storage settings. Discovery discards owner refresh tokens and never signs out or modifies the owning Codex installation.
- Added explicit session ownership, source/account/user bindings, redacted authentication snapshots, injectable session storage, and optional owner-coordinated renewal with cancellation and timeout handling.
- Added authentication checks before backend requests and after tool/approval waits, with bound recovery across turns, model discovery, memory extraction, and compaction.
- Added the `CodexKitMacDemo` target with browser OAuth, device-code sign-in, local-session reuse, streaming chat, images, model selection, personas, skills, tools and approvals, typed output, memory, and File/SQLite/Realm persistence. HealthKit and iOS-specific system integrations remain in the iOS target.
- Added account-directory initializers to SQLite and Realm runtime/memory stores while retaining fixed CodexKit database filenames and rejecting existing host database files.
- Added image/persona-aware requests and observable tool concurrency and reasoning progress to `AgentRuntimeStore`.
- Added external-session regression tests, signed native credential probes, and 25 isolated macOS demo checks. CI and release verification now run the macOS demo checks and retain their reports.

### Changed

- Consolidated the demos into one project with `CodexKitIOSDemo` and `CodexKitMacDemo` targets and schemes; updated source paths, build scripts, and CI artifact paths. Existing iOS bundle, Keychain, and settings identifiers are retained.
- External sessions require explicit account/source binding for conversations and memory. Legacy external copies in the application's secure store require reconnecting to an external source; the owning Codex credential store is left intact.
- Unauthorized recovery retries only the rejected HTTP pass before that pass emits output, without repeating earlier tool effects. Plain HTTP 403 responses no longer trigger credential refresh.

### Fixed

- Reused the authenticated session during macOS workspace setup instead of rereading Keychain and resetting its lifecycle. Workspace failures preserve the login choice, expose the underlying error, and offer retry or saved-session recovery.
- Prevented account/source replacement, logout, cancellation, or late renewal results from reviving an invalid external session or crossing conversation boundaries.
- Resolved simulator data-container paths before launching the verifier, retried timed-out lookups within a three-minute deadline, and retained lookup diagnostics without retrying failed application checks.

## [2.0.0-alpha.27] - 2026-09-09

This prerelease adds account names, host-managed sessions, and execution handles, fixes cancellation and persistence races, and reduces image-compaction and history-paging overhead. Swift 6.1 or newer is required; Xcode projects require Xcode 16.3 or newer. Deployment targets remain iOS 17 and macOS 14. See the [migration notes](docs/migration.md) for configuration inspection, structured-output validation, and execution-limit changes.

### Added

- Added optional `ChatGPTAccount.name` from the sign-in ID token for browser OAuth and device-code sign-in/refresh, plus `displayName` with an email fallback. Existing saved sessions and initializer calls, including initializer function references, remain compatible; the demo now displays the account name when available.
- Added a repeatable concurrency workload across file, SQLite, and Realm stores, combining six overlapping operations, cancellation, compaction, slow consumers, shared image blobs, and database/runtime reopening with independent transcript checks.
- Added release compilation, warnings-as-errors, and optimized performance/SDK/storage regression checks to CI; CI also verifies macOS 14 and iOS 17.0.1, while current-host CI and release verification run 40 concurrency rounds per adapter and retain the optimized test log.
- Added signed simulator execution to CI and release verification, with per-adapter results, database reopen checks, fresh-report validation, retained diagnostic artifacts, and a production source-size guard.
- Added opt-in image/compaction/reopen checks across SQLite/Realm and both provider-state modes, plus realistic image/history/cancellation benchmarks.
- Added a reproducible core/UI public API comparison and compatibility tests for prior-release initializer call shapes.
- Added injectable `AgentSessionProviding` and optional `AgentSessionManaging`, with a provider-based runtime configuration that requires no Keychain or interactive auth setup.
- Added `AgentExecution` handles through `runtime.start`, including independent readiness, cancellation, steering, and ephemeral execution ownership.
- Added async observation through `publisher.values`, with explicit latest-snapshot or bounded notification policies and subscription cleanup on cancellation/release.
- Added typed HTTP and retry details to `AgentRuntimeError`, preserving status, provider codes, request IDs, server retry delays, and replay safety.
- Added opt-in live/pipeline test harnesses and a debug demo verifier for device/simulator checks.

### Fixed

- Encoded history cursors with deterministic JSON key ordering so equivalent pages have stable cursor values; previously issued cursors remain readable.
- Simplified model-catalog decoding so the SDK builds with Swift 6.1 without exceeding the compiler's type-checking limit.
- Kept Realm writes on their owning actors while separating synchronous transaction helpers from actor state for Swift 6.1 compatibility; history-query fallbacks also remain on the owning actor.
- Made contended storage-lock waits cancellable without blocking executor workers, closed cancelled leases, preserved queue ordering after cancelled waiters, and protected database/attachment commits already underway.
- Kept shared SQLite/Realm preparation alive for other callers and drained accepted runtime writes/interruption records after startup waiters cancel.
- Coordinated manual compaction, persistent turns, and thread activation so stale compaction cannot replace newer context; deactivation waits for active work and restoration reports busy while context operations are running.
- Expanded persisted image references before compact requests and retained image attachments from compact responses as disk blobs, including after SQLite/Realm reopening.
- Applied unauthorized-session recovery and typed HTTP failures to remote compaction, with same-account enforcement and no local fallback after failed authentication recovery.
- Bounded compact response ingestion, applied the configured timeout, cancelled rejected downloads, and skipped payload formatting when debug logging is disabled.
- Rejected already-cancelled starts before storing or launching work; cancellation during preparation records interruption and releases the thread.
- Validated one-shot structured schemas and decoded Swift output before committing assistant replies or marking turns successful; returned the validated value without decoding twice.
- Rejected unknown top-level skill fields, including misspelled execution-policy keys.
- Rejected malformed JSON skill definitions and invalid execution policies instead of silently dropping restrictions; an empty tool allowlist now disallows every tool.
- Preserved all tool-result text blocks in provider requests, fallback replies, and compaction context while keeping first-block previews.
- Rejected failed HTTP image downloads and invalid image payloads; accepted downloads use the detected image type and retain their original bytes.
- Bounded persona/skill files and downloads before decoding with a configurable 1 MiB default and explicit `definition_too_large` errors.
- Ensured cancellation and deadlines interrupt an accepted custom backend even when the caller has not started consuming the initial runtime events; centralized backend cleanup in execution ownership.
- Rejected unsolicited, duplicate, mismatched, and late Responses tool results; custom executor identity mismatches now become failures of the original call before persistence. Completion and cancellation release pending results.
- Prevented late refresh/sign-in results from restoring signed-out sessions or overwriting supplied sessions; concurrent refreshes share one request.
- Recovered initial Responses HTTP authentication and context-limit failures before consuming the turn, without replaying later tool effects.
- Kept the selected conversation isolated from other in-flight replies and prevented duplicate user messages in `AgentRuntimeStore`.
- Preserved configured message working-set limits for newly created SQLite threads, including creation without an initial restore.
- Kept existing per-thread subscriptions connected across deactivation and reactivation while releasing inactive, unobserved subjects.
- Required backend completion for both plain and structured turns; premature EOF now fails with `turn_summary_missing` and updates stored status.
- Validated streamed structured commits against their declared schema before decoding, persisting, or publishing them.
- Captured tool definitions and executors together per turn so tool replacement during approval cannot change the approved execution.
- Bounded retained live history for SQLite/Realm threads while preserving durable tool-result deduplication, including across runtime reloads and with a zero-record cache.
- Prevented unauthorized recovery from replaying an existing request under a replacement account, bounded standalone image-generation response ingestion, and normalized non-finite retry delays.

### Changed

- Declared the Swift 6.1 compiler requirement already imposed by GRDB 7.10; deployment targets remain iOS 17 and macOS 14.
- Batched compact-response byte accumulation and validated retained image references without allocating expanded base64 payloads.
- Read consecutive Realm history windows by primary key, with filtered-query fallback for excluded or missing rows, and avoided counting entire result sets for paging existence checks.
- Stopped automatic retry after text, progress, or structured output has been emitted; consumers no longer accumulate replayed output after a disconnect.
- Added an optional `AgentTurnStream.waitUntilReady` startup boundary for asynchronous custom backends.
- Consolidated plain and structured turn preparation, completion, cancellation, and failure handling.
- Removed global state normalization from incremental persistence and avoided response-payload sanitization when its log level is disabled.
- Replaced repeated structured-buffer decoding with incremental boundary detection and a 4 MiB framed-payload limit. Unsupported raw-schema assertions now fail explicitly for streamed structured output; see [messaging](docs/messaging.md#streaming-validation-and-backend-completion).
- Added lossless producer backpressure through the HTTP, backend, and runtime event queues, configurable with `maximumBufferedEvents` (default 64). Terminal lifecycle events retain reserved capacity.
- Added runtime `AgentTurnLimits` (128 tool calls and 300 seconds by default), backend model-pass/response-byte budgets (32 passes and 256 MiB), and typed execution-limit errors. Long approval workflows may need a larger duration or `nil`; see [messaging](docs/messaging.md#event-buffering-and-execution-limits).
- Bounded accumulated provider output items and pending steering input; added indexed `HistoryItemsQuery.relationship` filters across stores.
- Responses retries now honor `Retry-After`; recovery prefers typed HTTP metadata. Configuration's auth/secure-store inspection properties are optional for host-managed providers; existing initializer calls remain valid. See [SDK integration](docs/sdk-integration.md).

## [2.0.0-alpha.26] - 2026-09-05

### Added

- Added `CodexModel.gpt6Astra` with bundled reasoning, modality, and default context-window metadata.
- Added opt-in parallel tool execution with bounded concurrency, serial/approval barriers, and ordered provider results.
- Added message-phase metadata, reasoning-summary and web-search progress events, and account-scoped usage-limit snapshots.
- Added model discovery with account-scoped in-memory caching, ETag revalidation, and bundled fallback metadata.
- Added active-turn steering, explicit interruption, interrupted history/status, and SwiftUI store helpers.
- Added demo model refresh and account usage, live progress and message-phase displays, chat steering/stop controls, and parallel sample lookups, with a documented walkthrough.

### Fixed

- Responses streams ending before `response.completed` now fail and follow the existing safe-retry policy.
- Cancellation releases pending tool-result continuations and approval-inbox requests.

### Changed

- GitHub releases now include the matching changelog entry alongside generated release notes.
- Shortened the README to installation, a streaming quickstart, and guide navigation; moved detailed examples into topic guides with a documentation index.
- Persistent turns on one thread are serialized; concurrent sends fail with `thread_busy`.
- Cancelled turns now record `interrupted` rather than `failed`; exhaustive event/status switches need the new cases.

## [2.0.0-alpha.25] - 2026-08-30

### Added

- Added first-class memory attribution to `AgentTurnResult`, including the exact applied snapshot, explicit omission reasons, top-level request correlation, and authoritative nonpersistent attribution for ephemeral `sendWithSummary` calls without a second memory query.

## [2.0.0-alpha.24] - 2026-08-29

### Added

- Added the optional `CodexKitRealm` product with `RealmRuntimeStateStore` and `RealmMemoryStore`.
- Added protocol-based runtime and memory store migration utilities for copying existing data between adapters.
- Added `MemoryTextMatchPolicy` with any-token, minimum-token, and all-token eligibility, plus exact token coverage and query-execution details in match explanations.
- Added an optional background-activity provider and an iOS implementation that gives active turns the system's finite background completion window.
- Added configurable memory instruction placement with `.beforePersonas`, `.beforeSkills`, and backward-compatible `.afterSkills` anchors.
- Added durable memory-attribution snapshots to completed-turn and context-compaction history, non-blocking observer notifications, host request correlation, completed-turn result APIs, detailed instruction previews, and conservative renderer attribution.

### Changed

- Context compaction now resolves active semantic skill instructions without turn-only execution-policy wording, records memory only when an instruction-aware backend applied it, skips empty pre-turn history, and never compacts the pending request before sending it.
- Moved `SQLiteRuntimeStateStore` and `SQLiteMemoryStore` into the optional `CodexKitSQLite` product so the core `CodexKit` product no longer depends on GRDB.
- Updated the demo and package documentation to select concrete persistence adapters only in the runtime composition layer; the demo now links both adapters and can switch its runtime and memory stores between SQLite and Realm.
- Made Realm and SQLite store locations CodexKit-managed and removed host-provided database URLs from their public APIs, preventing application-owned databases from being opened or migrated with CodexKit schemas by mistake. Existing SQLite databases at arbitrary alpha-era locations are not discovered automatically.
- Updated the demo's lazy-store restart path to query persisted thread metadata, keep stored threads visible while signed out, and resume a selected thread on demand.
- Pushed SQLite memory filtering, list ordering and limits, diagnostics aggregation, and expiry pruning into indexed database queries so irrelevant records are not decoded in memory.
- Pushed Realm runtime history and typed metadata queries, plus Realm memory structural filtering, ordering, and expiry pruning, into indexed Realm operations before result materialization; Realm memory diagnostics now use one transactionally maintained snapshot per namespace.
- Changed Realm history writes to append and redact only the affected records instead of decoding and rewriting an entire thread, and bounded generic SQLite history paging and latest-structured-output queries at the database layer.
- Added SQLite runtime query indexes for thread status and ordering, pending states, snapshots, turn-scoped history, and context generation.
- Made generic history queries honor ascending and descending order consistently across stores, including timestamp ties and sort-bound cursors.
- Replaced encoded memory payloads and duplicated query projections with structured adapter schemas: SQLite stores ordered evidence, tags, and related IDs in normalized tables, while Realm stores queryable collections as indexed linked entities and the remaining rule fields as native properties.
- Split Realm memory construction, queries, diagnostics, models, and schema migration into focused components under the repository's 600-line source-file limit; `RealmMemoryStore.builder()` owns the dedicated Realm configuration and connects the standalone migration component.
- Replaced adapter-specific weighted ranking with explicit portable `importanceThenRecency` and `recencyThenImportance` profiles. Text and structural criteria are predicates and no longer change result order through adapter-specific relevance scores.
- Added SQLite composite order indexes and normalized search-token predicates that preserve native index ordering without temporary sorts, plus a Realm-native multi-column sort with a bounded result prefix, keeping candidate scanning and ranking out of Swift.
- Added explicit memory match explanations so persistent stores' database-native execution is not misrepresented as a weighted relevance score.
- Replaced the ambiguous ranking-method explanation with independent ranking-profile and execution-method fields, and made runtime memory selection use ranking cursors plus the exact remaining prompt budget so persistent stores skip oversized rows inside the database.
- Made SQLite and Realm memory-store preparation asynchronous, lazy, and single-flight so construction does not perform schema migration or Realm opening synchronously.
- Split the Realm runtime, SQLite runtime, and Responses turn runner into focused source files so every production Swift source remains within the 600-line repository limit.
- Changed SQLite and Realm archive, delete, compaction, and expiry paths to use set-based database mutations, and included the memory prompt header in the configured character budget.
- Made generic history pages explicitly forward- or backward-directed and changed runtime and memory adapter migrations to stream, verify, and roll back bounded batches instead of materializing whole stores.
- Made the active working set and durable thread catalog explicit through `activeThreads()` and `persistedThreads(_:)`, so lazy restoration cannot be mistaken for data loss.
- Moved aggregate memory-budget packing into the memory-store query contract. SQLite now selects a deterministic ranked prefix in one window query, while Realm evaluates one indexed native result stream. Neither adapter searches lower-ranked rows in application memory for a smaller replacement.

### Fixed

- Preflight memory attribution before backend execution with conservative identifier headroom, validate queries and query-conformant custom-store results before rendering, enforce renderer and renderer-metadata budgets, propagate cancellation through memory retrieval, completion, compaction, and attribution-history paging, freeze the turn's original model settings in completed attribution, validate every backend event against the active turn, make accepted completion terminal, return durable attribution newest-first, bound attribution-history scans and aggregate payloads, clear compaction summary previews during redaction, preserve store-validation details in diagnostics, and require a matching completion summary for persisted memory applications.
- Bounded SQLite memory ranking to an index-ordered `limit + 1` candidate window before aggregate packing, made runtime persistence failure recovery generation-safe across concurrent callers, and preserved unrelated thread groups after a batch failure.
- Kept Realm-repaired attachments when a later promotion fails, made missing or duplicate Realm dedupe ownership fail closed, and bounded tool-image, base64-image, SSE-event, and HTTP-error-body ingestion before materialization.
- Made attachment paths traversal-safe, content-addressed, and adapter-specific so SQLite and Realm files with the same basename cannot share or overwrite sidecars.
- Added durable SQLite and Realm attachment cleanup queues, post-commit reconciliation, legacy-sidecar migration, and generation-based file-store snapshots so interrupted writes and cleanup retry safely.
- Made legacy file imports retry after failed attempts, scoped SQLite structured-output identities to their thread, and made Realm memory composite and dedupe identities collision-safe and transactionally unique.
- Avoided loading attachment bodies while rebuilding summaries after redaction and removed Realm's per-thread latest-structured-output query loop.
- Replaced startup-wide attachment payload decoding with normalized SQLite and Realm attachment-reference indexes, and bounded post-redaction summary rebuilding to indexed latest-record projections.
- Added transactional SQLite and Realm migrations into their normalized memory schemas, rejected invalid memory records, non-finite query thresholds, and negative budgets, and made history-page overfetch arithmetic safe at `Int.max`.
- Aligned exact Unicode token matching across all memory adapters and replaced redundant SQLite and Realm bulk-write lookups with set-based constraint checks so large batches remain transactional without per-record database queries.
- Coalesced Realm diagnostics deltas across bulk mutations and migrated legacy aggregate rows into structured per-namespace snapshots, keeping diagnostics reads to one primary-key lookup without adding a second write pipeline.
- Moved Realm memory mutations onto actor-isolated Realm instances and Realm's native asynchronous write serialization, keeping collision checks and managed-object lookup inside the transaction across concurrent store instances.
- Replaced Realm memory dedupe string references with native linked claim objects and report dangling or mismatched ownership as integrity errors instead of silently repairing it during mutation.
- Preserved the demo's saved-thread catalog across logout and app relaunch, separated custom SQLite and Realm files, and surfaced persistence initialization errors instead of crashing.
- Made runtime-store preparation single-flight, moved Realm runtime access to one actor-isolated asynchronously opened Realm with native asynchronous writes, and serialized database-plus-attachment mutations across store instances.
- Made SQLite expiry pruning one atomic delete, added bounded busy handling for concurrent store instances, and made memory migration prevalidate every requested namespace before copying keyset pages.
- Replaced record-scanning SQLite diagnostics with trigger-maintained keyed snapshots and added composite ranking indexes for queries that include archived memories.
- Pushed minimum-token matching and exact selected-record token counts into SQLite and Realm queries, keeping eligibility work in the database while materializing only the bounded result set.
- Canonicalized signed-zero importance ordering in both persistent stores and made zero-character query behavior consistent.
- Externalized image bytes from durable cached context, tool results, tool-interaction history, and provider state; SQLite and Realm transactions now persist only staged attachment references and remove promoted files after failed commits.
- Added an advisory per-store process lock around database-plus-sidecar mutations, recovered abandoned attachment staging on startup, and made generation-based file-store updates atomic across store instances.
- Made failed Realm opening single-flight retries generation-safe.
- Made file manifests fail closed on malformed or future versions, validated generation paths, and migrated released inline context images without risking an empty legacy-state rewrite.
- Avoided restaging unchanged content-addressed images, added durable promotion journals for process-crash recovery, and reduced normal startup cleanup to indexed interrupted/queued keys after one compatibility reconciliation.
- Rejected memory compactions that list their replacement as a source, preserved retained history sequences during adapter migration, and removed empty Realm diagnostics snapshots after predictable one-pass removal aggregation.
- Added stable keyset cursors for thread metadata, ranked memory queries, and memory lists; migrations now preserve tied timestamps without offset scans.
- Rejected same-store migrations and unsafe non-empty overwrites, coordinated built-in persistent runtime and memory migrations exclusively across instances and processes, limited rollback to migration-owned IDs, and surfaced rollback failures.
- Unified incremental and snapshot history validation across in-memory, file, SQLite, and Realm stores, including retained-history gaps and item ownership checks.
- Made current file-store generations fail closed on missing or legacy-shaped history files, avoided decoding unrelated contexts during targeted reads, and added content-digest verification plus repair for externalized image attachments.
- Propagated cancellation through runtime, backend, and SSE producer tasks so an expired iOS background allowance records a failed turn instead of leaving stale streaming state.
- Bounded memory query tokens, result limits, and combined structural filters to prevent pathological database statements and in-memory query work.
- Bounded runtime query defaults, aggregate query materialization, filter sets, write batches, redaction matches, message and context text, embedded JSON depth and node counts, tool-result content, and attachment batches; oversized operations now fail before mutation or unbounded decode across every bundled store.
- Validated decoded runtime and memory payloads against their indexed SQLite and Realm projections, bounded normalized child collections, and added a batched Realm projection backfill so malformed, oversized, stale, or mismatched persisted rows fail closed instead of being materialized as trusted state.
- Reworked whole-thread attachment deletion, snapshot replacement, promotion recovery, and orphan reconciliation to use database-native selection plus bounded storage-key batches rather than thread-sized in-memory sets.
- Made diagnostics and bulk-memory cardinality explicit and bounded, retained constant-time snapshot reads, and added adversarial coverage for oversized contexts, aggregate payloads, corrupt normalized collections, structured payloads, duplicate redaction matches, large attachment sets, and migration/recovery batch boundaries.
- Persisted each thread's next history sequence as an atomically advanced database field, replacing activation and append-time aggregate scans in both adapters.
- Added indexed history relationship keys and relationship-complete activation windows so message/output and tool-call/result records cannot be split at a hydration boundary.
- Collapsed unreleased schema iterations to release boundaries: Realm runtime and memory stores remain schema v1, SQLite runtime advances from released v2 to v3, and SQLite memory advances from released v1 to v2.
- Added an exact-tag release gate so manually dispatched releases cannot publish an untagged or mismatched revision.

## [2.0.0-alpha.23] - 2026-08-24

### Added

- Added lazy, primary-key thread activation for SQLite runtimes with configurable message, token, and history-record bounds.
- Added `deactivateThread(id:)` so hosts can release hydrated working sets without deleting durable history, summaries, compaction state, or semantic memory.
- Added durable completed-tool interaction context that preserves invocation IDs, arguments, and results for exact Responses replay.

### Changed

- SQLite runtime startup now prepares metadata without decoding persisted threads or history, and thread resumption hydrates only the requested bounded context.
- Runtime persistence now detaches immutable per-thread batches, serializes store writes through an isolated coordinator, and publishes observations from committed snapshots only.
- SQLite history appends now validate and allocate against the persisted per-thread maximum sequence inside the database transaction.

### Fixed

- Fixed cold SQLite thread resumption failing with duplicate history sequence numbers after a process relaunch.
- Prevented failed persistence appends from poisoning later writes for unrelated threads.
- Retried same-thread resume sequence contention across concurrent runtimes while preserving monotonic history ordering.
- Preserved closed conversation turns, tool call/result pairs, structured output, and compaction boundaries during legacy history hydration.

## [2.0.0-alpha.22] - 2026-08-21

### Added

- Added explicit client-managed and server-managed Responses state modes through `CodexResponsesStateManagement`.
- Added opaque provider context persistence so backend-specific response state survives runtime reloads and remote compaction.

### Changed

- Client-managed Responses turns now request, preserve, and replay encrypted reasoning items in their original output order.
- Server-managed Responses turns now send `store: true` and chain stored responses with `previous_response_id` without replaying prior history.

### Fixed

- Prevented encrypted reasoning content from appearing as visible messages or being converted into compaction summaries.
- Redacted `encrypted_content` values from request, response, stream, compaction, and HTTP error logs.
- Discarded incomplete response items before retrying an interrupted stream.

## [2.0.0-alpha.21] - 2026-07-14

### Added

- Added `none`, `minimal`, `max`, `ultra`, and forward-compatible custom reasoning efforts, with Ultra mapped to the backend-compatible `max` inference value.
- Added the open-ended `CodexModel` identifier and `CodexModelInfo` catalog for GPT-5.6 Sol, Terra, Luna, GPT-5.5, GPT-5.4, GPT-5.4 Mini, GPT-5.3 Codex Spark, GPT-5.2, and Codex Auto Review.
- Added every user-facing catalog model to the demo with model-specific effort choices.

### Changed

- Updated the built-in backend and demo defaults to `gpt-5.6-sol` at low reasoning effort.
- Preserved string-based model configuration while adding typed backend and thread configuration conveniences.

### Fixed

- Reported model-specific context windows from each thread's configured model, including 372,000 tokens for GPT-5.6, 128,000 for GPT-5.3 Codex Spark, and 272,000 for the earlier catalog models.

## [2.0.0-alpha.20] - 2026-07-14

### Added

- Added `AgentRuntime.useSession(_:)` for loading and persisting a supplied ChatGPT session without interactive sign-in.
- Added the sendable `AgentTurnStream` and `AgentRuntimeObservationPublisher` value types for backend turn delivery and runtime observation.

### Changed

- Made `ChatGPTAuthProvider` and `KeychainSessionSecureStore` the concrete runtime authentication and session-storage configuration types.
- Made backend defaults and context-window metadata asynchronously readable so actor-backed custom backends no longer need nonisolated witnesses.
- Made runtime observation access actor-isolated and made `MemoryWriter.resolve(_:)` actor-isolated.

### Fixed

- Prevented stale demo observation-binding tasks from updating the active thread after a runtime or thread switch.

## [2.0.0-alpha.19] - 2026-05-31

### Added

- Added `AgentImageGenerationClient` and supporting models for authenticated image generation and editing with prompt and image inputs.

## [2.0.0-alpha.18] - 2026-05-26

### Fixed

- Retried dropped Responses streams after assistant text deltas when no assistant message or tool side effect has been committed yet.
- Added retry decision metadata to no-retry backend logs so blocked retries explain whether they hit max attempts, non-replayable output, or a non-retryable error.

## [2.0.0-alpha.17] - 2026-05-25

### Fixed

- Retried wrapped URL transport failures, including nested `NSURLErrorDomain` and `URLError` network connection loss errors, according to the configured retry policy.

## [2.0.0-alpha.16] - 2026-05-23

### Fixed

- Fixed generated image turns by keeping assistant image attachments out of replayed Responses request content.

### Changed

- Split the runtime agent model definitions into focused source files.
- Made SwiftPM target paths explicit and documented that the checked-in demo app is not part of published package products.

## [2.0.0-alpha.15] - 2026-05-22

### Changed

- Updated the demo app's default Codex model to `gpt-5.5`.
- Added hosted Responses image generation support, generated-image metadata, flat-file attachment persistence, and demo rendering.

## [2.0.0-alpha.14] - 2026-05-13

### Changed

- Removed prompt-only section labels from compiled persona and skill instructions to avoid sending debug metadata to the backend.
- Shortened request-visible context, options, and streamed structured-output helper prompts to reduce input token overhead.
- Coalesced redundant pending runtime store writes before persistence while preserving append/delete semantics.
- Added `.verbose` SDK logging for wire-level streaming payloads, keeping `.debug` focused on readable request/response and lifecycle diagnostics.
- Replaced the demo app's developer logging toggle with an `Off` / `Debug` / `Verbose` log-level picker.

## [2.0.0-alpha.13] - 2026-05-04

### Changed

- Changed persona precedence so thread personas replace runtime/backend personality and request-level persona overrides replace inherited thread/runtime behavior for that turn instead of appending to it.
- Replaced request skill overrides with `AgentSkillSelection` so turns can explicitly use thread skills, replace them, or append request-local skills.

## [2.0.0-alpha.12] - 2026-04-29

### Fixed

- Fixed a GitHub Actions loopback OAuth test race when an available localhost port is reused before the listener starts.

## [2.0.0-alpha.11] - 2026-04-29

### Fixed

- Hardened ephemeral request tests for GitHub Actions runner differences.

## [2.0.0-alpha.10] - 2026-04-29

### Added

- Added `RequestExecutionMode.ephemeral` for fast transient turns that skip prior thread history replay, context compaction, transcript/history persistence, pending state writes, and memory capture.
- Added demo app support for testing ephemeral turns from the Behavior Lab.

## [2.0.0-alpha.9] - 2026-04-29

### Added

- Added `AgentThreadConfiguration` so threads can carry their own model and reasoning effort.
- Added runtime APIs for updating thread configuration after thread creation.

### Changed

- Routed Codex responses requests and context compaction through thread-level model and reasoning configuration, with backend defaults as fallback.
- Updated the demo app and docs to create threads with model configuration and adjust reasoning per active thread.
- Restored the demo app's Xcode workspace metadata so local `CodexKit` and `CodexKitUI` package products resolve consistently.

## [2.0.0-alpha.5] - 2026-04-13

### Added

- Added typed, structured request APIs through `AgentMessageRequest<Input>` and structured section support for machine-context turns.
- Added support for running runtime turns with mixed freeform text and structured input/section payloads in streaming and one-shot message paths.

### Changed

- Renamed `GRDBRuntimeStateStore` to `SQLiteRuntimeStateStore` and aligned documentation/examples with the new naming.
- Improved runtime logging ergonomics to make request execution and turn lifecycle diagnostics easier to interpret.

## [2.0.0-alpha.1] - 2026-03-22

### Added

- Schema-driven structured output support through `AgentStructuredOutput`, `AgentStructuredOutputFormat`, and the Swift-friendly `JSONSchema` DSL.
- Imported/share-friendly message construction through `AgentImportedContent`.
- Dedicated structured output demo tab plus App Intents / Shortcuts examples in the demo app.
- Thread detail navigation in the demo app so conversation views are separated from the main dashboard.

### Changed

- Simplified the runtime messaging API so plain text uses `sendMessage`, typed replies use `sendMessage(..., expecting:)`, and streaming uses `streamMessage`.
- Updated the demo app to better separate assistant controls, structured output demos, and thread views.
- Expanded README coverage for structured output, imported content, and App Intents integration.

## [1.1.0] - 2026-03-21

### Added

- Runtime skill support with thread-pinned skills, per-turn skill overrides, and execution-policy enforcement for allowed tools, required tools, tool sequence, and max tool calls.
- Dynamic persona and skill loading from local files and remote URLs through `AgentDefinitionSource`.
- Resolved-instructions preview support so host apps can inspect the final compiled instructions for a turn.
- Transient request retry/backoff policy support in the Codex responses backend.
- Configurable reasoning effort (`low`, `medium`, `high`, `xhigh`) for `gpt-5.4` style thinking control.
- Demo app UI for switching thinking level on future requests.

### Changed

- Added CLI-style unauthorized-session recovery so runtime operations can refresh and retry once after auth expiry or invalidation.
- Improved the demo app’s skill and Health Coach flows to better show persona, skill, and tool orchestration together.
- Expanded README coverage for retries, skills, dynamic definition sources, and reasoning effort configuration.

## [1.0.0] - 2026-03-20

### Added

- Stable `CodexKit` + `CodexKitUI` runtime surface for iOS agent integration.
- ChatGPT auth with `.deviceCode` and `.oauth` (localhost loopback callback flow).
- Threaded runtime state restore, streaming output handling, and approval-gated tool execution.
- Layered persona model (base instructions, thread persona stack, per-turn override).
- Text + image user input support and assistant image attachment hydration.
- Demo iOS app with:
  - dual auth flows
  - tool registration and logging
  - persona demos
  - Health Coach tab with HealthKit integration and proactive AI-generated coaching feedback
  - local reminder scheduling

### Changed

- Refactored demo app into smaller Swift files for clearer ownership and readability.
- Updated README docs with production setup guidance and end-to-end examples.

[Unreleased]: https://github.com/timazed/CodexKit/compare/v2.8.0...HEAD
[2.8.0]: https://github.com/timazed/CodexKit/compare/v2.7.0...v2.8.0
[2.7.0]: https://github.com/timazed/CodexKit/compare/v2.6.0...v2.7.0
[2.6.0]: https://github.com/timazed/CodexKit/compare/v2.5.0...v2.6.0
[2.5.0]: https://github.com/timazed/CodexKit/compare/v2.4.0...v2.5.0
[2.4.0]: https://github.com/timazed/CodexKit/compare/v2.3.0...v2.4.0
[2.0.0]: https://github.com/timazed/CodexKit/compare/v1.1.0...v2.0.0
[2.0.0-alpha.42]: https://github.com/timazed/CodexKit/compare/v2.0.0-alpha.41...v2.0.0-alpha.42
[2.0.0-alpha.37]: https://github.com/timazed/CodexKit/compare/v2.0.0-alpha.36...v2.0.0-alpha.37
[2.0.0-alpha.36]: https://github.com/timazed/CodexKit/compare/v2.0.0-alpha.35...v2.0.0-alpha.36
[2.0.0-alpha.35]: https://github.com/timazed/CodexKit/compare/v2.0.0-alpha.34...v2.0.0-alpha.35
[2.0.0-alpha.34]: https://github.com/timazed/CodexKit/compare/v2.0.0-alpha.33...v2.0.0-alpha.34
[2.0.0-alpha.33]: https://github.com/timazed/CodexKit/compare/v2.0.0-alpha.32...v2.0.0-alpha.33
[2.0.0-alpha.32]: https://github.com/timazed/CodexKit/compare/v2.0.0-alpha.31...v2.0.0-alpha.32
[2.0.0-alpha.31]: https://github.com/timazed/CodexKit/compare/v2.0.0-alpha.30...v2.0.0-alpha.31
[2.0.0-alpha.30]: https://github.com/timazed/CodexKit/compare/v2.0.0-alpha.29...v2.0.0-alpha.30
[2.0.0-alpha.29]: https://github.com/timazed/CodexKit/compare/v2.0.0-alpha.28...v2.0.0-alpha.29
[2.0.0-alpha.28]: https://github.com/timazed/CodexKit/compare/v2.0.0-alpha.27...v2.0.0-alpha.28
[2.0.0-alpha.27]: https://github.com/timazed/CodexKit/compare/v2.0.0-alpha.26...v2.0.0-alpha.27
[2.0.0-alpha.26]: https://github.com/timazed/CodexKit/compare/v2.0.0-alpha.25...v2.0.0-alpha.26
[2.0.0-alpha.25]: https://github.com/timazed/CodexKit/compare/v2.0.0-alpha.24...v2.0.0-alpha.25
[2.0.0-alpha.24]: https://github.com/timazed/CodexKit/compare/v2.0.0-alpha.23...v2.0.0-alpha.24
[2.0.0-alpha.23]: https://github.com/timazed/CodexKit/compare/v2.0.0-alpha.22...v2.0.0-alpha.23
[2.0.0-alpha.22]: https://github.com/timazed/CodexKit/compare/v2.0.0-alpha.21...v2.0.0-alpha.22
[2.0.0-alpha.21]: https://github.com/timazed/CodexKit/compare/v2.0.0-alpha.20...v2.0.0-alpha.21
[2.0.0-alpha.20]: https://github.com/timazed/CodexKit/compare/v2.0.0-alpha.19...v2.0.0-alpha.20
[2.0.0-alpha.19]: https://github.com/timazed/CodexKit/compare/v2.0.0-alpha.18...v2.0.0-alpha.19
[2.0.0-alpha.18]: https://github.com/timazed/CodexKit/compare/v2.0.0-alpha.17...v2.0.0-alpha.18
[2.0.0-alpha.17]: https://github.com/timazed/CodexKit/compare/v2.0.0-alpha.16...v2.0.0-alpha.17
[2.0.0-alpha.16]: https://github.com/timazed/CodexKit/compare/v2.0.0-alpha.15...v2.0.0-alpha.16
[2.0.0-alpha.15]: https://github.com/timazed/CodexKit/compare/v2.0.0-alpha.14...v2.0.0-alpha.15
[2.0.0-alpha.14]: https://github.com/timazed/CodexKit/compare/v2.0.0-alpha.13...v2.0.0-alpha.14
[2.0.0-alpha.13]: https://github.com/timazed/CodexKit/compare/v2.0.0-alpha.12...v2.0.0-alpha.13
[2.0.0-alpha.12]: https://github.com/timazed/CodexKit/compare/v2.0.0-alpha.11...v2.0.0-alpha.12
[2.0.0-alpha.11]: https://github.com/timazed/CodexKit/compare/v2.0.0-alpha.10...v2.0.0-alpha.11
[2.0.0-alpha.10]: https://github.com/timazed/CodexKit/compare/v2.0.0-alpha.9...v2.0.0-alpha.10
[2.0.0-alpha.9]: https://github.com/timazed/CodexKit/compare/v2.0.0-alpha.8...v2.0.0-alpha.9
[2.0.0-alpha.5]: https://github.com/timazed/CodexKit/compare/v2.0.0-alpha.4...v2.0.0-alpha.5
[2.0.0-alpha.1]: https://github.com/timazed/CodexKit/compare/v1.1.0...v2.0.0-alpha.1
[1.1.0]: https://github.com/timazed/CodexKit/releases/tag/v1.1.0
[1.0.0]: https://github.com/timazed/CodexKit/releases/tag/v1.0.0
