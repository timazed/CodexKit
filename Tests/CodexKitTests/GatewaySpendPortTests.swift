@testable import CodexKit
import XCTest

final class GatewaySpendPortTests: XCTestCase {
    override func setUp() async throws { await TestURLProtocol.reset() }
    override func tearDown() async throws { await TestURLProtocol.reset() }

    func testGatewayCapPreservesGuidanceAndStopsRetriesDespiteAdvice() async throws {
        for message in ["Contact your admin at https://example.test/access\nRequest an increase.", "   "] {
            let body = try JSONSerialization.data(withJSONObject: ["error": ["code": "spend_limit_reached",
                "type": "usage_limit_reached", "message": message]])
            await TestURLProtocol.enqueue(.init(statusCode: 429, headers: ["Retry-After": "1"], body: body))
            await TestURLProtocol.enqueue(.init(body: streamedCompactionReply(), inspect: { _ in XCTFail("Spend cap must not retry") }))
            let backend = CodexResponsesBackend(configuration: .init(requestRetryPolicy: .init(maxAttempts: 3)), urlSession: makeTestURLSession())
            do {
                _ = try await backend.compactContext(thread: .init(id: "thread"), effectiveHistory: [], instructions: "", tools: [], session: demoSession())
                XCTFail("Expected spend cap")
            } catch let error as AgentRuntimeError {
                XCTAssertEqual(error.code, "gateway_spend_limit_exceeded")
                XCTAssertTrue(error.http?.isGatewaySpendLimitExceeded == true)
                XCTAssertEqual(error.message, message == "   " ? "You've reached your spend limit. Contact your administrator for more access." : message)
                XCTAssertFalse(AgentRecoveryRetryPolicy(retryableProviderCodes: ["spend_limit_reached"]).canReplace(error))
                XCTAssertEqual(try JSONDecoder().decode(AgentRuntimeError.self, from: JSONEncoder().encode(error)), error)
            }
            await TestURLProtocol.reset()
        }
        XCTAssertFalse(AgentHTTPFailure(statusCode: 503, providerCode: "spend_limit_reached", providerType: "usage_limit_reached").isGatewaySpendLimitExceeded)
        XCTAssertFalse(AgentHTTPFailure(statusCode: 429, providerCode: "spend_limit_reached", providerType: "other").isGatewaySpendLimitExceeded)
    }

    func testFinalRateLimitGuidanceReachesSamplingAndCompaction() async throws {
        for compact in [false, true] {
            await TestURLProtocol.reset()
            await TestURLProtocol.enqueue(.init(statusCode: 429, headers: ["Retry-After": "2"], body: Data()))
            let backend = CodexResponsesBackend(configuration: .init(requestRetryPolicy: .disabled), urlSession: makeTestURLSession())
            do {
                if compact {
                    _ = try await backend.compactContext(thread: .init(id: "thread"), effectiveHistory: [], instructions: "", tools: [], session: demoSession())
                } else {
                    let stream = try await backend.beginTurn(thread: .init(id: "thread"), history: [], message: Request(text: "Hello"),
                        instructions: "", responseFormat: nil, streamedStructuredOutput: nil, tools: [], session: demoSession())
                    for try await _ in stream.events {}
                }
                XCTFail("Expected final rate limit")
            } catch let error as AgentRuntimeError {
                XCTAssertNotNil(error.http?.retryAt)
                XCTAssertTrue(error.message.contains("Try again at "))
                XCTAssertTrue(error.message.contains("UTC"))
                XCTAssertEqual(try JSONDecoder().decode(AgentRuntimeError.self, from: JSONEncoder().encode(error)), error)
            }
        }
    }

    func testGatewayFailureAndRateLimitsSurviveRuntimePersistence() async throws {
        let store = InMemoryRuntimeStateStore()
        let backend = CodexResponsesBackend(urlSession: makeTestURLSession())
        let runtime = try makeHistoryRuntime(backend: backend, approvalPresenter: AutoApprovalPresenter(), stateStore: store)
        _ = try await runtime.restore()
        _ = try await runtime.useSession(demoSession())
        let thread = try await runtime.createThread()
        await TestURLProtocol.enqueue(.init(statusCode: 429,
            headers: ["x-codex-primary-used-percent": "100", "x-codex-primary-window-minutes": "300"],
            body: Data(#"{"error":{"type":"usage_limit_reached","code":"spend_limit_reached","message":"Contact administrator"}}"#.utf8)))
        do { _ = try await runtime.send(Request(text: "Go"), in: thread.id); XCTFail("Expected spend limit") }
        catch let error as AgentRuntimeError { XCTAssertEqual(error.code, "gateway_spend_limit_exceeded") }
        let saved = try await store.loadState()
        let encoded = String(decoding: try JSONEncoder().encode(saved), as: UTF8.self)
        XCTAssertTrue(encoded.contains("gateway_spend_limit_exceeded"))
        XCTAssertTrue(encoded.contains("Contact administrator"))
        let limits = try await runtime.rateLimits()
        XCTAssertEqual(limits.first?.primary?.usedPercent, 100)
    }

    func testRateLimitDeadlineSurvivesPersistenceAndRepeatedPresentation() throws {
        let response = try XCTUnwrap(HTTPURLResponse(url: URL(string: "https://example.test")!, statusCode: 429,
            httpVersion: nil, headerFields: ["Retry-After": "2.2"]))
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let failure = AgentHTTPFailure(response: response, now: now)
        XCTAssertEqual(try XCTUnwrap(failure.retryAt).timeIntervalSince1970, now.timeIntervalSince1970 + 2.2, accuracy: 0.001)
        let error = AgentRuntimeError(code: .responsesStreamFailed, message: "Limited", http: failure).withTerminalRateLimitGuidance()
        XCTAssertTrue(error.message.contains("2023-11-14 22:13:23 UTC"))
        let restored = try JSONDecoder().decode(AgentRuntimeError.self, from: JSONEncoder().encode(error))
        XCTAssertEqual(restored.withTerminalRateLimitGuidance(), error)
        let old = try JSONDecoder().decode(AgentHTTPFailure.self, from: Data(#"{"statusCode":429}"#.utf8))
        XCTAssertNil(old.retryAt)
        let unknown = AgentRuntimeError(code: .responsesStreamFailed, message: "Limited", http: old).withTerminalRateLimitGuidance()
        XCTAssertTrue(unknown.message.contains("Try again later"))
        let quota = AgentRuntimeError(code: .quotaExceeded, message: "Quota", http:
            .init(statusCode: 429, providerCode: "insufficient_quota", retryAfter: 10))
        XCTAssertEqual(quota.withTerminalRateLimitGuidance(), quota)
    }
}
