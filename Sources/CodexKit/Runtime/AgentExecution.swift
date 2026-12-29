import Foundation

/// A single runtime execution, including ephemeral work. Its ID exists before
/// backend startup and is distinct from the provider's eventual turn ID.
public struct AgentExecution<Event: Sendable>: Sendable {
    public let id: UUID
    public let threadID: String
    public let events: AsyncThrowingStream<Event, Error>
    private let control: AgentExecutionControl

    init(events: AsyncThrowingStream<Event, Error>, control: AgentExecutionControl) {
        id = control.id
        threadID = control.threadID
        self.events = events
        self.control = control
    }

    /// Waits for initial backend acceptance, independently of event consumption.
    /// Cancelling this wait does not cancel the execution or other waiters.
    public func waitUntilReady() async throws { try await control.readiness.wait() }

    /// Requests cooperative cancellation of this exact execution.
    public func cancel() { control.cancellation.cancel() }

    /// Queues input on this execution only. Fails before readiness or after completion.
    public func steer(_ text: String, images: [AgentImageAttachment] = []) async throws {
        try await control.steer(Request(text: text, images: images))
    }

    public func steer(parts: [AgentInputPart]) async throws {
        try await control.steer(Request(parts: parts))
    }
}

final class AgentExecutionControl: @unchecked Sendable {
    let id: UUID
    let threadID: String
    let cancellation: AgentTurnCancellationHandle
    let readiness = AgentTurnReadiness()
    private let lock = NSLock()
    private var backend: AgentTurnStream?
    private var finished = false
    var outputStarted: (@Sendable () -> Bool)?

    init(threadID: String, execution: AgentActiveTurnExecution?) {
        id = execution?.id ?? UUID()
        self.threadID = threadID
        cancellation = execution?.cancellation ?? AgentTurnCancellationHandle()
    }

    func install(_ stream: AgentTurnStream) { lock.withLock { backend = stream } }

    /// Cleanup also owns streams accepted before initial runtime events drain.
    /// Invoke backend code outside the lock, and release ownership only once.
    func finish() {
        let stream = lock.withLock {
            finished = true
            defer { backend = nil }
            return backend
        }
        stream?.interrupt()
    }

    func steer(_ request: Request) async throws {
        try Task.checkCancellation()
        guard outputStarted?() != true else { throw AgentOutputError.protocolViolation("Steering is unavailable after structured output begins.") }
        guard request.hasVisibleContent else {
            throw AgentRuntimeError.invalidMessageContent()
        }
        let stream = try lock.withLock {
            guard !finished else { throw AgentRuntimeError(code: .turnNotActive, message: "This execution has ended.") }
            guard let backend else { throw AgentRuntimeError(code: .executionNotReady, message: "Wait for this execution to become ready before steering.") }
            return backend
        }
        try await stream.steer(request.userMessage(in: threadID))
    }
}
