@testable import CodexKit
import XCTest

// Upstream 513577302, c5cff4335, cc7a62e19: terminal events must not wait for EOF.
final class UpstreamStreamErrorPortTests: XCTestCase {
    func testFailedAndRecognizedErrorEventsFinishHeldOpenConnection() async throws {
        for envelope in ["response.failed", "error"] {
            for code in ["bio_policy", "cyber_policy", "invalid_prompt", "misalignment_policy_violation",
                         "model_not_found", "flex_unavailable", "audio_too_large", "audio_too_short", "invalid_audio",
                         "invalid_audio_data", "invalid_audio_format", "missing_audio_sample_rate",
                         "usage_not_included", "insufficient_quota", "credit_balance_exhausted",
                         "api_key_spend_limit_exceeded", "project_spend_limit_exceeded",
                         "organization_spend_limit_exceeded", "policy_capacity_unavailable", "server_is_overloaded"] {
                let error: [String: Any] = ["code": code, "message": "Provider explanation", "headers": ["Retry-After": "0"]]
                let body: [String: Any] = envelope == "error" ? ["type": envelope, "error": error]
                    : ["type": envelope, "response": ["error": error]]
                let fixture = HeldErrorFixture(data: try JSONSerialization.data(withJSONObject: body))
                HeldErrorProtocol.fixture = fixture
                defer { HeldErrorProtocol.fixture = nil }
                let configuration = URLSessionConfiguration.ephemeral
                configuration.protocolClasses = [HeldErrorProtocol.self]
                let session = URLSession(configuration: configuration)
                defer { session.invalidateAndCancel() }
                let client = CodexResponsesEventStreamClient(urlSession: session, decoder: JSONDecoder(), logger: AgentLogger())
                let finished = XCTestExpectation(description: "Terminal failure \(envelope) \(code)")
                let task = Task {
                    defer { finished.fulfill() }
                    let stream = try await client.streamEvents(request: URLRequest(url: URL(string: "https://example.test/responses")!))
                    var failures = 0
                    for try await event in stream {
                        if case let .failed(error, _) = event.kind {
                            failures += 1
                            XCTAssertEqual(error.http?.providerCode, code)
                            XCTAssertEqual(error.message, "Provider explanation")
                            XCTAssertEqual(error.http?.retryAfter, 0)
                        }
                    }
                    XCTAssertEqual(failures, 1)
                }
                await fulfillment(of: [finished, fixture.stopped], timeout: 3)
                task.cancel() // Bounds cleanup on regression; no socket EOF is ever supplied.
                try await task.value
            }
        }
    }

    func testUnknownStatuslessErrorsAreIgnoredAndRetryHeadersHaveCorrectPrecedence() throws {
        for code in ["future_notification", "rate_limit_exceeded"] {
            let data = try JSONSerialization.data(withJSONObject: ["type": "error", "error": ["code": code]])
            let client = CodexResponsesEventStreamClient(urlSession: makeTestURLSession(), decoder: JSONDecoder(), logger: AgentLogger())
            XCTAssertNil(try client.parseStreamEvent(from: .init(event: nil, data: String(decoding: data, as: UTF8.self))))
        }
        for (nested, expected) in [("7", 7.0), ("invalid", 11), ("-1", 11)] {
            let event = try decode(["type": "error", "headers": ["Retry-After": "11"],
                "error": ["code": "server_is_overloaded", "headers": ["rEtRy-AfTeR": nested]]])
            guard case let .failed(error, _) = event.kind else { return XCTFail("Expected overload") }
            XCTAssertEqual(error.http?.retryAfter, expected)
        }
    }

    func testStatuslessQuotaAndSpendScopesOverrideReplayAndRecovery() throws {
        let client = CodexResponsesEventStreamClient(urlSession: makeTestURLSession(), decoder: JSONDecoder(), logger: AgentLogger())
        for (code, scope) in [("api_key_spend_limit_exceeded", AgentSpendLimitScope.apiKey),
                              ("project_spend_limit_exceeded", .project), ("organization_spend_limit_exceeded", .organization)] {
            for status in [200, 429] {
                let failure = AgentHTTPFailure(statusCode: status, providerCode: code, retryAfter: 0)
                XCTAssertEqual(failure.spendLimitScope, scope)
                XCTAssertTrue(failure.isQuotaExceeded)
                let error = AgentRuntimeError(code: .responsesStreamFailed, message: "limit", http: failure)
                XCTAssertFalse(client.shouldRetry(error, policy: .init(retryableHTTPStatusCodes: [200, 429])))
                XCTAssertFalse(AgentRecoveryRetryPolicy(retryableProviderCodes: [code]).canReplace(error))
            }
            XCTAssertNil(AgentHTTPFailure(statusCode: 500, providerCode: code).spendLimitScope)
        }
        for code in ["bio_policy", "cyber_policy", "invalid_prompt", "usage_not_included", "misalignment_policy_violation"] {
            let event = try decode(["type": "response.failed", "response": ["error": ["code": code, "message": "  "]]])
            guard case let .failed(error, _) = event.kind else { return XCTFail("Expected failure") }
            XCTAssertTrue(error.http?.isTerminalProviderDenial == true)
            XCTAssertFalse(AgentRecoveryRetryPolicy(retryableProviderCodes: [code]).canReplace(error))
            if code != "invalid_prompt" { XCTAssertFalse(error.message.trimmingCharacters(in: .whitespaces).isEmpty) }
        }
    }

