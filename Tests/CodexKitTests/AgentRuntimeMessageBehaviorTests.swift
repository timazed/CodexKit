import Combine
@testable import CodexKit
import XCTest

extension AgentRuntimeTests {
    func testRequestEncodesTypedOptionsSeparatelyFromContext() async throws {
        struct PlannerContext: Codable, Sendable {
            let objective: String
        }

        enum LookupMode: RequestMode {
            case research

            var naturalLanguage: String {
                "Research the request and gather grounded information."
            }
        }

        enum LookupRequirement: RequestRequirement {
            case address
            case image

            var naturalLanguage: String {
                switch self {
                case .address:
                    "Find the venue address."
                case .image:
                    "Retrieve one venue-relevant image."
                }
            }
        }

        struct LookupOptions: Sendable, RequestOptionsRepresentable {
            let mode: LookupMode
            let requirements: [LookupRequirement]
        }

        let request = try Request(
            text: "Find Mr Wong's",
            context: PlannerContext(objective: "Lookup a venue."),
            options: LookupOptions(mode: .research, requirements: [.address, .image]),
            contextSchemaName: "PlannerContext"
        )

        let compiled = Request(text: "Find Mr Wong's",
            preparedContext: .object(["objective": .string("Lookup a venue.")]),
            options: LookupOptions(mode: .research, requirements: [.address, .image]),
            contextSchemaName: "PlannerContext")
        XCTAssertEqual(request, compiled)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(try encoder.encode(request), try encoder.encode(compiled))
        for payload in [nil, JSONValue.null] {
            let prepared = Request(text: "empty", preparedContext: payload, options: Optional<LookupOptions>.none)
            XCTAssertEqual(prepared.context?.payload, payload)
            XCTAssertEqual(try JSONDecoder().decode(Request.self, from: encoder.encode(prepared)), prepared)
        }

        XCTAssertEqual(request.context?.schemaName, "PlannerContext")
        XCTAssertEqual(
            request.context?.payload,
            .object([
                "objective": .string("Lookup a venue."),
            ])
        )
        XCTAssertEqual(request.options?.schemaName, "LookupOptions")
        XCTAssertEqual(request.options?.mode, "Research the request and gather grounded information.")
        XCTAssertEqual(
            request.options?.requirements,
            [
                "Find the venue address.",
                "Retrieve one venue-relevant image.",
            ]
        )
    }

    func testRequestCorrelationSurvivesCodableRoundTrip() throws {
        let request = Request(text: "Analyse this race")
            .correlated(with: "assessment-123")

        let encoded = try JSONEncoder().encode(request)
        let decoded = try JSONDecoder().decode(Request.self, from: encoded)

        XCTAssertEqual(decoded.clientRequestID, "assessment-123")
        XCTAssertEqual(decoded.text, "Analyse this race")
        XCTAssertEqual(decoded, request)
    }

    func testOptionsOnlyRequestDoesNotCreateValidContent() async throws {
        enum LookupMode: RequestMode {
            case enrichment

            var naturalLanguage: String {
                "Enrich the known result with additional grounded details."
            }
        }

        enum LookupRequirement: RequestRequirement {
            case address

            var naturalLanguage: String {
                "Find the venue address."
            }
        }

        struct LookupOptions: Sendable, RequestOptionsRepresentable {
            let mode: LookupMode
            let requirements: [LookupRequirement]
        }

        let request = try Request(
            text: "",
            options: LookupOptions(mode: .enrichment, requirements: [.address])
        )

        XCTAssertFalse(request.hasContent)
        XCTAssertFalse(request.hasVisibleContent)
    }

