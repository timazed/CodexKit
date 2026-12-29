import Foundation

/// A validated one-shot answer. The original assistant text stays in history.
public struct AgentRepairResult<Value: Sendable>: Sendable {
    public let value: Value
    /// The original validation error, present only after successful local repair.
    public let originalError: AgentRuntimeError?
    public var wasRepaired: Bool { originalError != nil }
}

public struct AgentStructuredRepairFailure: Error, Sendable {
    public let originalError: AgentRuntimeError
    public let repairError: any Error
}

extension AgentRuntime {
    /// Invokes the host at most once, only after a successful turn with invalid output.
    public func send<Output: AgentStructuredOutput>(
        _ request: Request, in threadID: String, response: Output.Type,
        decoder: JSONDecoder = JSONDecoder(),
        repair: @escaping @Sendable (String, AgentRuntimeError) throws -> String
    ) async throws -> AgentRepairResult<Output> {
        let format = Output.responseFormat
        let capture = AgentOneShotResponseCapture<Output>(format: format, decoder: decoder)
        var request = request
        request.usesOutputRouting = true
        let validation = AgentOneShotResponseValidation(format: format, validate: { _ in },
            finalize: { message in try await capture.finalize(message, repair: repair) })
        let stream = try await streamRequest(request, in: threadID,
            responseContract: .init(format: format, deliveryMode: .oneShot), oneShotValidation: validation)
        _ = try await collectFinalAssistantMessage(from: stream)
        return try await AgentRepairResult(value: capture.value(), originalError: capture.originalError)
    }
}

extension AgentOneShotResponseCapture {
    func finalize(_ message: AgentMessage,
                  repair: @Sendable (String, AgentRuntimeError) throws -> String) throws -> AgentMessage {
        var reply = message
        let payload: JSONValue
        do {
            payload = try decode(message.text)
        } catch let failure as AgentRuntimeError where failure.knownCode == .structuredOutputSchemaInvalid ||
            failure.knownCode == .structuredOutputDecodingFailed {
            try Task.checkCancellation()
            do {
                let replacement = try repair(message.text, failure)
                try Task.checkCancellation()
                payload = try decode(replacement)
                originalError = failure
            } catch is CancellationError { throw CancellationError() }
            catch { throw AgentStructuredRepairFailure(originalError: failure, repairError: error) }
        }
        reply.structuredOutput = AgentStructuredOutputMetadata(formatName: format.name, payload: payload)
        if originalError != nil { reply.structuredOutput?.locallyRepaired = true }
        return reply
    }
}
