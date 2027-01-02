# Migration and releases

[Documentation index](index.md) · [CodexKit](../README.md)

Use these notes when upgrading from 1.x or earlier 2.0 alpha snapshots. Release history remains in the changelog.

## Stable 2.8.0

Select Swift package version `2.8.0`. [Per-request limits](messaging.md#per-request-limits) are optional. Existing stored requests and interruption records decode without migration. Older errors and failures outside an active Responses attempt may have no `interruption.stream`. Text deltas with item IDs now set `hasOutput` even before a progress event.

## Stable 2.7.0

Select Swift package version `2.7.0`. Reasoning summaries remain disabled by default. Existing callers that set `enableReasoningSummaries: true` retain legacy incremental delivery. Handle `.reasoningSummarySectionBreak(itemID:summaryIndex:)` in exhaustive `AgentProgress` switches. The first section can have index zero. See [reasoning summary sections](upstream-runtime-features.md#reasoning-summary-sections).

Concurrent summaries and [encrypted output token replay](backend-configuration.md#encrypted-output-token-replay-experimental) each require a separate opt-in. Both depend on provider support. No manual storage migration is required.

## Stable 2.6.0

Select Swift package version `2.6.0`. Existing requests keep their text-first ordering. Use `Request(parts:)` to interleave text and images. [Messaging](messaging.md) covers ordered inputs and optional local repair for structured responses. Set `estimateOriginalImageTokens` to `true` to use image dimensions when estimating original-detail input costs.

No manual migration is needed. Identical images of the same type within a thread share a disk file on new writes. Older files remain readable. When moving or backing up SQLite or Realm, include the adjacent `<database filename>.codexkit-state` directory. See [persistence](persistence.md).

If model discovery returns 401 or 403, the runtime clears the affected account’s cached catalog. When a provider requires a stronger sign-in session, prompt the user to sign in again before retrying.

## Stable 2.5.0

Select Swift package version `2.5.0`. This release adds GPT-6.3 Astra, structured compaction parity, bounded image backend metadata, improved provider errors/retry guidance, and normalized request IDs.

Update exhaustive switches for `ReasoningEffort.persistent`, `CodexModelInputModality.audio`, and `AgentRuntimeErrorCode.gatewaySpendLimitExceeded`. Persistent settings encode as `disabled` for inference; they do not enable upstream's persistent agent scheduler or pause/resume. Audio remains model catalog metadata, not a new input API. See [GPT-6.3 support](gpt-63-astra.md).

Remote compaction carries the active native response schema for modern models. Custom backends may adopt `AgentBackendStructuredContextCompacting`; existing compaction backends remain source compatible. Foreground compaction now respects the full configured request retry budget instead of a separate three-attempt cap.

Image metadata is available through `generationMetadata.backendMetadata`. Missing legacy metadata and older failures without `retryAt` still decode. No storage migration is required. Swift 6.1+, iOS 17+, and macOS 14+ remain supported; the Cloud package remains at `0.2.6`.

## Stable 2.4.0

Select Swift package version `2.4.0`. GPT-6.2 Sol and Astra are available through `.gpt62Sol` and `.gpt62Astra`, with account-dependent model discovery. Existing model selections and the default remain supported.

Bundled context windows follow upstream defaults: 500,000 tokens for GPT-6.2 Sol, 272,000 for GPT-6.2 Astra, and 500,000 for GPT-6.1 Sol. These are default windows, not the models' maximum configurable windows.

Swift 6.1+, iOS 17+, and macOS 14+ remain supported. No storage migration is required. The Cloud package remains at `0.2.6`.

## Stable 2.3.0

Select Swift package version `2.3.0`. This release combines terminal provider-budget handling, policy-capacity diagnostics/retry advice, retained-context token accounting, and authoritative image-file availability checks.

Image availability is opt-in: supply `CodexResponsesBackendConfiguration.imageAvailabilityChecker`, conforming to `AgentImageAvailabilityChecking`. Return false only for confirmed absence; unknown IDs and access/backend failures retain the reference. This replaces the unreleased `missingImagePolicy` approximation. Existing released integrations retain strict local attachment-integrity behavior.

See [runtime features](upstream-runtime-features.md) for the supported contracts and scope. Prompt-cache TTL was dropped after live rejection on the ChatGPT endpoint; it is not a released API. See the [investigation](prompt-cache-ttl-investigation.md).

The coordinated Cloud package is `@timazed/codexkit@0.2.6`. Existing successful-result contracts remain unchanged. No storage migration is required. GIF generation is excluded.

## Stable 2.0.0

Select Swift package version `2.0.0`. This release promotes the alpha.42 implementation without additional runtime or persistence changes. Apps already using alpha.42 only need to update their package version.

For 1.x integrations, review the [2.0 migration notes](#20-migration-notes), especially the messaging APIs, separate SQLite/Realm products, and runtime configuration changes. Earlier alpha users should review the intervening sections below; their version numbers identify when each change was introduced, rather than the version to install today.

Requirements remain Swift 6.1 or newer, iOS 17 or newer, and macOS 14 or newer. Xcode projects require Xcode 16.3 or newer. The independently versioned Cloud npm package remains at 0.2.5.

## Model discovery (alpha.41)

Update to exact Swift package version `2.0.0-alpha.41`. Both backend configuration
initializers now use discovery client version `0.160.0`; the former `0.153.0`
request can omit GPT-6.1 Sol even when the same account’s newer catalog exposes
it. Explicit `modelClientVersion` overrides remain supported, and the default
generation model is unchanged. Model availability remains account- and
server-dependent. No storage migration is required.

## Usage telemetry (alpha.40)

Update to exact Swift package version `2.0.0-alpha.40`. The original `AgentUsage`
initializer and numeric properties remain available. Use `availability(of:)` to
separate reported zeroes from missing metrics and partial aggregates. Legacy
records retain their values with unknown reporting presence.

The new optional cache-write, reasoning, provider-total, and fractional budget
fields are available in turn summaries and recovery status/receipts. Record
response observations by stable `usage_id`; do not also add turn or operation
aggregate logs. Saved receipt observations retain the original identity with
`isReused=true`. Missing metrics never authorize another generation.

Enable backend `.info` logging for `usage.response.observed`; no debug payload
logging is required. Update host telemetry allowlists using the
[usage integration guide](usage-telemetry.md). Frozen request bytes, account
binding, structured return types, model settings, and retry policies are unchanged.
No storage migration or TypeScript package update is required.

## Legacy model cleanup (alpha.37)

Update to exact package version `2.0.0-alpha.37`.

The bundled catalog and fallback pickers no longer include GPT-5.5, GPT-5.4,
GPT-5.4 Mini, GPT-5.3 Codex Spark, or GPT-5.2. Their static `CodexModel` members
(`gpt55`, `gpt54`, `gpt54Mini`, `gpt53CodexSpark`, and `gpt52`) have been removed.
Update call sites to an available model from `runtime.listModels()` or a remaining
bundled identifier. GPT-5.6 models remain available during the GPT-6 rollout;
existing defaults remain GPT-5.6 Sol.

GPT-5.5 retires from ChatGPT-authenticated Codex on October 14, 2026; the other
removed entries are already retired or deprecated. See [official model status](https://learn.chatgpt.com/docs/models#deprecated-codex-models).

Persisted and explicit string identifiers still decode without substitution.
They no longer receive bundled capability metadata. Account discovery remains
authoritative and can return models that are absent from the bundled catalog.
Existing saved thread configurations require the host to select a replacement
if the account no longer permits their model; no storage migration is performed.

## Dedicated image generation (alpha.35)

Update to exact package version `2.0.0-alpha.35`.

`AgentImageGenerationClient()` now uses Codex's dedicated Images API, with PNG
output, automatic quality/dimensions, and the bundled tool's `gpt-image-2` model.
Use `options: .init(transparentBackground: true)` for transparent output. Both
demos expose this path, actual dimensions, image request/generation IDs, and quota
reset details. No plugin installation is needed.

**Behavior change:** callers that previously used the default client with low
quality or JPEG/WebP must either remove those options to adopt the built-in
contract, or explicitly keep the previous Responses configuration:

```swift
let client = AgentImageGenerationClient(configuration: .init(
    model: selectedModel, imageModel: nil
))
```

Existing explicit `AgentImageGenerationConfiguration(...)` values stay on
Responses with unchanged model/nil semantics. `.codexImages(...)` selects the new
path explicitly, and is the client's default. Unsupported option combinations
throw `imageGenerationUnsupportedOptions` before transmission; there is no silent
option removal, model substitution, automatic fallback, or nested retry.

The original initializer signatures remain available. Add handling for the new
`imageGenerationUnsupportedOptions` and `imageGenerationUsageLimitExceeded` cases
if you switch exhaustively on `AgentRuntimeErrorCode`. New optional result/error
diagnostics decode compatibly with older persisted values. Older serialized options default to an opaque background. Image allowance
errors carry optional reset timestamps; applications should handle unknown reset
times. See the [image API guide](messaging.md#standalone-image-generation).

## Image generation (alpha.34)

Update to exact package version `2.0.0-alpha.34`. Standalone generate/edit calls now
use the established streaming Codex request and response transport, explicitly
select the image tool, and wait for terminal completion. Keep the caller's selected
main model; `imageModel: nil` still omits the image model. Quality, format, and action
remain explicit options. No automatic retries or generation deadline are added.

The request-side `size` property and initializer argument are removed, including
deprecated overloads. Remove `size:` arguments and `options.size` assignments:

```swift
let options = AgentImageGenerationOptions(outputFormat: .jpeg, quality: .low)
let images = try await client.generate(prompt: prompt, session: session, options: options)
let actualDimensions = images.first?.pixelSize
```

Dimensions are output-only. `AgentGeneratedImage.pixelSize` and
`AgentImageAttachment.pixelSize` read the actual bytes, returning nil if unreadable.
Older serialized options still decode, but their obsolete size field is ignored
and is never transmitted or encoded again. There is no fixed-size guarantee,
resizing, or model substitution. No persistence schema migration is required.
See [image generation](messaging.md#standalone-image-generation) and the
[size investigation](image-generation-sizes.md) for the endpoint evidence.

## ChatGPT account metadata (alpha.33)

Upgrade to exact package version `2.0.0-alpha.33` and resolve dependencies. Await the existing session restoration before reading account metadata; the SDK repairs and persists unknown or placeholder values locally. No logout, reinstall, or custom resolver is needed. OAuth/device-code sign-in and refresh use the same resolution rules.

`ChatGPTPlanType` gains nine distinct plan cases. Update exhaustive switches and keep application eligibility decisions in the host app. Missing, malformed, and unsupported plans remain `.unknown`. Older SDKs cannot decode the new persisted enum values, so downgrading after saving one requires a host-owned migration. See [account metadata compatibility](account-metadata-compatibility.md) for cases, precedence, identity checks, and Pocket POTUS integration.

## Turn-based streaming output and tool policy (alpha.32)

The new `output:` APIs are opt-in and leave the existing `response:` structured-reply and ordinary text-streaming APIs available. Format events are provisional; commit application state only after `.outputCommitted` or a successful `send(_:in:output:)`. JSON Lines and XML are instructed formats with local validation; native JSON Schema remains the constrained-generation format. Keep a compatible format/schema definition to restore a saved typed result. See [streaming structured output](streaming-output.md).

Custom `AgentBackend` consumers must handle `AgentBackendEvent.toolRoundRequested`, including serial host calls, and execute tools after the response completes. Skill tool budgets and hosted-search restrictions now intersect with the request and backend policy; unsupported restrictions fail explicitly. See [personas and skills](personas-and-skills.md) and [runtime tools](upstream-runtime-features.md).

## Host-app recovery and request preparation

This is one opt-in recovery and request-preparation change, not a rollout with mixed budget semantics. Ordinary `send` retains its default selection and transient retry behavior. The new model-selector initializer argument defaults to `nil`; existing backend wrappers do not gain new mandatory `AgentBackend` requirements.

- Adopt `AgentBackendRequestPreparing` when a wrapper customizes request configuration, and delegate `AgentBackendStructuredRecoverySupporting.structuredRecoveryAdapter` to its underlying `CodexResponsesBackend`. Selecting a model only in the wrapper's `beginTurn` is too late for preparation and cannot freeze a recoverable request. See [request preparation and model selection](request-preparation-and-model-selection.md).
- Task cancellation, sign-out interruption, and background expiration suspend an active recovery execution. Call `cancelStructuredRecovery` for a permanent, terminal decision. Alpha.30 records already marked cancelled remain cancelled; this upgrade never revives them.
- New records use version 2, preserving the version-1 handle UUID and all consumed attempts. A pending legacy request is upgraded lazily before transmission using its saved thread configuration and original instructions; its first v2 preparation freezes the canonical body. Version 1 did not save that body, so exact pre-upgrade serialization cannot be reconstructed if SDK serialization has changed. Endpoint and recorded reasoning-summary settings must still match. Legacy records retain their no-delay recovery behavior; new records persist their configured backoff and cooldown.
- Additive record fields decode as optional. Unknown record versions and unreadable files are retained and return typed errors. Never delete a record and silently start a fresh operation as a migration strategy. Host job/contract metadata is absent in v1; recover the association from the app's own persisted handle mapping.
- Generation expiry no longer hides an already-saved completion. Read it with the original type or `structuredRecoveryReceipt`, migrate its original contract in the host, and acknowledge only after an atomic, idempotent commit. Supply `expectedContractVersion` when the same JSON schema can have different application semantics.
- Acknowledgement is idempotent and writes a small disposition marker before removing prompts and responses. Normal `sendRecovering` after acknowledgement still reports unavailable state. Status can distinguish acknowledged from missing until the host explicitly cleans up that marker.
- Manual retry requires `retryStructuredRecovery` with a host-persisted user-action UUID. It creates a new operation and bounded budget, leaving the source untouched. Persist the returned child handle before sending it; replay the same action if the app crashes before saving that association. Automatic reopen never resets a budget.
- Recovery status and error enums gain cases, and `AgentLogCategory` gains `recovery`. Update exhaustive switches. Older serialized status values remain readable. Transport interruptions retain their typed underlying cause; do not replace existing domain/code handling with message parsing.
- Added defaulted parameters preserve ordinary call sites, not exact initializer or method function-reference types. Wrap stored function references in closures when adopting the new signatures. Alpha snapshots are not an ABI-stability promise.

There is no runtime database migration: recovery storage remains separate. See [structured request recovery](structured-request-recovery.md) for durability boundaries, state transitions, failure policies, and retention responsibilities.

## Structured recovery (alpha.30)

The new [structured recovery API](structured-request-recovery.md) is opt-in and does not change existing `send` retry policy. It uses separate local storage; no runtime database migration is required. Responses URL failures now carry `AgentRuntimeError.interruption` rather than escaping as raw `URLError`. Read `interruption.transportErrorDomain` and `transportErrorCode` when mapping transport failures to app UI. Cancellation continues to use `CancellationError`.

`AgentRuntimeError` gains an optional `interruption` property and an initializer overload; its existing initializer remains available. Old serialized errors decode with that property absent. Repeated numbered SSE events and repeated function-call IDs within a turn are now suppressed; this does not make tools replay-safe across requests.

## Client-managed state only (alpha.29)

`CodexResponsesStateManagement.serverManaged` has been removed. The authenticated Codex endpoint rejects `store: true`; remove `stateManagement: .serverManaged` or change it to `.clientManaged`. Existing `.clientManaged` calls and default configurations remain source-compatible. Decoding the old `"serverManaged"` enum value now fails instead of silently selecting another mode.

Generation always sends `store: false` with encrypted reasoning included. Generation and compaction send local input without `previous_response_id`. Saved client-managed contexts remain compatible, with no database schema migration. A legacy context containing local items and a previous response ID uses those items and drops the ID on the next context update. A context containing only a server response ID fails before HTTP with `responses_server_state_unsupported`; start a new conversation or explicitly rebuild client-managed context from saved history. The SDK cannot reconstruct provider-only history from that ID.

For `2.0.0-alpha.29`, use Swift 6.1 or newer and Xcode 16.3 or newer for Xcode projects. The deployment targets remain iOS 17 and macOS 14, and this prerelease requires no database schema migration. Review the changes below and the [alpha.29 verification report](release-readiness-alpha29-2026-09-10.md). Earlier alpha.27 changes and their [API compatibility review](#public-api-review-against-alpha26) remain documented below.

## Local Codex sessions (alpha.28)

- `ChatGPTSession.ownership` distinguishes application-owned and externally managed credentials. The existing initializer and mutable `isExternallyManaged` remain supported; legacy serialized sessions still decode. Setting the legacy flag to `false` explicitly transfers the value back to app-owned semantics, so callers must not use that setter for borrowed credentials.
- `ChatGPTSessionManager` no longer persists or refreshes externally managed credentials through its app-owned provider. Its `restore()` is explicitly async to prevent the protocol's default implementation from bypassing restoration. Existing `try await manager.restore()` call sites remain valid.
- Legacy external copies in the application's secure store are removed on restoration and require an explicit source binding. The external credential source is never deleted. `KeychainSessionSecureStore.saveSession` rejects external sessions.
- App-owned persistence and refresh remain available. External sessions without a discoverable binding may be supplied by a host for in-memory use, but cannot be independently renewed.
- Threads gain an optional serialized authentication binding. External sessions reject unbound legacy conversations; start a new conversation. App-owned legacy conversations bind on first use. Memory configurations used with external sessions require an explicit binding and an account-partitioned store.
- Plain HTTP 403 responses no longer initiate authentication recovery. Account/source mismatches return `ChatGPTSessionError` (runtime stream failures expose `auth_…` error codes); cancellation still uses `CancellationError`.
- Default session/account diagnostic descriptions redact credentials and account data. Read explicit account properties only for application-controlled UI.

See [macOS authentication](auth-on-macos.md) for effective-configuration requirements, the integration example, and unattended-renewal limitations.

## Demo project and scoped storage (alpha.28)

Open `DemoApp/CodexKitDemo.xcodeproj` and select `CodexKitIOSDemo` or `CodexKitMacDemo`. The former `AssistantRuntimeDemoApp` target, scheme, app product, and source directory are now `CodexKitIOSDemo`. Update custom build and artifact scripts accordingly. The iOS bundle identifier, URL scheme, Keychain service/account, and persisted settings keys are preserved, so this rename does not require signing in again or migrating application data.

The optional SQLite and Realm adapters now accept `init(storageDirectory:logging:)` for an account-specific root directory. They create their own fixed database paths under that root; they do not accept a host database file. Existing parameterless initializers retain their managed locations. Choose and persist the appropriate account partition before opening runtime and memory stores; see [persistence](persistence.md).

The core/UI API comparison against alpha.27 reported no removed public declarations or changed existing protocol requirements. Its sole enum-case diagnostic is `invalidStorageDirectory` on the package-scoped `CodexKitManagedStorageError`; that implementation type is not a public host-app API. This is a source API review, not an ABI guarantee.

`AgentRuntimeStore.send(_:)` also accepts `Request`, including images and persona overrides. The string overload remains available. Tool activity, peak concurrency, and reasoning summaries are observable for UI presentation.

## 2.0 Migration Notes

If you are moving code forward from earlier 2.0 alpha snapshots, update these API areas:

- account names are optional
  Browser OAuth and device-code sign-in/refresh populate `ChatGPTAccount.name` when the ID token supplies it. Use `account.displayName` for a name-or-email label. The original three-argument initializer, including function references, remains available. Saved sessions without a name still decode; the next sign-in or token refresh can populate it. See [account names](auth-on-ios.md#account-name).
- progress and interruption add event cases
  Update exhaustive ordinary and structured event switches for `progress`, `rateLimitsUpdated`, and `turnInterrupted`, plus status/history switches for `AgentTurnStatus.interrupted` and `AgentSystemEventType.turnInterrupted`. Cancelled turns now record interrupted status, return the thread to idle, and end the stream with `CancellationError`.
- one persistent turn runs per thread
  A concurrent send on the same thread throws `thread_busy`. Use `steer(_:images:in:expectedTurnID:)` to add input for the next model request, or `interrupt(in:expectedTurnID:)` to stop the turn. Ephemeral requests remain independent.
- parallel tools require explicit opt-in
  Existing tools remain serial. Set `ToolDefinition.supportsParallelExecution` for independent calls and configure `maximumParallelToolCalls` on the runtime. Approval-gated tools remain exclusive. Skill constraints now permit safe parallel execution; exact-prefix sequence entries remain barriers.
- incomplete Responses streams fail explicitly
  The built-in backend requires `response.completed`; premature termination throws `responses_stream_disconnected` and follows the existing safe-retry policy.
- persistence adapters are separate SwiftPM products
  Add `CodexKitSQLite` and `import CodexKitSQLite` for the existing SQLite stores, or add `CodexKitRealm` and `import CodexKitRealm` for Realm. The `CodexKit` core target no longer imports or links either database implementation.
- `GRDBRuntimeStateStore` was renamed to `SQLiteRuntimeStateStore`
  The public runtime-store surface now uses `SQLite` naming consistently alongside `SQLiteMemoryStore`.
- request context is now first-class
  Use `Request` with `context:` when you want to attach host-app context separately from freeform prompt text.
- fulfillment policy is request-side
  Use `Request.options` when the app needs to guide how lookup or enrichment work should be performed without putting that policy into user-visible text.
- runtime auth supports host-managed sessions
  Existing `ChatGPTAuthProvider`/`KeychainSessionSecureStore` initializer calls remain valid. Alternatively, supply `AgentSessionProviding` and optionally `AgentSessionManaging`. Configuration inspection properties `authProvider` and `secureStore` are now optional. See [SDK integration](sdk-integration.md).
- execution handles and async observation are additive
  Use `start(...)` for a cancellable execution handle, and `publisher.values` for bounded async notifications or `.values(buffering: .latest)` for coalesced snapshots. Existing `stream`, `send`, and Combine APIs remain available.
- runtime and response budgets now have finite defaults
  Turns default to 128 requested tool calls and 300 seconds, including approvals. The backend defaults to 32 model passes and 256 MiB of response bytes. Increase these or use `nil` for workflows that need more; see [execution limits](messaging.md#event-buffering-and-execution-limits).
- one-shot structured output now validates locally before persistence
  `send(..., response:)` and `sendWithSummary(..., response:)` enforce the same schema subset as structured streaming. Unsupported raw assertions fail before starting; invalid replies fail the turn before the assistant reply is saved. Schema violations use `structured_output_schema_invalid`; Swift decoding failures retain `structured_output_decoding_failed`.
- compaction participates in thread operation ownership
  Concurrent persistent turns, compactions, and activation attempts may report `thread_busy`. Deactivation waits for active work; restoring an active runtime reports `runtime_busy`. Compact requests honor the configured response-byte limit and timeout, and authentication recovery cannot change accounts or silently fall back on failure.
- definition loading is bounded and skill policies are validated strictly
  Persona and skill sources default to a 1 MiB limit; inject an `AgentDefinitionSourceLoader(maximumDefinitionBytes:)` with a larger positive value when needed. Malformed JSON skill definitions and invalid or unknown root/policy fields now throw `invalid_skill_definition`. An explicit empty `allowedToolNames` disallows every tool; omit it or use `nil` for unrestricted tools. See [personas and skills](personas-and-skills.md#dynamic-persona-and-skill-sources).
- tool results preserve all text and validate downloaded images
  Every nonempty text block reaches provider requests, fallback replies, and compaction context in order. Remote image downloads must return a successful HTTP status and decodable supported image bytes; HTTP errors, HTML, and truncated payloads are omitted from attachments. Image bytes continue to live in disk blobs, with database references.
- retry metadata is typed
  `AgentRuntimeError.http` and `.retry` preserve status and replay information. Numeric/HTTP-date `Retry-After` is honored. Existing codes and messages remain available, and older stored errors decode with absent metadata.
- backend turn streaming uses a value type
  Custom `AgentBackend` implementations return `AgentTurnStream`; backend defaults and context-window metadata are asynchronously readable.
- runtime observation is actor-isolated
  Await `observeThreads()`, `observeMessages(in:)`, and related accessors. They return `AgentRuntimeObservationPublisher`; call `eraseToAnyPublisher()` when additional Combine operators are needed.
- memory draft resolution is actor-isolated
  Await `MemoryWriter.resolve(_:)` when validating a draft without writing it.
- memory ranking uses portable profiles
  Replace `MemoryRankingWeights` with `MemoryRankingProfile.importanceThenRecency` or
  `.recencyThenImportance`. Text and structural criteria now decide eligibility independently;
  `MemoryMatchExplanation` reports token coverage and execution method instead of weighted scores.

Example rename:

```swift
import CodexKitSQLite

// Before
let stateStore = try GRDBRuntimeStateStore(url: stateURL)

// Now
let stateStore = try SQLiteRuntimeStateStore()
```

## Public API review against alpha.26

The [8 September release review](release-readiness-2026-09-08.md) compares the current core/UI modules with local tag `v2.0.0-alpha.26`. Ordinary initializer calls remain supported, including the original auth-based configuration initializer. `PublicAPICompatibilityTests` compiles representative previous-release call shapes without `@testable` access.

Seven initializer signatures gained defaulted parameters: definition loading, runtime configuration, runtime errors, turn streams, both backend-configuration initializers, and history queries. Direct calls can omit the new parameters. Code storing an exact initializer as a function value needs a closure because Swift does not apply default arguments to a function reference:

```swift
let makeError: (String, String) -> AgentRuntimeError = {
    AgentRuntimeError(code: $0, message: $1)
}
```

Configuration inspection also changes: `authProvider` and `secureStore` are optional because a host-managed session provider may supply neither. Use optional binding or the runtime's session-management methods. The comparison reports no removed/changed public UI declarations and no new core protocol requirements. These checks concern source migration; they do not establish binary ABI compatibility across alpha versions.

Reproduce the API report locally without changing the checkout:

```sh
python3 Scripts/review_public_api.py --baseline v2.0.0-alpha.26
```

The script compiles isolated baseline/current core and UI modules, then writes Swift API Digester diagnostics under `.build/api-review`. Review diagnostics manually: a defaulted-parameter addition changes a symbol signature even when ordinary calls remain valid.

## Versioning And Releases

`CodexKit` uses Semantic Versioning. The latest stable release is `v2.0.0`, and `main` tracks ongoing development.

### 2.0 Messaging API

The 2.0 line standardizes runtime sends around:

- `stream(...)` for streaming turn events
- `stream(..., response:)` for mixed prose + typed structured stream events
- `send(...)` for final text
- `send(..., response:)` for typed structured replies
- `Request` for turns that combine freeform prompt text with typed host-app context and declarative fulfillment policy

This is the shape new examples and docs target on `main`.

- Release notes live in [CHANGELOG.md](../CHANGELOG.md)
- CI runs on pushes/PRs via [`.github/workflows/ci.yml`](../.github/workflows/ci.yml)
- Pushing a `v*` tag publishes only after successful exact-commit CI evidence (without repeating builds); see [verification and release promotion](verification.md#ci-and-release-promotion) and [`.github/workflows/release.yml`](../.github/workflows/release.yml)
- Tags containing a hyphen, such as `v2.0.0-alpha.1`, are published as GitHub prereleases automatically
- The release workflow also supports manual dispatch for an existing tag if you need to publish a release page after the tag already exists
- Stable releases are cut with annotated tags (`vMAJOR.MINOR.PATCH`)

## Policy-aware tool rounds

Direct `CodexResponsesBackend` event consumers must now handle
`toolRoundRequested(let round)` and submit one result for every `round.calls`
invocation. Serial tools are also collected until `response.completed`; an
incomplete response no longer starts a serial host tool. Runtime users retain
existing per-invocation lifecycle events.

Custom backends should emit one `AgentToolRound` for all calls in a model response.
Legacy single/batch events are supported, but each event declares a complete
round. Applications relying on last-skill-wins sequence composition must migrate:
sequences now choose the longest compatible exact prefix, or fail explicitly when
incompatible. Unrelated calls can execute concurrently after the prefix completes
in the same response.

Skill limits reserve calls before execution and report model-visible structured
failures on exhaustion. Hard runtime call/time limits and backend model-pass
limits still terminate the turn. `ToolResultEnvelope.failure` is additive; stored
older envelopes continue to decode. Failure output to Responses is now JSON with
`success`, `error` (code/message/details), and the original textual `output`.

`AgentBackend.webSearchCapabilities` has a default `nil` implementation, so
existing conformers compile. To support request/skill search restrictions,
backends and wrappers must advertise enforcement and preserve `Request.webSearch`.
Otherwise constrained turns fail explicitly. Backend `enableWebSearch: false`
remains an absolute upper bound. See [policy composition](personas-and-skills.md#execution-policy-composition-and-budgets)
and [search constraints](upstream-runtime-features.md#turn-effective-hosted-web-search).

### October 27 upstream compatibility additions

The TypeScript image quota `limitId` union now includes `imagegen_premium`. Update
exhaustive checks and consumers that previously narrowed it to `image_gen`.
Swift's corresponding ID remains a string. The Swift fallback model list adds
`CodexModel.gpt61Terra` with a 500,000-token default context window.

Optional image progress callbacks and `AgentRuntimeError.safetyRecourse` are
additive. Older serialized errors without safety guidance continue to decode.
Progress callbacks report stages, not percentages; the existing no-callback
image API remains supported.
