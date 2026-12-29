@testable import CodexKit
import XCTest

final class OutputTokenReplayTests: XCTestCase {
    override func setUp() async throws { await TestURLProtocol.reset() }
    override func tearDown() async throws { await TestURLProtocol.reset() }

    private static let reasoning = JSONValue.array([.string("reasoning.encrypted_content")])
    private static let extended = JSONValue.array([.string("reasoning.encrypted_content"), .string("output.encrypted_content")])

    private static func body(_ request: URLRequest) throws -> [String: JSONValue] {
        let data = try XCTUnwrap(try requestBodyData(for: request))
        return try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: data).objectValue)
    }

    private func request(_ config: CodexResponsesBackendConfiguration, items: [JSONValue] = [],
                         compact: Bool = false) throws -> [String: JSONValue] {
        let factory = CodexResponsesRequestFactory(configuration: config, encoder: JSONEncoder())
        return try Self.body(factory.buildURLRequest(threadConfiguration: .init(model: .gpt62Sol),
            instructions: "", responseContract: nil, threadID: "t", items: items.map(WorkingHistoryItem.raw),
            tools: [], session: demoSession(), isCompaction: compact))
    }

    func testOptInForBothInitializersAndCompaction() throws {
        for compact in [false, true] {
            for config in [CodexResponsesBackendConfiguration(), .init(model: .gpt62Sol),
                           .init(baseURL: URL(string: "https://api.openai.com/v1/")!)] {
                XCTAssertFalse(config.enableOutputTokenReplay)
                XCTAssertEqual(try request(config, compact: compact)["include"], Self.reasoning)
                var optedIn = config
                optedIn.enableOutputTokenReplay = true
                let body = try request(optedIn, compact: compact)
                XCTAssertEqual(body["include"], Self.extended)
                XCTAssertEqual(body["store"], .bool(false))
                XCTAssertNil(body["previous_response_id"])
            }
        }
    }

    func testCustomEndpointsFilterOnlyProtocolFieldsAndLeaveHistoryIntact() throws {
        let types = ["message", "function_call", "custom_tool_call", "web_search_call", "local_shell_call",
                     "image_generation_call", "tool_search_call", "future_output"]
        let nested = JSONValue.object(["encrypted_content": .string("tool-owned")])
        let outputs = types.map { JSONValue.object(["type": .string($0), "encrypted_content": .string("secret"),
                                                   "encrypted_function_args": .string("args"), "payload": nested]) }
        let opaque = ["reasoning", "compaction", "context_compaction"].map {
            JSONValue.object(["type": .string($0), "encrypted_content": .string("keep")])
        }
        let input = outputs + opaque
        let expected = types.map { JSONValue.object(["type": .string($0), "payload": nested]) } + opaque
        for url in ["https://example.com/v1", "http://chatgpt.com/backend-api/codex", "https://chatgpt.com/other",
                    "https://api.openai.com.evil.test/v1", "https://api.openai.com:8080/v1"] {
            for enabled in [true, false] {
                var config = CodexResponsesBackendConfiguration(baseURL: try XCTUnwrap(URL(string: url)))
                config.enableOutputTokenReplay = enabled
                for compact in [true, false] {
                    let body = try request(config, items: input, compact: compact)
                    XCTAssertEqual(body["include"], Self.reasoning)
                    XCTAssertEqual(body["input"], .array(expected))
                }
            }
        }
        XCTAssertEqual(try request(.init(), items: input)["input"], .array(input))
    }

    func testCompletedItemsSurviveToolContinuationAndDisabledResumeAcrossStores() async throws {
        var configuration = CodexResponsesBackendConfiguration()
        configuration.enableOutputTokenReplay = true
        let backend = CodexResponsesBackend(configuration: configuration, urlSession: makeTestURLSession())
        await TestURLProtocol.enqueue(.init(body: Data("""
        data: {"type":"response.output_item.added","output_index":0,"item":{"type":"message","id":"m","role":"assistant","phase":"commentary","content":[],"encrypted_content":"preliminary"}}

        data: {"type":"response.output_item.done","output_index":0,"item":{"type":"message","id":"m","role":"assistant","phase":"commentary","status":"completed","encrypted_content":"comment","content":[{"type":"output_text","text":"Checking","annotations":[],"logprobs":[]}]}}

        data: {"type":"response.output_item.done","output_index":1,"item":{"type":"function_call","name":"lookup","call_id":"one","arguments":"{}","status":"completed","encrypted_content":"call"}}

        data: {"type":"response.completed","response":{"id":"first"}}

        """.utf8), inspect: { wire in
            XCTAssertEqual(try Self.body(wire)["include"], Self.extended)
        }))
        await TestURLProtocol.enqueue(.init(body: Data("""
        data: {"type":"response.output_item.done","output_index":0,"item":{"type":"message","id":"a","role":"assistant","phase":"final_answer","encrypted_content":"answer","content":[{"type":"output_text","text":"Done"}]}}

        data: {"type":"response.completed","response":{"id":"second"}}

        """.utf8), inspect: { wire in
            let body = try Self.body(wire)
            XCTAssertEqual(body["include"], Self.extended)
            let input = try XCTUnwrap(body["input"]?.arrayValue)
            let outputs = input.compactMap { $0.objectValue }.filter { $0["encrypted_content"] != nil }
            XCTAssertEqual(outputs.compactMap { $0["encrypted_content"]?.stringValue }, ["comment", "call"])
            XCTAssertEqual(outputs.last?["status"], .string("completed"))
            let part = outputs.first?["content"]?.arrayValue?.first?.objectValue
            XCTAssertEqual(part?["annotations"], .array([]))
            XCTAssertEqual(part?["logprobs"], .array([]))
            XCTAssertEqual(input.last?.objectValue?["type"], .string("function_call_output"))
        }))
        let thread = AgentThread(id: "t")
        let stream = try await backend.beginTurn(thread: thread, history: [], providerContext: nil,
            message: Request(text: "start"), instructions: "", responseFormat: nil, streamedStructuredOutput: nil,
            tools: [.init(name: "lookup", description: "lookup", inputSchema: .object([:]))], session: demoSession())
        var context: AgentProviderContext?
        for try await event in stream.events {
            if case let .toolRoundRequested(round) = event, let call = round.calls.first {
                try await stream.submitToolResult(.success(invocation: call, text: "ok"), for: call.id)
            }
            if case let .providerContextUpdated(_, updated) = event { context = updated }
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for adapter in [TestStorageBackend.file, .sqlite, .realm] {
            let url = root.appendingPathComponent(adapter.rawValue)
            let store = try adapter.open(at: url)
            let message = AgentMessage(id: "a", threadID: "t", role: .assistant, text: "Done")
            let record = AgentHistoryRecord(id: "a", sequenceNumber: 1, createdAt: message.createdAt, item: .message(message))
            try await store.saveState(.init(threads: [thread], historyByThread: ["t": [record]],
                contextStateByThread: ["t": .init(threadID: "t", effectiveMessages: [message],
                    providerContext: try XCTUnwrap(context), generation: 1)]))
            let restored = try await adapter.open(at: url).loadState()
            let saved = try XCTUnwrap(restored.contextStateByThread["t"]?.providerContext)
            let resumed = CodexResponsesBackend(configuration: .init(), urlSession: makeTestURLSession())
            await TestURLProtocol.enqueue(.init(body: Data("data: {\"type\":\"response.completed\",\"response\":{\"id\":\"done\"}}\n\n".utf8),
                inspect: { wire in
                    let body = try Self.body(wire)
                    XCTAssertEqual(body["include"], Self.reasoning)
                    let tokens = body["input"]?.arrayValue?.compactMap { $0.objectValue?["encrypted_content"]?.stringValue }
                    XCTAssertEqual(tokens, ["comment", "call", "answer"])
                }))
            let next = try await resumed.beginTurn(thread: thread, history: [], providerContext: saved,
                message: Request(text: "continue"), instructions: "", responseFormat: nil, streamedStructuredOutput: nil,
                tools: [], session: demoSession())
            for try await _ in next.events {}
            try await store.apply([.redactHistoryItems(threadID: "t", itemIDs: ["a"], reason: nil)])
            let redacted = try await adapter.open(at: url).loadState()
            XCTAssertNil(redacted.contextStateByThread["t"]?.providerContext)
        }
    }

    func testImageRewritesInvalidateOnlyTheAffectedOutput() async throws {
        struct Missing: AgentImageAvailabilityChecking {
            func isResolvable(fileID: String) async throws -> Bool { false }
        }
        let image: JSONValue = .object(["type": .string("input_image"), "file_id": .string("file"),
                                        "detail": .string("original")])
        let item: JSONValue = .object(["type": .string("message"), "encrypted_content": .string("stale"),
                                       "content": .array([image])])
        let other: JSONValue = .object(["type": .string("message"), "encrypted_content": .string("keep"),
                                        "content": .array([])])
        let input = [item, other]
        let projected = try await CodexResponsesImageAvailability.prepare(input, checker: Missing())
        for output in [projected, CodexResponsesImageDetail.normalize(input, supportsOriginal: false)] {
            XCTAssertNil(output.first?.objectValue?["encrypted_content"])
            XCTAssertEqual(output.last, other)
        }
        XCTAssertEqual(CodexResponsesImageDetail.normalize(input, supportsOriginal: true), input)
    }

    func testReplayPayloadGrowthTracksOneCopyPerOutput() throws {
        let bytes = 4096
        let count = 32
        let message: [String: JSONValue] = ["type": .string("message"), "role": .string("assistant"),
            "content": .array([.object(["type": .string("output_text"), "text": .string("Done")])])]
        var encrypted = message
        encrypted["encrypted_content"] = .string(String(repeating: "a", count: bytes))
        let encoder = JSONEncoder()
        func sizes(_ item: JSONValue) throws -> (request: Int, context: Int) {
            let items = Array(repeating: item, count: count)
            var config = CodexResponsesBackendConfiguration()
            config.enableOutputTokenReplay = true
            let body = try request(config, items: items)
            let context = CodexResponsesProviderState(items: items).agentProviderContext.payload
            return (try encoder.encode(body).count, try encoder.encode(context).count)
        }
        let plain = try sizes(.object(message))
        let replay = try sizes(.object(encrypted))
        for growth in [replay.request - plain.request, replay.context - plain.context] {
            XCTAssertGreaterThanOrEqual(growth, count * bytes)
            XCTAssertLessThan(growth, count * (bytes + 64))
        }
    }

    func testTokenEstimatesAndDiagnosticsExcludeDuplicateOutput() throws {
        let visible: JSONValue = .object(["type": .string("function_call"), "arguments": .string("visible arguments")])
        var output = try XCTUnwrap(visible.objectValue)
        output["encrypted_content"] = .string(String(repeating: "private-output", count: 100))
        output["encrypted_function_args"] = .string("private-args")
        func estimate(_ item: JSONValue) -> Int {
            CodexContextUsage.estimate(context: CodexResponsesProviderState(items: [item]).agentProviderContext, history: [])
        }
        XCTAssertEqual(estimate(visible), estimate(.object(output)))
        let log = sanitizedResponsesJSONString(from: try JSONEncoder().encode([output]))
        XCTAssertFalse(log.contains("private-"))
        XCTAssertTrue(log.contains("visible arguments"))
    }
}
