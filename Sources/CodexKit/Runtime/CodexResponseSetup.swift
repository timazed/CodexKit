import Foundation

/// Each POST gets one setup deadline. Successful streams retain the URLSession idle timeout.
struct CodexResponseSetup: Sendable {
    let deadline: ContinuousClock.Instant?

    init(_ request: URLRequest) {
        let seconds = request.timeoutInterval
        deadline = seconds > 0 && seconds.isFinite && seconds < Double(Int32.max)
            ? .now.advanced(by: .seconds(seconds)) : nil
    }

    func open(_ request: URLRequest, using session: URLSession) async throws -> (URLSession.AsyncBytes, URLResponse) {
        guard let deadline else { return try await session.bytes(for: request) }
        return try await withThrowingTaskGroup(of: (URLSession.AsyncBytes, URLResponse).self) { group in
            group.addTask { try await session.bytes(for: request) }
            group.addTask {
                try await Task.sleep(until: deadline, clock: .continuous)
                throw URLError(.timedOut)
            }
            defer { group.cancelAll() }
            guard let result = try await group.next() else { throw CancellationError() }
            return result
        }
    }

    // Keep the status and headers even if reading the diagnostic body stalls.
    func errorBody(_ bytes: URLSession.AsyncBytes, limit: Int, truncate: Bool = false) async throws -> Data {
        let task = bytes.task
        let timer = Task {
            guard let deadline else { return }
            try await Task.sleep(until: deadline, clock: .continuous)
            task.cancel()
        }
        defer { timer.cancel(); task.cancel() }
        var data = Data()
        guard limit > 0 else { return data }
        do {
            for try await byte in bytes {
                guard data.count < limit else {
                    throw AgentRuntimeError(code: .responsesErrorBodyTooLarge,
                        message: "The Responses error body exceeded the supported size limit.")
                }
                data.append(byte)
                if truncate && data.count == limit { break }
            }
        } catch let error as AgentRuntimeError { throw error }
        catch { try Task.checkCancellation() }
        try Task.checkCancellation()
        return data
    }
}
