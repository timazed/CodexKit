@testable import CodexKit
import CodexKitUI
import XCTest

final class ReasoningSummaryTests: XCTestCase {
    override func setUp() async throws { await TestURLProtocol.reset() }
    override func tearDown() async throws { await TestURLProtocol.reset() }

    private let start = #"{"type":"response.output_item.added","item":{"type":"reasoning","id":"r","summary":[]}}"#
    private let part = #"{"type":"response.reasoning_summary_part.added","summary_index":1}"#
    private let delta = #"{"type":"response.reasoning_summary_text.delta","summary_index":1,"delta":"partial"}"#
    private let done = #"{"type":"response.reasoning_summary_text.done","item_id":"r","summary_index":1,"text":"second"}"#
    private let finish = #"{"type":"response.output_item.done","item":{"type":"reasoning","id":"r","summary":[],"encrypted_content":"opaque"}}"#
    private let end = #"{"type":"response.completed","response":{"id":"response"}}"#

    private var concurrentConfiguration: CodexResponsesBackendConfiguration {
        var config = CodexResponsesBackendConfiguration(enableReasoningSummaries: true, requestRetryPolicy: .disabled)
        config.enableConcurrentReasoningSummaries = true
        return config
    }

    func testSummaryDefaultsPreserveLegacyRequests() throws {
        let defaults = CodexResponsesBackendConfiguration()
        XCTAssertFalse(defaults.enableReasoningSummaries)
        for config in [defaults, .init(enableReasoningSummaries: true),
                       .init(model: .gpt63Astra, enableReasoningSummaries: true)] {
            XCTAssertFalse(config.enableConcurrentReasoningSummaries)
            let factory = CodexResponsesRequestFactory(configuration: config, encoder: JSONEncoder())
            let request = try factory.buildURLRequest(threadConfiguration: config.defaultThreadConfiguration,
                instructions: "", responseContract: nil, threadID: "t", items: [], tools: [], session: demoSession())
            let body = try JSONDecoder().decode(JSONValue.self, from: XCTUnwrap(request.httpBody))
            XCTAssertNil(body.objectValue?["stream_options"])
            XCTAssertEqual(body.objectValue?["reasoning"]?.objectValue?["summary"],
                config.enableReasoningSummaries ? .string("auto") : nil)
        }
    }

    func testDeliveryRequiresSummariesOnStandardRoute() throws {
        for (url, standard) in [("https://chatgpt.com/backend-api/codex", true), ("https://api.openai.com/v1", true),
                                ("https://example.test/v1", false), ("https://chatgpt.com/custom", false)] {
            for enabled in [true, false] {
                for concurrent in [true, false] {
                    var config = CodexResponsesBackendConfiguration(baseURL: try XCTUnwrap(URL(string: url)),
                        enableReasoningSummaries: enabled)
                    XCTAssertFalse(config.enableConcurrentReasoningSummaries)
                    config.enableConcurrentReasoningSummaries = concurrent
                    let factory = CodexResponsesRequestFactory(configuration: config, encoder: JSONEncoder())
                    for compact in [true, false] {
                        let request = try factory.buildURLRequest(threadConfiguration: .init(model: .gpt63Astra),
                            instructions: "", responseContract: nil, threadID: "t", items: [], tools: [],
                            session: demoSession(), isCompaction: compact)
                        let body = try JSONDecoder().decode(JSONValue.self, from: XCTUnwrap(request.httpBody))
                        XCTAssertEqual(body.objectValue?["reasoning"]?.objectValue?["summary"], enabled ? .string("auto") : nil)
                        XCTAssertEqual(body.objectValue?["stream_options"], standard && enabled && concurrent
                            ? .object(["reasoning_summary_delivery": .string("sequential_cutoff")]) : nil)
                        XCTAssertEqual(body.objectValue?["include"], .array([.string("reasoning.encrypted_content")]))
                    }
                }
            }
        }
    }

    func testCutoffPublishesOnlyActiveCompletedSectionsOnce() async throws {
        let events = [
            done, start, part, delta,
            #"{"type":"response.reasoning_summary_text.done","item_id":"other","summary_index":0,"text":"wrong"}"#,
            #"{"type":"response.reasoning_summary_text.done","item_id":"r","summary_index":0,"text":"first"}"#,
            done, done, finish,
            #"{"type":"response.reasoning_summary_text.done","item_id":"r","summary_index":2,"text":"late"}"#,
            #"{"type":"response.output_item.added","item":{"id":"a","type":"message","role":"assistant","content":[]}}"#,
            #"{"type":"response.reasoning_summary_text.done","item_id":"r","summary_index":3,"text":"stale"}"#,
            #"{"type":"response.output_item.done","item":{"id":"a","type":"message","role":"assistant","content":[{"type":"output_text","text":"Answer"}]}}"#,
            end
        ]
        let result = try await run(events, configuration: concurrentConfiguration)
        XCTAssertEqual(result.progress, [
            .reasoningSummaryDelta(itemID: "r", summaryIndex: 0, delta: "first"),
            .reasoningSummarySectionBreak(itemID: "r", summaryIndex: 1),
            .reasoningSummaryDelta(itemID: "r", summaryIndex: 1, delta: "second"),
            .messageStarted(itemID: "a", phase: nil), .messageCompleted(itemID: "a", phase: nil)
        ])
        XCTAssertEqual(result.answers, ["Answer"])
        XCTAssertTrue(result.history.contains { $0.objectValue?["encrypted_content"] == .string("opaque") })
    }

