import Foundation

/// The authenticated Codex endpoint supports client-managed state only.
public enum CodexResponsesStateManagement: String, Codable, Hashable, Sendable {
    case clientManaged
}

public struct CodexResponsesBackendConfiguration: Sendable {
    /// Optional authoritative checks for provider file IDs. Unknown IDs and
    /// checker failures retain references, matching the upstream default.
    public var imageAvailabilityChecker: (any AgentImageAvailabilityChecking)?
    public let baseURL: URL
    public let model: String
    public let reasoningEffort: ReasoningEffort
    public let instructions: String
    public let modelClientVersion: String
    public let originator: String
    public let streamIdleTimeout: TimeInterval
    public let extraHeaders: [String: String]
    public fileprivate(set) var enableReasoningSummaries: Bool
    /// When summaries are enabled, request completed sections on standard OpenAI routes.
    /// Defaults to false so enabling summaries preserves legacy incremental delivery.
    public var enableConcurrentReasoningSummaries: Bool = false
    /// Request encrypted output tokens for subsequent turns on supported OpenAI endpoints.
    /// Off by default. Turning this off does not erase or suppress previously saved output.
    public var enableOutputTokenReplay: Bool = false
    public let enableWebSearch: Bool
    public let webSearchPolicy: AgentWebSearchPolicy?
    public let enableImageGeneration: Bool
    public let imageGenerationOutputFormat: String
    public let stateManagement: CodexResponsesStateManagement
    public let requestRetryPolicy: RequestRetryPolicy
    public let maximumBufferedEvents: Int
    public let maximumModelPasses: Int?
    public let maximumResponseBytes: Int?
    public let logging: AgentLoggingConfiguration

    public var codexModel: CodexModel {
        CodexModel(rawValue: model)
    }

    public init(
        baseURL: URL = URL(string: "https://chatgpt.com/backend-api/codex")!,
        model: String = "gpt-5.6-sol",
        reasoningEffort: ReasoningEffort? = nil,
        instructions: String = """
        You are a helpful assistant embedded in an iOS app. Respond naturally, keep the user oriented, and use registered tools when they are helpful. Do not assume shell, terminal, repository, or desktop capabilities unless a host-defined tool explicitly provides them.
        """,
        modelClientVersion: String = "0.177.4",
        originator: String = "codex_cli_rs",
        streamIdleTimeout: TimeInterval = 60,
        extraHeaders: [String: String] = [:],
        enableReasoningSummaries: Bool = false,
        enableWebSearch: Bool = false,
        webSearchPolicy: AgentWebSearchPolicy? = nil,
        enableImageGeneration: Bool = false,
        imageGenerationOutputFormat: String = "png",
        stateManagement: CodexResponsesStateManagement = .clientManaged,
        requestRetryPolicy: RequestRetryPolicy = .default,
        maximumBufferedEvents: Int = 64,
        maximumModelPasses: Int? = 32,
        maximumResponseBytes: Int? = 256 * 1_024 * 1_024,
        logging: AgentLoggingConfiguration = .disabled
    ) {
        self.baseURL = baseURL
        self.model = model
        self.reasoningEffort = reasoningEffort
            ?? CodexModel(rawValue: model).info?.defaultReasoningEffort
            ?? .medium
        self.instructions = instructions
        self.modelClientVersion = modelClientVersion
        self.originator = originator
        self.streamIdleTimeout = streamIdleTimeout
        self.extraHeaders = extraHeaders
        self.enableReasoningSummaries = enableReasoningSummaries
        self.enableWebSearch = enableWebSearch
        self.webSearchPolicy = webSearchPolicy
        self.enableImageGeneration = enableImageGeneration
        self.imageGenerationOutputFormat = imageGenerationOutputFormat
        self.stateManagement = stateManagement
        self.requestRetryPolicy = requestRetryPolicy
        self.maximumBufferedEvents = max(1, min(maximumBufferedEvents, 4_096))
        self.maximumModelPasses = maximumModelPasses.map { max(0, $0) }
        self.maximumResponseBytes = maximumResponseBytes.map { max(0, $0) }
        self.logging = logging
    }

