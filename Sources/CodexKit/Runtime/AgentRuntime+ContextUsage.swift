import Foundation

extension AgentRuntime {
    var estimateImages: Bool { contextCompactionConfiguration.estimateOriginalImageTokens == true }

    func threadContextUsage(for threadID: String) async -> AgentThreadContextUsage? {
        guard let snapshot = makeThreadObservationSnapshot(for: threadID) else {
            return nil
        }

        return await threadContextUsage(for: snapshot)
    }

    func threadContextUsage(
        for snapshot: AgentRuntimeThreadObservationSnapshot
    ) async -> AgentThreadContextUsage {
        let model = snapshot.thread.configuration?.model

        if let responses = backend as? CodexResponsesBackend {
            let selected = model ?? responses.configuration.model
            let window = await responses.window(for: selected, account: snapshot.thread.authenticationBinding?.cacheKey)
            return usageSnapshot(snapshot, window: window, usable: window.map { ($0 / 100) * 95 })
        }
        return await usageSnapshot(snapshot, window: modelContextWindowTokenCount(for: model),
                                   usable: usableContextWindowTokenCount(for: model))
    }

    private func usageSnapshot(_ snapshot: AgentRuntimeThreadObservationSnapshot,
                               window: Int?, usable: Int?) -> AgentThreadContextUsage {
        AgentThreadContextUsage(
            threadID: snapshot.thread.id,
            visibleEstimatedTokenCount: approximateTokenCount(for: snapshot.messages),
            effectiveEstimatedTokenCount: max(approximateTokenCount(for: snapshot.effectiveMessages),
                CodexContextUsage.estimate(context: snapshot.contextState?.providerContext,
                    history: snapshot.effectiveMessages, estimateImages: estimateImages)),
            modelContextWindowTokenCount: window, usableContextWindowTokenCount: usable
        )
    }

    func approximateTokenCount(for messages: [AgentMessage]) -> Int {
        guard !messages.isEmpty else {
            return 0
        }

        return max(
            1,
            messages.reduce(0) {
                AgentCounter.saturatingAdd($0, $1.contextCharacterCount(estimateImages: estimateImages))
            } / 4
        )
    }

    private func modelContextWindowTokenCount(for model: String?) async -> Int? {
        guard let provider = backend as? any AgentBackendContextWindowProviding else {
            return nil
        }
        if let model {
            return await provider.modelContextWindowTokenCount(for: model)
        }
        return await provider.modelContextWindowTokenCount
    }

    private func usableContextWindowTokenCount(for model: String?) async -> Int? {
        guard let provider = backend as? any AgentBackendContextWindowProviding else {
            return nil
        }
        if let model {
            return await provider.usableContextWindowTokenCount(for: model)
        }
        return await provider.usableContextWindowTokenCount
    }
}
