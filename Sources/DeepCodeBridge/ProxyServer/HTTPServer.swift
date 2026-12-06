import Foundation
import Network

public enum LocalServerState: Sendable, Equatable {
    case stopped
    case starting
    case running(port: UInt16)
    case failed(String)

    public var isRunning: Bool {
        if case .running = self { return true }
        return false
    }

    public var label: String {
        switch self {
        case .stopped: "Stopped"
        case .starting: "Starting"
        case .running(let port): "Running · 127.0.0.1:\(port)"
        case .failed: "Error"
        }
    }
}

/// Loopback-only HTTP/1.1 listener built directly on Network.framework.
public final class HTTPServer: @unchecked Sendable {
    public typealias Handler = HTTPConnection.Handler

    private let queue = DispatchQueue(label: "com.deepcodebridge.http.server", qos: .userInitiated)
    private let lock = NSLock()
    private var listener: NWListener?
    private var boundPort: UInt16?
    private var connections: [UUID: HTTPConnection] = [:]
    private let handler: Handler
    private let onStateChange: @Sendable (LocalServerState) -> Void

    public init(handler: @escaping Handler, onStateChange: @escaping @Sendable (LocalServerState) -> Void) {
        self.handler = handler
        self.onStateChange = onStateChange
    }

    public func start(port: UInt16) throws {
        guard port > 0 else { throw HTTPServerError.invalidPort }
        lock.lock()
        let alreadyRunning = listener != nil
        lock.unlock()
        if alreadyRunning { stop() }

        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.includePeerToPeer = false
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw HTTPServerError.invalidPort
        }
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: nwPort)

        let listener: NWListener
        do {
            listener = try NWListener(using: parameters)
        } catch {
            throw HTTPServerError.listener(error.localizedDescription)
        }
        onStateChange(.starting)

        listener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                let actualPort = listener.port?.rawValue ?? port
                self.lock.lock()
                self.boundPort = actualPort
                self.lock.unlock()
                self.onStateChange(.running(port: actualPort))
            case .failed(let error):
                self.lock.lock()
                self.listener = nil
                self.lock.unlock()
                self.onStateChange(.failed(Self.friendlyError(error, port: port)))
                listener.cancel()
            case .cancelled:
                // A failed listener is cancelled as part of teardown. Do not let
                // that cancellation overwrite the actionable failure state.
                self.lock.lock()
                let isCurrent = self.listener === listener
                self.lock.unlock()
                if isCurrent {
                    self.onStateChange(.stopped)
                }
            case .waiting(let error):
                if case .posix(let code) = error, code == .EADDRINUSE {
                    self.onStateChange(.failed("Port \(port) is already in use."))
                }
            default:
                break
            }
        }

        listener.newConnectionHandler = { [weak self, handler, queue] connection in
            let http = HTTPConnection(connection: connection, queue: queue, handler: handler)
            guard let self else {
                connection.cancel()
                return
            }
            http.onClose = { [weak self] id in
                self?.releaseConnection(id)
            }
            self.lock.lock()
            self.connections[http.id] = http
            self.lock.unlock()
            http.start()
        }

        lock.lock()
        self.listener = listener
        lock.unlock()
        listener.start(queue: queue)
    }

    public func stop() {
        lock.lock()
        let current = listener
        listener = nil
        boundPort = nil
        let active = Array(connections.values)
        connections.removeAll()
        lock.unlock()
        for connection in active { connection.cancel() }
        current?.cancel()
        onStateChange(.stopped)
    }

    private func releaseConnection(_ id: UUID) {
        lock.lock()
        connections.removeValue(forKey: id)
        lock.unlock()
    }

    public var port: UInt16? {
        lock.lock()
        defer { lock.unlock() }
        return boundPort
    }

    private static func friendlyError(_ error: NWError, port: UInt16) -> String {
        switch error {
        case .posix(let code):
            if code == .EADDRINUSE {
                return "Port \(port) is already in use. Choose another port in Settings."
            }
            return "Listener failed (\(code))."
        case .dns(let code):
            return "Listener DNS error (\(code))."
        default:
            return error.localizedDescription
        }
    }
}

public enum HTTPServerError: Error, LocalizedError {
    case invalidPort
    case listener(String)

    public var errorDescription: String? {
        switch self {
        case .invalidPort: "The proxy port must be between 1 and 65535."
        case .listener(let message): message
        }
    }
}
