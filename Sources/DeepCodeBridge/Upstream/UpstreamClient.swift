import Foundation

public struct UpstreamBufferedResponse: Sendable {
    public let statusCode: Int
    public let headers: [String: String]
    public let body: Data
    public let latencyMilliseconds: Int

    public init(statusCode: Int, headers: [String: String], body: Data, latencyMilliseconds: Int) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
        self.latencyMilliseconds = latencyMilliseconds
    }

    public var isSuccessful: Bool { (200..<300).contains(statusCode) }
}

public struct UpstreamLineStream: Sendable {
    public let statusCode: Int
    public let headers: [String: String]
    public let lines: AsyncThrowingStream<Data, any Error>
    public let latencyMilliseconds: Int

    public init(statusCode: Int, headers: [String: String], lines: AsyncThrowingStream<Data, any Error>, latencyMilliseconds: Int) {
        self.statusCode = statusCode
        self.headers = headers
        self.lines = lines
        self.latencyMilliseconds = latencyMilliseconds
    }
}

public struct UpstreamHTTPFailure: Error, Sendable, CustomStringConvertible {
    public let statusCode: Int
    public let body: String
    public let path: String
    public let retryAfterSeconds: Int?

    public init(statusCode: Int, body: String, path: String, retryAfterSeconds: Int? = nil) {
        self.statusCode = statusCode
        self.body = body
        self.path = path
        self.retryAfterSeconds = retryAfterSeconds
    }

    public var isRetryable: Bool {
        statusCode == 408 || statusCode == 409 || statusCode == 425 || statusCode == 429 || (500...599).contains(statusCode)
    }

    public var isLaneFailure: Bool { statusCode == 426 }

