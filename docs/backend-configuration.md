# Backend configuration and models

[Documentation index](index.md) · [CodexKit](../README.md)

Configure the account backend, retries, model selection, reasoning levels, and response-state management.

For injectable sessions and typed HTTP/retry metadata, see [SDK integration](sdk-integration.md).

## Authentication

`ChatGPTAuthProvider` supports:

- `.deviceCode` for the most reliable sign-in path
- `.oauth` for browser-based ChatGPT OAuth

For browser OAuth, `CodexKit` uses the Codex-compatible redirect `http://localhost:1455/auth/callback` internally and only runs the loopback listener during active auth.

## Platform Boundary

`CodexKit` ships a ChatGPT/Codex-style account flow and backend. It does not provide general OpenAI API platform access.

That means:

- built in: ChatGPT sign-in, Codex-style threaded turns, tools, personas, skills, structured output, and optional local memory
- not built in: separate API-key-based OpenAI platform clients, Realtime voice sessions, or other non-Codex API access

If your app needs capabilities outside the built-in backend path, the intended approach is to expose them through your own host tools or custom backend integration.

`CodexResponsesBackend` also includes built-in retry/backoff for transient failures (`429`, `5xx`, and network-transient URL errors like `networkConnectionLost`). Automatic retries stop once text, progress, a structured snapshot, a committed message, or a tool call has been emitted. An interrupted reply then fails instead of replaying output into an append-only consumer. Initial HTTP authentication/context recovery uses the request-readiness boundary; later failures do not replay the whole turn. You can tune or disable transient retries:

```swift
let backend = CodexResponsesBackend(
    configuration: .init(
        model: .gpt56Sol,
        requestRetryPolicy: .init(
            maxAttempts: 3,
            initialBackoff: 0.5,
            maxBackoff: 4,
            jitterFactor: 0.2
        )
        // or disable:
        // requestRetryPolicy: .disabled
    )
)
```

## Response and model-pass limits

For ephemeral one-shot structured requests, [structured request recovery](structured-request-recovery.md) provides explicit host-budgeted replacement and durable local completed-result receipts. It disables tools and SDK transient retries for that operation. It does not resume a provider stream.

The built-in backend defaults to 32 model passes per turn, a 256 MiB streamed-response byte budget, and 64 buffered events per queue:

```swift
let backend = CodexResponsesBackend(configuration: .init(
    maximumBufferedEvents: 64,
    maximumModelPasses: 32,
    maximumResponseBytes: 256 * 1_024 * 1_024
))
```

