import Foundation
import Observation

public struct MCPToolInfo: Identifiable, Hashable, Codable, Sendable {
    public let name: String
    public let summary: String
    public let domain: String

    public var id: String { name }

    public init(name: String, summary: String, domain: String) {
        self.name = name
        self.summary = summary
        self.domain = domain
    }
}

public struct MCPProbeResult: Identifiable, Sendable {
    public let id: String
    public let checkedAt: Date
    public let toolCount: Int
    public let estimatedTokens: Int
    public let encodedBytes: Int
    public let tools: [MCPToolInfo]
    public let durationMilliseconds: Int
    public let error: String?
    public let transport: MCPTransport

    public init(
        id: String,
        checkedAt: Date = Date(),
        toolCount: Int = 0,
        estimatedTokens: Int = 0,
        encodedBytes: Int = 0,
        tools: [MCPToolInfo] = [],
        durationMilliseconds: Int = 0,
        error: String? = nil,
        transport: MCPTransport = .stdio
    ) {
        self.id = id
        self.checkedAt = checkedAt
        self.toolCount = toolCount
        self.estimatedTokens = estimatedTokens
        self.encodedBytes = encodedBytes
        self.tools = tools
        self.durationMilliseconds = durationMilliseconds
        self.error = error
        self.transport = transport
    }

    public var isSuccess: Bool { error == nil }
}

/// Runs a real MCP handshake and tools/list call. This is a dry run: no client
/// config is written until the server has answered the protocol.
@MainActor
@Observable
public final class MCPInspector {
    public private(set) var results: [String: MCPProbeResult] = [:]
    public private(set) var runningIDs: Set<String> = []
    public var lastError: String?

    public init() {}

    public func result(for id: String) -> MCPProbeResult? {
        results[id]
    }

    public func isRunning(_ id: String) -> Bool {
        runningIDs.contains(id)
    }

    public func verify(definition: MCPServerDefinition, environment: [String: String]) async {
        guard !runningIDs.contains(definition.id) else { return }
        runningIDs.insert(definition.id)
        defer { runningIDs.remove(definition.id) }
        let started = Date()
        let result: MCPProbeResult
        do {
            if definition.transport == .http {
                result = try await MCPProbe.http(
                    definition: definition,
                    environment: environment,
                    id: definition.id,
                    started: started
                )
            } else {
                result = try await MCPProbe.stdio(
                    definition: definition,
                    environment: environment,
                    id: definition.id,
                    started: started
                )
            }
            lastError = nil
        } catch {
            result = MCPProbeResult(
                id: definition.id,
                durationMilliseconds: Int(Date().timeIntervalSince(started) * 1000),
                error: error.localizedDescription,
                transport: definition.transport
            )
            lastError = error.localizedDescription
        }
        results[definition.id] = result
        if !result.isSuccess { lastError = result.error }
    }

    public func clear(_ id: String) {
        results.removeValue(forKey: id)
    }

    public func record(_ result: MCPProbeResult) {
        results[result.id] = result
    }
}

/// Public dry-run entry point used by the registry installer before any client
/// config is touched.
public enum MCPDryRun {
    public static func run(definition: MCPServerDefinition, environment: [String: String]) async throws -> MCPProbeResult {
        let started = Date()
        if definition.transport == .http {
            return try await MCPProbe.http(definition: definition, environment: environment, id: definition.id, started: started)
        }
        return try await MCPProbe.stdio(definition: definition, environment: environment, id: definition.id, started: started)
    }
}

public enum MCPProbeError: Error, LocalizedError, Sendable {
    case commandNotFound(String)
    case invalidResponse(String)
    case protocolError(String)
    case timeout
    case launchFailed(String)
    case http(String)

    public var errorDescription: String? {
        switch self {
        case .commandNotFound(let command):
            return "\(command) was not found. Install it, then retry the verification."
        case .invalidResponse(let detail):
            return "The MCP server returned an invalid response: \(detail)"
        case .protocolError(let detail):
            return "The MCP handshake failed: \(detail)"
        case .timeout:
            return "The MCP server did not answer within 25 seconds."
        case .launchFailed(let detail):
            return "The MCP process could not start: \(detail)"
        case .http(let detail):
            return "Remote MCP verification failed: \(detail)"
        }
    }
}

