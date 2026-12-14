import Foundation

/// Port of openai/codex 55ea9a462, http-client/src/header_map.rs.
enum CodexRequestID {
    static func preferred(in response: HTTPURLResponse) -> String? {
        for name in ["x-request-id", "x-oai-request-id", "x-openai-request-id", "x-ms-request-id", "request-id"] {
            guard let value = response.value(forHTTPHeaderField: name), !value.isEmpty,
                  value.utf8.allSatisfy({ $0 == 9 || ($0 >= 32 && $0 <= 126) }) else { continue }
            return String(value.prefix(1_024))
        }
        return nil
    }
}
