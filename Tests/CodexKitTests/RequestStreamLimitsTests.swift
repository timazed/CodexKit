@testable import CodexKit
import Network
import XCTest

final class RequestStreamLimitsTests: XCTestCase {
    func testLimitsCodingAndValidation() throws {
        let old = try JSONDecoder().decode(Request.self, from: Data(#"{"text":"hello"}"#.utf8))
        XCTAssertNil(old.limits)
        let value = Request(parts: [.text("hello")],
            limits: .init(maximumDuration: .unlimited, maximumResponseBytes: .limited(500)))
        XCTAssertEqual(try JSONDecoder().decode(Request.self, from: JSONEncoder().encode(value)), value)
        XCTAssertThrowsError(try AgentRequestLimits(maximumDuration: .limited(.nan)).validate())
        XCTAssertThrowsError(try AgentRequestLimits(maximumDuration: .limited(0)).validate())
        XCTAssertThrowsError(try AgentRequestLimits(maximumResponseBytes: .limited(-1)).validate())
        XCTAssertNil(try JSONDecoder().decode(AgentResponseInterruption.self,
            from: Data(#"{"outcome":"other","hasOutput":false,"hasToolActivity":false,"providerCompleted":false}"#.utf8)).stream)
    }

    func testOverridesStayLocalAndSuccessfulSummaryExcludesText() async throws {
        let log = StreamLog()
        let backend = CodexResponsesBackend(configuration: .init(requestRetryPolicy: .disabled,
            maximumResponseBytes: 2, logging: .init(categories: [.network], sink: log)),
            urlSession: RecoveryProbeURLProtocol.session())
        let body = #"data: {"type":"response.output_text.delta","delta":"secret-text"}"# + "\n\n"
            + #"data: {"type":"response.completed","response":{"id":"resp"}}"# + "\n\n"
        RecoveryProbeURLProtocol.configure([.init(body: body), .init(body: body)])
        for override in [true, false] {
            let request = Request(text: "hello", limits: override ? .init(maximumResponseBytes: .unlimited) : nil)
            let stream = try await backend.beginTurn(thread: .init(id: "thread"), history: [], message: request,
                instructions: "", responseFormat: nil, streamedStructuredOutput: nil, tools: [], session: demoSession())
            do {
                for try await _ in stream.events {}
                XCTAssertTrue(override)
                let summary = try XCTUnwrap(log.summary)
                XCTAssertEqual(summary["outcome"], "completed")
                XCTAssertEqual(summary["received_bytes"], String(body.utf8.count))
                XCTAssertFalse(summary.description.contains("secret-text"))
            } catch let error as AgentRuntimeError {
                XCTAssertFalse(override)
                XCTAssertEqual(error.executionLimit, .responseBytes)
            }
        }
        for request in RecoveryProbeURLProtocol.requests {
            let data = try XCTUnwrap(request.httpBody)
            XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("maximumResponseBytes"))
        }
    }

    func testDurationClosesActiveStream() async throws { try await check(.duration) }
    func testByteLimitClosesActiveStream() async throws { try await check(.responseBytes) }
    func testCallerCancellationClosesUnlimitedStream() async throws { try await check(nil) }

    private func check(_ limit: AgentExecutionLimit?) async throws {
        let server = try ContinuousServer()
        defer { server.stop() }
        let url = try await server.start()
        let log = StreamLog()
        let backend = CodexResponsesBackend(configuration: .init(baseURL: url, streamIdleTimeout: 2,
            requestRetryPolicy: .disabled, maximumResponseBytes: 1,
            logging: .init(categories: [.network], sink: log)), urlSession: URLSession(configuration: .ephemeral))
        let runtime = try AgentRuntime(configuration: .init(sessionProvider: StreamSession(), backend: backend,
            approvalPresenter: AutoApprovalPresenter(), stateStore: InMemoryRuntimeStateStore(),
            turnLimits: .init(maximumDuration: 0.01)))
        let thread = try await runtime.createThread()
        let request = Request(text: "Synthetic", executionMode: .ephemeral, limits: .init(
            maximumDuration: limit == .duration ? .limited(1.2) : .unlimited,
            maximumResponseBytes: limit == .responseBytes ? .limited(500) : .unlimited))
        let start = ContinuousClock.now
        let task = Task { try await runtime.send(request, in: thread.id, response: StreamValue.self) }
        defer { task.cancel() }
        if limit == nil {
            await fulfillment(of: [server.streaming], timeout: 3)
            task.cancel()
        }
        do {
            _ = try await task.value
            XCTFail("Expected interruption")
        } catch {
            if let limit {
                let failure = try XCTUnwrap(error as? AgentRuntimeError)
                XCTAssertEqual(failure.executionLimit, limit)
                let stream = try XCTUnwrap(failure.interruption?.stream)
                XCTAssertEqual(failure.interruption?.hasOutput, true)
                XCTAssertGreaterThan(stream.elapsedSeconds, 0)
                if limit == .responseBytes {
                    XCTAssertEqual(stream.receivedBytes, 501)
                    XCTAssertGreaterThan(stream.eventCounts["response.output_text.delta"] ?? 0, 1)
                    XCTAssertNotNil(stream.lastTextDeltaElapsedSeconds)
                }
            } else {
                XCTAssertTrue(error is CancellationError)
            }
        }
        let elapsed = start.duration(to: .now)
        if limit == .duration { XCTAssertGreaterThanOrEqual(elapsed, .seconds(1.1)) }
        XCTAssertLessThan(elapsed, .seconds(3))
        await fulfillment(of: [server.closed, log.ended], timeout: 2)
        let summary = try XCTUnwrap(log.summary)
        XCTAssertNotNil(summary["last_text_delta_seconds"])
        XCTAssertFalse(summary.description.contains("secret-text"))
        XCTAssertEqual(summary["events.response.created"], "1")
    }
}

private struct StreamValue: AgentStructuredOutput {
    let value: String
    static let responseFormat = AgentStructuredOutputFormat(name: "probe",
        schema: .object(properties: ["value": .string()], required: ["value"], additionalProperties: false))
}

private struct StreamSession: AgentSessionProviding {
    func currentSession() async -> ChatGPTSession? { demoSession() }
}

private final class StreamLog: AgentLogSink, @unchecked Sendable {
    let ended = XCTestExpectation(description: "Attempt summary")
    private let lock = NSLock()
    private var entry: AgentLogEntry?
    var summary: [String: String]? { lock.withLock { entry?.metadata } }
    func log(_ entry: AgentLogEntry) {
        guard entry.message == "Responses stream attempt ended." else { return }
        let first = lock.withLock {
            let first = self.entry == nil
            self.entry = entry
            return first
        }
        if first { ended.fulfill() }
    }
}

/// The receive loop observes remote EOF/reset independently of the client's task state.
private final class ContinuousServer: @unchecked Sendable {
    let closed = XCTestExpectation(description: "Client closed the connection")
    let streaming = XCTestExpectation(description: "Repeated deltas sent")
    private let ready = XCTestExpectation(description: "Loopback listener started")
    private let queue = DispatchQueue(label: "CodexKit.stream-test")
    private let listener: NWListener
    private var connection: NWConnection?

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    func start() async throws -> URL {
        listener.stateUpdateHandler = { [weak self] state in
            if case .ready = state { self?.ready.fulfill() }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            self.connection = connection
            connection.start(queue: self.queue)
            self.read(connection, started: false)
        }
        listener.start(queue: queue)
        await XCTWaiter().fulfillment(of: [ready], timeout: 3)
        let port = try XCTUnwrap(listener.port)
        return try XCTUnwrap(URL(string: "http://127.0.0.1:\(port.rawValue)"))
    }

    func stop() {
        queue.sync {
            listener.cancel()
            connection?.cancel()
            connection = nil
        }
    }

    private func read(_ client: NWConnection, started: Bool) {
        client.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] _, _, eof, error in
            guard let self, self.connection != nil else { return }
            if eof || error != nil {
                self.closed.fulfill()
                self.connection = nil
                client.cancel()
                return
            }
            if !started {
                let headers = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\n"
                client.send(content: Data((headers + "data: {\"type\":\"response.created\"}\n\n").utf8),
                            completion: .idempotent)
                self.delta(1)
            }
            self.read(client, started: true)
        }
    }

    private func delta(_ index: Int) {
        guard let connection else { return }
        // Fail closed after six seconds if the client never cancels.
        guard index <= 60 else { self.connection = nil; connection.cancel(); return }
        let event = #"data: {"type":"response.output_text.delta","item_id":"msg","delta":"secret-text"}"# + "\n\n"
        connection.send(content: Data(event.utf8), completion: .idempotent)
        if index == 4 { streaming.fulfill() }
        queue.asyncAfter(deadline: .now() + .milliseconds(100)) { [weak self] in self?.delta(index + 1) }
    }
}