private enum MCPProbe {
    static let protocolVersion = "2024-11-05"
    static let clientVersion = "1.0"

    // MARK: - stdio

    static func stdio(
        definition: MCPServerDefinition,
        environment: [String: String],
        id: String,
        started: Date
    ) async throws -> MCPProbeResult {
        guard let executable = resolveCommand(definition.command) else {
            throw MCPProbeError.commandNotFound(definition.command)
        }
        let connection = MCPStdioConnection()
        try connection.start(
            executable: executable,
            arguments: definition.args,
            environment: enrichedEnvironment(environment)
        )
        do {
            let result = try await withTimeout(seconds: 25) {
                try await stdioConversation(connection: connection, definition: definition, started: started)
            }
            return MCPProbeResult(
                id: id,
                checkedAt: Date(),
                toolCount: result.tools.count,
                estimatedTokens: result.tokens,
                encodedBytes: result.bytes,
                tools: result.tools,
                durationMilliseconds: Int(Date().timeIntervalSince(started) * 1000),
                transport: .stdio
            )
        } catch {
            throw error
        }
    }

    private static func stdioConversation(
        connection: MCPStdioConnection,
        definition: MCPServerDefinition,
        started: Date
    ) async throws -> (tools: [MCPToolInfo], tokens: Int, bytes: Int) {
        try connection.send(request(id: 1, method: "initialize", params: .object([
            "protocolVersion": .string(protocolVersion),
            "capabilities": .object([:]),
            "clientInfo": .object([
                "name": .string("DeepCodeBridge"),
                "version": .string(AppInfo.version)
            ])
        ])))
        var initialized = false
        var tools: [MCPToolInfo] = []
        var estimatedBytes = 0
        var page = 0
        var nextID = 2

        for try await line in connection.lines {
            guard let json = try? JSONValue.decode(Data(line.utf8)) else { continue }
            if let method = json["method"]?.stringValue, let requestID = json["id"]?.intValue {
                // Answer server-to-client ping requests so the handshake cannot stall.
                if method == "ping" {
                    try connection.send(.object(["jsonrpc": .string("2.0"), "id": .int(requestID), "result": .object([:])]))
                }
                continue
            }
            guard let responseID = json["id"]?.intValue else { continue }
            if responseID == 1 {
                if let error = json["error"]?["message"]?.stringValue {
                    throw MCPProbeError.protocolError(error)
                }
                initialized = true
                try connection.send(.object([
                    "jsonrpc": .string("2.0"),
                    "method": .string("notifications/initialized")
                ]))
                try connection.send(request(id: 2, method: "tools/list", params: .object([:])))
                nextID = 3
                continue
            }
            guard initialized else { continue }
            if let error = json["error"]?["message"]?.stringValue {
                throw MCPProbeError.protocolError(error)
            }
            guard let result = json["result"] else { continue }
            let rawTools = result["tools"]?.arrayValue ?? []
            estimatedBytes += JSONValue.array(rawTools).byteCount
            tools.append(contentsOf: rawTools.map { raw in
                let name = raw["name"]?.stringValue ?? "tool"
                let summary = raw["description"]?.stringValue ?? "No description provided."
                return MCPToolInfo(
                    name: name,
                    summary: summary,
                    domain: domain(for: name, fallback: definition.category)
                )
            })
            page += 1
            if let cursor = result["nextCursor"]?.stringValue, !cursor.isEmpty, page < 10 {
                try connection.send(request(id: nextID, method: "tools/list", params: .object(["cursor": .string(cursor)])))
                nextID += 1
            } else {
                let tokens = max(1, estimatedBytes / 4)
                return (tools, tokens, estimatedBytes)
            }
        }
        throw MCPProbeError.invalidResponse("the server closed stdout before tools/list completed")
    }

    // MARK: - HTTP

