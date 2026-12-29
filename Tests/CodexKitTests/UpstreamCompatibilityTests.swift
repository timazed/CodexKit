@testable import CodexKit
import XCTest

final class UpstreamCompatibilityTests: XCTestCase {
    override func setUp() async throws { await TestURLProtocol.reset() }
    override func tearDown() async throws { await TestURLProtocol.reset() }

    func testDiscoveryDenialEvictsOnlyRejectedAccountAndRecoveryOmitsOldTag() async throws {
        for status in [401, 403] {
            await TestURLProtocol.reset()
            let backend = CodexResponsesBackend(configuration: .init(), urlSession: makeTestURLSession())
            let session = demoSession()
            let other = ChatGPTSession(accessToken: "other", refreshToken: "other",
                account: .init(id: "other", email: "other@example.com", plan: .plus))
            let catalog = Data(#"{"models":[{"slug":"audit-model","visibility":"list","context_window":12345}]}"#.utf8)
            await TestURLProtocol.enqueue(.init(headers: ["ETag": "other"], body: catalog))
            _ = try await backend.listModels(session: other)
            await TestURLProtocol.enqueue(.init(headers: ["ETag": "old"], body: catalog))
            _ = try await backend.listModels(session: session)
            await TestURLProtocol.enqueue(.init(statusCode: status, body: Data()))
            do {
                _ = try await backend.listModels(session: session, policy: .refresh)
                XCTFail("refresh accepted denial")
            } catch let error as AgentRuntimeError { XCTAssertEqual(error.http?.statusCode, status) }
            let cached = try await backend.listModels(session: session, policy: .cachedOnly)
            XCTAssertFalse(cached.models.contains { $0.id == "audit-model" }, "cached after \(status), stale=\(cached.isStale)")
            let window = await backend.modelContextWindowTokenCount(for: "audit-model")
            XCTAssertNil(window, "window after \(status)")
            let retained = try await backend.listModels(session: other, policy: .cachedOnly)
            XCTAssertEqual(retained.visibleModels.first?.id, "audit-model")
            await TestURLProtocol.enqueue(.init(body: catalog, inspect: { wire in
                XCTAssertNil(wire.value(forHTTPHeaderField: "If-None-Match"))
            }))
            let restored = try await backend.listModels(session: session)
            XCTAssertEqual(restored.visibleModels.first?.id, "audit-model")
        }
    }

    func testPreferredDiscoveryPropagatesForbiddenInsteadOfUsingFallback() async throws {
        let backend = CodexResponsesBackend(configuration: .init(), urlSession: makeTestURLSession())
        await TestURLProtocol.enqueue(.init(statusCode: 403, body: Data()))
        do {
            _ = try await backend.listModels(session: demoSession())
            XCTFail("Expected a forbidden error")
        } catch let error as AgentRuntimeError {
            XCTAssertEqual(error.http?.statusCode, 403)
        }
    }

    func testStrongSessionDenialOverridesReplayPolicy() throws {
        let client = CodexResponsesEventStreamClient(urlSession: makeTestURLSession(), decoder: JSONDecoder(), logger: AgentLogger())
        let code = "daybreak_red_strong_session_required"
        let event = try client.parseStreamEvent(from: .init(event: nil, data: #"{"type":"error","code":"daybreak_red_strong_session_required"}"#))
        guard case let .failed(denial, _)? = event?.kind else { return XCTFail("Discarded error") }
        XCTAssertTrue(denial.http?.isTerminalProviderDenial == true)
        XCTAssertTrue(denial.message.contains("passkey"))
        let overload = AgentRuntimeError(code: .responsesStreamFailed, message: "Unavailable",
            http: .init(statusCode: 503, providerCode: code))
        XCTAssertTrue(client.shouldRetry(overload, policy: .init(maxAttempts: 3, retryableHTTPStatusCodes: [503])))
        let error = AgentRuntimeError(code: .responsesStreamFailed, message: "Denied", http: .init(statusCode: 403, providerCode: code))
        XCTAssertFalse(client.shouldRetry(error, policy: .init(maxAttempts: 3, retryableHTTPStatusCodes: [403])), "403 replay")
    }
}

extension UpstreamCompatibilityTests {
    func testOrderedPartsAndEffectiveOriginator() throws {
        let parts: [AgentInputPart] = [.text("A 🌊"), .image(.png(Data([1]))), .text("B"), .image(.png(Data([2])))]
        let request = Request(parts: parts)
        var decoded = try JSONDecoder().decode(Request.self, from: JSONEncoder().encode(request))
        XCTAssertEqual(decoded.parts, parts)
        let factory = CodexResponsesRequestFactory(configuration: .init(extraHeaders: ["Originator": "test-host"]),
            encoder: JSONEncoder())
        let wire = try factory.buildURLRequest(threadConfiguration: .init(model: .gpt63Astra), instructions: "",
            responseContract: nil, threadID: "t", items: [.userMessage(decoded.userMessage(in: "t"))],
            tools: [], session: demoSession())
        let body = try JSONDecoder().decode(JSONValue.self, from: XCTUnwrap(wire.httpBody)).objectValue
        XCTAssertEqual(body?["client_metadata"]?.objectValue?["originator"]?.stringValue, "test-host")
        let content = body?["input"]?.arrayValue?.first?.objectValue?["content"]?.arrayValue
        XCTAssertEqual(content?.compactMap { $0.objectValue?["type"]?.stringValue },
                       ["input_text", "input_image", "input_text", "input_image"])
        let compacted = try CodexResponsesCompactedHistory.build(input: [WorkingHistoryItem.userMessage(decoded.userMessage(in: "t")).jsonValue],
            compaction: .object(["type": .string("compaction"), "encrypted_content": .string("checkpoint")]), threadID: "t")
        let retained = try XCTUnwrap(compacted.effectiveMessages.first)
        XCTAssertEqual(WorkingHistoryItem.userMessage(retained).jsonValue, WorkingHistoryItem.userMessage(decoded.userMessage(in: "t")).jsonValue)
        decoded.text = "New"
        XCTAssertEqual(decoded.parts.first, .text("New"))
    }

    func testOriginalImageEstimatesRespectUsageAndRepeatedReferences() throws {
        let bytes = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII="))
        let image = AgentImageAttachment.png(bytes, detail: .original)
        let message = AgentMessage(threadID: "t", role: .user, text: "", images: [image, image])
        XCTAssertEqual(message.contextCharacterCount(estimateImages: true), 8)
        XCTAssertEqual(message.estimatedContextCharacterCount, 1024)
        XCTAssertEqual(AgentImageTokenEstimate.patches(Data()), 10_000)
        let items = try CodexResponsesImageReferences.externalize([WorkingHistoryItem.userMessage(message).jsonValue])
        var state = CodexResponsesProviderState(items: items)
        XCTAssertEqual(CodexContextUsage.estimate(context: state.agentProviderContext, history: [message], estimateImages: true), 3)
        state.contextUsage = .init(tokens: 57, coveredItemCount: 1)
        XCTAssertEqual(CodexContextUsage.estimate(context: state.agentProviderContext, history: [message], estimateImages: true), 57)
    }
}
