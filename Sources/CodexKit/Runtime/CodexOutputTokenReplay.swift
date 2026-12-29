import Foundation

/// The opt-in controls sampling. The destination independently controls what can be replayed.
/// Keep saved history intact when sending a turn or compaction to a different endpoint.
struct CodexOutputTokenReplay {
    let include: [ResponsesRequestBody.IncludedField]
    private let supportsReplay: Bool

    init(configuration: CodexResponsesBackendConfiguration) {
        supportsReplay = configuration.isStandardOpenAIRoute
        include = supportsReplay && configuration.enableOutputTokenReplay
            ? [.encryptedReasoning, .encryptedOutput] : [.encryptedReasoning]
    }

    func project(_ items: [JSONValue]) -> [JSONValue] {
        guard !supportsReplay else { return items }
        return items.map(Self.withoutOutputTokens)
    }

    static func withoutOutputTokens(_ item: JSONValue) -> JSONValue {
        guard var object = item.objectValue,
              object["encrypted_content"] != nil || object["encrypted_function_args"] != nil else {
            return item
        }
        // Preserve the existing reasoning and compaction protocols. Never rewrite
        // nested user content, function arguments, or tool result JSON.
        switch object["type"]?.stringValue {
        case "reasoning", "compaction", "compaction_summary", "context_compaction": break
        default: object.removeValue(forKey: "encrypted_content")
        }
        object.removeValue(forKey: "encrypted_function_args")
        return .object(object)
    }
}

extension CodexResponsesBackendConfiguration {
    var isStandardOpenAIRoute: Bool {
        let url = baseURL
        let route = (url.host?.lowercased(), url.path)
        let knownRoute: Bool
        switch route {
        case ("chatgpt.com", "/backend-api/codex"), ("api.openai.com", "/v1"):
            knownRoute = true
        default:
            knownRoute = false
        }
        return knownRoute && url.scheme?.lowercased() == "https" &&
            (url.port == nil || url.port == 443) && url.user == nil && url.password == nil &&
            url.query == nil && url.fragment == nil
    }
}
