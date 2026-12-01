@testable import CodexKit
import XCTest

final class ImageBackendMetadataPortTests: XCTestCase {
    override func setUp() async throws { await TestURLProtocol.reset() }
    override func tearDown() async throws { await TestURLProtocol.reset() }
    func testPerImageMetadataPreservesNestedValuesAndDoesNotReachRequests() async throws {
        let values = [#"{"entries":[{"name":"first","value":1.5}]}"#,
                      #"{"futureKey":{"zero":0,"disabled":false,"nestedKeys":[null,"x"]}}"#]
        let images = try decode(values)
        for (image, raw) in zip(images, values) {
            let expected = try JSONDecoder().decode([String: JSONValue].self, from: Data(raw.utf8))
            XCTAssertEqual(image.image.generationMetadata?.backendMetadata, expected)
            XCTAssertEqual(try JSONDecoder().decode(AgentGeneratedImage.self, from: JSONEncoder().encode(image)), image)
        }
        await TestURLProtocol.enqueue(.init(headers: ["Content-Type": "application/json"], body: try codexImageJSON(), inspect: { request in
            let body = try XCTUnwrap(requestBodyData(for: request))
            let text = String(decoding: body, as: UTF8.self)
            XCTAssertFalse(text.contains("backendMetadata"))
            XCTAssertFalse(text.contains("futureKey"))
            XCTAssertFalse(text.contains("image_metadata"))
        }))
        _ = try await AgentImageGenerationClient(urlSession: makeTestURLSession()).edit(
            images: images.map(\.image), prompt: "Edit", session: demoSession())
    }

    func testInvalidMetadataIsDiscardedWithoutLosingImagesOrGenerationIDs() throws {
        let values = ["{}", "null", "[]", "0", "true", #""string""#,
                      "{\"value\":\"" + String(repeating: "x", count: 1_024 * 1_024) + "\"}"]
        let images = try decode(values)
        XCTAssertEqual(images.count, values.count)
        XCTAssertTrue(images.allSatisfy { $0.image.generationMetadata?.backendMetadata == nil })
        XCTAssertEqual(images.map { $0.diagnostics?.generationID }, values.indices.map { "gen-\($0)" })
        XCTAssertNil(try decode([nil]).first?.image.generationMetadata?.backendMetadata)
    }

    func testMetadataByteLimitIsInclusiveAndMeasuredOnEncodedJSON() throws {
        let overhead = "{\"value\":\"\"}".utf8.count
        let exact = "{\"value\":\"" + String(repeating: "x", count: 1_024 * 1_024 - overhead) + "\"}"
        XCTAssertEqual(exact.utf8.count, 1_024 * 1_024)
        XCTAssertNotNil(try decode([exact]).first?.image.generationMetadata?.backendMetadata)
        let tooLarge = exact.replacingOccurrences(of: "xxx", with: "ééé", options: [], range: exact.range(of: "xxx"))
        XCTAssertNil(try decode([tooLarge]).first?.image.generationMetadata?.backendMetadata)
    }

    func testDepthBoundariesMatchUpstreamIncludingExtremeNesting() throws {
        for (depth, keep) in [(23, true), (24, false), (120, false), (512, false)] {
            let nested = String(repeating: "{\"child\":", count: depth) + "null" + String(repeating: "}", count: depth)
            let images = try decode(["{\"nested\":" + nested + "}", "{\"value\":1}"])
            XCTAssertEqual(images.count, 2)
            XCTAssertEqual(images[0].image.generationMetadata?.backendMetadata != nil, keep, "depth \(depth)")
            XCTAssertEqual(images[1].image.generationMetadata?.backendMetadata, ["value": .number(1)])
        }
    }

    func testEscapedKeysAndStringsDoNotConfuseRawFieldIsolationAndMalformedJSONStillFails() throws {
        let body = try response([#"{"quote":"escaped \" braces } ]","number":-1.5e+2}"#])
        let escaped = String(decoding: body, as: UTF8.self).replacingOccurrences(of: "image_metadata", with: #"image_\u006detadata"#)
        XCTAssertNotNil(try decodeBody(Data(escaped.utf8)).first?.image.generationMetadata?.backendMetadata)
        for invalid in ["{\"a\":}", "{\"a\":1,}", "[1,]", "{\"a\":01}", "{\"a\":1e}", #"{"a":"\q"}"#] {
            XCTAssertThrowsError(try decode([invalid]), invalid)
        }
    }

    func testMetadataSurvivesAllPersistentHistoryStoresAndLegacyRecordsDecode() async throws {
        let image = try XCTUnwrap(decode([#"{"nested":{"ok":true}}"#]).first?.image)
        let message = AgentMessage(threadID: "thread", role: .assistant, text: "Image", images: [image])
        for backend in [TestStorageBackend.file, .sqlite, .realm] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(backend.rawValue)
            defer { try? FileManager.default.removeItem(at: url) }
            let store = try backend.open(at: url)
            try await store.saveState(.init(threads: [.init(id: "thread")], messagesByThread: ["thread": [message]]))
            let loaded = try await backend.open(at: url).loadState()
            XCTAssertEqual(loaded.messagesByThread["thread"]?.first?.images.first, image, backend.rawValue)
        }
        let old = try JSONDecoder().decode(AgentImageGenerationMetadata.self, from: Data(#"{"id":"old","outputFormat":"png"}"#.utf8))
        XCTAssertNil(old.backendMetadata)
    }

    private func decode(_ values: [String?]) throws -> [AgentGeneratedImage] { try decodeBody(response(values)) }
    private func response(_ values: [String?]) throws -> Data {
        let png = try imageTestData(width: 1, height: 1, png: true).base64EncodedString()
        let items = values.enumerated().map { index, value in
            "{\"b64_json\":\"\(png)\",\"generation_id\":\"gen-\(index)\"" +
                (value.map { ",\"image_metadata\":" + $0 } ?? "") + "}"
        }.joined(separator: ",")
        return Data("{\"created\":1,\"data\":[\(items)]}".utf8)
    }
    private func decodeBody(_ body: Data) throws -> [AgentGeneratedImage] {
        try CodexImageResponse.decode(body, response: HTTPURLResponse(url: URL(string: "https://example.test")!,
            statusCode: 200, httpVersion: nil, headerFields: nil)!, clientID: "request", action: .generate)
    }
}
