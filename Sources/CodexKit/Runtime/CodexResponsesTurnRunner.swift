import Foundation

struct CodexResponsesTurnResult: Sendable {
    let usage: AgentUsage
    let usageObservations: [AgentUsageObservation]
    let providerContext: AgentProviderContext
}

struct CodexResponsesTurnRunner {
    let configuration: CodexResponsesBackendConfiguration
    let logger: AgentLogger
    let instructions: String
    let responseContract: AgentResponseContract?
    let threadConfiguration: AgentThreadConfiguration
    let requestFactory: CodexResponsesRequestFactory
    let streamClient: CodexResponsesEventStreamClient
    let toolOutputAdapter: CodexResponsesToolOutputAdapter
    let threadID: String
    let turnID: String
    let turnStartedAt: Date
    let request: Request
    let tools: [ToolDefinition]
    let session: ChatGPTSession
    let authenticationContext = AgentAuthenticationContext.current
    let control: CodexTurnControl
    let pendingToolResults: PendingToolResults
    let continuation: AgentEventChannel<AgentBackendEvent>
    let streamReady: @Sendable () async -> Void

    init(
        configuration: CodexResponsesBackendConfiguration,
        logger: AgentLogger,
        instructions: String,
        responseContract: AgentResponseContract?,
        threadConfiguration: AgentThreadConfiguration,
        urlSession: URLSession,
        encoder: JSONEncoder,
        decoder: JSONDecoder,
        threadID: String,
        turnID: String,
        turnStartedAt: Date,
        request: Request,
        tools: [ToolDefinition],
        session: ChatGPTSession,
        pendingToolResults: PendingToolResults,
        supportsImageDetailOriginal: Bool? = nil,
        control: CodexTurnControl = CodexTurnControl(),
        catalogObserver: @escaping @Sendable (HTTPURLResponse) async -> Void = { _ in },
        rateLimitObserver: @escaping @Sendable ([AgentRateLimitSnapshot]) async -> Void = { _ in },
        streamReady: @escaping @Sendable () async -> Void = {},
        continuation: AgentEventChannel<AgentBackendEvent>
    ) {
        self.configuration = configuration
        self.logger = logger
        self.instructions = instructions
        self.responseContract = responseContract
        self.threadConfiguration = threadConfiguration
        self.requestFactory = CodexResponsesRequestFactory(configuration: configuration, encoder: encoder,
            supportsImageDetailOriginal: supportsImageDetailOriginal)
        self.streamClient = CodexResponsesEventStreamClient(
            urlSession: urlSession,
            decoder: decoder,
            logger: logger,
            maximumBufferedEvents: configuration.maximumBufferedEvents,
            responseBudget: CodexResponseBudget(maximumBytes:
                (request.limits?.maximumResponseBytes ?? .inherit).resolve(configuration.maximumResponseBytes)),
            catalogObserver: catalogObserver,
            rateLimitObserver: rateLimitObserver
        )
        self.toolOutputAdapter = CodexResponsesToolOutputAdapter(urlSession: urlSession)
        self.threadID = threadID
        self.turnID = turnID
        self.turnStartedAt = turnStartedAt
        self.request = request
        self.tools = tools
        self.session = session
        self.control = control
        self.pendingToolResults = pendingToolResults
        self.continuation = continuation
        self.streamReady = streamReady
    }

    func run(
        history: [AgentMessage],
        providerContext: AgentProviderContext?
    ) async throws -> CodexResponsesTurnResult {
        let runStartedAt = Date()
        logger.debug(
            .network,
            "Starting backend turn runner.",
            metadata: [
                "thread_id": threadID,
                "turn_id": turnID,
                "history_count": "\(history.count)",
                "tool_count": "\(tools.count)"
            ]
        )
        let providerState = CodexResponsesProviderState(context: providerContext)
        try providerState?.validateClientManagedState()
        var state = TurnRunState(
            workingHistory: try initialWorkingHistory(
                history: history,
                providerState: providerState,
                newMessage: request
            )
        )

        state.availableAttachments = CodexResponsesImageReferences.attachments(in: history, additional: request.images)
        state.contextUsage = providerState?.contextUsage
        try await runTurnPasses(state: &state)
        try await emitPendingAssistantFallbackIfNeeded(state: &state)
        logger.info(
            .network,
            "Backend turn runner finished.",
            metadata: [
                "thread_id": threadID,
                "turn_id": turnID,
                "duration_ms": "\(Int(Date().timeIntervalSince(runStartedAt) * 1000))",
                "usage_id": turnID
            ].merging(AgentUsage.aggregateLogMetadata(state.aggregateUsage, scope: "turn",
                event: "usage.turn.runner_completed")) { _, new in new }
        )
        return try turnResult(from: state)
    }