    func testTerminalCodesSurviveMalformedOptionalDiagnosticsAndShareQuotaClassification() throws {
        for envelope in ["error", "response.failed"] {
            for code in ["bio_policy", "cyber_policy", "invalid_prompt", "insufficient_quota", "credit_balance_exhausted",
                         "api_key_spend_limit_exceeded", "project_spend_limit_exceeded", "organization_spend_limit_exceeded"] {
                let error: [String: Any] = ["code": code, "type": false, "message": 123, "headers": ["Retry-After": "0"]]
                let value: [String: Any] = envelope == "error" ? ["type": envelope, "error": error]
                    : ["type": envelope, "response": ["error": error]]
                guard case let .failed(failure, _) = try decode(value).kind else { return XCTFail("Expected terminal classification") }
                XCTAssertEqual(failure.http?.providerCode, code)
                XCTAssertNil(failure.http?.providerType)
                XCTAssertFalse(failure.message.isEmpty)
                if failure.http?.isQuotaExceeded == true { XCTAssertEqual(failure.knownCode, .quotaExceeded) }
                else { XCTAssertTrue(failure.http?.isTerminalProviderDenial == true) }
            }
        }
    }

    func testUpstreamInputAndModelRejectionsCannotBeReplayedAndContextErrorsRequireCompaction() {
        let client = CodexResponsesEventStreamClient(urlSession: makeTestURLSession(), decoder: JSONDecoder(), logger: AgentLogger())
        let policy = RequestRetryPolicy(retryableHTTPStatusCodes: [200, 400, 403, 404, 429, 503])
        let cases = [("model_not_found", [200, 400, 403, 404]), ("flex_unavailable", [200, 429]),
                     ("audio_too_large", [200, 400]), ("audio_too_short", [200, 400]), ("invalid_audio", [200, 400]),
                     ("invalid_audio_data", [200, 400]), ("invalid_audio_format", [200, 400]), ("missing_audio_sample_rate", [200, 400]),
                     ("context_length_exceeded", [200, 400])]
        for (code, statuses) in cases {
            for status in statuses {
                let failure = AgentHTTPFailure(statusCode: status, providerCode: code, retryAfter: 0)
                let error = AgentRuntimeError(code: .responsesStreamFailed, message: "Rejected", http: failure)
                XCTAssertFalse(client.shouldRetry(error, policy: policy), "\(code), \(status)")
                if code != "context_length_exceeded" { XCTAssertTrue(failure.isTerminalProviderDenial) }
            }
            let unrelated = AgentRuntimeError(code: .responsesStreamFailed, message: "Proxy error",
                http: .init(statusCode: 503, providerCode: code))
            XCTAssertTrue(client.shouldRetry(unrelated, policy: policy))
        }
    }

    func testTerminalCompactionFailureCannotCommitALocalFallback() async throws {
        for code in ["api_key_spend_limit_exceeded", "project_spend_limit_exceeded", "organization_spend_limit_exceeded",
                     "insufficient_quota", "credit_balance_exhausted", "budget_reached", "bio_policy", "cyber_policy"] {
            await TestURLProtocol.reset()
            let store = InMemoryRuntimeStateStore()
            var thread = AgentThread(id: "thread")
            thread.authenticationBinding = demoSession().binding
            try await store.saveState(.init(threads: [thread],
                messagesByThread: ["thread": [.init(threadID: "thread", role: .user, text: "Preserve this history")]]))
            let runtime = try makeHistoryRuntime(backend: CodexResponsesBackend(urlSession: makeTestURLSession()),
                approvalPresenter: AutoApprovalPresenter(), stateStore: store,
                contextCompaction: .init(isEnabled: true, strategy: .preferRemoteThenLocal))
            _ = try await runtime.restore()
            _ = try await runtime.useSession(demoSession())
            let body = try JSONSerialization.data(withJSONObject: ["type": "response.failed", "response": ["error": ["code": code]]])
            await TestURLProtocol.enqueue(.init(body: Data("data: ".utf8) + body + Data("\n\n".utf8)))
            do {
                _ = try await runtime.compactThreadContext(id: "thread")
                XCTFail("Terminal failure must not become local compaction: \(code)")
            } catch let error as AgentRuntimeError { XCTAssertEqual(error.http?.providerCode, code) }
            let saved = try await store.loadState()
            XCTAssertEqual(saved.messagesByThread["thread"]?.first?.text, "Preserve this history")
            XCTAssertFalse(saved.historyByThread["thread", default: []].contains { $0.item.isCompactionMarker })
        }
        await TestURLProtocol.reset()
    }

    private func decode(_ value: [String: Any]) throws -> CodexResponsesStreamEvent {
        try JSONDecoder().decode(CodexResponsesEventPayload.self, from: JSONSerialization.data(withJSONObject: value)).event
    }
}

private final class HeldErrorFixture: @unchecked Sendable {
    let data: Data
    let stopped = XCTestExpectation(description: "Held connection cancelled")
    init(data: Data) { self.data = data }
}

private final class HeldErrorProtocol: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var stored: HeldErrorFixture?
    static var fixture: HeldErrorFixture? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
    private var current: HeldErrorFixture?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let fixture = Self.fixture else { return }
        current = fixture
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200,
            httpVersion: nil, headerFields: ["Content-Type": "text/event-stream"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("data: ".utf8) + fixture.data + Data("\n\n".utf8))
    }
    override func stopLoading() { current?.stopped.fulfill() }
}
