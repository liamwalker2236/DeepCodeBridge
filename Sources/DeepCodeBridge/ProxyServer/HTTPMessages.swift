import Foundation

public struct HTTPRequest: Sendable {
    public let method: String
    public let target: String
    public let path: String
    public let query: [String: String]
    public let headers: [String: String]
    public let body: Data
    public let httpVersion: String

    public init(
        method: String,
        target: String,
        path: String,
        query: [String: String] = [:],
        headers: [String: String] = [:],
        body: Data = Data(),
        httpVersion: String = "HTTP/1.1"
    ) {
        self.method = method
        self.target = target
        self.path = path
        self.query = query
        self.headers = headers
        self.body = body
        self.httpVersion = httpVersion
    }

    public func header(_ name: String) -> String? {
        headers[name.lowercased()]
    }

    public var jsonBody: JSONValue? {
        guard !body.isEmpty else { return nil }
        return try? JSONValue.decode(body)
    }

    public var requestedModel: String? {
        guard let json = jsonBody else { return nil }
        return json["model"]?.stringValue
    }

    public var userAgent: String? { header("user-agent") }

    public var source: CLISource {
        CLISource.detect(userAgent: userAgent, model: requestedModel, path: path, headers: headers)
    }

    public var isStreamingRequest: Bool {
        jsonBody?["stream"]?.boolValue ?? false
    }

    public var clientAddress: String {
        header("x-forwarded-for") ?? "127.0.0.1"
    }

    public var affinity: String? {
        header("x-session-affinity")
    }
}

public struct HTTPResponse: Sendable {
    public var status: Int
    public var headers: [String: String]
    public var body: Data

    public init(status: Int = 200, headers: [String: String] = [:], body: Data = Data()) {
        self.status = status
        self.headers = headers
        self.body = body
    }

    public static func json(_ value: JSONValue, status: Int = 200, headers: [String: String] = [:]) -> HTTPResponse {
        var response = HTTPResponse(status: status, headers: headers, body: (try? value.encodedData()) ?? Data("{}".utf8))
        response.headers["Content-Type"] = "application/json"
        return response
    }

    public static func jsonData(_ data: Data, status: Int = 200, headers: [String: String] = [:]) -> HTTPResponse {
        var response = HTTPResponse(status: status, headers: headers, body: data)
        response.headers["Content-Type"] = "application/json"
        return response
    }

    public static func text(_ string: String, status: Int = 200, headers: [String: String] = [:]) -> HTTPResponse {
        var response = HTTPResponse(status: status, headers: headers, body: Data(string.utf8))
        response.headers["Content-Type"] = "text/plain; charset=utf-8"
        return response
    }

    public var reasonPhrase: String {
        switch status {
        case 200: "OK"
        case 201: "Created"
        case 204: "No Content"
        case 400: "Bad Request"
        case 401: "Unauthorized"
        case 403: "Forbidden"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        case 408: "Request Timeout"
        case 413: "Payload Too Large"
        case 415: "Unsupported Media Type"
        case 422: "Unprocessable Entity"
        case 429: "Too Many Requests"
        case 500: "Internal Server Error"
        case 502: "Bad Gateway"
        case 503: "Service Unavailable"
        case 504: "Gateway Timeout"
        default: "Response"
        }
    }
}

public struct HTTPStreamingResponse: Sendable {
    public var status: Int
    public var headers: [String: String]
    public var chunks: AsyncThrowingStream<Data, any Error>

    public init(status: Int = 200, headers: [String: String] = [:], chunks: AsyncThrowingStream<Data, any Error>) {
        self.status = status
        self.headers = headers
        self.chunks = chunks
    }

    public var reasonPhrase: String { HTTPResponse(status: status).reasonPhrase }
}

public enum ProxyHTTPResponse: Sendable {
    case buffered(HTTPResponse)
    case stream(HTTPStreamingResponse)

    public var statusCode: Int {
        switch self {
        case .buffered(let response): response.status
        case .stream(let response): response.status
        }
    }
}

public enum HTTPParseError: Error, CustomStringConvertible {
    case incomplete
    case malformed(String)
    case tooLarge
    case unsupportedTransferEncoding(String)

    public var description: String {
        switch self {
        case .incomplete: "Incomplete request."
        case .malformed(let detail): "Malformed HTTP request: \(detail)"
        case .tooLarge: "Request body exceeds the 16 MB local limit."
        case .unsupportedTransferEncoding(let encoding): "Unsupported Transfer-Encoding: \(encoding)"
        }
    }
}

/// Incremental HTTP/1.1 request parser. It never consumes bytes for an incomplete
/// request, which makes it safe to call again after more socket data arrives.
public struct HTTPRequestParser: Sendable {
    public static let maximumHeaderBytes = 64 * 1024
    public static let maximumBodyBytes = 16 * 1024 * 1024

