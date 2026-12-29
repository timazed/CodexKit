import Foundation

public struct AgentHTTPFailure: Codable, Hashable, Sendable {
    public let statusCode: Int
    public let providerCode: String?
    public let providerType: String?
    public let requestID: String?
    public let retryAfter: TimeInterval?
    /// Absolute provider-advice deadline, retained across history/recovery replay.
    public private(set) var retryAt: Date?

    /// A terminal provider session budget; retry headers do not make it recoverable.
    public var isSessionBudgetExceeded: Bool { providerCode == "budget_reached" }

    /// Explicit provider denials that replay or local fallback cannot resolve.
    public var isTerminalProviderDenial: Bool {
        guard let providerCode,
              let denial = ProviderDenialCode(rawValue: providerCode),
              let status = HTTPStatusCode(rawValue: statusCode) else { return false }

        // Provider failures in an established SSE stream carry HTTP 200.
        switch denial {
        case .contentPolicyViolation, .invalidAccessProgram, .unsupportedAccessProgram,
             .audioTooLarge, .audioTooShort, .invalidAudio, .invalidAudioData, .invalidAudioFormat, .missingAudioSampleRate:
            return status == .ok || status == .badRequest
        case .inferenceHookDenied, .accessProgramNotEnabled, .strongSessionRequired:
            return status == .ok || status == .forbidden
        case .bioPolicy, .cyberPolicy, .invalidPrompt, .usageNotIncluded, .misalignmentPolicyViolation:
            return status == .ok
        case .modelNotFound:
            return status == .ok || status == .badRequest || status == .forbidden || status == .notFound
        case .flexUnavailable:
            return status == .ok || status == .tooManyRequests
        case .invalidWorkspaceSelected, .workspaceAccessDenied:
            return status == .forbidden
        }
    }

    static let signInGuidance = "Sign in again using a passkey or SSO, then reconnect the app."

    private enum ProviderDenialCode: String {
        case modelNotFound = "model_not_found"
        case flexUnavailable = "flex_unavailable"
        case audioTooLarge = "audio_too_large"
        case audioTooShort = "audio_too_short"
        case invalidAudio = "invalid_audio"
        case invalidAudioData = "invalid_audio_data"
        case invalidAudioFormat = "invalid_audio_format"
        case missingAudioSampleRate = "missing_audio_sample_rate"
        case bioPolicy = "bio_policy"
        case cyberPolicy = "cyber_policy"
        case invalidPrompt = "invalid_prompt"
        case usageNotIncluded = "usage_not_included"
        case misalignmentPolicyViolation = "misalignment_policy_violation"
        case contentPolicyViolation = "content_policy_violation"
        case inferenceHookDenied = "inference_hook_denied"
        case invalidWorkspaceSelected = "invalid_workspace_selected"
        case workspaceAccessDenied = "codex_workspace_access_denied"
        case strongSessionRequired = "daybreak_red_strong_session_required"
        case accessProgramNotEnabled = "access_program_not_enabled"
        case invalidAccessProgram = "invalid_access_program"
        case unsupportedAccessProgram = "unsupported_access_program"
    }

    /// Capacity withheld by provider policy, distinct from general server overload.
    public var isPolicyCapacityUnavailable: Bool { providerCode == "policy_capacity_unavailable" }

    /// Exhausted quota requires an account/billing change rather than backoff.
    public var isGatewaySpendLimitExceeded: Bool {
        statusCode == 429 && providerCode == "spend_limit_reached" && providerType == "usage_limit_reached"
    }

    public var isQuotaExceeded: Bool {
        if isGatewaySpendLimitExceeded { return true }
        if statusCode == 200 {
            return providerCode == QuotaCode.insufficientQuota.rawValue ||
                providerCode == QuotaCode.creditBalanceExhausted.rawValue || spendLimitScope != nil
        }
        guard statusCode == 429 else { return false }
        if providerType == QuotaCode.insufficientQuota.rawValue { return true }
        guard let providerCode else { return false }
        return QuotaCode(rawValue: providerCode) != nil
    }

    private enum QuotaCode: String {
        case apiKeySpendLimitExceeded = "api_key_spend_limit_exceeded"
        case insufficientQuota = "insufficient_quota"
        case creditBalanceExhausted = "credit_balance_exhausted"
        case organizationSpendLimitExceeded = "organization_spend_limit_exceeded"
        case projectSpendLimitExceeded = "project_spend_limit_exceeded"
        case organizationUsageLimitExceeded = "organization_usage_limit_exceeded"
    }

