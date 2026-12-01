@testable import CodexKit
import XCTest

final class CompactionOutputSchemaPortTests: XCTestCase {
    override func setUp() async throws { await TestURLProtocol.reset() }
    override func tearDown() async throws { await TestURLProtocol.reset() }

    func testUpstreamLegacyFamilyRulesIncludeProviderPrefixesAndFutureModels() async throws {
        let legacy = ["gpt-5", "gpt-5-2025-08-07", "gpt-5.1", "gpt-5.1-mini", "gpt-5.2", "gpt-5.2-pro", "gpt-5.4-nano", "gpt-5.4-nano-2026"]
        let modern = ["gpt-5.2-codex", "gpt-5.2-codex-mini", "gpt-5.4", "gpt-5.4-nanobot", "gpt-5.6-sol", "gpt-6.2-sol", "future-model"]
        for (models, retained) in [(legacy, false), (modern, true)] {
            for model in models + models.map({ "openai." + $0 }) {
                for strict in [true, false] {
                    let format = AgentStructuredOutputFormat(name: "answer", schema: .object(properties: ["reply": .string()]), strict: strict)
                    let expected = retained ? format : nil
                    await TestURLProtocol.enqueue(.init(body: streamedCompactionReply(), inspect: { request in
                        let body = try JSONDecoder().decode(JSONValue.self, from: XCTUnwrap(requestBodyData(for: request)))
                        let sampling = try CodexResponsesRequestFactory(configuration: .init(), encoder: JSONEncoder())
                            .buildURLRequest(threadConfiguration: .init(model: model, reasoningEffort: .low), instructions: "same", responseContract:
                                .init(format: format, deliveryMode: .oneShot), threadID: "thread", items: [], tools: [], session: demoSession())
                        let sample = try JSONDecoder().decode(JSONValue.self, from: XCTUnwrap(sampling.httpBody))
                        XCTAssertEqual(body.objectValue?["prompt_cache_key"], sample.objectValue?["prompt_cache_key"])
                        if retained { XCTAssertEqual(body.objectValue?["text"], sample.objectValue?["text"]) }
                        else { XCTAssertNotEqual(body.objectValue?["text"], sample.objectValue?["text"]) }
                    }))
                    XCTAssertEqual(CodexCompactionOutputFormat.resolve(format, model: model), expected)
                    let backend = CodexResponsesBackend(urlSession: makeTestURLSession())
                    _ = try await backend.compactContext(thread: .init(id: "thread", configuration: .init(model: model, reasoningEffort: .low)),
                        effectiveHistory: [.init(threadID: "thread", role: .user, text: "Question")],
                        providerContext: nil, instructions: "same", tools: [], session: demoSession(), responseFormat: format)
                }
            }
        }
    }

    func testContextLimitRetryRetainsFormatAndManualCompactionHasNoSchema() async throws {
        let format = AgentStructuredOutputFormat(name: "answer", schema: .object(properties: ["value": .integer]), strict: false)
        for status in [400, 200] {
            let inspect: @Sendable (URLRequest) throws -> Void = { request in
                let body = try JSONDecoder().decode(JSONValue.self, from: XCTUnwrap(requestBodyData(for: request)))
                XCTAssertEqual(body.objectValue?["text"]?.objectValue?["format"]?.objectValue?["strict"], .bool(false))
                XCTAssertEqual(body.objectValue?["text"]?.objectValue?["format"]?.objectValue?["name"], .string("answer"))
            }
            let failure = status == 400 ? #"{"error":{"code":"context_length_exceeded"}}"#
                : "data: {\"type\":\"response.failed\",\"response\":{\"error\":{\"code\":\"context_length_exceeded\"}}}\n\n"
            await TestURLProtocol.enqueue(.init(statusCode: status, body: Data(failure.utf8), inspect: inspect))
            await TestURLProtocol.enqueue(.init(body: streamedCompactionReply(), inspect: inspect))
            _ = try await CodexResponsesBackend(urlSession: makeTestURLSession()).compactContext(thread: .init(id: "thread"),
                effectiveHistory: ["Old", "New"].map { .init(threadID: "thread", role: .user, text: $0) },
                providerContext: nil, instructions: "", tools: [], session: demoSession(), responseFormat: format)
        }
        await TestURLProtocol.enqueue(.init(body: streamedCompactionReply(), inspect: { request in
            let body = try JSONDecoder().decode(JSONValue.self, from: XCTUnwrap(requestBodyData(for: request)))
            XCTAssertEqual(body.objectValue?["text"]?.objectValue?["format"]?.objectValue?["type"], .string("text"))
        }))
        _ = try await CodexResponsesBackend(urlSession: makeTestURLSession()).compactContext(thread: .init(id: "thread"),
            effectiveHistory: [], instructions: "", tools: [], session: demoSession())
    }

    func testRuntimeAutomaticCompactionReceivesTheActiveSamplingContract() async throws {
        for preTurn in [true, false] {
        let format = ShippingReplyDraft.responseFormat
        let store = InMemoryRuntimeStateStore()
        let backend = CodexResponsesBackend(urlSession: makeTestURLSession())
        let runtime = try makeHistoryRuntime(backend: backend, approvalPresenter: AutoApprovalPresenter(), stateStore: store,
            contextCompaction: .init(isEnabled: true, mode: .automatic, trigger: .init(estimatedTokenThreshold: preTurn ? 1 : 100_000)))
        _ = try await runtime.restore()
        _ = try await runtime.useSession(demoSession())
        let thread = try await runtime.createThread(title: "Port")
        await TestURLProtocol.enqueue(.init(body: reply("Initial answer")))
        _ = try await runtime.send(Request(text: "First question"), in: thread.id)
        let inspect: @Sendable (URLRequest) throws -> Void = { request in
            let body = try JSONDecoder().decode(JSONValue.self, from: XCTUnwrap(requestBodyData(for: request)))
            XCTAssertEqual(body.objectValue?["text"]?.objectValue?["format"]?.objectValue?["name"], .string(format.name))
        }
        if !preTurn {
            await TestURLProtocol.enqueue(.init(statusCode: 400,
                body: Data(#"{"error":{"code":"context_length_exceeded"}}"#.utf8), inspect: inspect))
        }
        await TestURLProtocol.enqueue(.init(body: streamedCompactionReply(), inspect: inspect))
        await TestURLProtocol.enqueue(.init(body: reply(#"{"reply":"Done","priority":"high"}"#), inspect: inspect))
        let result = try await runtime.send(Request(text: "Second question"), in: thread.id, response: ShippingReplyDraft.self)
        XCTAssertEqual(result.reply, "Done")
        }
    }

    private func reply(_ text: String) -> Data {
        let event: JSONValue = .object(["type": .string("response.output_item.done"), "item": .object([
            "type": .string("message"), "role": .string("assistant"), "content": .array([
                .object(["type": .string("output_text"), "text": .string(text)])])])])
        return Data(("data: " + String(decoding: try! JSONEncoder().encode(event), as: UTF8.self) +
            "\n\ndata: {\"type\":\"response.completed\",\"response\":{\"id\":\"done\"}}\n\n").utf8)
    }
}
