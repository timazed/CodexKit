# Messaging, structured output, and images

[Documentation index](index.md) · [CodexKit](../README.md)

Send text, attach typed context and fulfillment options, decode structured replies, and work with images.

## Typed Completions

For most apps, there are four common send paths:

- `stream(...)`
  Stream deltas, tool events, approvals, and final turn completion.
- `stream(..., response:)`
  Stream normal turn events plus typed structured-output events in the same turn.
- `send(...)`
  Return the assistant's final text as a `String`.
- `send(..., response:)`
  Return a typed `Decodable` value from a structured response.

### Event buffering and execution limits

`AgentRuntime.Configuration.maximumBufferedEvents` defaults to 64 and is clamped to 1–4,096. The runtime uses a bounded, lossless queue: when a reader pauses, producers await capacity. Completion and failure can reserve up to four additional lifecycle events so a full queue cannot hide the terminal outcome. Events already admitted to the queue retain their order. The built-in backend and HTTP event parser use the same policy, configured separately through `CodexResponsesBackendConfiguration.maximumBufferedEvents`.

A caller cancelled before `start`, `stream`, or `send` begins preparation cannot reserve a thread, persist input, or launch backend work. If cancellation arrives during storage preparation, accepted input is retained, the turn is recorded as interrupted, and the thread returns to idle. A startup waiter can leave promptly while a disk lock is unavailable; accepted writes and interruption records then flush in order when storage is available. A commit already underway finishes safely. See [storage cancellation](persistence.md#cancellation-and-commits). Cancelling a readiness waiter for an accepted execution only cancels that waiter.

Consume each stream from one task. Cancelling that consumer or releasing the stream and its iterator cancels its producer. If you keep the stream alive after leaving a loop, use `runtime.interrupt(in:)` to end a persistent turn. `send` consumes the stream for you. Custom backends are responsible for their own internal buffering; these bounds cover SDK-owned event queues, not URLSession internals or total process memory.

Runtime turns now default to 128 requested tool calls and 300 seconds:

```swift
let runtime = try AgentRuntime(configuration: .init(
    authProvider: authProvider,
    secureStore: secureStore,
    backend: backend,
    approvalPresenter: approvalPresenter,
    stateStore: stateStore,
    maximumBufferedEvents: 64,
    turnLimits: .init(maximumToolCalls: 128, maximumDuration: 300)
))
```

These limits apply to plain, structured, and ephemeral turns. A tool batch must fit the remaining budget before any executor in that batch starts; requested calls count even when denied or satisfied from stored results. The duration runs from producer launch until a valid completion is accepted, including session resolution, approvals, tools, and waiting for event consumers. Final persistence and cleanup complete afterward. Cancellation is cooperative: custom backends, tools, and activity providers must honor it for prompt shutdown.

Keep a generous finite `maximumDuration` (300 seconds by default). The backend's `streamIdleTimeout` (60 seconds by default) only bounds gaps in incoming data. A response can keep streaming without ever sending `response.completed`, so the idle timeout alone cannot bound the turn.

Pass `nil` for either limit to remove it, or `turnLimits: .unlimited` to remove both runtime budgets. Invalid tool counts or non-finite/nonpositive durations fail runtime construction; finite durations may be at most one year. The [backend's model-pass and response limits](backend-configuration.md#response-and-model-pass-limits) remain independently configured.

Budget exhaustion emits `turnFailed`, throws an `AgentRuntimeError`, clears pending waits, and marks persistent turns failed. Inspect `error.executionLimit` for `.toolCalls`, `.duration`, `.modelPasses`, `.responseBytes`, or `.responseItems`. Ordinary user cancellation still records interruption. Increasing the duration is appropriate for workflows that intentionally wait longer for human approval.

### Per-request limits

Use a shorter deadline for a small response without changing the runtime shared by other requests.

```swift
let request = Request(
    text: "Summarize the latest report.",
    limits: .init(
        maximumDuration: .limited(120),
        maximumResponseBytes: .limited(8 * 1024 * 1024)
    )
)
```

Each field defaults to `.inherit`. Ordinary turns inherit the runtime duration and the Responses backend byte budget independently. Use `.unlimited` to remove one of those limits for this request. For example, a turn waiting indefinitely for approval can use `.init(maximumDuration: .unlimited)` while keeping its byte budget. Provide a cancellation path for such turns. A finite duration must be positive and at most one year. Byte counts must be nonnegative. Invalid values fail before the turn starts.

The runtime enforces duration. The built-in Responses backend enforces the byte budget across retries and model passes. Custom backends implement their own byte accounting. Limits stay local and do not change the model input. [Structured recovery](structured-request-recovery.md) has a separate execution lifetime.

### Stream diagnostics

Inspect `error.interruption?.stream` on an `AgentRuntimeError`. When a deadline interrupts an active Responses stream, the error still reports `executionLimit == .duration`. Caller cancellation still throws `CancellationError`. Enable the backend's `.network` logs at `.info` to receive a summary for each attempt, including success and cancellation.

- `elapsedSeconds` measures time since the HTTP attempt started. `lastTextDeltaElapsedSeconds` uses the same clock and is absent until a text delta arrives.
- `receivedBytes` measures HTTP body bytes read by the SDK including SSE framing. It excludes headers and may differ from network traffic counters. An in-flight snapshot can omit the current unflushed chunk of up to 4 KiB.
- `eventCounts` counts decoded events before sequence filtering. It includes up to 32 unfamiliar type names of 1–96 ASCII letters, digits, dots, underscores or hyphens. Other names share the `<other>` bucket. Counts exclude comments and malformed data. A sequence cursor does not measure the number of deltas.

The summary contains no response text. More detailed debug and verbose payload logging remains separate.

### Typed request context

If you need to send host-app context or fulfillment policy separately from human prompt text, use `Request` with `context` and `options`. CodexKit keeps both in developer-message space so the model can see them without pretending they are user-authored text.

- `context`
  Optional authoritative machine context for the turn.
- `options`
  Optional fulfillment policy for the turn. Use this to describe how lookup, retrieval, or enrichment work should be performed.
- `response:`
  The typed response contract CodexKit transmits, validates, and decodes.

```swift
struct PlannerContext: Codable, Sendable {
    let objective: String
    let customerTier: String
}

let draft = try await runtime.send(
    try Request(
        text: "Draft a response for the delayed package.",
        context: PlannerContext(
            objective: "Resolve the shipping complaint quickly.",
            customerTier: "plus"
        ),
        contextSchemaName: "PlannerContext"
    ),
    in: thread.id,
    response: ShippingReplyDraft.self
)
```

### Request options

For retrieval-style workflows, `options` can carry app-owned declarative requirements that render into fulfillment instructions:

```swift
protocol NaturalLanguageRenderable {
    var naturalLanguage: String { get }
}

protocol RequestMode: NaturalLanguageRenderable, Sendable { }
protocol RequestRequirement: NaturalLanguageRenderable, Sendable { }

struct NutritionProfile: Codable, Sendable {
    let dietaryGoal: String
    let allergies: [String]
}

enum DietPlanningMode: RequestMode {
    case planning

    var naturalLanguage: String {
        "Plan a healthy diet recommendation tailored to the known nutrition profile."
    }
}

enum DietRequirement: RequestRequirement {
    case proteinTarget
    case fiberTarget
    case mealIdeas

    var naturalLanguage: String {
        switch self {
        case .proteinTarget:
            "Recommend meals that support a high-protein diet."
        case .fiberTarget:
            "Include foods that help increase daily fiber intake."
        case .mealIdeas:
            "Suggest practical breakfast, lunch, and dinner ideas."
        }
    }
}

struct DietPlanningOptions: RequestOptionsRepresentable {
    let mode: DietPlanningMode
    let requirements: [DietRequirement]
}

struct HealthyDietPlan: AgentStructuredOutput {
    let summary: String
    let breakfast: String
    let lunch: String
    let dinner: String

    static let responseFormat = AgentStructuredOutputFormat(
        name: "healthy_diet_plan",
        description: "A healthy diet recommendation tailored to the user's needs.",
        schema: .object(
            properties: [
                "summary": .string(),
                "breakfast": .string(),
                "lunch": .string(),
                "dinner": .string(),
            ],
            required: ["summary", "breakfast", "lunch", "dinner"],
            additionalProperties: false
        )
    )
}

let dietPlan = try await runtime.send(
    try Request(
        text: "Create a healthy diet plan for this week.",
        context: NutritionProfile(
            dietaryGoal: "Lose weight while maintaining energy",
            allergies: ["peanuts"]
        ),
        options: DietPlanningOptions(
            mode: .planning,
            requirements: [.proteinTarget, .fiberTarget, .mealIdeas]
        )
    ),
    in: thread.id,
    response: HealthyDietPlan.self
)
```

That request is sent conceptually as:

```text
Developer message: context
{"dietaryGoal":"Lose weight while maintaining energy","allergies":["peanuts"]}

Developer message: turn policy
Mode: Plan a healthy diet recommendation tailored to the known nutrition profile.
Requirements:
- Recommend meals that support a high-protein diet.
- Include foods that help increase daily fiber intake.
- Suggest practical breakfast, lunch, and dinner ideas.

User message
Create a healthy diet plan for this week.

Response contract
Return the final result serialized as `HealthyDietPlan`.
```

### Typed replies

For App Intents, share flows, widgets, or other non-chat surfaces, `CodexKit` can return a typed value directly from `send`:

```swift
let summary = try await runtime.send(
    Request(text: "Summarize the latest thread activity."),
    in: thread.id
)
```

### Ephemeral turns

Use `executionMode: .ephemeral` when a turn should be fast and transient. Ephemeral turns still stream events, run tools, and decode structured output, but they do not replay prior thread history, compact context, write transcript/history records, update thread pending state, or capture memories:

```swift
let quickSummary = try await runtime.send(
    Request(
        text: "Summarize this notification payload.",
        executionMode: .ephemeral
    ),
    in: thread.id
)
```

Ephemeral turns may still retrieve and inject configured memory. Here, “capture memories” means
automatic memory writes from the completed transcript, which remain disabled for ephemeral work.

### Per-request behavior

More specific personas replace less specific ones: a thread persona replaces the runtime/backend personality, and `personaOverride` replaces both for one request.

Provide `personaOverride` when a transient execution agent should use a request-local personality:

```swift
let browserPersona = AgentPersonaStack(layers: [
    .init(
        name: "reservation_browser_automation_loop",
        instructions: "Complete the browser task deterministically. Return only the structured outcome."
    )
])

let decision = try await runtime.send(
    Request(
        text: "Inspect the current reservation page and choose the next action.",
        executionMode: .ephemeral,
        personaOverride: browserPersona
    ),
    in: thread.id,
    response: ReservationPageDecision.self
)
```

Request overrides replace inherited behavior for that turn: `personaOverride` replaces the runtime/thread persona, and `skillSelection: .replace(...)` replaces thread skills. Use `skillSelection: .append(...)` to keep thread skills and add request-local skills.

### Structured output schemas

Structured output is schema-driven and decoded into your `Decodable` type:

```swift
struct ShippingReplyDraft: AgentStructuredOutput {
    let subject: String
    let reply: String
    let urgency: String

    static let responseFormat = AgentStructuredOutputFormat(
        name: "shipping_reply_draft",
        description: "A concise shipping support reply draft.",
        schema: .object(
            properties: [
                "subject": .string(),
                "reply": .string(),
                "urgency": .string(enum: ["low", "medium", "high"]),
            ],
            required: ["subject", "reply", "urgency"],
            additionalProperties: false
        )
    )
}

let draft = try await runtime.send(
    Request(text: "Draft a response for the delayed package."),
    in: thread.id,
    response: ShippingReplyDraft.self
)
```

### Optional local repair

Use the `repair` overload when your app can correct a specific formatting
defect locally. This example removes an exact Markdown fence and rejects other
failures. Standard one-shot calls remain strict.

```swift
let result = try await runtime.send(
    Request(text: "Draft a shipping reply."), in: thread.id,
    response: ShippingReplyDraft.self
) { raw, failure in
    let prefix = "```json\n"
    let suffix = "\n```"
    guard raw.hasPrefix(prefix), raw.hasSuffix(suffix) else { throw failure }
    return String(raw.dropFirst(prefix.count).dropLast(suffix.count))
}
let draft = result.value
```

The synchronous callback runs at most once after successful turn completion
if JSON decoding, schema validation or typed decoding fails. It receives the
original text and error. Keep the callback local and free of side effects.
The runtime validates and decodes the replacement without another generation
or tool call. The result exposes `wasRepaired` and `originalError`. A failed
repair throws `AgentStructuredRepairFailure` with both errors.

History retains the assistant's original text. The structured metadata stores
the validated value and marks successful repairs with `locallyRepaired == true`.
An interrupted turn or explicit provider refusal cannot trigger repair.

### Streaming structured output

If you want streamed prose and typed machine output in the same turn, use the streaming overload:

```swift
let stream = try await runtime.stream(
    Request(text: "Draft a response for the delayed package."),
    in: thread.id,
    response: ShippingReplyDraft.self,
    options: .init(required: true)
)

for try await event in stream {
    switch event {
    case let .assistantMessageDelta(_, _, delta):
        print("visible:", delta)
    case let .structuredOutputPartial(snapshot):
        print("partial:", snapshot)
    case let .structuredOutputCommitted(snapshot):
        print("final:", snapshot)
    default:
        break
    }
}
```

The structured payload is delivered out-of-band from assistant prose. CodexKit keeps request-time structured metadata separate from runtime instructions, strips its internal framing before emitting text deltas or committed assistant messages, and persists the final committed payload metadata with the assistant message for later restore/inspection.

One-shot structured replies use the Responses `json_schema` format. Streamed structured replies use a framed JSON block alongside prose. Both paths validate the declared schema locally before accepting output.

If you need something more specialized, `AgentStructuredOutputFormat` still supports a raw-schema escape hatch via `rawSchema: JSONValue`.

## Image Attachments

For labeled comparisons, pass ordered parts. The Swift Responses backend keeps
each text and image part in the supplied order.

```swift
let parts: [AgentInputPart] = [
    .text("Before"), .image(before),
    .text("After"), .image(after),
    .text("What changed?")
]
let reply = try await runtime.send(Request(parts: parts), in: thread.id)
```

Use `message.parts` to render the same order after restore. The compatibility
view joins text with newlines and lists images separately. Assigning to
`text` or `images` resets the layout to text followed by images. To steer
an active turn, use `execution.steer(parts:)` or
`runtime.steer(parts:in:expectedTurnID:)`. Cloud's prepared text route still
accepts text only.

Set `estimateOriginalImageTokens = true` on your
`AgentContextCompactionConfiguration` to estimate original-detail image costs
from 32-by-32 pixel patches. The estimate caps at 10,000 tokens per image and
uses that cap when dimensions are unavailable. Other detail settings retain
the existing estimates. Provider usage takes precedence for the covered
portion of provider history. This option changes local estimates only.

`CodexKit` supports:

- user text + image attachments
- image-only messages
- persisted image attachments in runtime state
- assistant image attachments returned by backend content
- hosted Responses image generation results

```swift
let imageData: Data = ...

let stream = try await runtime.stream(
    Request(
        text: "Describe this image",
        images: [.jpeg(imageData)]
    ),
    in: thread.id
)
```

Custom tools can also return image URLs via `ToolResultContent.image(URL)`, and `CodexKit` attempts to hydrate those into assistant image attachments for chat rendering.

Image bytes are externalized from runtime state. Attachments are written to flat files under the runtime attachment directory, while SQLite and Realm store the attachment id, MIME type, relative storage key, and any generation metadata. On restore, `CodexKit` follows that storage key and reloads the bytes into `AgentImageAttachment`.

For hosted image generation, enable the Responses image generation tool on the backend:

```swift
let backend = CodexResponsesBackend(
    configuration: CodexResponsesBackendConfiguration(
        enableImageGeneration: true
    )
)
```

Generated `image_generation_call` items with a base64 `result` are converted into assistant `AgentImageAttachment` values so existing transcript rendering and persistence paths work without app-defined tool plumbing. The result can arrive while the item status is still `"generating"`, so apps should use the presence of `images` rather than status text to decide whether there is something renderable.

### Standalone image generation

The default `AgentImageGenerationClient` follows Codex's bundled image tool. It
calls `/backend-api/codex/images/generations` or `/images/edits` directly, with
`gpt-image-2`, automatic quality and dimensions, and PNG output. No plugin or chat
model selection is required. These defaults follow the inspected upstream source;
account availability still depends on the service.

```swift
let client = AgentImageGenerationClient()
let images = try await client.generate(
    prompt: "Draw a watercolor tree with a transparent background",
    session: session,
    options: .init(transparentBackground: true)
)
let dimensions = images.first?.pixelSize // Actual decoded pixels.
let imageRequestID = images.first?.diagnostics?.imageRequestID
let generationID = images.first?.diagnostics?.generationID

let edited = try await client.edit(
    images: referenceImages,
    prompt: "Turn these references into a watercolor illustration",
    session: session,
    options: .init(transparentBackground: true)
)
```

Editing accepts up to five PNG, JPEG, or WebP references, totaling at most 32 MiB.
Transparency defaults to false (opaque). The SDK returns original PNG bytes after
validating the complete HTTP response and image data; malformed, partial, empty,
and failed results throw. A valid JSON prefix is not completion: the HTTP body
must finish without a transport error. Response ingestion and decoded output are
bounded. The client makes one request with no automatic retries or additional
elapsed-time generation deadline. The application's URLSession transport timeouts
still apply; cancel the Swift task to stop an in-flight request.

`pixelSize` is output-only and reads actual dimensions without resizing or cropping.
It is also available on ordinary chat attachments. There is no request-side size
API; old serialized `size` fields are ignored. The internal Images request sends
`size: "auto"`, matching Codex. Earlier [live size observations](image-generation-sizes.md)
apply to the Responses route, not this dedicated endpoint.

Successful results expose `diagnostics` with client, HTTP, image-service, and
optional generation IDs. Errors expose `AgentRuntimeError.imageGeneration` and
retain HTTP status, provider code/type, and the provider's explanation. An
image-specific allowance failure uses `imageGenerationUsageLimitExceeded` and
supplies `usageLimit.resetsAt` when available; nil means unknown. The SDK does not
log requests, credentials, photos, or raw provider bodies. Applications should
avoid logging arbitrary provider explanation text or image payloads.

```swift
do {
    _ = try await client.generate(prompt: prompt, session: session)
} catch let error as AgentRuntimeError {
    if let limit = error.imageGeneration?.usageLimit {
        // Present limit.resetsAt when supplied; let the user decide when to retry.
    }
    // Correlate support reports using error.imageGeneration?.imageRequestID.
}
```

#### Compatibility with the Responses image tool

The existing explicit configuration initializer retains the Responses route and
its selected chat model, optional image model (including nil), quality, format,
and SSE completion semantics:

```swift
let compatibilityClient = AgentImageGenerationClient(configuration: .init(
    model: selectedModel,
    imageModel: nil
))
let images = try await compatibilityClient.generate(prompt: prompt, session: session,
    options: .init(outputFormat: .jpeg, quality: .low))
```

This is an explicit compatibility path, not an automatic fallback. Use
`.codexImages(baseURL:originator:extraHeaders:)` when customizing the dedicated
backend. The default dedicated path rejects non-auto quality, non-PNG format, or
an action inconsistent with the called method, before sending anything. It never
silently changes the meaning of an explicit Responses configuration. Transparency
is supported on the dedicated path; requesting it on the compatibility path fails
locally. The demos expose only the built-in path's controls.

When the backend includes generation details, they are available on `AgentImageAttachment.generationMetadata`:

```swift
if let image = message.images.first,
   let metadata = image.generationMetadata {
    print(metadata.revisedPrompt ?? "")
    print(metadata.size ?? "")
    print(metadata.quality ?? "")
}
```

The attachment remains the stable app-facing shape:

```swift
for image in message.images {
    render(data: image.data, mimeType: image.mimeType)
}
```

### Structured validation and backend completion

`send(..., response:)`, `sendWithSummary(..., response:)`, and `stream(..., response:)` check the declared schema before starting a turn. It validates JSON before decoding into the Swift output type or storing/emitting a structured commit. This enforces enums, required properties, and `additionalProperties`, even when Swift decoding alone would accept the value. Partial snapshots relax missing-required and minimum-size checks; type, enum, additional-property, and maximum-size checks still apply. A partial must also decode into the requested Swift type to be emitted.

One-shot replies also decode into the requested Swift type before the assistant message is saved or the turn is marked successful. Schema or decoding failures fail the turn and do not commit the invalid reply. Explicit `.commentary` messages may contain prose; at least one valid non-commentary response is required. The caller receives the already-decoded value, preserving custom decoder behavior and integer precision. One-shot JSON payloads are limited to 4 MiB.

All `JSONSchema` builder cases are supported. Raw schemas use the same supported subset for one-shot and streaming output, including Boolean schemas and these assertion keywords:

- `type`, `properties`, `required`, `additionalProperties`, `items`, `enum`, `const`
- `anyOf`, `oneOf`, `allOf`, `not`, `$defs`, `definitions`, and root-local JSON-pointer `$ref`
- `minimum`, `maximum`, `exclusiveMinimum`, `exclusiveMaximum`, `multipleOf`
- `minLength`, `maxLength`, `minItems`, `maxItems`, `uniqueItems`, `minProperties`, `maxProperties`

Common annotations (`$schema`, `$id`, `$comment`, `title`, `description`, `default`, `examples`, `deprecated`, `readOnly`, `writeOnly`) do not assert validity. Other keywords, including `pattern`, `format`, and remote references, are rejected rather than silently ignored. This is a supported subset, not a complete JSON Schema implementation. Validation has nesting/work bounds; the built-in framed-stream parser also caps a structured payload at 4 MiB and avoids decoding every incomplete prefix.

Custom backends must emit a valid `turnCompleted` event for a successful turn. EOF alone is insufficient, including after an assistant message: `send` and both stream forms fail with `turn_summary_missing`, and persistent turns move to failed status.

Backends that start network requests asynchronously can supply `waitUntilReady` in the full `AgentTurnStream` initializer. Resolve readiness once the initial request is accepted, before publishing response content or starting tool effects. Fail readiness only when it is safe for the runtime to recover/retry the initial request. Once ready, later failures belong to the event stream and must not cause whole-turn replay. The default readiness handler returns immediately for existing custom backends.

### Image request progress

`AgentImageGenerationClient.generate` and `edit` accept an optional async
`onProgress` callback. The default Codex Images route reports `.requesting`,
`.receiving`, `.decoding`, and `.completed`. These are transport/validation stages,
not generation percentages. For an optional percentage display, use
`AgentImageGenerationEstimate.percent(elapsedSeconds:)` and label it "Estimated".
It follows the desktop elapsed-time curve and caps at 99; stop it on completion,
failure, or cancellation.
See the [upstream audit](upstream-image-runtime-2026-10-27.md) for endpoint limits.
