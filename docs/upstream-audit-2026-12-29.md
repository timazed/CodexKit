# CodexKit upstream review, 29 December 2026

**Ship two correctness fixes first.** A rejected catalog can still inform model selection, and a stronger-sign-in error can disappear from an otherwise valid stream. Both reproduced offline. Keep the fixes independent of the CI changes. The first feature I would add afterward is ordered text and image input.

## Scope and evidence

Compared CodexKit 2.5.0 (`9b2637a`) plus the local ETag port (`79cb9b9`) against the sibling codex-src checkout. The time-based upstream range is `8b7448bd1..cfbdbdcc4`, starting at the last upstream revision before the release commit. This is a review of the 675-commit change inventory and selected implementation and test diffs, not a line-by-line review of all 3,021 changed files. Of those commits, 192 touched core/src, 22 touched codex-api/src or models-manager/src, and 128 touched the SDKs. Counts overlap.

The Swift runtime owns turns, tools, storage and model selection. Cloud executes a prepared request once. App-server APIs can suggest Swift features, but putting thread state or implicit retries in Cloud would change its contract.

## Patch 1 — honor model discovery denials

Upstream `69820490a` and `2a2b04163`. See [discovery](../Sources/CodexKit/Runtime/CodexModelDiscovery.swift), [selection](../Sources/CodexKit/Runtime/CodexModelSelection.swift) and [window lookup](../Sources/CodexKit/Runtime/CodexResponsesBackend.swift).

* **Observed.** Seed a synthetic model with a 12,345-token window. Force a refresh returning 401 or 403. Both refreshes throw, but a subsequent cached-only query still reports the row as fresh and window lookup returns 12,345. This is stale metadata, not evidence that the server permits inference.
* **Additional exposure from code review.** Preferred discovery propagates 401 but can fall back on 403. Selection reads cached capabilities directly. A single last-used catalog account determines window lookup. A delayed success or 304 can race a newer denial across actor suspension points.
* **Port.** Invalidate only the rejected session binding on 401/403, including row tags, and propagate the error through existing authentication handling. Prevent earlier requests from reinstalling data after denial. Preserve bundled offline defaults as unverified and allow a later successful authenticated refresh to recover. Keep transient network and 5xx fallback. Resolve windows for the correct binding when sharing a backend.
* **Acceptance.** Test preferred, forced and cache-only reads, two accounts with different windows, delayed 200/304 after denial, subsequent sign-in and 5xx fallback. Never send a revoked ETag on the first recovery fetch.

The local ETag port intentionally revalidates on the next discovery call. Upstream refreshes during the turn. Keep lazy refresh, but ensure explicit selection and context sizing have a defined policy for stale rows. A matching per-model tag cannot renew unrelated rows. Picker notifications (`44a0abce8`) can wait for a host that needs them.

## Patch 2 — preserve stronger-sign-in failures

Upstream `71f031f48`. See [denial classification](../Sources/CodexKit/Runtime/AgentHTTPFailure.swift), [SSE parsing](../Sources/CodexKit/Runtime/CodexResponsesTransport.swift), [recovery](../Sources/CodexKit/Runtime/AgentRecoveryStatus.swift) and [Cloud diagnostics](../packages/codexkit/src/failure-policy.ts).

* **Observed.** The Swift text parser returns nil for a standalone `error` carrying `daybreak_red_strong_session_required`. The HTTP retry predicate permits a 403 when a caller explicitly includes 403 in the retry policy. This does not imply default HTTP retries. The Images parser already accepts all error events.
* **Port.** Classify this exact code as terminal for HTTP 403 and statusless stream failures, represented internally by 200. Preserve useful provider guidance or give a sign-in instruction. Keep 503 under ordinary retry policy. Do not broaden the rule to all 403s or otherwise unknown SSE events.
* **Acceptance.** Cover flat and nested errors, `response.failed`, a misleading later completion, retry headers, custom retry policies, structured replacement and compaction fallback. Existing HTTP 403 guards already protect some paths. Verify statusless failures too.
* **Cloud.** [ResponseConsumer](../packages/codexkit/src/response.ts) already fails on error events. Add the exact code to sanitized diagnostics and classify it as an authentication issue. Test redaction and one POST. Never forward arbitrary provider text.