    private func turnResult(
        from state: TurnRunState
    ) throws -> CodexResponsesTurnResult {
        var updatedProviderState = CodexResponsesProviderState(items: try CodexResponsesImageReferences.externalize(
            state.workingHistory.map(\.jsonValue)
        ))
        updatedProviderState.contextUsage = state.contextUsage
        return CodexResponsesTurnResult(
            usage: state.aggregateUsage,
            usageObservations: state.usageAccumulator.observations,
            providerContext: updatedProviderState.agentProviderContext
        )
    }

    func initialWorkingHistory(
        history: [AgentMessage],
        providerState: CodexResponsesProviderState?,
        newMessage: Request
    ) throws -> [WorkingHistoryItem] {
        var workingHistory: [WorkingHistoryItem]
        if let items = providerState?.items, !items.isEmpty {
            // Expand references only in the outbound request so missing-image
            // placeholders never overwrite the saved provider history.
            workingHistory = items.map(WorkingHistoryItem.raw)
        } else {
            workingHistory = workingHistoryItems(from: history)
        }
        workingHistory.append(contentsOf: developerMessages(for: newMessage))
        if newMessage.hasVisibleContent {
            workingHistory.append(.userMessage(newMessage.userMessage(in: threadID)))
        }
        return workingHistory
    }

    func workingHistoryItems(
        from history: [AgentMessage]
    ) -> [WorkingHistoryItem] {
        history.flatMap { message -> [WorkingHistoryItem] in
            guard let interaction = message.toolInteraction else {
                return [.visibleMessage(message)]
            }

            return [
                .functionCall(
                    FunctionCallRecord(
                        name: interaction.invocation.toolName,
                        callID: interaction.invocation.id,
                        argumentsRaw: interaction.invocation.arguments.prettyJSONString
                    )
                ),
                .functionCallOutput(
                    callID: interaction.invocation.id,
                    output: toolOutputAdapter.text(from: interaction.result)
                ),
            ]
        }
    }

    func developerMessages(
        for message: Request
    ) -> [WorkingHistoryItem] {
        var sections: [String] = []

        if let context = message.context {
            sections.append(
                RequestContextTransport(
                    schemaName: context.schemaName,
                    payload: context.payload
                ).formattedText
            )
        }

        if let options = message.options {
            sections.append(
                RequestOptionsTransport(
                    mode: options.mode,
                    requirements: options.requirements
                ).formattedText
            )
        }

        if let streamedStructuredOutput = responseContract?.streamedRequest {
            sections.append(
                StreamedStructuredOutputTransport(
                    responseFormat: streamedStructuredOutput.responseFormat,
                    options: streamedStructuredOutput.options
                ).formattedText
            )
        }

        guard !sections.isEmpty else {
            return []
        }

        return [.developerMessage(sections.joined(separator: "\n\n"))]
    }

    func runTurnPasses(
        state: inout TurnRunState
    ) async throws {
        var nextPass: TurnPassDisposition = .needsAnotherPass
        var passesRemaining = configuration.maximumModelPasses

        while case .needsAnotherPass = nextPass {
            try Task.checkCancellation()
            if let remaining = passesRemaining {
                guard remaining > 0 else { throw AgentRuntimeError.executionLimitExceeded(.modelPasses) }
                passesRemaining = remaining - 1
            }
            state.passNumber += 1
            state.usageRequestID = UUID().uuidString
            nextPass = try await runTurnPassWithRetry(state: &state)
            if try await absorbSteering(&state, closeIfEmpty: nextPass == .completed) {
                nextPass = .needsAnotherPass
            }
        }
    }

    private func absorbSteering(_ state: inout TurnRunState, closeIfEmpty: Bool) async throws -> Bool {
        let messages = await control.drain(closeIfEmpty: closeIfEmpty)
        for message in messages {
            state.availableAttachments.append(contentsOf: message.images)
            state.workingHistory.append(.userMessage(message))
            try await continuation.yield(.userMessageAccepted(message))
        }
        return !messages.isEmpty
    }

