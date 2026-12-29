import Foundation

/// Adapts the provider's flat, discriminated JSON to the runtime's event enum.
/// Payload structs let Decodable validate each event's fields independently.
struct CodexResponsesEventPayload: Decodable {
    let type: String
    let event: CodexResponsesStreamEvent
    let logsResponsePayload: Bool

    private enum CodingKeys: String, CodingKey {
        case type
        case sequenceNumber = "sequence_number"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decode(String.self, forKey: .type)
        let discriminator = ResponsesEventType(rawValue: type)
        logsResponsePayload = discriminator?.logsResponsePayload == true
        let sequenceNumber = discriminator == .rateLimits
            ? nil : try container.decodeIfPresent(Int.self, forKey: .sequenceNumber)
        if discriminator == .outputItemAdded {
            let item = try ItemPayload(from: decoder).item
            let object = item?.rawValue.objectValue
            let id = object?["type"] == .string("reasoning") ? object?["id"]?.stringValue : nil
            event = .init(kind: item?.startedProgress.map(CodexResponsesStreamEvent.Kind.progress) ?? .other,
                sequenceNumber: sequenceNumber, summaryEvent: .activeItem(id))
        } else if discriminator == .reasoningSummaryTextDelta || discriminator == .reasoningSummaryTextDone ||
                    discriminator == .reasoningSummaryPartAdded {
            let payload = try ReasoningPayload(from: decoder)
            event = .init(kind: .other, sequenceNumber: sequenceNumber, summaryEvent: payload.signal(for: discriminator))
        } else if type == "response.metadata" {
            let object = try? [String: JSONValue](from: decoder)
            event = .init(kind: .other, safetyRecourse: AgentSafetyRecourse.parse(object?["metadata"]),
                sequenceNumber: sequenceNumber)
        } else if discriminator == .completed {
            let response = try ResponsePayload(from: decoder).response
            let usage = response?.usage?.assistantUsage ?? .unavailable()
            if response == nil {
                event = .init(kind: Self.failure(nil), sequenceNumber: sequenceNumber, terminalUsage: usage)
            } else if let status = response?.status, status != "completed" {
                event = .init(kind: Self.failure(response, incomplete: status == "incomplete"),
                    sequenceNumber: sequenceNumber, terminalUsage: usage)
            } else if response?.error != nil {
                event = .init(kind: Self.failure(response), sequenceNumber: sequenceNumber, terminalUsage: usage)
            } else if response?.incompleteDetails != nil {
                event = .init(kind: Self.failure(response, incomplete: true), sequenceNumber: sequenceNumber, terminalUsage: usage)
            } else {
                event = .init(kind: .completed(usage, responseID: response?.id),
                    sequenceNumber: sequenceNumber, completedOutput: try CompletionPayload(from: decoder).response?.output)
            }
        } else if discriminator == .failed || discriminator == .incomplete {
            let response = try ResponsePayload(from: decoder).response
            event = .init(kind: Self.failure(response, incomplete: discriminator == .incomplete),
                sequenceNumber: sequenceNumber, terminalUsage: response?.usage?.assistantUsage ?? .unavailable())
        } else {
            event = .init(kind: try Self.decodeKind(discriminator, from: decoder), sequenceNumber: sequenceNumber)
        }
    }

    var isUnrecognizedErrorEvent: Bool {
        guard type == ResponsesEventType.error.rawValue, case let .failed(error, _) = event.kind,
              let failure = error.http else { return false }
        return !failure.isTerminalProviderDenial && !failure.isSessionBudgetExceeded && !failure.isQuotaExceeded &&
            StreamErrorCode(rawValue: failure.providerCode ?? "") == nil
    }

    private static func decodeKind(_ type: ResponsesEventType?, from decoder: Decoder) throws -> CodexResponsesStreamEvent.Kind {
        switch type {
        case .rateLimits:
            let object = try [String: JSONValue](from: decoder)
            return .rateLimits([CodexRateLimitParser.event(object)])
        case .outputItemDone:
            let payload = try ItemPayload(from: decoder)
            guard let item = payload.item else { return .other }
            return .outputItem(item, outputIndex: payload.outputIndex ?? 0)
        case .outputTextDelta:
            let payload = try TextPayload(from: decoder)
            guard let delta = payload.delta else { return .other }
            if let id = payload.itemID { return .identifiedTextDelta(messageID: id, contentIndex: payload.contentIndex ?? 0, text: delta) }
            return .assistantTextDelta(delta)
        case .outputItemAdded, .reasoningSummaryTextDelta, .reasoningSummaryTextDone, .reasoningSummaryPartAdded:
            return .other // Routed before ordinary events so delivery can follow the request mode.
        case .webSearchInProgress:
            return try SearchPayload(from: decoder).progress(status: .inProgress)
        case .webSearchSearching:
            return try SearchPayload(from: decoder).progress(status: .searching)
        case .webSearchCompleted:
            return try SearchPayload(from: decoder).progress(status: .completed)
        case .created:
            return .responseCreated(responseID: try ResponsePayload(from: decoder).response?.id)
        case .completed:
            return .other // Handled above to retain the terminal output snapshot.
        case .failed:
            return Self.failure(try ResponsePayload(from: decoder).response)
        case .incomplete:
            return Self.failure(try ResponsePayload(from: decoder).response, incomplete: true)
        case .error:
            let payload = try ErrorPayload(from: decoder)
            let error = try payload.error ?? StreamErrorPayload(from: decoder)
            let http = AgentHTTPFailure(statusCode: 200, providerCode: error.code, providerType: error.type,
                retryAfter: error.retryAfter ?? StreamErrorPayload.retryAfter(payload.headers))
            return .failed(.init(code: http.isQuotaExceeded ? .quotaExceeded : .responsesStreamFailed,
                message: streamErrorMessage(error), http: http), responseID: nil)
        case nil:
            return .other
        }
    }