    static func http(
        definition: MCPServerDefinition,
        environment: [String: String],
        id: String,
        started: Date
    ) async throws -> MCPProbeResult {
        guard let rawURL = definition.url, let url = URL(string: rawURL) else {
            throw MCPProbeError.http("The server URL is invalid.")
        }
        var sessionID: String?
        let initResponse = try await post(
            url: url,
            payload: request(id: 1, method: "initialize", params: .object([
                "protocolVersion": .string(protocolVersion),
                "capabilities": .object([:]),
                "clientInfo": .object(["name": .string("DeepCodeBridge"), "version": .string(AppInfo.version)])
            ])),
            environment: environment,
            sessionID: nil
        )
        sessionID = initResponse.sessionID
        if let error = initResponse.json["error"]?["message"]?.stringValue {
            throw MCPProbeError.protocolError(error)
        }
        _ = try await post(
            url: url,
            payload: .object(["jsonrpc": .string("2.0"), "method": .string("notifications/initialized")]),
            environment: environment,
            sessionID: sessionID
        )
        var tools: [MCPToolInfo] = []
        var bytes = 0
        var cursor: String?
        var page = 0
        var requestID = 2
        repeat {
            var params: [String: JSONValue] = [:]
            if let cursor { params["cursor"] = .string(cursor) }
            let response = try await post(
                url: url,
                payload: request(id: requestID, method: "tools/list", params: .object(params)),
                environment: environment,
                sessionID: sessionID
            )
            if let error = response.json["error"]?["message"]?.stringValue {
                throw MCPProbeError.protocolError(error)
            }
            let result = response.json["result"] ?? .object([:])
            let rawTools = result["tools"]?.arrayValue ?? []
            bytes += JSONValue.array(rawTools).byteCount
            tools.append(contentsOf: rawTools.map { raw in
                let name = raw["name"]?.stringValue ?? "tool"
                let summary = raw["description"]?.stringValue ?? "No description provided."
                return MCPToolInfo(name: name, summary: summary, domain: domain(for: name, fallback: definition.category))
            })
            cursor = result["nextCursor"]?.stringValue
            page += 1
            requestID += 1
        } while cursor != nil && !cursor!.isEmpty && page < 10

        return MCPProbeResult(
            id: id,
            checkedAt: Date(),
            toolCount: tools.count,
            estimatedTokens: max(1, bytes / 4),
            encodedBytes: bytes,
            tools: tools,
            durationMilliseconds: Int(Date().timeIntervalSince(started) * 1000),
            transport: .http
        )
    }

    private struct HTTPResponse: Sendable {
        var json: JSONValue
        var sessionID: String?
    }

