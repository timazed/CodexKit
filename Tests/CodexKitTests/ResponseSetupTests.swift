@testable import CodexKit
import XCTest

final class ResponseSetupTests: XCTestCase {
    private func client() -> CodexResponsesEventStreamClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SetupProtocol.self]
        return .init(urlSession: URLSession(configuration: config), decoder: JSONDecoder(), logger: AgentLogger())
    }

    private func request(_ path: String) -> URLRequest {
        URLRequest(url: URL(string: "https://example.invalid/" + path)!, timeoutInterval: path == "headers" ? 0.2 : 1)
    }

    func testStalledHeadersTimeOut() async throws {
        do {
            _ = try await client().openEventStream(request: request("headers"))
            XCTFail("Expected timeout")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .timedOut)
        }
    }

    func testStalledErrorBodyPreservesStatusAndRetryAdvice() async throws {
        do {
            _ = try await client().openEventStream(request: request("error"))
            XCTFail("Expected rejection")
        } catch let error as AgentRuntimeError {
            XCTAssertEqual(error.http?.statusCode, 429)
            XCTAssertEqual(error.http?.retryAfter, 7)
            XCTAssertEqual(error.http?.requestID, "req-stalled")
        }
    }

    func testSetupDeadlineDoesNotApplyToOpenedStream() async throws {
        let wire = request("success")
        let session = client().urlSession
        let (bytes, _) = try await CodexResponseSetup(wire).open(wire, using: session)
        defer { bytes.task.cancel() }
        var count = 0
        for try await _ in bytes { count += 1 }
        XCTAssertEqual(count, 8192 + 6)
    }
}

private final class SetupProtocol: URLProtocol {
    private var producer: Timer?
    private var remaining = 6
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url, url.lastPathComponent != "headers" else { return }
        let response = HTTPURLResponse(url: url, statusCode: url.lastPathComponent == "error" ? 429 : 200,
            httpVersion: nil, headerFields: ["Content-Type": "text/event-stream", "Retry-After": "7", "x-request-id": "req-stalled"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(repeating: 32, count: 8192))
        if url.lastPathComponent == "success" {
            // Outlive the setup deadline while staying inside the per-read idle timeout.
            producer = Timer.scheduledTimer(timeInterval: 0.22, target: self, selector: #selector(tick),
                                            userInfo: nil, repeats: true)
        }
    }
    @objc private func tick() {
        client?.urlProtocol(self, didLoad: Data([32]))
        remaining -= 1
        if remaining == 0 {
            producer?.invalidate()
            client?.urlProtocolDidFinishLoading(self)
        }
    }
    override func stopLoading() { producer?.invalidate() }
}