    func runTurnPassWithRetry(
        state: inout TurnRunState
    ) async throws -> TurnPassDisposition {
        let retryPolicy = AgentStructuredRecoveryContext.current == nil && !session.isTransferred ? configuration.requestRetryPolicy : .disabled
        // Build one request per pass. Retries replay the same request, while a new pass
        // is only started after tool output mutates the working history.
        let lease = try await authenticationContext?.resolve() ?? session
        var request = try await makeRequest(for: state, session: lease)
        // Image checks may suspend. Rebuild a continuation before its first transmission only.
        if state.passNumber > 1 {
            while try await absorbSteering(&state, closeIfEmpty: false) {
                try Task.checkCancellation()
                request = try await makeRequest(for: state, session: lease)
            }
        }
        logger.debug(
            .network,
            "Starting backend turn pass.",
            metadata: [
                "thread_id": threadID,
                "turn_id": turnID,
                "working_items": "\(state.workingHistory.count)"
            ]
        )

        for attempt in 1...retryPolicy.maxAttempts {
            state.beginAttempt()
            var retryState = RetryAttemptState()
            logger.debug(
                .network,
                "Starting backend turn pass attempt.",
                metadata: [
                    "thread_id": threadID,
                    "turn_id": turnID,
                    "attempt": "\(attempt)",
                    "max_attempts": "\(retryPolicy.maxAttempts)"
                ]
            )
            do {
                let attemptLease = try await authenticationContext?.resolve() ?? lease
                var authenticatedRequest = request
                authenticatedRequest.setValue("Bearer \(attemptLease.accessToken)", forHTTPHeaderField: "Authorization")
                let disposition = try await consumeAuthenticatedStream(
                    request: authenticatedRequest,
                    lease: attemptLease,
                    state: &state,
                    retryState: &retryState
                )
                logger.debug(
                    .network,
                    "Backend turn pass attempt completed.",
                    metadata: [
                        "thread_id": threadID,
                        "turn_id": turnID,
                        "attempt": "\(attempt)",
                        "needs_another_pass": "\(disposition == .needsAnotherPass)"
                    ]
                )
                return disposition
            } catch {
                let retryDecision = retryDecision(
                    error,
                    attempt: attempt,
                    policy: retryPolicy,
                    retryState: retryState
                )
                guard retryDecision.shouldRetry else {
                    logger.error(
                        .network,
                        "Backend turn pass failed without retry.",
                        metadata: [
                            "thread_id": threadID,
                            "turn_id": turnID,
                            "attempt": "\(attempt)",
                            "max_attempts": "\(retryPolicy.maxAttempts)",
                            "has_visible_output": "\(retryState.hasVisibleOutput)",
                            "has_non_replayable_output": "\(retryState.hasNonReplayableOutput)",
                            "retryable_error": "\(retryDecision.retryableError)",
                            "retry_blocked_by": retryDecision.blockedBy ?? "unknown",
                            "error": error.localizedDescription
                        ]
                    )
                    if let error = error as? AgentRuntimeError {
                        throw error.withTerminalRateLimitGuidance().withRetryInformation(.init(attempt: attempt, maximumAttempts: retryPolicy.maxAttempts,
                            isRetryable: retryDecision.retryableError,
                            safety: retryState.hasVisibleOutput ? .outputAlreadyEmitted : .beforeOutput))
                    }
                    throw error
                }
                logger.warning(
                    .retry,
                    "Retrying backend turn pass.",
                    metadata: [
                        "thread_id": threadID,
                        "turn_id": turnID,
                        "attempt": "\(attempt)",
                        "max_attempts": "\(retryPolicy.maxAttempts)",
                        "retryable_error": "\(retryDecision.retryableError)",
                        "error": error.localizedDescription
                    ]
                )
                try await sleepBeforeRetry(attempt: attempt, policy: retryPolicy, error: error)
            }
        }

        return .completed
    }