    func testTypedStructuredInputRequestResolvesSeparatelyFromVisiblePrompt() async throws {
        struct PlannerContext: Codable, Sendable {
            let objective: String
            let customerTier: String
        }

        let backend = InMemoryAgentBackend(
            structuredResponseText: #"{"reply":"Your order is already in transit.","priority":"high"}"#
        )
        let runtime = try AgentRuntime(configuration: .init(
            authProvider: DemoChatGPTAuthProvider(),
            secureStore: KeychainSessionSecureStore(service: "CodexKitTests.ChatGPTSession", account: UUID().uuidString),
            backend: backend,
            approvalPresenter: AutoApprovalPresenter(),
            stateStore: InMemoryRuntimeStateStore()
        ))
        _ = try await runtime.restore()
        _ = try await runtime.useSession(demoSession())

        let thread = try await runtime.createThread(title: "Structured Input")
        let reply = try await runtime.send(
            try Request(
                text: "Draft a shipping reply.",
                context: PlannerContext(
                    objective: "Resolve a delayed shipment complaint.",
                    customerTier: "plus"
                ),
                contextSchemaName: "PlannerContext"
            ),
            in: thread.id,
            response: ShippingReplyDraft.self
        )

        XCTAssertEqual(
            reply,
            ShippingReplyDraft(
                reply: "Your order is already in transit.",
                priority: "high"
            )
        )

        let receivedMessage = await backend.receivedMessages().last
        XCTAssertEqual(receivedMessage?.text, "Draft a shipping reply.")
        XCTAssertEqual(receivedMessage?.context?.schemaName, "PlannerContext")
        XCTAssertEqual(
            receivedMessage?.context?.payload,
            .object([
                "objective": .string("Resolve a delayed shipment complaint."),
                "customerTier": .string("plus"),
            ])
        )

        let messages = await runtime.messages(for: thread.id)
        XCTAssertEqual(messages.first?.role, .user)
        XCTAssertEqual(messages.first?.text, "Draft a shipping reply.")
        XCTAssertFalse(messages.first?.text.contains("Resolve a delayed shipment complaint.") ?? true)
    }

    func testEphemeralRequestSkipsThreadHistoryAndPersistence() async throws {
        let backend = InMemoryAgentBackend()
        let runtime = try AgentRuntime(configuration: .init(
            authProvider: DemoChatGPTAuthProvider(),
            secureStore: KeychainSessionSecureStore(service: "CodexKitTests.ChatGPTSession", account: UUID().uuidString),
            backend: backend,
            approvalPresenter: AutoApprovalPresenter(),
            stateStore: InMemoryRuntimeStateStore()
        ))
        _ = try await runtime.restore()
        _ = try await runtime.useSession(demoSession())

        let thread = try await runtime.createThread(title: "Ephemeral")
        _ = try await runtime.send(Request(text: "Remember this normal turn."), in: thread.id)
        let messagesBeforeEphemeral = await runtime.messages(for: thread.id)

        let reply = try await runtime.send(
            Request(
                text: "Answer without using stored thread history.",
                executionMode: .ephemeral
            ),
            in: thread.id
        )

        XCTAssertEqual(reply, "Echo: Answer without using stored thread history.")
        let receivedHistoryCounts = await backend.receivedHistoryCounts()
        XCTAssertEqual(receivedHistoryCounts.last, 0)
        XCTAssertGreaterThanOrEqual(receivedHistoryCounts.count, 2)

        let messages = await runtime.messages(for: thread.id)
        XCTAssertEqual(messages.map(\.text), messagesBeforeEphemeral.map(\.text))
        XCTAssertEqual(messages.map(\.text), [
            "Remember this normal turn.",
            "Echo: Remember this normal turn.",
        ])
    }

    func testStreamedRequestDoesNotReplayCurrentUserMessageInHistory() async throws {
        let backend = InMemoryAgentBackend()
        let runtime = try AgentRuntime(configuration: .init(
            authProvider: DemoChatGPTAuthProvider(),
            secureStore: KeychainSessionSecureStore(service: "CodexKitTests.ChatGPTSession", account: UUID().uuidString),
            backend: backend,
            approvalPresenter: AutoApprovalPresenter(),
            stateStore: InMemoryRuntimeStateStore()
        ))
        _ = try await runtime.restore()
        _ = try await runtime.useSession(demoSession())

        let thread = try await runtime.createThread(title: "No Duplicate Current Message")
        _ = try await runtime.send(Request(text: "First turn."), in: thread.id)
        _ = try await runtime.send(Request(text: "Second turn."), in: thread.id)

        let historyTexts = await backend.receivedHistoryTexts()
        XCTAssertEqual(historyTexts.last, [
            "First turn.",
            "Echo: First turn.",
        ])
    }

