import Foundation

/// Host-side overrides. Omitted limits keep the configured defaults.
public struct AgentRequestLimits: Codable, Hashable, Sendable {
    public enum Limit<Value: Codable & Hashable & Sendable>: Codable, Hashable, Sendable {
        case inherit
        case limited(Value)
        case unlimited

        func resolve(_ fallback: Value?) -> Value? {
            switch self {
            case .inherit: fallback
            case .limited(let value): value
            case .unlimited: nil
            }
        }
    }

    public var maximumDuration: Limit<TimeInterval>
    public var maximumResponseBytes: Limit<Int>

    public init(maximumDuration: Limit<TimeInterval> = .inherit, maximumResponseBytes: Limit<Int> = .inherit) {
        self.maximumDuration = maximumDuration
        self.maximumResponseBytes = maximumResponseBytes
    }

    func validate() throws {
        try AgentTurnLimits(maximumDuration: maximumDuration.resolve(nil)).validate()
        if case .limited(let bytes) = maximumResponseBytes, bytes < 0 {
            throw AgentRuntimeError(code: .invalidTurnLimits, message: "Response byte limits must be nonnegative.")
        }
    }
}
