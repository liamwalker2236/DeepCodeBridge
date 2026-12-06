import Foundation

public struct SSEEvent: Sendable, Equatable {
    public var event: String?
    public var data: String
    public var id: String?

    public init(event: String? = nil, data: String, id: String? = nil) {
        self.event = event
        self.data = data
        self.id = id
    }
}

/// Reassembles Server-Sent Events from complete upstream lines.
public struct SSELineDecoder: Sendable {
    private var eventName: String?
    private var dataLines: [String] = []
    private var identifier: String?

    public init() {}

    public mutating func consume(line rawLine: String) -> SSEEvent? {
        var line = rawLine
        if line.hasSuffix("\r") { line.removeLast() }
        if line.isEmpty {
            return flush()
        }
        if line.hasPrefix(":") { return nil }
        let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        let field = String(parts[0])
        var value = parts.count > 1 ? String(parts[1]) : ""
        if value.hasPrefix(" ") { value.removeFirst() }
        switch field {
        case "event": eventName = value
        case "data": dataLines.append(value)
        case "id": identifier = value
        default: break
        }
        return nil
    }

    public mutating func finish() -> SSEEvent? {
        flush()
    }

    private mutating func flush() -> SSEEvent? {
        guard !dataLines.isEmpty else {
            eventName = nil
            identifier = nil
            return nil
        }
        let event = SSEEvent(event: eventName, data: dataLines.joined(separator: "\n"), id: identifier)
        eventName = nil
        dataLines.removeAll(keepingCapacity: true)
        identifier = nil
        return event
    }
}

public enum SSEWriter {
    public static func encode(data: String, event: String? = nil, id: String? = nil) -> Data {
        var output = ""
        if let event { output += "event: \(event)\n" }
        if let id { output += "id: \(id)\n" }
        for line in data.split(separator: "\n", omittingEmptySubsequences: false) {
            output += "data: \(line)\n"
        }
        output += "\n"
        return Data(output.utf8)
    }

    public static func json(_ value: JSONValue, event: String? = nil) -> Data {
        encode(data: value.encodedString(), event: event)
    }

    public static func done() -> Data {
        Data("data: [DONE]\n\n".utf8)
    }

    public static func comment(_ text: String) -> Data {
        Data(": \(text)\n\n".utf8)
    }

    public static let headers: [String: String] = [
        "Content-Type": "text/event-stream; charset=utf-8",
        "Cache-Control": "no-cache, no-transform",
        "X-Accel-Buffering": "no",
        "Connection": "keep-alive"
    ]
}