    private static func failure(_ response: StreamResponsePayload?, incomplete: Bool = false) -> CodexResponsesStreamEvent.Kind {
        let message = incomplete
            ? "The ChatGPT responses stream completed early: \(response?.incompleteDetails?.reason ?? "unknown")."
            : "The ChatGPT responses stream failed."
        let http = AgentHTTPFailure(statusCode: 200, providerCode: response?.error?.code, providerType: response?.error?.type,
            retryAfter: response?.error?.retryAfter)
        let code: AgentRuntimeErrorCode = http.isQuotaExceeded ? .quotaExceeded
            : (incomplete ? .responsesStreamIncomplete : .responsesStreamFailed)
        return .failed(.init(code: code, message: response?.error.map(streamErrorMessage) ?? message, http: http),
            responseID: response?.id)
    }

    // Upstream 513577302 / c5cff4335: unknown statusless notifications are ignored.
    private enum StreamErrorCode: String {
        case contextLengthExceeded = "context_length_exceeded"
        case policyCapacityUnavailable = "policy_capacity_unavailable"
        case serverIsOverloaded = "server_is_overloaded"
    }

    private static func streamErrorMessage(_ error: StreamErrorPayload) -> String {
        if let message = error.message, !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return message }
        switch error.code {
        case "audio_too_large", "audio_too_short", "invalid_audio", "invalid_audio_data", "invalid_audio_format", "missing_audio_sample_rate":
            return "Invalid audio input."
        case "daybreak_red_strong_session_required": return AgentHTTPFailure.signInGuidance
        case "model_not_found": return "model_not_found"
        case "flex_unavailable": return "Flex capacity unavailable."
        case "bio_policy": return "This content was flagged for possible biological risk."
        case "cyber_policy": return "This request has been flagged for possible cybersecurity risk."
        case "invalid_prompt": return error.message ?? "Invalid request."
        case "misalignment_policy_violation": return "This request was blocked due to a misalignment policy violation."
        default: return "The ChatGPT responses stream failed."
        }
    }

    private struct ErrorPayload: Decodable {
        let error: StreamErrorPayload?
        let headers: JSONValue?
    }

    private struct ItemPayload: Decodable {
        let item: StreamItem?
        let outputIndex: Int?

        enum CodingKeys: String, CodingKey {
            case item
            case outputIndex = "output_index"
        }
    }

    private struct TextPayload: Decodable {
        let delta: String?
        let itemID: String?
        let contentIndex: Int?
        enum CodingKeys: String, CodingKey { case delta; case itemID = "item_id"; case contentIndex = "content_index" }
    }

    private struct ReasoningPayload: Decodable {
        let itemID: String?
        let delta: String?
        let text: String?
        let summaryIndex: Int?

        func signal(for type: ResponsesEventType?) -> CodexSummaryEvent? {
            switch type {
            case .reasoningSummaryPartAdded:
                guard let summaryIndex else { return nil }
                return .part(itemID, summaryIndex)
            case .reasoningSummaryTextDelta:
                guard let delta else { return nil }
                return .delta(itemID, summaryIndex ?? 0, delta)
            case .reasoningSummaryTextDone:
                guard let itemID, let summaryIndex, let text else { return nil }
                return .done(itemID, summaryIndex, text)
            default: return nil
            }
        }

        enum CodingKeys: String, CodingKey {
            case delta, text
            case itemID = "item_id"
            case summaryIndex = "summary_index"
        }
    }

    private struct SearchPayload: Decodable {
        let itemID: String?

        enum CodingKeys: String, CodingKey { case itemID = "item_id" }

        func progress(status: AgentWebSearchStatus) -> CodexResponsesStreamEvent.Kind {
            guard let itemID else { return .other }
            return .progress(.webSearch(itemID: itemID, status: status, action: nil))
        }
    }

    private struct ResponsePayload: Decodable {
        let response: StreamResponsePayload?
    }

    private struct CompletionPayload: Decodable {
        struct Output: Decodable { let output: [StreamItem]? }
        let response: Output?
    }
}