    public init(
        model: CodexModel,
        baseURL: URL = URL(string: "https://chatgpt.com/backend-api/codex")!,
        reasoningEffort: ReasoningEffort? = nil,
        instructions: String = """
        You are a helpful assistant embedded in an iOS app. Respond naturally, keep the user oriented, and use registered tools when they are helpful. Do not assume shell, terminal, repository, or desktop capabilities unless a host-defined tool explicitly provides them.
        """,
        modelClientVersion: String = "0.177.4",
        originator: String = "codex_cli_rs",
        streamIdleTimeout: TimeInterval = 60,
        extraHeaders: [String: String] = [:],
        enableReasoningSummaries: Bool = false,
        enableWebSearch: Bool = false,
        webSearchPolicy: AgentWebSearchPolicy? = nil,
        enableImageGeneration: Bool = false,
        imageGenerationOutputFormat: String = "png",
        stateManagement: CodexResponsesStateManagement = .clientManaged,
        requestRetryPolicy: RequestRetryPolicy = .default,
        maximumBufferedEvents: Int = 64,
        maximumModelPasses: Int? = 32,
        maximumResponseBytes: Int? = 256 * 1_024 * 1_024,
        logging: AgentLoggingConfiguration = .disabled
    ) {
        self.init(
            baseURL: baseURL,
            model: model.rawValue,
            reasoningEffort: reasoningEffort ?? model.info?.defaultReasoningEffort ?? .medium,
            instructions: instructions,
            modelClientVersion: modelClientVersion,
            originator: originator,
            streamIdleTimeout: streamIdleTimeout,
            extraHeaders: extraHeaders,
            enableReasoningSummaries: enableReasoningSummaries,
            enableWebSearch: enableWebSearch,
            webSearchPolicy: webSearchPolicy,
            enableImageGeneration: enableImageGeneration,
            imageGenerationOutputFormat: imageGenerationOutputFormat,
            stateManagement: stateManagement,
            requestRetryPolicy: requestRetryPolicy,
            maximumBufferedEvents: maximumBufferedEvents,
            maximumModelPasses: maximumModelPasses,
            maximumResponseBytes: maximumResponseBytes,
            logging: logging
        )
    }
}

extension CodexResponsesBackendConfiguration {
    var defaultThreadConfiguration: AgentThreadConfiguration {
        AgentThreadConfiguration(
            model: model,
            reasoningEffort: reasoningEffort
        )
    }

    func modelContextWindowTokenCount(for model: String) -> Int? {
        let normalizedModel = model.lowercased()
        if let contextWindowTokenCount = CodexModel(rawValue: normalizedModel).info?.contextWindowTokenCount {
            return contextWindowTokenCount
        }
        if normalizedModel == "gpt-5" {
            return 272_000
        }
        return nil
    }

    func usableContextWindowTokenCount(for model: String) -> Int? {
        guard let modelContextWindowTokenCount = modelContextWindowTokenCount(for: model) else {
            return nil
        }
        return (modelContextWindowTokenCount * 95) / 100
    }

    var modelContextWindowTokenCount: Int? {
        modelContextWindowTokenCount(for: model)
    }

    var usableContextWindowTokenCount: Int? {
        usableContextWindowTokenCount(for: model)
    }
}