## Next engineering work

| Priority | Upstream evidence | CodexKit decision and proof required |
| --- | --- | --- |
| High | `7ada251c7` | Test stalled upload, headers and trickling error bodies in [generation](../Sources/CodexKit/Runtime/CodexResponsesTransport.swift) and [compaction](../Sources/CodexKit/Runtime/CodexResponsesCompactionTransport.swift). Swift sets a request timeout but lacks an explicit shared setup deadline. Preserve HTTP status, request ID and retry guidance if the body stalls. End the setup deadline at successful headers. Prove a healthy long stream survives. Keep Cloud caller cancellation and its documented long-image behavior. |
| High | `d66344e07`, `2224f4555`, `137c8858b` | [Turn runner](../Sources/CodexKit/Runtime/CodexResponsesTurnRunner.swift) drains after a pass, before asynchronous request preparation. Test steering arriving during a suspended image availability check. Recheck before a continuation's first send if needed. Never reorder the opening prompt, mutate a replay, double-acknowledge input or spend an extra pass rebuilding. Per-execution control already exists. |
| Medium | `753549cc3` | Mirror the effective originator in Responses `client_metadata.originator` for compatible routes. Resolve extra-header overrides consistently. Encode before hashing a prepared request. Verify direct and remote bytes, old prepared requests and custom endpoints. [Cloud](../packages/codexkit/src/request.ts) must forward the original body unchanged. |
| Medium | `70f58da0d`, `0fc835be7`, `d8fb53f84` | Unify estimates before adopting dimension-based accounting. [Message estimates](../Sources/CodexKit/Runtime/AgentThreadModels.swift) charge 512 characters per image and [provider estimates](../Sources/CodexKit/Runtime/CodexContextUsage.swift) charge 4,000. These are different representations. Test the same image before and after persistence, repeated references, missing dimensions, usage boundaries and model switches. Keep explicit thresholds and start with opt-in prepared dimensions. |
| Medium | `798d8a3b6`, `b5bd72bf0`, `9548fd7bc` | Benchmark repeated tool serialization and connection reuse before adding complexity. Swift already shares URLSession. Measure allocations and handshake counts on multi-pass turns. Never delay terminal delivery to drain the body or read an unbounded tail. |

## Feature backlog in recommended order

1. **Ordered multimodal input** (`3ced93353`). [Request](../Sources/CodexKit/Runtime/AgentRequest.swift) has one string and an image array. [Encoding](../Sources/CodexKit/Runtime/CodexResponsesBackend+Models.swift) sends text before all images. Offer ordered parts for comparisons such as “before”, image A, “after”, image B. Preserve today’s initializer and old records. Verify ordering through steering, history, compaction and restore. Cloud text execution currently rejects image input.
2. **Optional local structured repair** (`7cff95a6c`, `9e3eebc42`). Permit one host-supplied repair after a completed invalid JSON result. Revalidate the schema and Swift type, preserve the original diagnostics and mark repaired values. Never repeat tools or generation. Keep strict rejection by default and exclude provider refusals and incomplete streams.
3. **Explicit host isolation** (`4f723cfc9`, `1254da8f1`). Thread personas and skills already provide persistent guidance. Consider a fresh ephemeral mode with explicit instructions and allowed tools when apps need predictable isolation from inherited memory, skills and history. Test compiled requests for leakage. Avoid a second instruction precedence system.
4. **Image storage experiment** (`015531aff`, `1aaa68fa1`, `f12b2a89f`). Measure duplicate image bytes, history page latency and peak memory first. If significant, use optional content-addressed blobs with lazy reads, account isolation, transactional ownership, deletion/redaction and migration tests. Retain inline decoding across file, SQLite and Realm stores.
5. **Host conveniences** (`a75f23f4b`, `d67252e74`, `1615ee78a`, `b4e9f295c`). Queueing next-turn context, tags, archive and forms are useful app features. Prefer request composition and app-defined tools until multiple hosts need shared persistence or UI. Keep untrusted queued text at user authority.

