import Foundation

extension AgentRuntimeError {
    /// Upstream 618c41b90: a replayed terminal message must not move its deadline.
    func withTerminalRateLimitGuidance() -> Self {
        guard let http, !http.isQuotaExceeded,
              http.statusCode == 429 || (http.statusCode == 200 &&
                ["rate_limit_exceeded", "slow_down"].contains(http.providerCode ?? "")) else { return self }
        let advice: String
        if let deadline = http.retryAt {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "yyyy-MM-dd HH:mm:ss 'UTC'"
            advice = "Try again at " + formatter.string(from: Date(timeIntervalSince1970: ceil(deadline.timeIntervalSince1970))) + "."
        } else {
            advice = "Try again later. If this keeps happening, check your provider's rate limits."
        }
        guard !message.hasSuffix(advice) else { return self }
        return .init(code: code, message: message + ". " + advice, http: http, retry: retry,
            interruption: interruption, imageGeneration: imageGeneration, safetyRecourse: safetyRecourse)
    }
}