    private static func post(
        url: URL,
        payload: JSONValue,
        environment: [String: String],
        sessionID: String?
    ) async throws -> HTTPResponse {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("DeepCodeBridge/\(AppInfo.version)", forHTTPHeaderField: "User-Agent")
        if let sessionID { request.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id") }
        for (key, value) in environment where !value.isEmpty {
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.httpBody = try payload.encodedData()
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw MCPProbeError.http("No HTTP response.")
        }
        guard (200..<300).contains(http.statusCode) else {
            let body = String(decoding: data, as: UTF8.self).prefix(800)
            throw MCPProbeError.http("HTTP \(http.statusCode): \(body)")
        }
        var json = (try? JSONValue.decode(data)) ?? .object([:])
        let contentType = http.value(forHTTPHeaderField: "content-type")?.lowercased() ?? ""
        if contentType.contains("text/event-stream"), json["jsonrpc"] == nil {
            let events = String(decoding: data, as: UTF8.self)
                .components(separatedBy: .newlines)
                .filter { $0.hasPrefix("data:") }
                .map { String($0.dropFirst(5)).trimmingCharacters(in: .whitespaces) }
                .compactMap { try? JSONValue.decode(Data($0.utf8)) }
            if let first = events.first(where: { $0["id"] != nil || $0["result"] != nil || $0["error"] != nil }) {
                json = first
            }
        }
        let session = http.value(forHTTPHeaderField: "mcp-session-id")
        return HTTPResponse(json: json, sessionID: session)
    }

    // MARK: - Shared

    private static func withTimeout<T: Sendable>(
        seconds: TimeInterval,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                throw MCPProbeError.timeout
            }
            defer { group.cancelAll() }
            guard let result = try await group.next() else { throw MCPProbeError.timeout }
            return result
        }
    }

    private static func request(id: Int, method: String, params: JSONValue) -> JSONValue {
        .object([
            "jsonrpc": .string("2.0"),
            "id": .int(id),
            "method": .string(method),
            "params": params
        ])
    }

    private static func domain(for toolName: String, fallback: String) -> String {
        let separators = CharacterSet(charactersIn: "_-./")
        let first = toolName.components(separatedBy: separators).first ?? ""
        if first.count >= 2 { return first.lowercased() }
        return fallback
    }

    static func resolveCommand(_ command: String) -> String? {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.contains("/") {
            return FileManager.default.isExecutableFile(atPath: trimmed) ? trimmed : nil
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let paths = [
            "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin",
            home + "/.local/bin", home + "/.bun/bin", home + "/.npm-global/bin",
            home + "/.cargo/bin", home + "/.deno/bin"
        ] + (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        for directory in paths {
            let candidate = directory + "/" + trimmed
            if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }

    static func enrichedEnvironment(_ extra: [String: String]) -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let existing = environment["PATH"] ?? ""
        let common = [
            "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin",
            home + "/.local/bin", home + "/.bun/bin", home + "/.npm-global/bin", home + "/.cargo/bin"
        ]
        environment["PATH"] = (common + existing.split(separator: ":").map(String.init)).joined(separator: ":")
        for (key, value) in extra { environment[key] = value }
        return environment
    }
}

private final class MCPStdioConnection: @unchecked Sendable {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let errorPipe = Pipe()
    private let lock = NSLock()
    private var buffer = Data()
    private var errorBuffer = Data()
    private var finished = false
    private(set) var lines: AsyncThrowingStream<String, any Error>!
    private var continuation: AsyncThrowingStream<String, any Error>.Continuation?

    func start(executable: String, arguments: [String], environment: [String: String]) throws {
        let (stream, continuation) = AsyncThrowingStream.makeStream(of: String.self)
        lines = stream
        self.continuation = continuation
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errorPipe
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        do {
            try process.run()
        } catch {
            throw MCPProbeError.launchFailed(error.localizedDescription)
        }
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                self?.finish()
            } else {
                self?.consume(data)
            }
        }
        errorPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self, !data.isEmpty else { return }
            self.lock.lock()
            if self.errorBuffer.count < 64_000 { self.errorBuffer.append(data) }
            self.lock.unlock()
        }
        process.terminationHandler = { [weak self] _ in
            self?.finish()
        }
    }

    func send(_ value: JSONValue) throws {
        guard !process.isRunning || process.standardInput != nil else {
            throw MCPProbeError.invalidResponse("stdin is closed")
        }
        var data = try value.encodedData()
        data.append(0x0A)
        do {
            try input.fileHandleForWriting.write(contentsOf: data)
        } catch {
            throw MCPProbeError.invalidResponse("could not write to stdin: \(error.localizedDescription)")
        }
    }

    private func consume(_ data: Data) {
        var ready: [String] = []
        lock.lock()
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let lineData = buffer[..<newline]
            buffer.removeSubrange(...newline)
            if let line = String(data: lineData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !line.isEmpty {
                ready.append(line)
            }
        }
        lock.unlock()
        for line in ready { continuation?.yield(line) }
    }

    private func finish() {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        finished = true
        lock.unlock()
        output.fileHandleForReading.readabilityHandler = nil
        errorPipe.fileHandleForReading.readabilityHandler = nil
        continuation?.finish()
    }

    func stop() {
        finish()
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
        output.fileHandleForReading.readabilityHandler = nil
        errorPipe.fileHandleForReading.readabilityHandler = nil
    }
}
