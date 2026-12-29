import Foundation
import ImageIO

enum AgentImageTokenEstimate {
    static let maximum = 10_000

    // Read only the header. Never allocate a decoded bitmap for token accounting.
    static func patches(_ data: Data) -> Int {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { return maximum }
        func tiles(_ pixels: Int) -> Int { min(maximum, 1 + (pixels - 1) / 32) }
        return min(maximum, tiles(width) * tiles(height))
    }

    static func characters(_ images: [AgentImageAttachment], enabled: Bool) -> Int {
        images.reduce(0) { result, image in
            let cost = enabled && image.detail == .original ? patches(image.data) * 4 : 512
            return AgentCounter.saturatingAdd(result, cost)
        }
    }

    static func references(in history: [AgentMessage]) -> [String: Int] {
        var costs: [String: Int] = [:]
        for message in history {
            for image in message.images where image.detail == .original {
                let key = CodexResponsesImageReferences.dataURLKey(image.data)
                if costs[key] == nil { costs[key] = patches(image.data) }
            }
        }
        return costs
    }
}