public actor CodexResponsesBackend: AgentBackend {
    public let baseInstructions: String?
    public let defaultThreadConfiguration: AgentThreadConfiguration?

    let configuration: CodexResponsesBackendConfiguration
    let modelSelector: (any CodexModelSelecting)?
    let logger: AgentLogger
    let urlSession: URLSession
    let encoder = JSONEncoder()
    let decoder = JSONDecoder()
    var modelCatalogs: [String: CodexModelCacheEntry] = [:]
    var catalogDenials: [String: UUID] = [:]
    var catalogAccountID: String?
    let rateLimitStore = CodexRateLimitStore()

    public init(
        configuration: CodexResponsesBackendConfiguration = CodexResponsesBackendConfiguration(),
        urlSession: URLSession = .shared,
        modelSelector: (any CodexModelSelecting)? = nil
    ) {
        self.configuration = configuration
        self.modelSelector = modelSelector
        self.logger = AgentLogger(configuration: configuration.logging)
        self.urlSession = urlSession
        self.baseInstructions = configuration.instructions
        self.defaultThreadConfiguration = configuration.defaultThreadConfiguration
    }

    public func createThread(session _: ChatGPTSession) async throws -> AgentThread {
        AgentThread(
            id: UUID().uuidString,
            configuration: configuration.defaultThreadConfiguration
        )
    }

    public func resumeThread(id: String, session _: ChatGPTSession) async throws -> AgentThread {
        AgentThread(
            id: id,
            configuration: configuration.defaultThreadConfiguration
        )
    }

    public func beginTurn(
        thread: AgentThread,
        history: [AgentMessage],
        message: Request,
        instructions: String,
        responseFormat: AgentStructuredOutputFormat?,
        streamedStructuredOutput: AgentStreamedStructuredOutputRequest?,
        tools: [ToolDefinition],
        session: ChatGPTSession
    ) async throws -> AgentTurnStream {
        try await beginTurn(
            thread: thread,
            history: history,
            providerContext: nil,
            message: message,
            instructions: instructions,
            responseFormat: responseFormat,
            streamedStructuredOutput: streamedStructuredOutput,
            tools: tools,
            session: session
        )
    }

    public func beginTurn(
        thread: AgentThread,
        history: [AgentMessage],
        providerContext: AgentProviderContext?,
        message: Request,
        instructions: String,
        responseFormat: AgentStructuredOutputFormat?,
        streamedStructuredOutput: AgentStreamedStructuredOutputRequest?,
        tools: [ToolDefinition],
        session: ChatGPTSession
    ) async throws -> AgentTurnStream {
        try message.limits?.validate()
        var message = message
        message.webSearch = try configuration.webSearchCapabilities.resolve(message.webSearch)
        var thread = thread
        if modelSelector != nil || message.modelOverride != nil || message.resolvedModelSelection != nil {
            thread.configuration = try await prepareModelSelection(for: message, in: thread,
                responseFormat: responseFormat ?? streamedStructuredOutput?.responseFormat, session: session).configuration
        }
        let responseContract: AgentResponseContract?
        if let streamedStructuredOutput {
            responseContract = AgentResponseContract(
                format: streamedStructuredOutput.responseFormat,
                deliveryMode: .streaming(options: streamedStructuredOutput.options)
            )
        } else if let responseFormat {
            responseContract = AgentResponseContract(format: responseFormat, deliveryMode: .oneShot)
        } else {
            responseContract = nil
        }
        catalogAccountID = session.binding.cacheKey
        let model = thread.configuration?.model ?? configuration.model
        return CodexResponsesTurnSession(
            configuration: samplingConfiguration(for: model, session: session),
            logger: logger,
            instructions: instructions,
            responseContract: responseContract,
            urlSession: urlSession,
            encoder: encoder,
            decoder: decoder,
            thread: thread,
            history: history,
            providerContext: providerContext,
            message: message,
            tools: tools,
            session: session,
            rateLimitStore: rateLimitStore,
            catalogObserver: { response in
                await self.observeCatalogHint(response, model: model, cacheKey: session.binding.cacheKey)
            },
            supportsImageDetailOriginal: supportsImageDetailOriginal(for: model, session: session)
        ).stream
    }

    func samplingConfiguration(for model: String, session: ChatGPTSession) -> CodexResponsesBackendConfiguration {
        guard configuration.enableReasoningSummaries,
              modelCatalogs[session.binding.cacheKey]?.models.first(where: { $0.model.rawValue == model })?
                .supportsReasoningSummaryParameter == false else { return configuration }
        var effective = configuration
        effective.enableReasoningSummaries = false
        return effective
    }

    func supportsImageDetailOriginal(for model: String, session: ChatGPTSession) -> Bool {
        if let remote = modelCatalogs[session.binding.cacheKey]?.models.first(where: { $0.model.rawValue == model }) {
            return remote.supportsImageDetailOriginal ?? false
        }
        return CodexModel(rawValue: model).info?.supportsImageDetailOriginal ?? false
    }

}

extension CodexResponsesBackend: AgentBackendProviderContextSupporting {}

extension CodexResponsesBackend: AgentBackendContextWindowProviding {
    public var modelContextWindowTokenCount: Int? {
        configuration.modelContextWindowTokenCount
    }

    public var usableContextWindowTokenCount: Int? {
        configuration.usableContextWindowTokenCount
    }

    public func modelContextWindowTokenCount(for model: String) async -> Int? {
        window(for: model, account: catalogAccountID)
    }

    func window(for model: String, account: String?) -> Int? {
        if let account,
           let remote = modelCatalogs[account]?.models.first(where: { $0.model.rawValue == model }),
           let window = remote.contextWindowTokenCount { return window }
        return configuration.modelContextWindowTokenCount(for: model)
    }

    public func usableContextWindowTokenCount(for model: String) async -> Int? {
        guard let window = await modelContextWindowTokenCount(for: model) else { return nil }
        return (window / 100) * 95
    }
}

