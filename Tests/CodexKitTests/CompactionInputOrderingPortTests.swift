@testable import CodexKit
import XCTest

/// Upstream b1387dd6c retains active injected context in source order. The SDK
/// has no injected-context registry; pending input is excluded then appended once.
final class CompactionInputOrderingPortTests: XCTestCase {
    func testRetainedUserOccurrencesKeepSourceOrderEvenWithRepeatedProviderIDs() throws {
        let input = [user("same", "Earlier question"), user("other", "Context heartbeat"), user("same", "Latest question")]
        let checkpoint: JSONValue = .object(["type": .string("compaction"), "encrypted_content": .string("opaque")])
        let result = try CodexResponsesCompactedHistory.build(input: input, compaction: checkpoint, threadID: "thread")
        XCTAssertEqual(result.effectiveMessages.map(\.text), ["Earlier question", "Context heartbeat", "Latest question"])
        XCTAssertEqual(result.providerContext?.payload.objectValue?["items"]?.arrayValue, input + [checkpoint])
    }

    override func setUp() async throws { await TestURLProtocol.reset() }
    override func tearDown() async throws { await TestURLProtocol.reset() }

    func testPendingInputAppearsOnceAfterCompactedSourceHistory() async throws {
        let backend = CodexResponsesBackend(urlSession: makeTestURLSession())
        let runtime = try makeHistoryRuntime(backend: backend, approvalPresenter: AutoApprovalPresenter(),
            stateStore: InMemoryRuntimeStateStore(), contextCompaction: .init(isEnabled: true, mode: .automatic,
                strategy: .remoteOnly, trigger: .init(estimatedTokenThreshold: 1)))
        _ = try await runtime.restore()
        _ = try await runtime.useSession(demoSession())
        let thread = try await runtime.createThread()
        await TestURLProtocol.enqueue(.init(body: completion))
        _ = try await runtime.send(Request(text: "Earlier question"), in: thread.id)
        await TestURLProtocol.enqueue(.init(body: streamedCompactionReply(), inspect: { request in
            let body = try JSONDecoder().decode(JSONValue.self, from: XCTUnwrap(requestBodyData(for: request)))
            let text = body.prettyJSONString
            XCTAssertTrue(text.contains("Earlier question"))
            XCTAssertFalse(text.contains("Context heartbeat"))
        }))
        await TestURLProtocol.enqueue(.init(body: completion, inspect: { request in
            let body = try JSONDecoder().decode(JSONValue.self, from: XCTUnwrap(requestBodyData(for: request)))
            let input = try XCTUnwrap(body.objectValue?["input"]?.arrayValue)
            let users = input.filter { $0.objectValue?["role"] == .string("user") }
            let texts = users.map { $0.objectValue?["content"]?.arrayValue?.first?.objectValue?["text"]?.stringValue }
            XCTAssertEqual(texts, ["Earlier question", "Context heartbeat"])
            XCTAssertEqual(input.filter { $0.objectValue?["type"] == .string("compaction") }.count, 1)
        }))
        _ = try await runtime.send(Request(text: "Context heartbeat"), in: thread.id)
    }
    private func user(_ id: String, _ text: String) -> JSONValue {
        .object(["type": .string("message"), "id": .string(id), "role": .string("user"),
            "content": .array([.object(["type": .string("input_text"), "text": .string(text)])])])
    }
    private var completion: Data { Data("data: {\"type\":\"response.output_item.done\",\"item\":{\"type\":\"message\",\"role\":\"assistant\",\"content\":[{\"type\":\"output_text\",\"text\":\"Done\"}]}}\n\ndata: {\"type\":\"response.completed\",\"response\":{\"id\":\"done\"}}\n\n".utf8) }
}
