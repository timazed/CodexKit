import Foundation

/// Measurements for one Responses POST. Times are monotonic offsets from attempt start.
public struct AgentResponseStreamDiagnostics: Codable, Hashable, Sendable {
    public let elapsedSeconds: TimeInterval
    /// HTTP body bytes consumed by the SDK, including SSE framing, excluding headers.
    public let receivedBytes: Int
    public let eventCounts: [String: Int]
    public let lastTextDeltaElapsedSeconds: TimeInterval?
}

/// Shared by the byte producer and event consumer. Never stores payloads.
final class ResponsesStreamMetrics: @unchecked Sendable {
    private let start = ContinuousClock.now
    private let lock = NSLock()
    private var latest = ResponsesAttemptObservation()
    private let clientRequestID: String?
    private let requestID: String?

    init(clientRequestID: String? = nil, requestID: String? = nil) {
        self.clientRequestID = clientRequestID
        self.requestID = requestID
    }

    func update(_ observation: ResponsesAttemptObservation) {
        lock.withLock { latest = observation }
    }

    func deadlineInterruption() -> AgentResponseInterruption {
        let state = lock.withLock { latest }
        return .init(outcome: .cancelled, clientRequestID: clientRequestID, requestID: requestID,
            responseID: state.responseID, lastSequenceNumber: state.lastSequenceNumber,
            hasOutput: state.hasOutput, hasToolActivity: state.hasToolActivity,
            providerCompleted: state.providerCompleted, stream: snapshot())
    }

    private var bytes = 0
    private var counts: [String: Int] = [:]
    private var unknownTypes = 0
    private var lastText: TimeInterval?

    private var elapsed: TimeInterval {
        let components = start.duration(to: .now).components
        return Double(components.seconds) + Double(components.attoseconds) / 1e18
    }

    func received(_ count: Int) {
        lock.withLock { bytes += count }
    }

    func record(_ payload: CodexResponsesEventPayload) {
        lock.withLock {
            let type = payload.type
            var key = type
            if ResponsesEventType(rawValue: type) == nil && counts[type] == nil {
                // Bound provider-controlled names without crowding out known protocol types.
                if unknownTypes < 32, (1...96).contains(type.utf8.count),
                   type.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0)
                       || (97...122).contains($0) || $0 == 46 || $0 == 95 || $0 == 45 }) {
                    unknownTypes += 1
                } else {
                    key = "<other>"
                }
            }
            counts[key, default: 0] += 1
            switch payload.event.kind {
            case .assistantTextDelta, .identifiedTextDelta: lastText = elapsed
            default: break
            }
        }
    }

    func snapshot() -> AgentResponseStreamDiagnostics {
        lock.withLock {
            .init(elapsedSeconds: elapsed, receivedBytes: bytes, eventCounts: counts,
                  lastTextDeltaElapsedSeconds: lastText)
        }
    }

    func log(to logger: AgentLogger, turnID: String, outcome: String) {
        guard logger.isEnabled(.info, for: .network) else { return }
        let summary = snapshot()
        var metadata = ["turn_id": turnID, "outcome": outcome,
                        "elapsed_seconds": String(summary.elapsedSeconds),
                        "received_bytes": String(summary.receivedBytes)]
        if let last = summary.lastTextDeltaElapsedSeconds { metadata["last_text_delta_seconds"] = String(last) }
        for (type, count) in summary.eventCounts { metadata["events." + type] = String(count) }
        logger.info(.network, "Responses stream attempt ended.", metadata: metadata)
    }
}
