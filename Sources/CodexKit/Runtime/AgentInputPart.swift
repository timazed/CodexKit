import Foundation

/// A single user content item. Consecutive text parts stay separate on the wire.
public enum AgentInputPart: Hashable, Sendable {
    case text(String)
    case image(AgentImageAttachment)
}

// Store boundaries only. Text and images retain their existing validation and disk ownership.
struct AgentInputLayout: Codable, Hashable, Sendable {
    enum Segment: Codable, Hashable, Sendable { case text(Int), image }
    let segments: [Segment]

    func expand(text: String, images: [AgentImageAttachment]) -> [AgentInputPart]? {
        var bytes = text.utf8[...]
        var remaining = images[...]
        var result: [AgentInputPart] = []
        var first = true
        for segment in segments {
            switch segment {
            case .image:
                guard let image = remaining.popFirst() else { return nil }
                result.append(.image(image))
            case .text(let length):
                if !first, bytes.popFirst() != 10 { return nil }
                first = false
                guard length >= 0, let end = bytes.index(bytes.startIndex, offsetBy: length, limitedBy: bytes.endIndex),
                      let value = String(bytes: bytes[..<end], encoding: .utf8) else { return nil }
                result.append(.text(value))
                bytes = bytes[end...]
            }
        }
        guard bytes.isEmpty, remaining.isEmpty else { return nil }
        return result
    }

    static func parts(text: String, images: [AgentImageAttachment], layout: Self?) -> [AgentInputPart] {
        layout?.expand(text: text, images: images) ??
            ((text.isEmpty ? [] : [.text(text)]) + images.map(AgentInputPart.image))
    }
}

extension Request {
    public init(parts: [AgentInputPart], executionMode: RequestExecutionMode = .threaded) {
        var text: [String] = []
        var images: [AgentImageAttachment] = []
        let layout = AgentInputLayout(segments: parts.map { part in
            switch part {
            case .text(let value):
                text.append(value)
                return .text(value.utf8.count)
            case .image(let image):
                images.append(image)
                return .image
            }
        })
        self.init(text: text.joined(separator: "\n"), images: images, executionMode: executionMode)
        inputLayout = layout
    }

    public var parts: [AgentInputPart] {
        AgentInputLayout.parts(text: text, images: images, layout: inputLayout)
    }

    func userMessage(in threadID: String) -> AgentMessage {
        var message = AgentMessage(threadID: threadID, role: .user, text: text, images: images)
        message.inputLayout = inputLayout
        return message
    }
}

extension AgentMessage {
    public var parts: [AgentInputPart] {
        AgentInputLayout.parts(text: text, images: images, layout: inputLayout)
    }
}