    public init() {}

    public mutating func parse(buffer: inout Data) throws -> HTTPRequest? {
        let separator = Data("\r\n\r\n".utf8)
        guard let headerRange = buffer.range(of: separator) else {
            if buffer.count > Self.maximumHeaderBytes {
                throw HTTPParseError.tooLarge
            }
            return nil
        }
        if headerRange.lowerBound > Self.maximumHeaderBytes {
            throw HTTPParseError.tooLarge
        }

        let headerData = buffer[buffer.startIndex..<headerRange.lowerBound]
        guard let headerText = String(data: headerData, encoding: .utf8) else {
            throw HTTPParseError.malformed("Headers are not valid UTF-8")
        }
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            throw HTTPParseError.malformed("Missing request line")
        }
        let requestParts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard requestParts.count >= 2 else {
            throw HTTPParseError.malformed("Invalid request line")
        }
        let method = String(requestParts[0]).uppercased()
        let target = String(requestParts[1])
        let version = requestParts.count > 2 ? String(requestParts[2]) : "HTTP/1.1"

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard !line.isEmpty else { continue }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = String(line[line.startIndex..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if let existing = headers[name] {
                headers[name] = existing + ", " + value
            } else {
                headers[name] = value
            }
        }

        let bodyStart = headerRange.upperBound
        var body = Data()
        var consumed = bodyStart

        if let transferEncoding = headers["transfer-encoding"]?.lowercased(), transferEncoding.contains("chunked") {
            guard let decoded = Self.decodeChunkedBody(buffer, from: bodyStart) else { return nil }
            if decoded.body.count > Self.maximumBodyBytes { throw HTTPParseError.tooLarge }
            body = decoded.body
            consumed = decoded.consumed
        } else if let lengthRaw = headers["content-length"] {
            guard let length = Int(lengthRaw), length >= 0 else {
                throw HTTPParseError.malformed("Invalid Content-Length")
            }
            if length > Self.maximumBodyBytes { throw HTTPParseError.tooLarge }
            guard buffer.count >= bodyStart + length else { return nil }
            body = Data(buffer[bodyStart..<(bodyStart + length)])
            consumed = bodyStart + length
        } else if headers["transfer-encoding"] != nil {
            throw HTTPParseError.unsupportedTransferEncoding(headers["transfer-encoding"] ?? "unknown")
        }

        let (path, query) = Self.splitTarget(target)
        buffer.removeFirst(consumed)
        return HTTPRequest(
            method: method,
            target: target,
            path: path,
            query: query,
            headers: headers,
            body: body,
            httpVersion: version
        )
    }

    public static func splitTarget(_ target: String) -> (String, [String: String]) {
        let parts = target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let path = parts.first.map(String.init) ?? "/"
        var query: [String: String] = [:]
        if parts.count == 2 {
            for pair in parts[1].split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                let key = kv.first.map { String($0).removingPercentEncoding ?? String($0) } ?? ""
                let value = kv.count > 1 ? (String(kv[1]).removingPercentEncoding ?? String(kv[1])) : ""
                if !key.isEmpty { query[key] = value }
            }
        }
        return (path, query)
    }

    private static func decodeChunkedBody(_ data: Data, from start: Int) -> (body: Data, consumed: Int)? {
        var index = start
        var body = Data()
        let crlf = Data("\r\n".utf8)
        while true {
            guard let sizeLineEnd = data.range(of: crlf, in: index..<data.count)?.lowerBound else { return nil }
            let sizeLine = String(decoding: data[index..<sizeLineEnd], as: UTF8.self)
            let sizeToken = sizeLine.split(separator: ";").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
            guard !sizeToken.isEmpty, let size = Int(sizeToken, radix: 16), size >= 0 else { return nil }
            let chunkStart = sizeLineEnd + 2
            if size == 0 {
                // Either a lone CRLF terminator or trailers followed by CRLFCRLF.
                if data.count >= chunkStart + 2,
                   data[chunkStart] == 13, data[chunkStart + 1] == 10 {
                    return (body, chunkStart + 2)
                }
                guard let terminator = data.range(of: Data("\r\n\r\n".utf8), in: chunkStart..<data.count) else { return nil }
                return (body, terminator.upperBound)
            }
            if size > maximumBodyBytes - body.count { return (body, chunkStart) }
            guard data.count >= chunkStart + size + 2 else { return nil }
            body.append(data[chunkStart..<(chunkStart + size)])
            let ending = chunkStart + size
            guard data[ending] == 13, data[ending + 1] == 10 else { return nil }
            index = ending + 2
        }
    }
}
