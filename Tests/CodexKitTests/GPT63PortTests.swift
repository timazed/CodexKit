@testable import CodexKit
import XCTest

final class GPT63PortTests: XCTestCase {
    func testModelSpecificUltraResolvesToUpstreamXHighAndRetainsLocalSelection() throws {
        for model in [CodexModel.gpt63Astra, .gpt62Astra] {
            let request = try CodexResponsesRequestFactory(configuration: .init(), encoder: JSONEncoder()).buildURLRequest(
                threadConfiguration: .init(model: model, reasoningEffort: .ultra), instructions: "", responseContract: nil,
                threadID: "thread", items: [], tools: [], session: demoSession())
            let body = try JSONDecoder().decode(JSONValue.self, from: XCTUnwrap(request.httpBody))
            XCTAssertEqual(body.objectValue?["reasoning"]?.objectValue?["effort"], .string(model == .gpt63Astra ? "xhigh" : "max"))
        }
    }

    func testCatalogAndWireEffortFollowUpstreamWithoutChangingExistingDefault() throws {
        let info = try XCTUnwrap(CodexModel.gpt63Astra.info)
        XCTAssertEqual(info.displayName, "GPT-6.3-Astra")
        XCTAssertEqual(info.contextWindowTokenCount, 272_000)
        XCTAssertEqual(info.inputModalities, [.text, .image, .audio])
        XCTAssertEqual(info.supportedReasoningEfforts.last, .persistent)
        XCTAssertTrue(info.supportsImageDetailOriginal)
        XCTAssertEqual(CodexModel.userFacingModels.first, .gpt63Astra)
        XCTAssertEqual(CodexResponsesBackendConfiguration().model, "gpt-5.6-sol")
        let persistent = ReasoningEffort.persistent
        XCTAssertEqual(persistent.rawValue, "persistent")
        XCTAssertEqual(try JSONDecoder().decode(ReasoningEffort.self, from: JSONEncoder().encode(persistent)), persistent)
        let request = try CodexResponsesRequestFactory(configuration: .init(), encoder: JSONEncoder()).buildURLRequest(
            threadConfiguration: .init(model: .gpt63Astra, reasoningEffort: persistent), instructions: "",
            responseContract: nil, threadID: "thread", items: [], tools: [], session: demoSession())
        let body = try JSONDecoder().decode(JSONValue.self, from: XCTUnwrap(request.httpBody))
        XCTAssertEqual(body.objectValue?["model"], .string("gpt-6.3-astra"))
        XCTAssertEqual(body.objectValue?["reasoning"]?.objectValue?["effort"], .string("disabled"))
    }
}