    public var upstreamMessage: String {
        guard let data = body.data(using: .utf8),
              let json = try? JSONValue.decode(data) else {
            return body.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let message = json["error"]?["message"]?.stringValue { return message }
        if let message = json["error"]?.stringValue { return message }
        if let message = json["message"]?.stringValue { return message }
        if let detail = json["detail"]?.stringValue { return detail }
        return body.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var description: String {
        let detail = upstreamMessage.isEmpty ? "Upstream returned HTTP \(statusCode)." : upstreamMessage
        return "HTTP \(statusCode): \(detail)"
    }
}

public struct UpstreamTransportFailure: Error, Sendable, CustomStringConvertible {
    public let message: String
    public let isCancellation: Bool
    /// The connection opened but produced no SSE event before the watchdog.
    /// Callers can fail over immediately instead of waiting through the normal
    /// HTTP backoff for a stream that never started.
    public let isStreamStall: Bool

    public init(message: String, isCancellation: Bool = false, isStreamStall: Bool = false) {
        self.message = message
        self.isCancellation = isCancellation
        self.isStreamStall = isStreamStall
    }

    public var description: String { message }
}

/// A thin, immutable DeepAI Code upstream connection. One instance is created per
/// running server configuration, which keeps the networking layer free of locks.
public final class UpstreamClient: @unchecked Sendable {
    public let configuration: ProxyConfiguration
    private let session: URLSession
    private let startedAt = Date()

    public init(configuration: ProxyConfiguration) {
        self.configuration = configuration
        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.timeoutIntervalForRequest = 600
        sessionConfiguration.timeoutIntervalForResource = 900
        sessionConfiguration.httpMaximumConnectionsPerHost = 16
        sessionConfiguration.requestCachePolicy = .reloadIgnoringLocalCacheData
        sessionConfiguration.waitsForConnectivity = false
        sessionConfiguration.httpShouldSetCookies = false
        sessionConfiguration.httpAdditionalHeaders = [
            "Accept-Encoding": "identity"
        ]
        session = URLSession(configuration: sessionConfiguration)
    }

    deinit {
        session.invalidateAndCancel()
    }

    // MARK: - Requests

    private func makeRequest(path: String, method: String, body: Data?, streaming: Bool, affinity: String?) throws -> URLRequest {
        let base = configuration.upstreamBaseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: base + path) else {
            throw UpstreamTransportFailure(message: "Invalid upstream URL for \(path).")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 600
        request.setValue(streaming ? "text/event-stream" : "application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("DeepCodeBridge/\(AppInfo.version) (macOS)", forHTTPHeaderField: "User-Agent")
        request.setValue("https://api.deepai.org", forHTTPHeaderField: "Origin")
        request.setValue(configuration.apiKey, forHTTPHeaderField: "Api-Key")
        request.setValue(configuration.lane, forHTTPHeaderField: "X-DeepAI-Code-Theos")
        request.setValue(configuration.instanceID, forHTTPHeaderField: "X-DeepAI-Code-Instance")
        if !configuration.machineID.isEmpty {
            request.setValue(configuration.machineID, forHTTPHeaderField: "X-DeepAI-Code-Machine")
        }
        if let affinity, !affinity.isEmpty {
            request.setValue(affinity, forHTTPHeaderField: "X-Session-Affinity")
        }
        request.setValue("keep-alive", forHTTPHeaderField: "Connection")
        if let body {
            request.httpBody = body
        }
        return request
    }

    public func buffered(
        path: String,
        method: String = "POST",
        body: Data? = nil,
        affinity: String? = nil,
        retryPolicy: RetryPolicy? = nil
    ) async throws -> UpstreamBufferedResponse {
        let candidates = failoverBodies(body)
        var lastError: (any Error)?
        for (index, candidate) in candidates.enumerated() {
            do {
                return try await bufferedAttempts(
                    path: path,
                    method: method,
                    body: candidate,
                    affinity: affinity,
                    retryPolicy: retryPolicy
                )
            } catch let failure as UpstreamHTTPFailure {
                lastError = failure
                guard index < candidates.count - 1, shouldFailOver(failure) else { throw failure }
            } catch let failure as UpstreamTransportFailure {
                lastError = failure
                guard index < candidates.count - 1, !failure.isCancellation else { throw failure }
            } catch {
                lastError = error
                guard index < candidates.count - 1, !Task.isCancelled else { throw error }
            }
        }
        throw lastError ?? UpstreamTransportFailure(message: "No upstream model candidate was available.")
    }

    private func bufferedAttempts(
        path: String,
        method: String,
        body: Data?,
        affinity: String?,
        retryPolicy: RetryPolicy?
    ) async throws -> UpstreamBufferedResponse {
        let policy = retryPolicy ?? configuration.retryPolicy
        var attempt = 1
        while true {
            if Task.isCancelled {
                throw UpstreamTransportFailure(message: "Request cancelled.", isCancellation: true)
            }
            let started = Date()
            do {
                let request = try makeRequest(path: path, method: method, body: body, streaming: false, affinity: affinity)
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    throw UpstreamTransportFailure(message: "Upstream returned a non-HTTP response.")
                }
                let headers = Self.headers(from: http)
                let elapsed = Int(Date().timeIntervalSince(started) * 1000)
                if (200..<300).contains(http.statusCode) {
                    return UpstreamBufferedResponse(statusCode: http.statusCode, headers: headers, body: data, latencyMilliseconds: elapsed)
                }
                let failure = UpstreamHTTPFailure(
                    statusCode: http.statusCode,
                    body: String(decoding: data, as: UTF8.self),
                    path: path,
                    retryAfterSeconds: Self.retryAfter(seconds: headers["retry-after"])
                )
                if failure.isRetryable, attempt < policy.maximumAttempts {
                    let delay = failure.retryAfterSeconds.map(TimeInterval.init) ?? policy.delay(forAttempt: attempt)
                    try await Task.sleep(for: .seconds(delay))
                    attempt += 1
                    continue
                }
                throw failure
            } catch let failure as UpstreamHTTPFailure {
                throw failure
            } catch let failure as UpstreamTransportFailure {
                throw failure
            } catch {
                if Task.isCancelled {
                    throw UpstreamTransportFailure(message: "Request cancelled.", isCancellation: true)
                }
                if Self.isTransient(urlError: error), attempt < policy.maximumAttempts {
                    let delay = policy.delay(forAttempt: attempt)
                    try await Task.sleep(for: .seconds(delay))
                    attempt += 1
                    continue
                }
                throw UpstreamTransportFailure(message: Self.describe(error))
            }
        }
    }

    public func stream(
        path: String,
        body: Data,
        affinity: String? = nil,
        retryPolicy: RetryPolicy? = nil
    ) async throws -> UpstreamLineStream {
        let candidates = failoverBodies(body)
        var lastError: (any Error)?
        for (index, candidate) in candidates.enumerated() {
            guard let candidate else { continue }
            do {
                return try await streamAttempts(
                    path: path,
                    body: candidate,
                    affinity: affinity,
                    retryPolicy: retryPolicy
                )
            } catch let failure as UpstreamHTTPFailure {
                lastError = failure
                guard index < candidates.count - 1, shouldFailOver(failure) else { throw failure }
            } catch let failure as UpstreamTransportFailure {
                lastError = failure
                guard index < candidates.count - 1, !failure.isCancellation else { throw failure }
            } catch {
                lastError = error
                guard index < candidates.count - 1, !Task.isCancelled else { throw error }
            }
        }
        throw lastError ?? UpstreamTransportFailure(message: "No upstream model candidate was available.")
    }

    private func streamAttempts(
        path: String,
        body: Data,
        affinity: String?,
        retryPolicy: RetryPolicy?
    ) async throws -> UpstreamLineStream {
        let policy = retryPolicy ?? configuration.retryPolicy
        var attempt = 1
        while true {
            if Task.isCancelled {
                throw UpstreamTransportFailure(message: "Request cancelled.", isCancellation: true)
            }
            let started = Date()
            do {
                let request = try makeRequest(path: path, method: "POST", body: body, streaming: true, affinity: affinity)
                let (bytes, response) = try await session.bytes(for: request)
                guard let http = response as? HTTPURLResponse else {
                    throw UpstreamTransportFailure(message: "Upstream returned a non-HTTP response.")
                }
                let headers = Self.headers(from: http)
                let elapsed = Int(Date().timeIntervalSince(started) * 1000)

                guard (200..<300).contains(http.statusCode) else {
                    var errorData = Data()
                    do {
                        for try await byte in bytes {
                            errorData.append(byte)
                            if errorData.count >= 65_536 { break }
                        }
                    } catch {
                        // The status code is authoritative; a truncated error body is still useful.
                    }
                    let failure = UpstreamHTTPFailure(
                        statusCode: http.statusCode,
                        body: String(decoding: errorData, as: UTF8.self),
                        path: path,
                        retryAfterSeconds: Self.retryAfter(seconds: headers["retry-after"])
                    )
                    if failure.isRetryable, attempt < policy.maximumAttempts {
                        let delay = failure.retryAfterSeconds.map(TimeInterval.init) ?? policy.delay(forAttempt: attempt)
                        try await Task.sleep(for: .seconds(delay))
                        attempt += 1
                        continue
                    }
                    throw failure
                }

                let lines = try await Self.prefetchFirstEvent(
                    Self.lineStream(from: bytes),
                    timeoutSeconds: 180
                )
                return UpstreamLineStream(
                    statusCode: http.statusCode,
                    headers: headers,
                    lines: lines,
                    latencyMilliseconds: elapsed
                )
            } catch let failure as UpstreamHTTPFailure {
                throw failure
            } catch let failure as UpstreamTransportFailure {
                throw failure
            } catch {
                if Task.isCancelled {
                    throw UpstreamTransportFailure(message: "Request cancelled.", isCancellation: true)
                }
                if Self.isTransient(urlError: error), attempt < policy.maximumAttempts {
                    let delay = policy.delay(forAttempt: attempt)
                    try await Task.sleep(for: .seconds(delay))
                    attempt += 1
                    continue
                }
                throw UpstreamTransportFailure(message: Self.describe(error))
            }
        }
    }

    /// Verifies the key + lane by listing the upstream model directory. This is
    /// intentionally a cheap GET, not a billable completion.
    public func healthCheck(timeoutSeconds: Int = 12) async -> UpstreamHealth {
        let started = Date()
        do {
            let result = try await buffered(path: "/models", method: "GET", body: nil, retryPolicy: RetryPolicy(maximumAttempts: 2, baseDelay: 0.4))
            let latency = Int(Date().timeIntervalSince(started) * 1000)
            let parsedModels = Self.parseAvailableModels(result.body)
            let count = parsedModels.count
            return UpstreamHealth(
                state: .healthy,
                message: count > 0 ? "\(count) upstream models reported by DeepAI Code." : "Session authenticated.",
                latencyMilliseconds: latency,
                lastChecked: Date(),
                modelCount: count > 0 ? count : nil,
                availableModels: parsedModels
            )
        } catch let failure as UpstreamHTTPFailure {
            let latency = Int(Date().timeIntervalSince(started) * 1000)
            let state: UpstreamHealth.State
            if failure.statusCode == 401 || failure.statusCode == 403 {
                state = .unauthorized
            } else if failure.isLaneFailure {
                state = .degraded
            } else {
                state = .degraded
            }
            var message = failure.description
            if failure.isLaneFailure {
                message = "DeepAI Code rejected protocol lane \(configuration.lane). Bump the lane or install the latest desktop app. \(failure.upstreamMessage)"
            } else if failure.statusCode == 401 || failure.statusCode == 403 {
                message = "The DeepAI Code key was rejected. Re-detect the desktop session or paste a fresh key. (\(failure.upstreamMessage))"
            }
            return UpstreamHealth(state: state, message: message, latencyMilliseconds: latency, lastChecked: Date())
        } catch {
            return UpstreamHealth(
                state: .unreachable,
                message: Self.describe(error),
                latencyMilliseconds: Int(Date().timeIntervalSince(started) * 1000),
                lastChecked: Date()
            )
        }
    }

    /// Fetches `/theos` once. The nonce is echoed on the next check-in and gives
    /// the UI a live quota snapshot without spending inference tokens.
    public func fetchTheos(previousNonce: String? = nil) async throws -> TheosStatus {
        let base = configuration.upstreamBaseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: base + "/theos") else {
            throw UpstreamTransportFailure(message: "Invalid upstream theos URL.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue(configuration.apiKey, forHTTPHeaderField: "Api-Key")
        request.setValue(configuration.lane, forHTTPHeaderField: "X-DeepAI-Code-Theos")
        request.setValue(configuration.instanceID, forHTTPHeaderField: "X-DeepAI-Code-Instance")
        if !configuration.machineID.isEmpty {
            request.setValue(configuration.machineID, forHTTPHeaderField: "X-DeepAI-Code-Machine")
        }
        if let previousNonce, !previousNonce.isEmpty {
            request.setValue(previousNonce, forHTTPHeaderField: "X-DeepAI-Code-Check-In")
        }
        request.setValue("v=\(configuration.clientVersion);up=\(Int(Date().timeIntervalSince(startedAt)));pi=0", forHTTPHeaderField: "X-DeepAI-Code-Beacon")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw UpstreamTransportFailure(message: "Upstream returned a non-HTTP response.")
        }
        let json = (try? JSONValue.decode(data)) ?? .object([:])
        let status = TheosStatus(
            balance: json["balance"]?.stringValue ?? json["balance"]?.doubleValue.map { String($0) },
            granted: json["granted"]?.stringValue,
            laneVersion: json["lane_version"]?.intValue,
            checkInNonce: json["check_in"]?["nonce"]?.stringValue,
            rawMessage: json["error"]?["message"]?.stringValue
        )
        guard (200..<300).contains(http.statusCode) else {
            throw UpstreamHTTPFailure(statusCode: http.statusCode, body: String(decoding: data, as: UTF8.self), path: "/theos")
        }
        return status
    }

    // MARK: - Failover

    /// Produces an ordered, de-duplicated list of request bodies. Failover only
    /// swaps the model id, leaving every message, tool call, and native reasoning
    /// parameter intact, so the turn continues with identical intelligence.
    private func failoverBodies(_ body: Data?) -> [Data?] {
        guard configuration.failoverEnabled, let body,
              var object = (try? JSONValue.decode(body))?.objectValue,
              let original = object["model"]?.stringValue else {
            return [body]
        }
        var names: [String] = [original]
        for candidate in configuration.failoverModels where !names.contains(candidate) {
            names.append(candidate)
        }
        return names.compactMap { name in
            object["model"] = .string(name)
            return try? JSONValue.object(object).encodedData()
        }
    }

    private func shouldFailOver(_ failure: UpstreamHTTPFailure) -> Bool {
        failure.isRetryable || failure.statusCode == 404 || failure.statusCode == 429
    }

    // MARK: - Helpers

    /// Waits for the first SSE event before reporting a live stream. Reasoning
    /// models can think for a long time, so this is an inactivity guard rather
    /// than a time-to-first-token limit: any heartbeat or comment line resets it.
    /// A stalled attempt throws here, before the client sees a 200, which lets
    /// `stream` retry the same model or fail over for the turn transparently.
    static func prefetchFirstEvent(
        _ source: AsyncThrowingStream<Data, any Error>,
        timeoutSeconds: TimeInterval
    ) async throws -> AsyncThrowingStream<Data, any Error> {
        let pumpBox = StreamPumpBox()
        let (signals, signalContinuation) = AsyncStream<FirstEventSignal>.makeStream()

        let output = AsyncThrowingStream<Data, any Error> { continuation in
            let task = Task {
                var iterator = source.makeAsyncIterator()
                do {
                    guard let first = try await iterator.next() else {
                        throw UpstreamTransportFailure(
                            message: "Upstream closed the stream before its first event."
                        )
                    }
                    signalContinuation.yield(.ready)
                    signalContinuation.finish()
                    continuation.yield(first)
                    while let line = try await iterator.next() {
                        if Task.isCancelled { break }
                        continuation.yield(line)
                    }
                    continuation.finish()
                } catch {
                    let failure = Self.streamFailure(error)
                    signalContinuation.yield(.failed(failure))
                    signalContinuation.finish()
                    continuation.finish(throwing: failure)
                }
            }
            pumpBox.store(task)
            continuation.onTermination = { termination in
                if case .cancelled = termination {
                    task.cancel()
                }
            }
        }

        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    for await signal in signals {
                        switch signal {
                        case .ready:
                            return
                        case let .failed(failure):
                            throw failure
                        }
                    }
                    throw UpstreamTransportFailure(
                        message: "Upstream closed the stream before its first event."
                    )
                }
                group.addTask {
                    try await Task.sleep(for: .seconds(timeoutSeconds))
                    throw UpstreamTransportFailure(
                        message: "Upstream stream stalled before its first event.",
                        isStreamStall: true
                    )
                }
                try await group.next()
                group.cancelAll()
            }
        } catch {
            pumpBox.cancel()
            throw Self.streamFailure(error)
        }
        return output
    }

    private static func streamFailure(_ error: any Error) -> UpstreamTransportFailure {
        if let failure = error as? UpstreamTransportFailure { return failure }
        if error is CancellationError {
            return UpstreamTransportFailure(message: "Request cancelled.", isCancellation: true)
        }
        return UpstreamTransportFailure(message: describe(error))
    }

    private static func lineStream(from bytes: URLSession.AsyncBytes) -> AsyncThrowingStream<Data, any Error> {
        let box = AsyncBytesBox(bytes: bytes)
        return AsyncThrowingStream { continuation in
            let task = Task {
                // URLSession.AsyncBytes.lines drops blank lines, which are the
                // event delimiters in SSE. Split bytes ourselves so an empty line
                // reaches SSELineDecoder and flushes each event immediately.
                var line: [UInt8] = []
                do {
                    for try await byte in box.bytes {
                        if Task.isCancelled { break }
                        if byte == 10 {
                            if line.last == 13 { line.removeLast() }
                            continuation.yield(Data(line))
                            line.removeAll(keepingCapacity: true)
                        } else {
                            line.append(byte)
                        }
                    }
                    if !line.isEmpty {
                        if line.last == 13 { line.removeLast() }
                        continuation.yield(Data(line))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { termination in
                if case .cancelled = termination {
                    task.cancel()
                }
            }
        }
    }

    private static func headers(from response: HTTPURLResponse) -> [String: String] {
        var result: [String: String] = [:]
        for (key, value) in response.allHeaderFields {
            if let key = key as? String, let value = value as? String {
                result[key.lowercased()] = value
            }
        }
        return result
    }

    private static func retryAfter(seconds raw: String?) -> Int? {
        guard let raw, let seconds = Int(raw.trimmingCharacters(in: .whitespaces)) else { return nil }
        return min(60, max(1, seconds))
    }

    private static func isTransient(urlError error: any Error) -> Bool {
        guard let urlError = error as? URLError else { return false }
        switch urlError.code {
        case .timedOut, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost,
             .dnsLookupFailed, .notConnectedToInternet, .badServerResponse,
             .resourceUnavailable, .secureConnectionFailed, .dataNotAllowed:
            return true
        default:
            return false
        }
    }

    private static func describe(_ error: any Error) -> String {
        if let transport = error as? UpstreamTransportFailure { return transport.message }
        if let failure = error as? UpstreamHTTPFailure { return failure.description }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut: return "DeepAI Code did not respond before the timeout."
            case .notConnectedToInternet: return "The Mac is offline."
            case .cannotFindHost, .dnsLookupFailed: return "api.deepai.org could not be resolved."
            case .cannotConnectToHost: return "Could not connect to DeepAI Code."
            case .cancelled: return "The request was cancelled."
            default: return urlError.localizedDescription
            }
        }
        return error.localizedDescription
    }

    private static func parseAvailableModels(_ data: Data) -> [String] {
        guard let json = try? JSONValue.decode(data) else { return [] }
        let array = json["data"]?.arrayValue ?? json["models"]?.arrayValue ?? []
        return array.compactMap { entry in
            entry["id"]?.stringValue ?? entry["slug"]?.stringValue
        }
    }
}

private final class AsyncBytesBox: @unchecked Sendable {
    let bytes: URLSession.AsyncBytes
    init(bytes: URLSession.AsyncBytes) { self.bytes = bytes }
}

private enum FirstEventSignal: Sendable {
    case ready
    case failed(UpstreamTransportFailure)
}

private final class StreamPumpBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Void, Never>?

    func store(_ task: Task<Void, Never>) {
        lock.lock()
        self.task = task
        lock.unlock()
    }

    func cancel() {
        lock.lock()
        let task = task
        lock.unlock()
        task?.cancel()
    }
}