    func testEphemeralStructuredRequestReturnsPayloadWithoutPersistingMetadata() async throws {
        let backend = InMemoryAgentBackend(
            structuredResponseText: #"{"reply":"Computed without transcript writes.","priority":"normal"}"#
        )
        let runtime = try AgentRuntime(configuration: .init(
            authProvider: DemoChatGPTAuthProvider(),
            secureStore: KeychainSessionSecureStore(service: "CodexKitTests.ChatGPTSession", account: UUID().uuidString),
            backend: backend,
            approvalPresenter: AutoApprovalPresenter(),
            stateStore: InMemoryRuntimeStateStore()
        ))
        _ = try await runtime.restore()
        _ = try await runtime.useSession(demoSession())

        let thread = try await runtime.createThread(title: "Ephemeral Structured")
        let reply = try await runtime.send(
            Request(
                text: "Draft a transient shipping reply.",
                executionMode: .ephemeral
            ),
            in: thread.id,
            response: ShippingReplyDraft.self
        )

        XCTAssertEqual(
            reply,
            ShippingReplyDraft(
                reply: "Computed without transcript writes.",
                priority: "normal"
            )
        )
        let receivedHistoryCounts = await backend.receivedHistoryCounts()
        XCTAssertEqual(receivedHistoryCounts, [0])

        let messages = await runtime.messages(for: thread.id)
        XCTAssertTrue(messages.isEmpty)

        let metadata = try await runtime.fetchLatestStructuredOutputMetadata(id: thread.id)
        XCTAssertNil(metadata)
    }

