@testable import CodexKit
import XCTest

final class RequiredCompactionRetryPortTests: XCTestCase {
    override func setUp() async throws { await TestURLProtocol.reset() }
    override func tearDown() async throws { await TestURLProtocol.reset() }

    func testRequiredCompactionHonorsConfiguredBudgetAboveAndBelowOldThreeAttemptCap() async throws {
        for attempts in [1, 2, 5] {
            await TestURLProtocol.reset()
            for _ in 1..<attempts { await TestURLProtocol.enqueue(.init(statusCode: 503, body: Data())) }
            await TestURLProtocol.enqueue(.init(body: streamedCompactionReply(), inspect: { request in
                let body = try JSONDecoder().decode(JSONValue.self, from: XCTUnwrap(requestBodyData(for: request)))
                XCTAssertEqual(body.objectValue?["prompt_cache_key"], .string("thread"))
                XCTAssertEqual(body.objectValue?["instructions"], .string("Keep instructions"))
            }))
            let backend = CodexResponsesBackend(configuration: .init(requestRetryPolicy:
                .init(maxAttempts: attempts, initialBackoff: 0, maxBackoff: 0, jitterFactor: 0)), urlSession: makeTestURLSession())
            _ = try await backend.compactContext(thread: .init(id: "thread"), effectiveHistory: [
                .init(threadID: "thread", role: .user, text: "Keep question")], instructions: "Keep instructions", tools: [], session: demoSession())
        }
    }

    func testConnectionFailuresUseTheSameBudgetWithoutLoggingProviderBodies() async throws {
        for _ in 0..<4 { await TestURLProtocol.enqueue(.init(body: Data(), error: URLError(.notConnectedToInternet))) }
        await TestURLProtocol.enqueue(.init(body: streamedCompactionReply()))
        let backend = CodexResponsesBackend(configuration: .init(requestRetryPolicy:
            .init(maxAttempts: 5, initialBackoff: 0, maxBackoff: 0, jitterFactor: 0)), urlSession: makeTestURLSession())
        _ = try await backend.compactContext(thread: .init(id: "thread"), effectiveHistory: [], instructions: "", tools: [], session: demoSession())
    }

    func testBudgetExhaustionAndCancellationDoNotCommitCompaction() async throws {
        for _ in 0..<4 { await TestURLProtocol.enqueue(.init(statusCode: 503, body: Data())) }
        let backend = CodexResponsesBackend(configuration: .init(requestRetryPolicy:
            .init(maxAttempts: 4, initialBackoff: 0, maxBackoff: 0, jitterFactor: 0)), urlSession: makeTestURLSession())
        do {
            _ = try await backend.compactContext(thread: .init(id: "thread"), effectiveHistory: [], instructions: "", tools: [], session: demoSession())
            XCTFail("Expected exhaustion")
        } catch let error as AgentRuntimeError { XCTAssertEqual(error.http?.statusCode, 503) }
        await TestURLProtocol.reset()
        let rejected = XCTestExpectation(description: "First request rejected")
        await TestURLProtocol.enqueue(.init(statusCode: 503, headers: ["Retry-After": "60"], body: Data(), inspect: { _ in rejected.fulfill() }))
        await TestURLProtocol.enqueue(.init(body: streamedCompactionReply(), inspect: { _ in XCTFail("Cancelled wait must not transmit") }))
        let task = Task { try await backend.compactContext(thread: .init(id: "thread"), effectiveHistory: [], instructions: "", tools: [], session: demoSession()) }
        await fulfillment(of: [rejected], timeout: 3)
        task.cancel()
        do { _ = try await task.value; XCTFail("Expected cancellation") } catch { XCTAssertTrue(error is CancellationError) }
    }
}
