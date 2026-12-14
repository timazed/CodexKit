import Foundation

/// Swift's JSONDecoder parses the whole document before field decoding. Isolate raw
/// image_metadata values first, like serde RawValue, so excessive metadata depth
/// cannot discard otherwise valid images. This scanner validates skipped JSON too.
/// Upstream: 0bfb8467d, codex-api/src/images.rs (1 MiB, depth 24).
enum CodexImageMetadataDecoding {
    static let maximumBytes = 1_024 * 1_024
    static let maximumDepth = 24

    static func isolate(_ data: Data) throws -> Data {
        // Most images have no metadata. Avoid copying/scanning their base64 strings.
        // A JSON key can spell these ASCII letters with Unicode escapes too.
        if data.range(of: Data("\"image_metadata\"".utf8)) == nil,
           data.range(of: Data("\\u".utf8)) == nil { return data }
        let bytes = Array(data)
        var output = Data()
        var copied = 0
        var index = 0
        while index < bytes.count {
            guard bytes[index] == 34 else { index += 1; continue }
            let start = index
            try string(bytes, &index)
            let keyEnd = index
            whitespace(bytes, &index)
            guard keyEnd - start <= 86, index < bytes.count, bytes[index] == 58,
                  (try? JSONDecoder().decode(String.self, from: Data(bytes[start..<keyEnd]))) == "image_metadata"
            else { continue }
            index += 1
            whitespace(bytes, &index)
            let valueStart = index
            let depth = try value(bytes, &index)
            output.append(contentsOf: bytes[copied..<valueStart])
            if index - valueStart <= maximumBytes, depth <= maximumDepth, bytes[valueStart] == 123 {
                // Encode the raw object as a string for independent, bounded decoding.
                output.append(try JSONEncoder().encode(String(decoding: bytes[valueStart..<index], as: UTF8.self)))
            } else {
                output.append(contentsOf: "null".utf8)
            }
            copied = index
        }
        guard copied != 0 else { return data }
        output.append(contentsOf: bytes[copied...])
        return output
    }

    static func object(_ raw: String?) -> [String: JSONValue]? {
        guard let raw, let value = try? JSONDecoder().decode([String: JSONValue].self, from: Data(raw.utf8)),
              !value.isEmpty else { return nil }
        return value
    }

    private enum State {
        case value(Int)
        case objectKey(Int, first: Bool)
        case objectComma(Int)
        case arrayValue(Int, first: Bool)
        case arrayComma(Int)
    }

    /// Iterative validation bounds call-stack use even for metadata hundreds of levels deep.
    private static func value(_ bytes: [UInt8], _ index: inout Int) throws -> Int {
        var states: [State] = [.value(0)]
        var maximum = 0
        while let state = states.popLast() {
            whitespace(bytes, &index)
            guard index < bytes.count else { throw invalid() }
            switch state {
            case let .value(depth):
                maximum = max(maximum, depth)
                switch bytes[index] {
                case 123: index += 1; states.append(.objectKey(depth, first: true))
                case 91: index += 1; states.append(.arrayValue(depth, first: true))
                case 34: try string(bytes, &index, validate: true)
                case 116: try literal("true", bytes, &index)
                case 102: try literal("false", bytes, &index)
                case 110: try literal("null", bytes, &index)
                default: try number(bytes, &index)
                }
            case let .objectKey(depth, first):
                if first && bytes[index] == 125 { index += 1; continue }
                try string(bytes, &index, validate: true)
                whitespace(bytes, &index)
                guard index < bytes.count, bytes[index] == 58 else { throw invalid() }
                index += 1
                states += [.objectComma(depth), .value(depth + 1)]
            case let .objectComma(depth):
                if bytes[index] == 125 { index += 1 }
                else {
                    guard bytes[index] == 44 else { throw invalid() }
                    index += 1; states.append(.objectKey(depth, first: false))
                }
            case let .arrayValue(depth, first):
                if first && bytes[index] == 93 { index += 1; continue }
                states += [.arrayComma(depth), .value(depth + 1)]
            case let .arrayComma(depth):
                if bytes[index] == 93 { index += 1 }
                else {
                    guard bytes[index] == 44 else { throw invalid() }
                    index += 1; states.append(.arrayValue(depth, first: false))
                }
            }
        }
        return maximum
    }

    private static func string(_ bytes: [UInt8], _ index: inout Int, validate: Bool = false) throws {
        let start = index
        guard index < bytes.count, bytes[index] == 34 else { throw invalid() }
        index += 1
        while index < bytes.count {
            let byte = bytes[index]
            index += 1
            if byte == 34 {
                // Validate Unicode, surrogate pairs and escapes, not only delimiters.
                if validate { _ = try JSONDecoder().decode(String.self, from: Data(bytes[start..<index])) }
                return
            }
            if byte == 92 {
                guard index < bytes.count else { throw invalid() }
                index += 1 // Escaped quote is not a string delimiter.
            }
        }
        throw invalid()
    }

    private static func number(_ bytes: [UInt8], _ index: inout Int) throws {
        if bytes[index] == 45 { index += 1 }
        guard index < bytes.count else { throw invalid() }
        if bytes[index] == 48 { index += 1 }
        else {
            guard (49...57).contains(bytes[index]) else { throw invalid() }
            while index < bytes.count, (48...57).contains(bytes[index]) { index += 1 }
        }
        if index < bytes.count, bytes[index] == 46 {
            index += 1
            let start = index
            while index < bytes.count, (48...57).contains(bytes[index]) { index += 1 }
            guard index > start else { throw invalid() }
        }
        if index < bytes.count, bytes[index] == 101 || bytes[index] == 69 {
            index += 1
            if index < bytes.count, bytes[index] == 43 || bytes[index] == 45 { index += 1 }
            let start = index
            while index < bytes.count, (48...57).contains(bytes[index]) { index += 1 }
            guard index > start else { throw invalid() }
        }
    }

    private static func literal(_ value: String, _ bytes: [UInt8], _ index: inout Int) throws {
        let expected = Array(value.utf8)
        guard bytes.count - index >= expected.count,
              Array(bytes[index..<(index + expected.count)]) == expected else { throw invalid() }
        index += expected.count
    }

    private static func whitespace(_ bytes: [UInt8], _ index: inout Int) {
        while index < bytes.count, [9, 10, 13, 32].contains(bytes[index]) { index += 1 }
    }

    private static func invalid() -> DecodingError {
        .dataCorrupted(.init(codingPath: [], debugDescription: "Invalid image metadata JSON."))
    }
}