Each model request following tool results or accepted steering consumes another pass. Transient retries share that pass, while response bytes from retries and later passes consume the same turn-wide byte budget. Byte accounting includes SSE framing and ignored events from successful HTTP streams. Error response bodies retain their separate per-response bound. A [request override](messaging.md#per-request-limits) applies to the whole turn. The first byte over the budget stops the stream even inside an unfinished line, and an incomplete line is independently bounded by `AgentStoreLimits.maximumResponseEventByteCount`.

`nil` removes either configurable backend budget; negative counts clamp to zero, which rejects work immediately. A new turn gets a fresh budget. These settings also apply when using `CodexResponsesBackend` directly. Duration and tool-call budgets belong to `AgentRuntime` and require using the runtime.

Independently, at most `AgentStoreLimits.maximumResponseItemCount` (2,048) provider output items may be accumulated across a turn's passes and retries. This also bounds an incomplete parallel tool batch before the provider completes its response. Budget errors expose the applicable `AgentRuntimeError.executionLimit` and are never retried. The existing per-event, image, and context payload limits still apply.

The pending steering queue accepts at most `AgentStoreLimits.maximumPendingSteeringMessageCount` (512) messages at once. Additional input fails with `steering_queue_full`; accepted messages retain their order, and capacity becomes available after the next pass drains the queue.

## Context compaction transport

Compaction uses streamed `POST /responses` with a final `compaction_trigger` input item and the `remote_compaction_v2` beta header. It sends client-managed history with `store: false`; it never sends `previous_response_id` or calls `/responses/compact`.

CodexKit commits a checkpoint only after `response.completed` and exactly one nonempty encrypted `compaction` item. Incomplete, failed, missing, or duplicate checkpoint output is rejected. Additional output items are ignored and tools are not executed during compaction. The encrypted checkpoint stays in provider context, not visible conversation text. Recent user messages are retained within an approximate 64,000-token budget (UTF-8 text bytes divided by four, with an image allowance); older assistant and tool context is represented by the checkpoint. The visible transcript is unchanged. Activation and tighter host history limits can trim retained user messages while preserving the encrypted checkpoint.

Each compaction operation shares `maximumResponseBytes` across its stream attempts (256 MiB by default). Declared oversized success bodies are rejected before reading; unknown or understated lengths are checked at SSE line boundaries, with a separate per-event limit. Error bodies are capped at the smaller of that budget and 1 MiB, preserving HTTP status for session recovery. Downloads are cancelled on completion, rejection, or cancellation. Requests use `streamIdleTimeout`.

Transient failures use `requestRetryPolicy`, capped at three attempts, and honor `Retry-After`. Exhausted quota is never retried. Runtime compaction separately recovers an HTTP 401 once through the session provider, retaining the same authentication binding. Failed authentication recovery and cancellation propagate. `preferRemoteThenLocal` can still fall back locally for ordinary remote failures; `remoteOnly` reports them.

Compaction expands internal image references using effective-history attachments. Missing attachments fail with `responses_missing_persisted_image` before sending. Retained images stay in attachment blobs and provider context stores internal references, including their original detail preference.

## Models and reasoning

`CodexResponsesBackendConfiguration` also sets the default model and thinking level for new Codex-backed threads:

```swift
let backend = CodexResponsesBackend(
    configuration: .init(
        model: .gpt56Sol,
        reasoningEffort: .high
    )
)
```

CodexKit supports only client-managed response state. It sends `store: false` and requests `reasoning.encrypted_content` by default, preserving opaque reasoning items in local provider context for later turns. Generation and compaction send local input and never chain requests with `previous_response_id`.

The authenticated Codex endpoint rejects `store: true`, so `.serverManaged` is unavailable. Existing `stateManagement: .clientManaged` calls remain supported; omitting the parameter has the same behavior. See [migration notes](migration.md#client-managed-state-only-alpha29) for legacy server-only contexts and the [endpoint investigation](response-recovery-investigation-2026-09-10.md) for verified limitations.

### Encrypted output token replay (experimental)

To request encrypted copies of sampled assistant messages and tool calls, enable replay when creating the backend.

```swift
var configuration = CodexResponsesBackendConfiguration()
configuration.enableOutputTokenReplay = true
let backend = CodexResponsesBackend(configuration: configuration)
```

The option defaults to `false`. When enabled, generation and remote compaction add `output.encrypted_content` to `include` on the standard HTTPS routes at `chatgpt.com/backend-api/codex` and `api.openai.com/v1`. Provider support can vary. A missing optional field leaves ordinary text and tool processing unchanged. This option does not retry a turn, execute tools again or expose private reasoning.

Completed output items stay in local provider context and can increase storage and request sizes. Turning the option off stops requesting new ciphertext. Previously saved items can still replay on those routes after a restart. Custom endpoints receive a filtered copy without extended output ciphertext or encrypted function arguments. Reasoning and compaction items keep their existing behavior. Redacting history clears the thread’s provider context.

### Model identifiers

`CodexModel` provides typed identifiers and bundled fallback metadata. Use `runtime.listModels()` for account-specific picker choices and supported reasoning efforts, `CodexModel.catalog` for all bundled entries, or a known static member directly in configuration:

```swift
let model = CodexModel.gpt56Terra
print(model.rawValue) // gpt-5.6-terra
print(model.info?.contextWindowTokenCount ?? 0)

// Omitting reasoningEffort uses the known model's catalog default.
let configuration = CodexResponsesBackendConfiguration(model: model)
```

| Typed model | Wire identifier | Default effort | Supported efforts | Context |
| --- | --- | --- | --- | ---: |
| `.gpt6Astra` | `gpt-6-astra` | `low` | `low` through `ultra` | 272,000 |
| `.gpt61Sol` | `gpt-6.1-sol` | `low` | `low` through `ultra` | 272,000 |
| `.gpt6Sol` | `gpt-6-sol` | `medium` | `low` through `ultra` | 272,000 |
| `.gpt6Luna` | `gpt-6-luna` | `medium` | `low` through `max` | 272,000 |
| `.gpt56Sol` | `gpt-5.6-sol` | `low` | `low` through `ultra` | 272,000 |
| `.gpt56Terra` | `gpt-5.6-terra` | `medium` | `low` through `ultra` | 272,000 |
| `.gpt56Luna` | `gpt-5.6-luna` | `medium` | `low` through `max` | 272,000 |
| `.daybreakBlueLatest` | `gpt-daybreak-blue-latest` | `low` | `low` through `ultra` | 272,000 |
| `.daybreakRedLatest` | `gpt-daybreak-red-latest` | `medium` | `low` through `ultra` | 372,000 |
| `.codexAutoReview` | `codex-auto-review` | `medium` | `low` through `max` | 272,000 |

The table describes bundled defaults as of 1 October 2026. `CodexModel.userFacingModels` supplies the fallback picker: GPT-6 Astra, GPT-6.1 Sol, GPT-6 Sol, GPT-6 Luna, and the GPT-5.6 models. Retired and retiring typed identifiers have been removed from the complete catalog. Daybreak Blue/Red and Auto Review remain hidden from the fallback picker. All five new entries support text, images, and original image detail. Signed-in apps can discover available models and refresh their metadata:

```swift
let catalog = try await runtime.listModels(policy: .preferCached)
let choices = catalog.visibleModels
// Each choice includes its model, display name, and supported reasoning efforts.
// Use .refresh for an explicit network refresh, or .cachedOnly for no network I/O.
```

Both `CodexResponsesBackendConfiguration` initializers default `modelClientVersion`
to `"0.160.0"`, sent as `client_version` to `/backend-api/codex/models`. This
compatibility fix replaces `"0.153.0"`, which can omit GPT-6.1 Sol and cause clients
with a Sol-first preferred-available policy to choose another available candidate.
Explicit caller overrides are preserved. The default generation model remains
`gpt-5.6-sol`; discovery does not grant model access or change pinned requests.

The reported read-only comparison used the same authenticated comparison account:
`0.153.0` returned seven models without GPT-6.1 Sol (Astra was present), while
`0.160.0` returned ten models including text-capable GPT-6.1 Sol. That account was
distinct from the affected client's account; this is not evidence of that client's
exact catalog. Offline tests use synthetic catalogs to reproduce this distinction;
no additional live catalog or generation requests are needed for this fix.

Snapshots report their source, fetch time, and whether the metadata is stale. The bundled catalog excludes retired or deprecated GPT-5.2, GPT-5.4, GPT-5.4 Mini, and GPT-5.3 Codex Spark entries, and removes GPT-5.5 ahead of its October 14, 2026 retirement. GPT-5.6 models remain available during the GPT-6 rollout. Daybreak Blue/Red remain hidden from the fallback picker, and Codex Auto Review is marked for internal use. See [official model availability and retirement dates](https://learn.chatgpt.com/docs/models#deprecated-codex-models). Actual model access is account- and server-dependent; the catalog is metadata, not an authorization list. See [runtime progress, tools, and turn control](upstream-runtime-features.md) for discovery, caching, usage limits, and migration details. String-based configuration remains supported, and apps can use `CodexModel(rawValue:)` for a server-enabled or future identifier that this release does not yet know.

`ReasoningEffort.ultra` matches the Codex client setting but maps to the backend-compatible `max` inference value. Ultra's proactive task delegation is a Codex host feature; CodexKit does not add delegation behavior by selecting that effort alone. Unknown non-empty effort strings decode as `.custom(...)` so persisted threads remain compatible with future model-defined values.

Threads can override those defaults with `AgentThreadConfiguration`, and future turns in that thread use the thread configuration:

```swift
let thread = try await runtime.createThread(
    title: "Planning",
    configuration: AgentThreadConfiguration(
        model: .gpt56Terra,
        reasoningEffort: .high
    )
)

try await runtime.updateThreadConfiguration(
    AgentThreadConfiguration(
        model: .gpt56Sol,
        reasoningEffort: .max
    ),
    for: thread.id
)

try await runtime.updateThreadConfiguration(
    for: thread.id,
    reasoningEffort: .medium
)
```

## Per-request selection and backend wrappers

The existing fixed backend/thread defaults remain the default behavior. Apps that need purpose- or account-aware selection can inject `CodexModelSelecting` into `CodexResponsesBackend`, choose explicit ordered candidates with `PreferredAvailableCodexModelSelector`, or implement their own actor/class/closure policy. `Request.modelOverride` pins a single request; `selectionPurpose` is host-owned routing metadata.

Selection happens during request preparation, before model-dependent runtime work. Custom wrappers can delegate that preparation and the separate structured-recovery adapter without moving application model policies into CodexKit. Recoverable operations freeze the effective configuration and canonical body; only an explicit new operation/reselection can change it.

See [request preparation and model selection](request-preparation-and-model-selection.md) for precedence, fine-grained fallback control, and the public wrapper fixture, and [structured recovery](structured-request-recovery.md) for lifecycle and durable-budget semantics.

## Quota errors and image detail

Recognized HTTP 429 quota/credit/spending-limit errors surface as `AgentRuntimeError.code == "quota_exceeded"`, with `error.http?.isQuotaExceeded == true` and the original provider code, type, and request ID. They bypass automatic retries. Ordinary `rate_limit_exceeded` and `slow_down` responses retain the configured retry behavior.

`AgentImageAttachment` accepts an optional `detail` (`.auto`, `.low`, `.high`, `.original`). Nil preserves the existing provider default. Normal Responses requests and compaction downgrade `.original` to `.high` when the receiving model does not advertise support. This covers message images and image content in function/custom tool outputs. Saved attachments and provider history retain the requested detail so a later model switch can restore `.original`.

A cached account model catalog's `supports_image_detail_original` capability takes precedence over bundled model metadata. Unknown models and remote entries without the capability use `.high` for an `.original` request. Call `runtime.listModels(policy: .refresh)` to refresh capabilities. No implicit discovery request is added to a turn.

### Typed image MIME values

`AgentImageAttachment.mimeType` and the primary initializer now use `AgentImageMIMEType`:

```swift
let image = AgentImageAttachment(mimeType: .png, data: imageData, detail: .original)
let customType = AgentImageMIMEType(rawValue: "image/avif")
let mimeString = image.mimeType.rawValue
```

Common constants are `.png`, `.jpeg`, `.gif`, `.webp`, `.heic`, and `.heif`. Custom values remain possible; MIME declarations do not replace image-byte validation or endpoint format restrictions. Existing string-based constructor overloads still work. Code that reads `mimeType` as a `String` should use `.mimeType.rawValue`. Codable and attachment storage continue encoding a plain MIME string, so existing saved attachments remain readable. Constructors and compatibility overloads live in the main attachment/model types.