extension CodexResponsesBackend {
    static func structuredMetadata(
        from text: String,
        responseFormat: AgentStructuredOutputFormat?
    ) -> AgentStructuredOutputMetadata? {
        guard let responseFormat else {
            return nil
        }

        let payloadText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = payloadText.data(using: .utf8),
              let payload = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            return nil
        }

        return AgentStructuredOutputMetadata(
            formatName: responseFormat.name,
            payload: payload
        )
    }
}

private struct CodexResponsesTurnSession {
    let stream: AgentTurnStream

    init(
        configuration: CodexResponsesBackendConfiguration,
        logger: AgentLogger,
        instructions: String,
        responseContract: AgentResponseContract?,
        urlSession: URLSession,
        encoder: JSONEncoder,
        decoder: JSONDecoder,
        thread: AgentThread,
        history: [AgentMessage],
        providerContext: AgentProviderContext?,
        message: Request,
        tools: [ToolDefinition],
        session: ChatGPTSession,
        rateLimitStore: CodexRateLimitStore,
        catalogObserver: @escaping @Sendable (HTTPURLResponse) async -> Void,
        supportsImageDetailOriginal: Bool
    ) {
        let pendingToolResults = PendingToolResults()
        let control = CodexTurnControl()
        let cancellation = AgentTurnCancellationHandle()
        let readiness = AgentTurnReadiness()
        let turn = AgentTurn(id: UUID().uuidString, threadID: thread.id)
        let threadConfiguration = thread.configuration ?? configuration.defaultThreadConfiguration

        let (events, continuation) = AgentEventChannel<AgentBackendEvent>.makeStream(capacity: configuration.maximumBufferedEvents)
        do {
            let runner = CodexResponsesTurnRunner(
                configuration: configuration,
                logger: logger,
                instructions: instructions,
                responseContract: responseContract,
                threadConfiguration: threadConfiguration,
                urlSession: urlSession,
                encoder: encoder,
                decoder: decoder,
                threadID: thread.id,
                turnID: turn.id,
                turnStartedAt: turn.startedAt,
                request: message,
                tools: tools,
                session: session,
                pendingToolResults: pendingToolResults,
                supportsImageDetailOriginal: supportsImageDetailOriginal,
                control: control,
                catalogObserver: catalogObserver,
                rateLimitObserver: { snapshots in
                    await rateLimitStore.update(snapshots, accountID: session.binding.cacheKey)
                },
                streamReady: { await readiness.resolve(.success(())) },
                continuation: continuation
            )

            let producerTask = Task {
                defer { cancellation.clear() }
                do {
                    try await continuation.yield(.turnStarted(turn))
                    let result = try await runner.run(
                        history: history,
                        providerContext: providerContext
                    )

                    logger.info(
                        .network,
                        "Backend turn completed.",
                        metadata: [
                            "thread_id": thread.id,
                            "turn_id": turn.id,
                            "usage_id": turn.id
                        ].merging(AgentUsage.aggregateLogMetadata(result.usage, scope: "turn",
                            event: "usage.turn.backend_completed")) { _, new in new }
                    )

                    try await continuation.yield(
                        .providerContextUpdated(
                            threadID: thread.id,
                            context: result.providerContext
                        )
                    )

                    try await continuation.yield(
                        .turnCompleted(
                            AgentTurnSummary(
                                threadID: thread.id,
                                turnID: turn.id,
                                usage: result.usage,
                                usageObservations: result.usageObservations
                            )
                        )
                    )
                    await pendingToolResults.close()
                    continuation.finish()
                } catch {
                    await readiness.resolve(.failure(error))
                    logger.error(
                        .network,
                        "Backend turn failed.",
                        metadata: [
                            "thread_id": thread.id,
                            "turn_id": turn.id,
                            "error": error.localizedDescription
                        ]
                    )
                    await control.close()
                    await pendingToolResults.close()
                    continuation.finish(throwing: error)
                }
            }
            cancellation.install { producerTask.cancel() }
            continuation.onCancellation { producerTask.cancel() }
        }
        stream = AgentTurnStream(events: events, steer: { message in
            guard message.threadID == thread.id, message.role == .user,
                  !message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !message.images.isEmpty else {
                throw AgentRuntimeError.invalidMessageContent()
            }
            try await control.steer(message)
        }, interrupt: {
            cancellation.cancel()
            Task { await readiness.resolve(.failure(CancellationError())) }
        }, waitUntilReady: { try await readiness.wait() }) { result, invocationID in
            try await pendingToolResults.resolve(result, for: invocationID)
        }
    }
}
