import Foundation

extension CodexResponsesBackendConfiguration {
    var usesSequentialCutoff: Bool {
        enableReasoningSummaries && enableConcurrentReasoningSummaries && isStandardOpenAIRoute
    }
}

enum CodexSummaryEvent: Sendable {
    case activeItem(String?)
    case part(String?, Int)
    case delta(String?, Int, String)
    case done(String, Int, String)
}

/// One tracker per HTTP attempt. Only completed sections of the active reasoning item
/// are visible under sequential cutoff. Partial and late events must not leak across passes.
struct CodexReasoningSummaries {
    private let sequential: Bool
    private var activeID: String?
    private var lastIndex = -1

    init(configuration: CodexResponsesBackendConfiguration, frozenBody: Data?) {
        // A resumed structured request can predate the current delivery setting.
        if let frozenBody {
            struct Envelope: Decodable { let stream_options: [String: String]? }
            let envelope = try? JSONDecoder().decode(Envelope.self, from: frozenBody)
            sequential = envelope?.stream_options?["reasoning_summary_delivery"] == "sequential_cutoff"
        } else {
            sequential = configuration.usesSequentialCutoff
        }
    }

    mutating func route(_ event: inout CodexResponsesStreamEvent) {
        if case .outputItem(let item, _) = event.kind,
           item.rawValue.objectValue?["id"]?.stringValue == activeID {
            activeID = nil
        }
        switch event.summaryEvent {
        case .activeItem(let id):
            activeID = id
            lastIndex = -1
        case .part(let id, let index):
            guard !sequential, index >= 0, let id = id ?? activeID, !id.isEmpty else { return }
            event.kind = .progress(.reasoningSummarySectionBreak(itemID: id, summaryIndex: index))
        case .delta(let id, let index, let delta):
            guard !sequential, index >= 0, let id = id ?? activeID, !id.isEmpty else { return }
            event.kind = .progress(.reasoningSummaryDelta(itemID: id, summaryIndex: index, delta: delta))
        case .done(let id, let index, let text):
            guard sequential, id == activeID, !id.isEmpty, index > lastIndex, !text.isEmpty else { return }
            lastIndex = index
            event.kind = .progress(.reasoningSummaryDelta(itemID: id, summaryIndex: index, delta: text))
        case nil: break
        }
    }
}