    /// Provider-reported spend limit scope, including statusless stream failures.
    public var spendLimitScope: AgentSpendLimitScope? {
        guard statusCode == 200 || statusCode == 429 else { return nil }
        switch providerCode.flatMap(QuotaCode.init(rawValue:)) {
        case .apiKeySpendLimitExceeded: return .apiKey
        case .projectSpendLimitExceeded: return .project
        case .organizationSpendLimitExceeded: return .organization
        default: return nil
        }
    }

    public init(statusCode: Int, providerCode: String? = nil, providerType: String? = nil,
        requestID: String? = nil, retryAfter: TimeInterval? = nil) {
        self.statusCode = statusCode
        self.providerCode = providerCode
        self.providerType = providerType
        self.requestID = requestID
        if let retryAfter, retryAfter.isFinite, retryAfter >= 0 {
            self.retryAfter = min(retryAfter, 86_400)
        } else {
            self.retryAfter = nil
        }
        self.retryAt = self.retryAfter.flatMap { $0 > 0 ? Date().addingTimeInterval($0) : nil }
    }
}

public enum AgentSpendLimitScope: String, Codable, Hashable, Sendable {
    case apiKey = "API key"
    case project
    case organization
}

public enum AgentRetrySafety: String, Codable, Hashable, Sendable {
    case beforeOutput
    case outputAlreadyEmitted
}

public struct AgentRetryInformation: Codable, Hashable, Sendable {
    public let attempt: Int
    public let maximumAttempts: Int
    public let isRetryable: Bool
    public let safety: AgentRetrySafety

    public init(attempt: Int, maximumAttempts: Int, isRetryable: Bool, safety: AgentRetrySafety) {
        self.attempt = attempt
        self.maximumAttempts = maximumAttempts
        self.isRetryable = isRetryable
        self.safety = safety
    }
}

extension AgentHTTPFailure {
    init(response: HTTPURLResponse, body: Data = Data(), now: Date = Date()) {
        let value = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        let error = (value?["error"] as? [String: Any]) ?? value
        self.init(statusCode: response.statusCode,
            providerCode: (error?["code"] as? String).map { String($0.prefix(1_024)) },
            providerType: (error?["type"] as? String).map { String($0.prefix(1_024)) },
            requestID: CodexRequestID.preferred(in: response),
            retryAfter: Self.retryAfter(response.value(forHTTPHeaderField: "Retry-After"), now: now))
        retryAt = retryAfter.flatMap { $0 > 0 ? now.addingTimeInterval($0) : nil }
    }

    static func retryAfter(_ value: String?, now: Date) -> TimeInterval? {
        guard let value else { return nil }
        if let seconds = Double(value.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return seconds.isFinite && seconds >= 0 ? min(seconds, 86_400) : nil
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss z"
        return formatter.date(from: value).map { min(86_400, max(0, $0.timeIntervalSince(now))) }
    }
}

extension AgentRuntimeError {
    static func httpFailure(response: HTTPURLResponse, body: Data = Data(), prefix: String, message: String) -> Self {
        let failure = AgentHTTPFailure(response: response, body: body)
        if failure.statusCode == 403 && failure.providerCode == "daybreak_red_strong_session_required" {
            let reason = (try? JSONDecoder().decode(CodexHTTPProviderError.self, from: body))?.message
            return .init(code: "\(prefix)_http_status_403",
                message: reason.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
                    ?? AgentHTTPFailure.signInGuidance, http: failure)
        }
        if failure.isGatewaySpendLimitExceeded {
            let providerMessage = (try? JSONDecoder().decode(CodexHTTPProviderError.self, from: body))?.message
            return .init(code: .gatewaySpendLimitExceeded, message:
                providerMessage.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
                ?? "You've reached your spend limit. Contact your administrator for more access.", http: failure)
        }
        if failure.isQuotaExceeded {
            return .init(code: .quotaExceeded,
                message: failure.spendLimitScope.map { "The \($0.rawValue) spending limit is exhausted. Check its usage and limits before trying again." }
                    ?? "The account's quota, credit balance, or spending limit is exhausted. Check account usage and limits before trying again.",
                http: failure)
        }
        let unauthorized = response.statusCode == 401
        return .init(code: unauthorized ? AgentRuntimeErrorCode.unauthorized.rawValue : "\(prefix)_http_status_\(response.statusCode)",
            message: message, http: failure)
    }

    func withRetryInformation(_ information: AgentRetryInformation) -> Self {
        .init(code: code, message: message, http: http, retry: information, interruption: interruption,
            imageGeneration: imageGeneration, safetyRecourse: safetyRecourse)
    }
}