    func testStructuredInputOnlyRequestDoesNotCreateVisibleUserTranscriptMessage() async throws {
        struct PlannerContext: Codable, Sendable {
            let objective: String
            let customerTier: String
        }

        let backend = InMemoryAgentBackend(
            structuredResponseText: #"{"reply":"I can work from the machine context alone.","priority":"normal"}"#
        )
        let runtime = try AgentRuntime(configuration: .init(
            authProvider: DemoChatGPTAuthProvider(),
            secureStore: KeychainSessionSecureStore(service: "CodexKitTests.ChatGPTSession", account: UUID().uuidString),
            backend: backend,
            approvalPresenter: AutoApprovalPresenter(),
            stateStore: InMemoryRuntimeStateStore()
        ))
        _ = try await runtime.restore()
        _ = try await runtime.useSession(demoSession())

        let thread = try await runtime.createThread(title: "Structured Input Only")
        let reply = try await runtime.send(
            try Request(
                text: "",
                context: PlannerContext(
                    objective: "Answer with a shipping status summary.",
                    customerTier: "pro"
                ),
                contextSchemaName: "PlannerContext"
            ),
            in: thread.id,
            response: ShippingReplyDraft.self
        )

        XCTAssertEqual(
            reply,
            ShippingReplyDraft(
                reply: "I can work from the machine context alone.",
                priority: "normal"
            )
        )

        let receivedMessage = await backend.receivedMessages().last
        XCTAssertEqual(receivedMessage?.text, "")
        XCTAssertEqual(receivedMessage?.context?.schemaName, "PlannerContext")

        let messages = await runtime.messages(for: thread.id)
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages.first?.role, .assistant)
    }

    func testRequestOptionsTravelSeparatelyFromVisiblePrompt() async throws {
        struct PlannerContext: Codable, Sendable {
            let objective: String
        }

        enum LookupMode: RequestMode {
            case research

            var naturalLanguage: String {
                "Research the request and gather grounded information."
            }
        }

        enum LookupRequirement: RequestRequirement {
            case address
            case image

            var naturalLanguage: String {
                switch self {
                case .address:
                    "Find the venue address."
                case .image:
                    "Retrieve one venue-relevant image."
                }
            }
        }

        struct LookupOptions: Sendable, RequestOptionsRepresentable {
            let mode: LookupMode
            let requirements: [LookupRequirement]
        }

        let backend = InMemoryAgentBackend(
            structuredResponseText: #"{"reply":"Here are the venue details.","priority":"normal"}"#
        )
        let runtime = try AgentRuntime(configuration: .init(
            authProvider: DemoChatGPTAuthProvider(),
            secureStore: KeychainSessionSecureStore(service: "CodexKitTests.ChatGPTSession", account: UUID().uuidString),
            backend: backend,
            approvalPresenter: AutoApprovalPresenter(),
            stateStore: InMemoryRuntimeStateStore()
        ))
        _ = try await runtime.restore()
        _ = try await runtime.useSession(demoSession())

        let thread = try await runtime.createThread(title: "Options")
        _ = try await runtime.send(
            try Request(
                text: "Find Mr Wong's in Sydney.",
                context: PlannerContext(objective: "Lookup a venue."),
                options: LookupOptions(
                    mode: .research,
                    requirements: [.address, .image]
                ),
                contextSchemaName: "PlannerContext"
            ),
            in: thread.id,
            response: ShippingReplyDraft.self
        )

        let receivedMessage = await backend.receivedMessages().last
        XCTAssertEqual(receivedMessage?.text, "Find Mr Wong's in Sydney.")
        XCTAssertEqual(receivedMessage?.context?.schemaName, "PlannerContext")
        XCTAssertEqual(receivedMessage?.options?.schemaName, "LookupOptions")
        XCTAssertEqual(receivedMessage?.options?.mode, "Research the request and gather grounded information.")
        XCTAssertEqual(
            receivedMessage?.options?.requirements,
            [
                "Find the venue address.",
                "Retrieve one venue-relevant image.",
            ]
        )

        let messages = await runtime.messages(for: thread.id)
        XCTAssertEqual(messages.first?.role, .user)
        XCTAssertEqual(messages.first?.text, "Find Mr Wong's in Sydney.")
        XCTAssertFalse(messages.first?.text.contains("requested venue fields") ?? true)
    }

    func testImportedContentInitializerBuildsMessageWithSharedURLs() async throws {
        let importedContent = AgentImportedContent(textSnippets: ["Customer says the package arrived damaged."], urls: [URL(string: "https://example.com/delivery-update")!])
        let request = Request(prompt: "Summarize and draft a reply.", importedContent: importedContent)
        XCTAssertTrue(request.text.contains("Summarize and draft a reply."))
        XCTAssertTrue(request.text.contains("https://example.com/delivery-update"))
        XCTAssertTrue(request.text.contains("Customer says the package arrived damaged."))
    }

    func testImageOnlyMessageIsAcceptedAndPersisted() async throws {
        let runtime = try AgentRuntime(configuration: .init(authProvider: DemoChatGPTAuthProvider(), secureStore: KeychainSessionSecureStore(service: "CodexKitTests.ChatGPTSession", account: UUID().uuidString), backend: InMemoryAgentBackend(), approvalPresenter: AutoApprovalPresenter(), stateStore: InMemoryRuntimeStateStore()))
        _ = try await runtime.restore()
        _ = try await runtime.useSession(demoSession())

        let thread = try await runtime.createThread(title: "Images")
        let image = AgentImageAttachment.png(Data([0x89, 0x50, 0x4E, 0x47]))
        _ = try await runtime.send(Request(text: "", images: [image]), in: thread.id)

        let messages = await runtime.messages(for: thread.id)
        XCTAssertEqual(messages.first?.images.count, 1)
        XCTAssertEqual(messages.first?.role, .user)
    }

    func testAssistantImagesAreCommittedToThreadHistory() async throws {
        let runtime = try AgentRuntime(configuration: .init(authProvider: DemoChatGPTAuthProvider(), secureStore: KeychainSessionSecureStore(service: "CodexKitTests.ChatGPTSession", account: UUID().uuidString), backend: ImageReplyAgentBackend(), approvalPresenter: AutoApprovalPresenter(), stateStore: InMemoryRuntimeStateStore()))
        _ = try await runtime.restore()
        _ = try await runtime.useSession(demoSession())

        let thread = try await runtime.createThread(title: "Assistant Images")
        let reply = try await runtime.send(Request(text: "show me an image"), in: thread.id)

        XCTAssertEqual(reply, "Attached 1 image")
        let messages = await runtime.messages(for: thread.id)
        XCTAssertEqual(messages.last?.role, .assistant)
        XCTAssertEqual(messages.last?.images.count, 1)
    }

    func testRuntimeStreamsToolApprovalAndCompletion() async throws {
        let runtime = try AgentRuntime(configuration: .init(authProvider: DemoChatGPTAuthProvider(), secureStore: KeychainSessionSecureStore(service: "CodexKitTests.ChatGPTSession", account: UUID().uuidString), backend: InMemoryAgentBackend(), approvalPresenter: AutoApprovalPresenter(), stateStore: InMemoryRuntimeStateStore(), tools: [.init(definition: ToolDefinition(name: "demo_lookup_profile", description: "Lookup profile", inputSchema: .object([:]), approvalPolicy: .requiresApproval), executor: AnyToolExecutor { invocation, _ in .success(invocation: invocation, text: "demo-result") })]))
        _ = try await runtime.restore()
        _ = try await runtime.useSession(demoSession())

        let thread = try await runtime.createThread()
        let stream = try await runtime.stream(Request(text: "please use the tool"), in: thread.id)

        var sawApproval = false
        var sawToolResult = false
        for try await event in stream {
            switch event {
            case .approvalRequested:
                sawApproval = true
            case let .toolCallFinished(result):
                sawToolResult = true
                XCTAssertEqual(result.primaryText, "demo-result")
            default:
                break
            }
        }

        XCTAssertTrue(sawApproval)
        XCTAssertTrue(sawToolResult)
        let contextState = try await runtime.fetchThreadContextState(id: thread.id)
        let toolInteraction = try XCTUnwrap(
            contextState?.effectiveMessages.first(where: { $0.role == .tool })?.toolInteraction
        )
        XCTAssertEqual(toolInteraction.invocation.toolName, "demo_lookup_profile")
        XCTAssertEqual(toolInteraction.result.primaryText, "demo-result")
    }

    func testStructuredStreamWorksAlongsideToolCalls() async throws {
        let runtime = try AgentRuntime(configuration: .init(authProvider: DemoChatGPTAuthProvider(), secureStore: KeychainSessionSecureStore(service: "CodexKitTests.ChatGPTSession", account: UUID().uuidString), backend: InMemoryAgentBackend(), approvalPresenter: AutoApprovalPresenter(), stateStore: InMemoryRuntimeStateStore(), tools: [.init(definition: ToolDefinition(name: "demo_lookup_profile", description: "Lookup profile", inputSchema: .object([:]), approvalPolicy: .requiresApproval), executor: AnyToolExecutor { invocation, _ in .success(invocation: invocation, text: "demo-result") })]))
        _ = try await runtime.restore()
        _ = try await runtime.useSession(demoSession())

        let thread = try await runtime.createThread()
        let stream = try await runtime.stream(Request(text: "please use the tool"), in: thread.id, response: ShippingReplyDraft.self)

        var sawToolResult = false
        var sawCommitted = false
        for try await event in stream {
            switch event {
            case .toolCallFinished:
                sawToolResult = true
            case .structuredOutputCommitted:
                sawCommitted = true
            default:
                break
            }
        }

        XCTAssertTrue(sawToolResult)
        XCTAssertTrue(sawCommitted)
    }

    func testSendMessageRecoversUnauthorizedFromStoredSession() async throws {
        let secureStore = KeychainSessionSecureStore(service: "CodexKitTests.ChatGPTSession", account: UUID().uuidString)
        let backend = UnauthorizedThenSuccessBackend(
            secureStore: secureStore,
            replacementSession: demoSession(accessToken: "demo-access-token-refreshed-1")
        )
        let runtime = try AgentRuntime(configuration: .init(authProvider: DemoChatGPTAuthProvider(), secureStore: secureStore, backend: backend, approvalPresenter: AutoApprovalPresenter(), stateStore: InMemoryRuntimeStateStore()))
        _ = try await runtime.restore()
        _ = try await runtime.useSession(demoSession(accessToken: "demo-access-token-initial"))

        let thread = try await runtime.createThread(title: "Recovered Thread")
        _ = try await runtime.send(Request(text: "Hello after refresh"), in: thread.id)

        let attemptedTokens = await backend.attemptedAccessTokens()
        let assistantCount = await runtime.messages(for: thread.id)
            .filter { $0.role == .assistant }
            .count

        XCTAssertEqual(attemptedTokens.count, 2)
        XCTAssertEqual(attemptedTokens[0], "demo-access-token-initial")
        XCTAssertEqual(attemptedTokens[1], "demo-access-token-refreshed-1")
        XCTAssertEqual(assistantCount, 1)
    }

    func testCreateThreadRecoversUnauthorizedFromStoredSession() async throws {
        let secureStore = KeychainSessionSecureStore(service: "CodexKitTests.ChatGPTSession", account: UUID().uuidString)
        let backend = UnauthorizedOnCreateThenSuccessBackend(
            secureStore: secureStore,
            replacementSession: demoSession(accessToken: "demo-access-token-refreshed-1")
        )
        let runtime = try AgentRuntime(configuration: .init(authProvider: DemoChatGPTAuthProvider(), secureStore: secureStore, backend: backend, approvalPresenter: AutoApprovalPresenter(), stateStore: InMemoryRuntimeStateStore()))
        _ = try await runtime.restore()
        _ = try await runtime.useSession(demoSession(accessToken: "demo-access-token-initial"))

        let thread = try await runtime.createThread(title: "Recovered Thread")
        XCTAssertEqual(thread.title, "Recovered Thread")
        let attemptedTokens = await backend.attemptedAccessTokens()
        XCTAssertEqual(attemptedTokens.count, 2)
        XCTAssertEqual(attemptedTokens[0], "demo-access-token-initial")
        XCTAssertEqual(attemptedTokens[1], "demo-access-token-refreshed-1")
    }

    func testConfigurationRegistersInitialTools() async throws {
        let runtime = try AgentRuntime(configuration: .init(authProvider: DemoChatGPTAuthProvider(), secureStore: KeychainSessionSecureStore(service: "CodexKitTests.ChatGPTSession", account: UUID().uuidString), backend: InMemoryAgentBackend(), approvalPresenter: AutoApprovalPresenter(), stateStore: InMemoryRuntimeStateStore(), tools: [.init(definition: ToolDefinition(name: "demo_lookup_profile", description: "Lookup profile", inputSchema: .object([:]), approvalPolicy: .requiresApproval), executor: AnyToolExecutor { invocation, _ in .success(invocation: invocation, text: "demo-result") })]))
        _ = try await runtime.restore()
        _ = try await runtime.useSession(demoSession())

        let thread = try await runtime.createThread()
        let stream = try await runtime.stream(Request(text: "please use the tool"), in: thread.id)

        var sawToolResult = false
        for try await event in stream {
            if case let .toolCallFinished(result) = event {
                sawToolResult = true
                XCTAssertEqual(result.primaryText, "demo-result")
            }
        }

        XCTAssertTrue(sawToolResult)
    }

    func testStreamMessageReturnsAndYieldsUserMessageBeforeTurnStartupCompletes() async throws {
        let backend = DelayedBeginTurnBackend()
        let runtime = try AgentRuntime(configuration: .init(
            authProvider: DemoChatGPTAuthProvider(),
            secureStore: KeychainSessionSecureStore(service: "CodexKitTests.ChatGPTSession", account: UUID().uuidString),
            backend: backend,
            approvalPresenter: AutoApprovalPresenter(),
            stateStore: InMemoryRuntimeStateStore()
        ))
        _ = try await runtime.restore()
        _ = try await runtime.useSession(demoSession())

        let thread = try await runtime.createThread(title: "Immediate Stream")
        let streamTask = Task {
            try await runtime.stream(Request(text: "Hello there"), in: thread.id)
        }

        await backend.waitForBeginTurnStart()
        let stream = try await awaitValue {
            try await streamTask.value
        }

        var iterator = stream.makeAsyncIterator()
        let firstEvent = try await iterator.next()
        let secondEvent = try await iterator.next()

        switch firstEvent {
        case let .messageCommitted(message):
            XCTAssertEqual(message.role, .user)
            XCTAssertEqual(message.text, "Hello there")
        default:
            XCTFail("Expected the committed user message to arrive first.")
        }

        switch secondEvent {
        case let .threadStatusChanged(threadID, status):
            XCTAssertEqual(threadID, thread.id)
            XCTAssertEqual(status, .streaming)
        default:
            XCTFail("Expected a streaming status update after the committed user message.")
        }

        let messagesBeforeRelease = await runtime.messages(for: thread.id)
        XCTAssertEqual(messagesBeforeRelease.count, 1)
        XCTAssertEqual(messagesBeforeRelease.first?.text, "Hello there")

        await backend.releaseBeginTurn()
        while let _ = try await iterator.next() {}
    }

    func testSendMessagePublishesUserMessageObservationBeforeFinalReplyCompletes() async throws {
        let backend = DelayedBeginTurnBackend()
        let runtime = try AgentRuntime(configuration: .init(
            authProvider: DemoChatGPTAuthProvider(),
            secureStore: KeychainSessionSecureStore(service: "CodexKitTests.ChatGPTSession", account: UUID().uuidString),
            backend: backend,
            approvalPresenter: AutoApprovalPresenter(),
            stateStore: InMemoryRuntimeStateStore()
        ))
        _ = try await runtime.restore()
        _ = try await runtime.useSession(demoSession())

        let thread = try await runtime.createThread(title: "Observed Send")
        let observedUserMessage = expectation(description: "Observed the local user message")
        observedUserMessage.assertForOverFulfill = false
        var cancellables = Set<AnyCancellable>()

        await runtime.observations
            .sink { observation in
                guard case let .messagesChanged(threadID, messages) = observation,
                      threadID == thread.id,
                      messages.last?.role == .user,
                      messages.last?.text == "Observe me"
                else {
                    return
                }
                observedUserMessage.fulfill()
            }
            .store(in: &cancellables)

        let sendTask = Task {
            try await runtime.send(Request(text: "Observe me"), in: thread.id)
        }

        await backend.waitForBeginTurnStart()
        await fulfillment(of: [observedUserMessage], timeout: 0.5)

        let messagesBeforeRelease = await runtime.messages(for: thread.id)
        XCTAssertEqual(messagesBeforeRelease.map(\.text), ["Observe me"])

        await backend.releaseBeginTurn()
        let reply = try await sendTask.value
        XCTAssertEqual(reply, "Echo: Observe me")
    }

    func testObserveMessagesPublishesInitialStateAndLocalPendingMessage() async throws {
        let backend = DelayedBeginTurnBackend()
        let runtime = try AgentRuntime(configuration: .init(
            authProvider: DemoChatGPTAuthProvider(),
            secureStore: KeychainSessionSecureStore(service: "CodexKitTests.ChatGPTSession", account: UUID().uuidString),
            backend: backend,
            approvalPresenter: AutoApprovalPresenter(),
            stateStore: InMemoryRuntimeStateStore()
        ))
        _ = try await runtime.restore()
        _ = try await runtime.useSession(demoSession())

        let thread = try await runtime.createThread(title: "Observe Messages")
        let observedInitialState = expectation(description: "Observed the initial empty message state")
        let observedPendingMessage = expectation(description: "Observed the local pending user message")
        observedPendingMessage.assertForOverFulfill = false
        var snapshots: [[String]] = []
        var cancellables = Set<AnyCancellable>()

        let publisher = await runtime.observeMessages(in: thread.id)
        publisher
            .sink { messages in
                snapshots.append(messages.map(\.text))
                if messages.isEmpty {
                    observedInitialState.fulfill()
                }
                if messages.count == 1,
                   messages.last?.role == .user,
                   messages.last?.text == "Observe messages" {
                    observedPendingMessage.fulfill()
                }
            }
            .store(in: &cancellables)

        await fulfillment(of: [observedInitialState], timeout: 0.5)

        let sendTask = Task {
            try await runtime.send(Request(text: "Observe messages"), in: thread.id)
        }

        await backend.waitForBeginTurnStart()
        await fulfillment(of: [observedPendingMessage], timeout: 0.5)
        XCTAssertTrue(snapshots.contains([]))
        XCTAssertTrue(snapshots.contains(["Observe messages"]))

        await backend.releaseBeginTurn()
        let reply = try await sendTask.value
        XCTAssertEqual(reply, "Echo: Observe messages")
    }

    func testObserveThreadContextStatePublishesInitialAndCompactedValues() async throws {
        let backend = CompactingTestBackend()
        let runtime = try makeHistoryRuntime(
            backend: backend,
            approvalPresenter: AutoApprovalPresenter(),
            stateStore: InMemoryRuntimeStateStore(),
            contextCompaction: .init(
                isEnabled: true,
                mode: .manual,
                strategy: .preferRemoteThenLocal
            )
        )
        _ = try await runtime.restore()
        _ = try await runtime.useSession(demoSession())

        let thread = try await runtime.createThread(title: "Observe Context")
        let longMessages = [
            String(repeating: "first message context ", count: 30),
            String(repeating: "second message context ", count: 30),
            String(repeating: "third message context ", count: 30),
        ]
        for message in longMessages {
            _ = try await runtime.send(Request(text: message), in: thread.id)
        }

        let observedInitialState = expectation(description: "Observed the initial context state")
        let observedCompactedState = expectation(description: "Observed the compacted context state")
        observedCompactedState.assertForOverFulfill = false
        var contexts: [AgentThreadContextState?] = []
        var cancellables = Set<AnyCancellable>()

        let publisher = await runtime.observeThreadContextState(id: thread.id)
        publisher
            .sink { state in
                contexts.append(state)
                if state?.generation == 0 {
                    observedInitialState.fulfill()
                }
                if let state,
                   state.generation == 1,
                   state.lastCompactionReason == .manual {
                    observedCompactedState.fulfill()
                }
            }
            .store(in: &cancellables)

        await fulfillment(of: [observedInitialState], timeout: 0.5)

        let compacted = try await runtime.compactThreadContext(id: thread.id)
        XCTAssertEqual(compacted.generation, 1)

        await fulfillment(of: [observedCompactedState], timeout: 0.5)
        XCTAssertTrue(contexts.contains(where: { $0?.generation == 0 }))
        XCTAssertTrue(contexts.contains(where: { $0?.generation == 1 }))
    }

    func testObserveThreadContextUsagePublishesInitialAndCompactedUsage() async throws {
        let backend = CompactingTestBackend()
        let runtime = try makeHistoryRuntime(
            backend: backend,
            approvalPresenter: AutoApprovalPresenter(),
            stateStore: InMemoryRuntimeStateStore(),
            contextCompaction: .init(
                isEnabled: true,
                mode: .manual,
                strategy: .preferRemoteThenLocal
            )
        )
        _ = try await runtime.restore()
        _ = try await runtime.useSession(demoSession())

        let thread = try await runtime.createThread(title: "Observe Usage")
        let longMessages = [
            String(repeating: "first message context ", count: 30),
            String(repeating: "second message context ", count: 30),
            String(repeating: "third message context ", count: 30),
        ]
        for message in longMessages {
            _ = try await runtime.send(Request(text: message), in: thread.id)
        }

        let observedInitialUsage = expectation(description: "Observed the initial context usage")
        let observedCompactedUsage = expectation(description: "Observed compacted context usage")
        observedCompactedUsage.assertForOverFulfill = false
        var usages: [AgentThreadContextUsage?] = []
        var cancellables = Set<AnyCancellable>()

        await runtime.observeThreadContextUsage(id: thread.id)
            .sink { usage in
                usages.append(usage)
                if let usage,
                   usage.visibleEstimatedTokenCount == usage.effectiveEstimatedTokenCount,
                   usage.visibleEstimatedTokenCount > 0 {
                    observedInitialUsage.fulfill()
                }
                if let usage, usage.estimatedTokenSavings > 0 {
                    observedCompactedUsage.fulfill()
                }
            }
            .store(in: &cancellables)

        await fulfillment(of: [observedInitialUsage], timeout: 0.5)

        _ = try await runtime.compactThreadContext(id: thread.id)

        await fulfillment(of: [observedCompactedUsage], timeout: 0.5)
        XCTAssertTrue(usages.contains(where: { ($0?.estimatedTokenSavings ?? 0) > 0 }))
    }

    func testSetTitlePublishesObservedThreadUpdateAndPersists() async throws {
        let stateStore = InMemoryRuntimeStateStore()
        let runtime = try AgentRuntime(configuration: .init(
            authProvider: DemoChatGPTAuthProvider(),
            secureStore: KeychainSessionSecureStore(service: "CodexKitTests.ChatGPTSession", account: UUID().uuidString),
            backend: InMemoryAgentBackend(),
            approvalPresenter: AutoApprovalPresenter(),
            stateStore: stateStore
        ))
        _ = try await runtime.restore()
        _ = try await runtime.useSession(demoSession())

        let thread = try await runtime.createThread(title: "Original Title")
        let observedInitialThread = expectation(description: "Observed the initial thread")
        let observedRetitledThread = expectation(description: "Observed the retitled thread")
        observedRetitledThread.assertForOverFulfill = false
        var observedTitles: [String?] = []
        var cancellables = Set<AnyCancellable>()

        await runtime.observeThread(id: thread.id)
            .sink { observedThread in
                observedTitles.append(observedThread?.title)
                if observedThread?.title == "Original Title" {
                    observedInitialThread.fulfill()
                }
                if observedThread?.title == "Updated Title" {
                    observedRetitledThread.fulfill()
                }
            }
            .store(in: &cancellables)

        await fulfillment(of: [observedInitialThread], timeout: 0.5)

        try await runtime.setTitle("Updated Title", for: thread.id)

        await fulfillment(of: [observedRetitledThread], timeout: 0.5)
        XCTAssertTrue(observedTitles.contains("Original Title"))
        XCTAssertTrue(observedTitles.contains("Updated Title"))

        let restoredRuntime = try AgentRuntime(configuration: .init(
            authProvider: DemoChatGPTAuthProvider(),
            secureStore: KeychainSessionSecureStore(service: "CodexKitTests.ChatGPTSession", account: UUID().uuidString),
            backend: InMemoryAgentBackend(),
            approvalPresenter: AutoApprovalPresenter(),
            stateStore: stateStore
        ))
        _ = try await restoredRuntime.restore()

        let restoredThreads = await restoredRuntime.activeThreads()
        let restoredThread = try XCTUnwrap(restoredThreads.first(where: { $0.id == thread.id }))
        XCTAssertEqual(restoredThread.title, "Updated Title")
    }
}

func drainStructuredStream<Output: Sendable>(
    _ stream: AsyncThrowingStream<AgentStructuredStreamEvent<Output>, Error>
) async throws {
    for try await _ in stream {}
}

func collectStructuredStreamFailures<Output: Sendable>(
    from stream: AsyncThrowingStream<AgentStructuredStreamEvent<Output>, Error>,
    into failures: inout [AgentStructuredOutputValidationFailure]
) async throws {
    for try await event in stream {
        if case let .structuredOutputValidationFailed(validationFailure) = event {
            failures.append(validationFailure)
        }
    }
}