## Already covered or intentionally deferred

* **Catalog.** Upstream models.json did not change in this range. Compared all 15 upstream rows to [the independent Swift fixture](../Tests/CodexKitTests/CodexCurrentModelSupportTests.swift) by slug, default and supported efforts, window, modalities, visibility and original image detail. No differences on these fields. GPT-5.5 is deliberately excluded from bundled fallback. Keep the current discovery version absent evidence of a version-gated regression.
* **Model fallback** (`10a4808c1`, `e4539ac48`). Selection already falls back to known capabilities for omitted rows. Preserve unknown slugs without promising unconfirmed capabilities or borrowing upstream system prompts.
* **Compaction** (`78fb2490c`, `1a9bbd441`, `9cba57fcb`, `68d94e49b`). [Pre-turn checks](../Sources/CodexKit/Runtime/AgentRuntime+ContextCompaction.swift) already include pending user text. The Rust async suffix and generated summarization prompt have different semantics from local checkpoints.
* **SDK parity** (`fbcfc5c19`, `a9283be1c`, `f664482ef`, `9e7ae8456`). Swift already has steering, interruption, approval gates and bounded parallel tools. Test late input and final-answer selection, but avoid copying WebSocket retry behavior into a runtime that restricts replay after output. Keep price tables host-owned until an authoritative pricing source exists.
* **Internal and provider-specific behavior.** Defer sampling dependency metadata (`b4ae4c968`) because it is gated upstream and requires reliable predecessor tracking. Keep provider denials terminal. Do not silently switch models or infer access programs (`3a4cca3ab`, `574acea86`). Defer gateway OAuth, MCP server management, sandbox, CLI launcher, TUI, realtime and hosted-agent features until CodexKit owns those transports.

## Reproduction

These two temporary XCTest probes ran against `ac4f1b7` using TestURLProtocol and synthetic data. All six assertions targeting the gaps failed as described above. No live provider calls were made. The probe is included here so the next patch can convert it into permanent regression coverage. Other recommendations are source-review findings or experiments, not reproduced failures.

Save this block as `Tests/CodexKitTests/UpstreamAuditProbeTests.swift` in a scratch checkout and run `swift test --filter UpstreamAuditProbeTests`.

```swift
@testable import CodexKit
import XCTest

final class UpstreamAuditProbeTests: XCTestCase {
    func testCatalogDenial() async throws {
        for status in [401,403] {
            await TestURLProtocol.reset()
            let backend = CodexResponsesBackend(configuration: .init(), urlSession: makeTestURLSession())
            let session = demoSession()
            await TestURLProtocol.enqueue(.init(body: Data(#"{"models":[{"slug":"audit-model","visibility":"list","context_window":12345}]}"#.utf8)))
            _ = try await backend.listModels(session: session)
            await TestURLProtocol.enqueue(.init(statusCode: status, body: Data()))
            do {
                _ = try await backend.listModels(session: session, policy: .refresh)
                XCTFail("refresh accepted denial")
            } catch {}
            let cached = try await backend.listModels(session: session, policy: .cachedOnly)
            XCTAssertFalse(cached.models.contains { $0.id == "audit-model" }, "cached after \(status), stale=\(cached.isStale)")
            let window = await backend.modelContextWindowTokenCount(for:"audit-model")
            XCTAssertNil(window, "window after \(status)")
        }
    }
    func testDenial() throws {
        let client = CodexResponsesEventStreamClient(urlSession: makeTestURLSession(), decoder: JSONDecoder(), logger: AgentLogger())
        let code = "daybreak_red_strong_session_required"
        let event = try client.parseStreamEvent(from: .init(event: nil, data: #"{"type":"error","code":"daybreak_red_strong_session_required"}"#))
        XCTAssertNotNil(event, "discarded error")
        let error = AgentRuntimeError(code: .responsesStreamFailed, message: "Denied", http: .init(statusCode: 403, providerCode: code))
        XCTAssertFalse(client.shouldRetry(error, policy: .init(maxAttempts: 3, retryableHTTPStatusCodes: [403])), "403 replay")
    }
}
```
