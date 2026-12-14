@testable import CodexKit
import XCTest

final class RequestIDPortTests: XCTestCase {
    func testUpstreamPrecedenceFallbackAndLegacyCompatibility() throws {
        let names = ["x-request-id", "x-oai-request-id", "x-openai-request-id", "x-ms-request-id", "request-id"]
        for offset in names.indices {
            var headers = Dictionary(uniqueKeysWithValues: names.dropFirst(offset).map { ($0, "value-" + $0) })
            for name in names.prefix(offset) { headers[name] = "" }
            let response = try XCTUnwrap(HTTPURLResponse(url: URL(string: "https://example.test")!, statusCode: 503,
                httpVersion: nil, headerFields: headers))
            XCTAssertEqual(AgentHTTPFailure(response: response).requestID, "value-" + names[offset])
            XCTAssertEqual(CodexImageResponse.diagnostics(response: response, clientID: "client").requestID,
                "value-" + names[offset])
        }
        let response = try XCTUnwrap(HTTPURLResponse(url: URL(string: "https://example.test")!, statusCode: 429,
            httpVersion: nil, headerFields: ["x-request-id": "", "x-ms-request-id": "azure-id", "cf-ray": "not-a-request-id"]))
        let error = AgentRuntimeError.httpFailure(response: response, prefix: "responses", message: "Error")
        XCTAssertEqual(error.http?.requestID, "azure-id")
        XCTAssertEqual(try JSONDecoder().decode(AgentRuntimeError.self, from: JSONEncoder().encode(error)), error)
    }
}
