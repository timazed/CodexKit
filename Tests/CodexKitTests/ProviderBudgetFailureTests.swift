@testable import CodexKit
import XCTest

final class ProviderBudgetFailureTests: XCTestCase {
    override func setUp() async throws { await TestURLProtocol.reset() }
    override func tearDown() async throws { await TestURLProtocol.reset() }

    func testBudgetFailureIsTerminalDespiteRetryHeadersAndCustomRecoveryPolicy() async throws {
        await TestURLProtocol.enqueue(.init(statusCode: 503, headers: ["Retry-After": "0"],
            body: Data(#"{"error":{"code":"budget_reached","message":"Budget reached"}}"#.utf8)))
        await TestURLProtocol.enqueue(.init(body: Data(), inspect: { _ in XCTFail("Budget must not retry") }))
        let error = try await failure()
        XCTAssertTrue(error.http?.isSessionBudgetExceeded == true)
        XCTAssertEqual(error.retry?.isRetryable, false)
        XCTAssertFalse(AgentRecoveryRetryPolicy(retryableProviderCodes: ["budget_reached"]).canReplace(error))
    }

    func testStreamingBudgetFailureIgnoresLaterCompletion() async throws {
        await TestURLProtocol.enqueue(.init(body: Data("""
        data: {"type":"error","code":"budget_reached","message":"Budget reached"}

        data: {"type":"response.completed","response":{"id":"should-not-complete"}}

        """.utf8)))
        let error = try await failure()
        XCTAssertTrue(error.http?.isSessionBudgetExceeded == true)
        XCTAssertEqual(error.retry?.isRetryable, false)
    }

    func testPolicyCapacityRetriesBeforeOutputAndRetainsClassification() async throws {
        await TestURLProtocol.enqueue(.init(body: Data("""
        data: {"type":"error","code":"policy_capacity_unavailable","message":"Policy capacity","headers":{"Retry-After":"0"}}

        """.utf8)))
        await TestURLProtocol.enqueue(.init(statusCode: 503, body: Data(
            #"{"error":{"code":"policy_capacity_unavailable","message":"Policy capacity"}}"#.utf8)))
        let error = try await failure(attempts: 2)
        XCTAssertTrue(error.http?.isPolicyCapacityUnavailable == true)
        XCTAssertEqual(error.retry?.attempt, 2)
        XCTAssertEqual(error.retry?.isRetryable, false)
        XCTAssertEqual(error.http?.providerCode, "policy_capacity_unavailable")
        XCTAssertEqual(try JSONDecoder().decode(AgentRuntimeError.self, from: JSONEncoder().encode(error)), error)
    }

    func testCapacityWithoutRetryAdviceIsTerminal() async throws {
        await TestURLProtocol.enqueue(.init(body: Data("data: {\"type\":\"error\",\"code\":\"policy_capacity_unavailable\"}\n\n".utf8)))
        let error = try await failure()
        XCTAssertEqual(error.retry?.attempt, 1)
        XCTAssertEqual(error.retry?.isRetryable, false)
    }

    func testCapacityRespectsHTTPPolicyAndRequiresValidRetryAdvice() {
        let client = CodexResponsesEventStreamClient(urlSession: makeTestURLSession(), decoder: JSONDecoder(), logger: AgentLogger())
        let policy = RequestRetryPolicy(maxAttempts: 3, retryableHTTPStatusCodes: [503])
        for (status, advice, expected) in [(200, Optional(0.0), true), (503, 0, true),
                                          (401, 0, false), (502, 0, false), (503, nil, false)] {
            let error = AgentRuntimeError(code: .responsesStreamFailed, message: "Capacity",
                http: .init(statusCode: status, providerCode: "policy_capacity_unavailable", retryAfter: advice))
            XCTAssertEqual(client.shouldRetry(error, policy: policy), expected, "status \(status), advice \(String(describing: advice))")
        }
    }

    func testExplicitDenialsOverrideConfiguredHTTPReplay() {
        let client = CodexResponsesEventStreamClient(urlSession: makeTestURLSession(), decoder: JSONDecoder(), logger: AgentLogger())
        let policy = RequestRetryPolicy(maxAttempts: 3, retryableHTTPStatusCodes: [200, 400, 403, 503])
        let denials = [(400, "content_policy_violation"), (403, "inference_hook_denied"),
                       (403, "invalid_workspace_selected"), (403, "codex_workspace_access_denied"),
                       (403, "access_program_not_enabled"), (200, "invalid_access_program"),
                       (200, "unsupported_access_program")]
        for (status, code) in denials {
            let error = AgentRuntimeError(code: .responsesStreamFailed, message: "Denied",
                http: .init(statusCode: status, providerCode: code, retryAfter: 0))
            XCTAssertFalse(client.shouldRetry(error, policy: policy), code)
        }
        let overload = AgentRuntimeError(code: .responsesStreamFailed, message: "Unavailable",
            http: .init(statusCode: 503, providerCode: "invalid_workspace_selected", retryAfter: 0))
        XCTAssertTrue(client.shouldRetry(overload, policy: policy))
    }

    func testStrongerSignInFailureEndsStreamBeforeLaterSuccess() async throws {
        let code = "daybreak_red_strong_session_required"
        for event in [
            #"{"type":"error","error":{"code":"daybreak_red_strong_session_required"}}"#,
            #"{"type":"response.failed","response":{"error":{"code":"daybreak_red_strong_session_required"}}}"#
        ] {
            await TestURLProtocol.enqueue(.init(body: Data("""
            data: \(event)

            data: {"type":"response.completed","response":{"id":"unexpected"}}

            """.utf8)))
            let error = try await failure()
            XCTAssertEqual(error.http?.providerCode, code)
            XCTAssertEqual(error.retry?.isRetryable, false)
            XCTAssertFalse(AgentRecoveryRetryPolicy(retryableProviderCodes: [code]).canReplace(error))
        }
    }

    func testStreamedAccessProgramDenialCannotBecomeCompletion() async throws {
        await TestURLProtocol.enqueue(.init(body: Data("""
        data: {"type":"response.failed","response":{"error":{"code":"unsupported_access_program","headers":{"Retry-After":"0"}}}}

        data: {"type":"response.completed","response":{"id":"must-not-complete"}}

        """.utf8)))
        let error = try await failure()
        XCTAssertEqual(error.http?.providerCode, "unsupported_access_program")
        XCTAssertEqual(error.retry?.isRetryable, false)
        XCTAssertEqual(error.interruption?.outcome, .providerFailed)
        XCTAssertFalse(AgentRecoveryRetryPolicy(retryableProviderCodes: ["unsupported_access_program"]).canReplace(error))
    }

    private func failure(attempts: Int = 3) async throws -> AgentRuntimeError {
        let backend = CodexResponsesBackend(configuration: .init(requestRetryPolicy:
            .init(maxAttempts: attempts, initialBackoff: 0, maxBackoff: 0, jitterFactor: 0)),
            urlSession: makeTestURLSession())
        let stream = try await backend.beginTurn(thread: .init(id: "thread"), history: [],
            message: Request(text: "Go"), instructions: "", responseFormat: nil,
            streamedStructuredOutput: nil, tools: [], session: demoSession())
        do {
            for try await _ in stream.events {}
            XCTFail("Expected failure")
            throw AgentRuntimeError(code: "test", message: "Expected failure")
        } catch { return try XCTUnwrap(error as? AgentRuntimeError) }
    }
}