    func testLegacyPartsAndDeltasUseActiveIDWithoutDuplicatingDone() async throws {
        let config = CodexResponsesBackendConfiguration(enableReasoningSummaries: true)
        var custom = CodexResponsesBackendConfiguration(baseURL: URL(string: "https://example.test")!,
            enableReasoningSummaries: true)
        custom.enableConcurrentReasoningSummaries = true
        for settings in [config, custom] {
            let result = try await run([start, part, delta, done, finish, end], configuration: settings)
            XCTAssertEqual(result.progress, [.reasoningSummarySectionBreak(itemID: "r", summaryIndex: 1),
                .reasoningSummaryDelta(itemID: "r", summaryIndex: 1, delta: "partial")])
            XCTAssertTrue(result.answers.isEmpty)
        }
    }

    func testFrozenRequestControlsDeliveryAndSequenceFilteringPrecedesRouting() async throws {
        let legacy = Data("{}".utf8)
        let cutoff = Data(#"{"stream_options":{"reasoning_summary_delivery":"sequential_cutoff"}}"#.utf8)
        for (body, expected) in [(legacy, "partial"), (cutoff, "second")] {
            var tracker = CodexReasoningSummaries(configuration: body == legacy ? concurrentConfiguration : .init(),
                frozenBody: body)
            var text = ""
            for line in [start, delta, done] {
                var event = try JSONDecoder().decode(CodexResponsesEventPayload.self, from: Data(line.utf8)).event
                tracker.route(&event)
                if case let .progress(.reasoningSummaryDelta(_, _, value)) = event.kind { text += value }
            }
            XCTAssertEqual(text, expected)
        }
        let result = try await run([
            #"{"type":"response.output_item.added","sequence_number":2,"item":{"type":"reasoning","id":"r"}}"#,
            #"{"type":"response.output_item.added","sequence_number":1,"item":{"type":"reasoning","id":"old"}}"#,
            done, end
        ], configuration: concurrentConfiguration)
        XCTAssertEqual(result.progress.count, 2)
    }

    func testAccountCatalogCanDisableSummaryRequests() async throws {
        let backend = CodexResponsesBackend(configuration: concurrentConfiguration,
            urlSession: makeTestURLSession())
        let catalog = #"{"models":[{"slug":"gpt-6.3-astra","supports_reasoning_summary_parameter":false}]}"#
        await TestURLProtocol.enqueue(.init(body: Data(catalog.utf8)))
        let snapshot = try await backend.listModels(session: demoSession())
        XCTAssertEqual(snapshot.models.first?.supportsReasoningSummaryParameter, false)
        await TestURLProtocol.enqueue(.init(body: Data("data: \(end)\n\n".utf8), inspect: { request in
            let body = try JSONDecoder().decode(JSONValue.self, from: XCTUnwrap(try requestBodyData(for: request)))
            XCTAssertNil(body.objectValue?["reasoning"]?.objectValue?["summary"])
            XCTAssertNil(body.objectValue?["stream_options"])
        }))
        let stream = try await backend.beginTurn(thread: .init(id: "t", configuration: .init(model: .gpt63Astra)), history: [], message: Request(text: "Go"),
            instructions: "", responseFormat: nil, streamedStructuredOutput: nil, tools: [], session: demoSession())
        for try await _ in stream.events {}
        let other = await backend.samplingConfiguration(for: "another-model", session: demoSession())
        XCTAssertTrue(other.enableReasoningSummaries)
    }

    @MainActor
    func testStoreSeparatesCompletedSectionsFromAnswer() async throws {
        let events = [start, part, delta,
            #"{"type":"response.reasoning_summary_text.done","item_id":"r","summary_index":0,"text":"first"}"#,
            done, finish,
            #"{"type":"response.output_item.done","output_index":1,"item":{"id":"a","type":"message","role":"assistant","content":[{"type":"output_text","text":"Answer"}]}}"#,
            end]
        await TestURLProtocol.enqueue(.init(body: Data(events.map { "data: \($0)\n\n" }.joined().utf8)))
        let backend = CodexResponsesBackend(configuration: concurrentConfiguration, urlSession: makeTestURLSession())
        let runtime = try AgentRuntime(configuration: .init(sessionProvider: DesignReadOnlyProvider(),
            backend: backend, approvalPresenter: AutoApprovalPresenter(), stateStore: InMemoryRuntimeStateStore()))
        let store = AgentRuntimeStore(runtime: runtime)
        await store.send("Go")
        XCTAssertNil(store.lastError)
        XCTAssertEqual(store.reasoningSummary, "first\n\nsecond")
        XCTAssertEqual(store.messages.last?.text, "Answer")
        XCTAssertNil(store.latestProgress)
    }

    private func run(_ events: [String], configuration: CodexResponsesBackendConfiguration) async throws
        -> (progress: [AgentProgress], answers: [String], history: [JSONValue]) {
        let backend = CodexResponsesBackend(configuration: configuration, urlSession: makeTestURLSession())
        await TestURLProtocol.enqueue(.init(body: Data(events.map { "data: \($0)\n\n" }.joined().utf8)))
        let stream = try await backend.beginTurn(thread: .init(id: "t", configuration: .init(model: .gpt63Astra)), history: [], message: Request(text: "Go"),
            instructions: "", responseFormat: nil, streamedStructuredOutput: nil, tools: [], session: demoSession())
        var progress: [AgentProgress] = []
        var answers: [String] = []
        var history: [JSONValue] = []
        for try await event in stream.events {
            switch event {
            case let .progress(update): progress.append(update.content)
            case let .assistantMessageCompleted(message): answers.append(message.text)
            case let .providerContextUpdated(_, context): history = CodexResponsesProviderState(context: context)?.items ?? []
            default: break
            }
        }
        return (progress, answers, history)
    }
}
