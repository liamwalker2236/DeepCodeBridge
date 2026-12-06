import Foundation

/// A lossless-ish dynamic JSON tree used by the protocol translators.
///
/// Numbers keep an `int` / `double` distinction so token limits and temperatures
/// round-trip through the proxy without acquiring a trailing `.0`.
public enum JSONValue: Sendable, Hashable, Codable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .double(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }
}

public extension JSONValue {
    init(any value: Any) {
        switch value {
        case let value as NSNull:
            _ = value
            self = .null
        case let value as Bool:
            self = .bool(value)
        case let value as Int:
            self = .int(value)
        case let value as Double:
            // JSONSerialization hands back NSNumber for everything; integers arrive as Int above.
            self = .double(value)
        case let value as NSNumber:
            if CFGetTypeID(value) == CFBooleanGetTypeID() {
                self = .bool(value.boolValue)
            } else if value.doubleValue == value.doubleValue.rounded(), abs(value.doubleValue) < Double(Int.max) {
                self = .int(value.intValue)
            } else {
                self = .double(value.doubleValue)
            }
        case let value as String:
            self = .string(value)
        case let value as [Any]:
            self = .array(value.map(JSONValue.init(any:)))
        case let value as [String: Any]:
            self = .object(value.mapValues(JSONValue.init(any:)))
        default:
            self = .null
        }
    }

    static func decode(_ data: Data) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: data)
    }

    static func parse(_ string: String) throws -> JSONValue {
        guard let data = string.data(using: .utf8) else {
            throw JSONValueError.invalidUTF8
        }
        return try decode(data)
    }

    func encodedData(pretty: Bool = false) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = pretty
            ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            : [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    func encodedString(pretty: Bool = false) -> String {
        guard let data = try? encodedData(pretty: pretty) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    var intValue: Int? {
        switch self {
        case .int(let value): value
        case .double(let value): Int(value)
        case .string(let value): Int(value)
        default: nil
        }
    }

    var doubleValue: Double? {
        switch self {
        case .double(let value): value
        case .int(let value): Double(value)
        case .string(let value): Double(value)
        default: nil
        }
    }

    var boolValue: Bool? {
        switch self {
        case .bool(let value): value
        case .int(let value): value != 0
        case .string(let value):
            switch value.lowercased() {
            case "true", "1", "yes": true
            case "false", "0", "no": false
            default: nil
            }
        default: nil
        }
    }

    var arrayValue: [JSONValue]? {
        if case .array(let value) = self { return value }
        return nil
    }

    var objectValue: [String: JSONValue]? {
        if case .object(let value) = self { return value }
        return nil
    }

    var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    subscript(key: String) -> JSONValue? {
        get { objectValue?[key] }
        set {
            guard case .object(var dictionary) = self else { return }
            if let newValue {
                dictionary[key] = newValue
            } else {
                dictionary.removeValue(forKey: key)
            }
            self = .object(dictionary)
        }
    }

    mutating func set(_ key: String, _ value: JSONValue?) {
        guard case .object(var dictionary) = self else { return }
        if let value {
            dictionary[key] = value
        } else {
            dictionary.removeValue(forKey: key)
        }
        self = .object(dictionary)
    }

    mutating func remove(_ key: String) {
        set(key, nil)
    }

    var byteCount: Int {
        (try? encodedData().count) ?? 0
    }

    /// Returns a copy with all keys at any depth matching `keys` removed.
    func removingKeys(_ keys: Set<String>) -> JSONValue {
        switch self {
        case .object(let dictionary):
            var output: [String: JSONValue] = [:]
            for (key, value) in dictionary where !keys.contains(key) {
                output[key] = value.removingKeys(keys)
            }
            return .object(output)
        case .array(let array):
            return .array(array.map { $0.removingKeys(keys) })
        default:
            return self
        }
    }

    /// Appends text to the first system message, or inserts one.
    static func appendingSystemHint(_ hint: String, to messages: [JSONValue]) -> [JSONValue] {
        var output = messages
        for index in output.indices {
            guard case .object(var message) = output[index],
                  (message["role"]?.stringValue == "system" || message["role"]?.stringValue == "developer") else { continue }
            let existing = message["content"]?.stringValue ?? ""
            message["content"] = .string(existing.isEmpty ? hint : existing + "\n\n" + hint)
            output[index] = .object(message)
            return output
        }
        output.insert(.object(["role": .string("system"), "content": .string(hint)]), at: 0)
        return output
    }
}

public enum JSONValueError: Error, CustomStringConvertible {
    case invalidUTF8
    case upstream(String)

    public var description: String {
        switch self {
        case .invalidUTF8: "The payload was not valid UTF-8."
        case .upstream(let message): message
        }
    }
}