    func makeRequest(
        for state: TurnRunState, session: ChatGPTSession? = nil
    ) async throws -> URLRequest {
        let projected = try await CodexResponsesImageAvailability.prepare(state.workingHistory.map(\.jsonValue),
            checker: configuration.imageAvailabilityChecker)
        var wire = try requestFactory.buildURLRequest(
            threadConfiguration: threadConfiguration,
            instructions: instructions,
            responseContract: responseContract,
            threadID: threadID,
            items: try CodexResponsesImageReferences.restore(projected,
                using: state.availableAttachments)
                .map(WorkingHistoryItem.raw),
            tools: tools,
            session: session ?? self.session,
            webSearch: request.webSearch
        )
        if let body = AgentStructuredRecoveryContext.current?.frozenBody { wire.httpBody = body }
        return wire
    }

    func consumeEventStream(
        request: URLRequest,
        state: inout TurnRunState,
        retryState: inout RetryAttemptState
    ) async throws -> TurnPassDisposition {
        var passDisposition: TurnPassDisposition = .completed
        var observation = ResponsesAttemptObservation()
        observation.hasToolActivity = state.hasToolActivity
        var request = request
        var usageAttemptID = UUID().uuidString
        var recordedUsage = false
        if let recovery = AgentStructuredRecoveryContext.current {
            let attemptID = try await recovery.authorizeAttempt()
            usageAttemptID = attemptID
            request.setValue(attemptID, forHTTPHeaderField: "x-client-request-id")
        }
        if let current = try await authenticationContext?.resolve() {
            request.setValue("Bearer \(current.accessToken)", forHTTPHeaderField: "Authorization")
            request.setValue(current.account.id, forHTTPHeaderField: "ChatGPT-Account-ID")
            retryState.accessTokenUsed = current.accessToken
        }
        let metrics = ResponsesStreamMetrics(clientRequestID: self.request.clientRequestID,
            requestID: request.value(forHTTPHeaderField: "x-client-request-id"))
        metrics.update(observation)
        let budget = AgentTurnBudget.current
        budget?.beginStream(metrics)
        defer { budget?.endStream(metrics) }
        var client = streamClient
        client.metrics = metrics
        var outcome = "completed"
        defer { metrics.log(to: logger, turnID: turnID, outcome: outcome) }
        do {
            let stream = try await client.streamEvents(request: request)
            await streamReady()
            var summaries = CodexReasoningSummaries(configuration: configuration,
                frozenBody: AgentStructuredRecoveryContext.current?.frozenBody)
            for try await var event in stream {
                if let sequence = event.sequenceNumber, let previous = observation.lastSequenceNumber, sequence <= previous {
                    continue
                }
                summaries.route(&event)
                observation.observe(event)
                metrics.update(observation)
                switch event.kind {
                case let .completed(usage, _):
                    recordedUsage = true
                    await recordUsage(usage, outcome: .completed, responseID: observation.responseID,
                        attemptID: usageAttemptID, state: &state)
                case let .failed(error, _):
                    recordedUsage = true
                    await recordUsage(event.terminalUsage ?? .unavailable(),
                        outcome: error.knownCode == .responsesStreamIncomplete ? .incomplete : .failed,
                        responseID: observation.responseID, attemptID: usageAttemptID, state: &state)
                default: break
                }
                try await AgentStructuredRecoveryContext.current?.observe(observation)
                if AgentStructuredRecoveryContext.current != nil, observation.hasToolActivity {
                    throw AgentRecoveryError.toolsUnsupported
                }
                let eventResult = try await handleStreamEvent(event, state: &state)
                passDisposition = passDisposition.merging(with: eventResult.passDisposition)
                retryState.record(eventResult)
                if case .completed = event.kind {
                    return passDisposition
                }
            }
            try Task.checkCancellation()
            throw AgentRuntimeError(
                code: .responsesStreamDisconnected,
                message: "The Responses stream closed before response.completed."
            )
        } catch {
            outcome = error is CancellationError || Task.isCancelled ? "cancelled" : "failed"
            if !recordedUsage {
                await recordUsage(.unavailable(), outcome: .unknown, responseID: observation.responseID,
                    attemptID: usageAttemptID, state: &state)
            }
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            let failure = observation.failure(error, clientRequestID: self.request.clientRequestID,
                requestID: request.value(forHTTPHeaderField: "x-client-request-id"), stream: metrics.snapshot())
            outcome = failure.interruption?.outcome.rawValue ?? outcome
            try await AgentStructuredRecoveryContext.current?.failed(failure)
            throw failure
        }
    }
}
