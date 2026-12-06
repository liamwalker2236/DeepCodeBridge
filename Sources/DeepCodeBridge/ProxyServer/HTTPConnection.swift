import Foundation
import Network

/// One keep-alive HTTP/1.1 connection. Buffered responses resume reading on the
/// same socket; SSE responses finish with a terminating chunk and close.
public final class HTTPConnection: @unchecked Sendable {
    public typealias Handler = @Sendable (HTTPRequest) async -> ProxyHTTPResponse

    public let id = UUID()
    /// Called exactly once when the socket is closed. HTTPServer uses this to
    /// release the connection object and keep its active-connection table tidy.
    public var onClose: (@Sendable (UUID) -> Void)?

    private let connection: NWConnection
    private let queue: DispatchQueue
    private let handler: Handler
    private var parser = HTTPRequestParser()
    private var buffer = Data()
    private var isProcessing = false
    private var isClosed = false
    private var shouldClose = false

    public init(connection: NWConnection, queue: DispatchQueue, handler: @escaping Handler) {
        self.connection = connection
        self.queue = queue
        self.handler = handler
    }

    public func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.receive()
            case .failed, .cancelled:
                self.close()
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    private func receive() {
        guard !isClosed, !isProcessing else { return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            self.queue.async {
                if let data, !data.isEmpty {
                    self.buffer.append(data)
                }
                if let error {
                    _ = error
                    self.close()
                    return
                }
                if isComplete {
                    self.shouldClose = true
                }
                self.processBuffer()
                if !self.isProcessing && !self.shouldClose && !self.isClosed {
                    self.receive()
                }
            }
        }
    }

    private func processBuffer() {
        guard !isProcessing, !isClosed else { return }
        do {
            guard let request = try parser.parse(buffer: &buffer) else {
                if shouldClose && buffer.isEmpty {
                    close()
                }
                return
            }
            isProcessing = true
            let requestedClose = request.header("connection")?.lowercased().contains("close") ?? false
            if request.httpVersion == "HTTP/1.0" && request.header("connection") == nil {
                shouldClose = true
            }
            Task { [handler] in
                let response = await handler(request)
                self.queue.async {
                    self.write(response: response, closeAfter: requestedClose || self.shouldClose)
                }
            }
        } catch {
            let body = Data("{\"error\":{\"message\":\"\(error)\"}}".utf8)
            let response = HTTPResponse(status: 400, headers: ["Content-Type": "application/json"], body: body)
            write(response: .buffered(response), closeAfter: true)
        }
    }

    private func write(response: ProxyHTTPResponse, closeAfter: Bool) {
        guard !isClosed else { return }
        switch response {
        case .buffered(let response):
            var headers = response.headers
            headers["Content-Length"] = String(response.body.count)
            headers["Connection"] = closeAfter ? "close" : "keep-alive"
            headers["Server"] = "DeepCodeBridge/\(AppInfo.version)"
            headers["X-Content-Type-Options"] = "nosniff"
            var payload = Data(Self.statusLine(response.status, reason: response.reasonPhrase).utf8)
            for (key, value) in headers.sorted(by: { $0.key.lowercased() < $1.key.lowercased() }) {
                payload.append(Data("\(key): \(value)\r\n".utf8))
            }
            payload.append(Data("\r\n".utf8))
            payload.append(response.body)
            connection.send(content: payload, completion: .contentProcessed { [weak self] error in
                guard let self else { return }
                if error != nil || closeAfter {
                    self.close()
                    return
                }
                self.queue.async {
                    self.isProcessing = false
                    if !self.buffer.isEmpty {
                        self.processBuffer()
                    }
                    if !self.isProcessing && !self.isClosed {
                        self.receive()
                    }
                }
            })
        case .stream(let response):
            var headers = response.headers
            headers["Transfer-Encoding"] = "chunked"
            headers["Connection"] = "close"
            headers["Cache-Control"] = "no-cache, no-transform"
            headers["X-Accel-Buffering"] = "no"
            headers["Server"] = "DeepCodeBridge/\(AppInfo.version)"
            var payload = Data(Self.statusLine(response.status, reason: response.reasonPhrase).utf8)
            for (key, value) in headers.sorted(by: { $0.key.lowercased() < $1.key.lowercased() }) {
                payload.append(Data("\(key): \(value)\r\n".utf8))
            }
            payload.append(Data("\r\n".utf8))
            connection.send(content: payload, completion: .contentProcessed { _ in })
            Task {
                do {
                    for try await chunk in response.chunks {
                        if Task.isCancelled { break }
                        self.sendChunk(chunk)
                    }
                } catch {
                    let message = Data("event: error\ndata: {\"type\":\"error\",\"error\":{\"type\":\"api_error\",\"message\":\"\(Self.escape(String(describing: error)))\"}}\n\n".utf8)
                    self.sendChunk(message)
                }
                self.finishStream()
            }
        }
    }

    private func sendChunk(_ data: Data) {
        guard !isClosed, !data.isEmpty else { return }
        var framed = Data(String(data.count, radix: 16).utf8)
        framed.append(Data("\r\n".utf8))
        framed.append(data)
        framed.append(Data("\r\n".utf8))
        connection.send(content: framed, completion: .contentProcessed { _ in })
    }

    private func finishStream() {
        guard !isClosed else { return }
        let terminator = Data("0\r\n\r\n".utf8)
        connection.send(content: terminator, completion: .contentProcessed { [weak self] _ in
            self?.close()
        })
    }

    private func close() {
        queue.async { [weak self] in
            guard let self, !self.isClosed else { return }
            self.isClosed = true
            self.connection.cancel()
            self.onClose?(self.id)
        }
    }

    /// Cancels the socket from outside the connection queue. Safe to call repeatedly.
    public func cancel() {
        close()
    }

    private static func statusLine(_ status: Int, reason: String) -> String {
        "HTTP/1.1 \(status) \(reason)\r\n"
    }

    private static func escape(_ string: String) -> String {
        string
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
    }
}
