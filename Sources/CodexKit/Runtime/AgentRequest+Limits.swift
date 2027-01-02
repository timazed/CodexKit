import Foundation

// Keep the original initializer signatures available as function references.
extension Request {
    public init(
        text: String,
        images: [AgentImageAttachment] = [],
        executionMode: RequestExecutionMode = .threaded,
        personaOverride: AgentPersonaStack? = nil,
        skillSelection: AgentSkillSelection = .none,
        memorySelection: MemorySelection? = nil,
        webSearch: AgentWebSearchPolicy? = nil,
        limits: AgentRequestLimits?
    ) {
        self.init(text: text, images: images, executionMode: executionMode, personaOverride: personaOverride,
            skillSelection: skillSelection, memorySelection: memorySelection, webSearch: webSearch)
        self.limits = limits
    }

    public init<Context: Encodable & Sendable, Options: RequestOptionsRepresentable>(
        text: String,
        images: [AgentImageAttachment] = [],
        context: Context?,
        options: Options? = nil,
        contextSchemaName: String? = nil,
        optionsSchemaName: String? = nil,
        executionMode: RequestExecutionMode = .threaded,
        personaOverride: AgentPersonaStack? = nil,
        skillSelection: AgentSkillSelection = .none,
        memorySelection: MemorySelection? = nil,
        limits: AgentRequestLimits?,
        encoder: JSONEncoder = JSONEncoder()
    ) throws {
        try self.init(text: text, images: images, context: context, options: options,
            contextSchemaName: contextSchemaName, optionsSchemaName: optionsSchemaName,
            executionMode: executionMode, personaOverride: personaOverride, skillSelection: skillSelection,
            memorySelection: memorySelection, encoder: encoder)
        self.limits = limits
    }

    public init<Context: Encodable & Sendable>(
        text: String,
        images: [AgentImageAttachment] = [],
        context: Context?,
        contextSchemaName: String? = nil,
        executionMode: RequestExecutionMode = .threaded,
        personaOverride: AgentPersonaStack? = nil,
        skillSelection: AgentSkillSelection = .none,
        memorySelection: MemorySelection? = nil,
        limits: AgentRequestLimits?,
        encoder: JSONEncoder = JSONEncoder()
    ) throws {
        try self.init(text: text, images: images, context: context, contextSchemaName: contextSchemaName,
            executionMode: executionMode, personaOverride: personaOverride, skillSelection: skillSelection,
            memorySelection: memorySelection, encoder: encoder)
        self.limits = limits
    }

    public init<Options: RequestOptionsRepresentable>(
        text: String,
        images: [AgentImageAttachment] = [],
        options: Options?,
        optionsSchemaName: String? = nil,
        executionMode: RequestExecutionMode = .threaded,
        personaOverride: AgentPersonaStack? = nil,
        skillSelection: AgentSkillSelection = .none,
        memorySelection: MemorySelection? = nil,
        limits: AgentRequestLimits?,
        encoder: JSONEncoder = JSONEncoder()
    ) throws {
        try self.init(text: text, images: images, options: options, optionsSchemaName: optionsSchemaName,
            executionMode: executionMode, personaOverride: personaOverride, skillSelection: skillSelection,
            memorySelection: memorySelection, encoder: encoder)
        self.limits = limits
    }

    public init(
        prompt: String? = nil,
        importedContent: AgentImportedContent,
        executionMode: RequestExecutionMode = .threaded,
        personaOverride: AgentPersonaStack? = nil,
        skillSelection: AgentSkillSelection = .none,
        limits: AgentRequestLimits?
    ) {
        self.init(prompt: prompt, importedContent: importedContent, executionMode: executionMode,
            personaOverride: personaOverride, skillSelection: skillSelection)
        self.limits = limits
    }

    public init(parts: [AgentInputPart], executionMode: RequestExecutionMode = .threaded,
                limits: AgentRequestLimits?) {
        self.init(parts: parts, executionMode: executionMode)
        self.limits = limits
    }
}
