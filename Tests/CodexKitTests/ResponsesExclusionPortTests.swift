@testable import CodexKit
import XCTest

final class ResponsesExclusionPortTests: XCTestCase {
    func testSamplingAndCompactionNegotiateUpstreamDefaultsWithoutDroppingToolsOrReplay() throws {
        for compact in [false, true] {
            let request = try makeRequest(compact: compact)
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-codex-exclude"), "tools,usage.attribution")
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-codex-exclude-stream-fields"),
                "delta.sequence_number,reasoning.added.encrypted_content")
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
            XCTAssertEqual(body["include"] as? [String], ["reasoning.encrypted_content"])
            XCTAssertEqual((body["input"] as? [[String: Any]])?.first?["encrypted_content"] as? String, "opaque")
            XCTAssertFalse((body["tools"] as? [Any])?.isEmpty ?? true)
            XCTAssertEqual(body["prompt_cache_key"] as? String, "thread")
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-codex-beta-features"), compact ? "remote_compaction_v2" : nil)
        }
    }

    func testExplicitOverridesWinCaseInsensitivelyIncludingEmptyValue() throws {
        for value in ["", "future.option"] {
            let request = try makeRequest(headers: ["X-Codex-Exclude": value, "X-Codex-Exclude-Stream-Fields": value])
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-codex-exclude"), value)
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-codex-exclude-stream-fields"), value)
        }
    }

    func testMissingDeltaSequenceStillDecodesWhileFinalItemRetainsSequenceAndCiphertext() throws {
        let decoder = JSONDecoder()
        let delta = try decoder.decode(CodexResponsesEventPayload.self, from: Data(
            #"{"type":"response.output_text.delta","delta":"hello"}"#.utf8)).event
        XCTAssertNil(delta.sequenceNumber)
        guard case .assistantTextDelta("hello") = delta.kind else { return XCTFail("Expected delta") }
        let final = try decoder.decode(CodexResponsesEventPayload.self, from: Data(
            #"{"type":"response.output_item.done","sequence_number":9,"output_index":0,"item":{"type":"reasoning","id":"r","encrypted_content":"opaque"}}"#.utf8)).event
        XCTAssertEqual(final.sequenceNumber, 9)
        guard case let .outputItem(item, _) = final.kind else { return XCTFail("Expected final reasoning item") }
        XCTAssertEqual(item.rawValue.objectValue?["encrypted_content"], .string("opaque"))
    }

    private func makeRequest(headers: [String: String] = [:], compact: Bool = false) throws -> URLRequest {
        let factory = CodexResponsesRequestFactory(configuration: .init(extraHeaders: headers, enableImageGeneration: true),
            encoder: JSONEncoder())
        return try factory.buildURLRequest(threadConfiguration: .init(model: .gpt62Sol), instructions: "", responseContract: nil,
            threadID: "thread", items: [.raw(.object(["type": .string("reasoning"), "encrypted_content": .string("opaque")]))],
            tools: [], session: demoSession(), isCompaction: compact)
    }
}
