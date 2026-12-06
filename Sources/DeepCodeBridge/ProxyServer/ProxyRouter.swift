import Foundation

public enum TrafficEvent: Sendable {
    case started(TrafficRecord)
    case updated(TrafficRecord)
}

public typealias TrafficObserver = @Sendable (TrafficEvent) -> Void

/// Stateful request dispatcher. It is an actor so a settings refresh can rebuild
/// the upstream client without racing requests that are already in flight.
public actor ProxyRouter {
    private var configuration: ProxyConfiguration
    private var upstream: UpstreamClient
    private let observer: TrafficObserver
    private let compactor = SmartPayloadCompactor()
    private let createdAt = Int(Date().timeIntervalSince1970)
    private var lastAutoCheckpoint: Date?

    private static let postPaths: Set<String> = [
        "/v1/chat/completions", "/chat/completions",
        "/v1/messages", "/messages",
        "/v1/responses", "/responses",
        "/v1/messages/count_tokens", "/messages/count_tokens"
    ]

    public init(configuration: ProxyConfiguration, observer: @escaping TrafficObserver) {
        self.configuration = configuration
        self.upstream = UpstreamClient(configuration: configuration)
        self.observer = observer
    }

    public func update(configuration: ProxyConfiguration) {
        self.configuration = configuration
        self.upstream = UpstreamClient(configuration: configuration)
    }

    public func handle(_ request: HTTPRequest) async -> ProxyHTTPResponse {
        let path = normalize(path: request.path)
        if request.method == "OPTIONS" {
            return finalize(.buffered(HTTPResponse(status: 204)))
        }
        if request.method == "GET", path == "/" || path == "/health" {
            return finalize(.buffered(healthResponse()))
        }
        if request.method == "GET", path == "/v1/models" || path == "/models" {
            return finalize(.buffered(modelsResponse()))
        }
        if request.method == "GET", path.hasPrefix("/v1/models/") || path.hasPrefix("/models/") {
            return finalize(.buffered(singleModelResponse(path: path)))
        }
        if request.method == "POST", path == "/v1/messages/count_tokens" || path == "/messages/count_tokens" {
            return await handleCountTokens(request)
        }
        guard request.method == "POST" else {
            let supported = Self.postPaths.contains(path)
            return finalize(.buffered(TranslationCore.openAIError(
                message: supported
                    ? "Method \(request.method) is not supported on \(path)."
                    : "Unknown endpoint \(path).",
                status: supported ? 405 : 404
            )))
        }

        switch path {
        case "/v1/chat/completions", "/chat/completions":
            return await handleChat(request)
        case "/v1/messages", "/messages":
            return await handleAnthropic(request)
        case "/v1/responses", "/responses":
            return await handleResponses(request)
        default:
            return finalize(.buffered(TranslationCore.openAIError(message: "Unknown endpoint \(path).", status: 404)))
        }
    }

    // MARK: - OpenAI chat

    private func handleChat(_ request: HTTPRequest) async -> ProxyHTTPResponse {
        guard configuration.hasAPIKey else { return finalize(.buffered(missingKeyResponse())) }
        let route = ModelRouter.route(
            requestedModel: request.requestedModel ?? "",
            source: request.source,
            configuration: configuration
        )
        let basePrepared: PreparedUpstreamRequest
        do {
            basePrepared = try OpenAIChatTranslator.prepare(request: request, route: route, configuration: configuration)
        } catch {
            return finalize(.buffered(TranslationCore.openAIError(message: String(describing: error))))
        }
        let prepared = await smartCompact(basePrepared)
        await maybeAutoCheckpoint(payloadBytes: basePrepared.body.count, source: request.source)
        if prepared.isStreaming {
            return await executeStreaming(request: request, prepared: prepared, endpoint: .chat) { upstream, record, started in
                let transformed = OpenAIChatTranslator.streamingResponse(upstream: upstream, route: prepared.route)
                let instrumented = self.instrumentStream(transformed, record: record, started: started)
                return HTTPStreamingResponse(status: 200, headers: SSEWriter.headers, chunks: instrumented)
            }
        }
        return await executeBuffered(request: request, prepared: prepared, endpoint: .chat) { upstream in
            .buffered(OpenAIChatTranslator.transformBufferedResponse(upstream, route: prepared.route))
        }
    }

    // MARK: - Anthropic Messages

    private func handleAnthropic(_ request: HTTPRequest) async -> ProxyHTTPResponse {
        guard configuration.hasAPIKey else {
            return finalize(.buffered(TranslationCore.anthropicError(message: missingKeyMessage, type: "authentication_error", status: 401)))
        }
        let route = ModelRouter.route(
            requestedModel: request.requestedModel ?? "",
            source: request.source,
            configuration: configuration
        )
        let basePrepared: PreparedUpstreamRequest
        do {
            basePrepared = try AnthropicTranslator.prepare(request: request, route: route, configuration: configuration)
        } catch {
            return finalize(.buffered(TranslationCore.anthropicError(message: String(describing: error))))
        }
        let prepared = await smartCompact(basePrepared)
        await maybeAutoCheckpoint(payloadBytes: basePrepared.body.count, source: request.source)
        if prepared.isStreaming {
            return await executeStreaming(request: request, prepared: prepared, endpoint: .anthropic) { upstream, record, started in
                let transformed = AnthropicTranslator.streamingResponse(
                    upstream: upstream,
                    route: prepared.route,
                    estimateInputTokens: prepared.estimatedInputTokens
                )
                let instrumented = self.instrumentStream(transformed, record: record, started: started)
                return HTTPStreamingResponse(status: 200, headers: SSEWriter.headers, chunks: instrumented)
            }
        }
        return await executeBuffered(request: request, prepared: prepared, endpoint: .anthropic) { upstream in
            .buffered(AnthropicTranslator.transformBufferedResponse(upstream, route: prepared.route, request: request))
        }
    }

    // MARK: - Responses API

    private func handleResponses(_ request: HTTPRequest) async -> ProxyHTTPResponse {
        guard configuration.hasAPIKey else { return finalize(.buffered(missingKeyResponse())) }
        let route = ModelRouter.route(
            requestedModel: request.requestedModel ?? "",
            source: request.source,
            configuration: configuration
        )
        let basePrepared: PreparedUpstreamRequest
        do {
            basePrepared = try ResponsesTranslator.prepare(request: request, route: route, configuration: configuration)
        } catch {
            return finalize(.buffered(TranslationCore.responseFailed(message: String(describing: error))))
        }
        let prepared = await smartCompact(basePrepared)
        await maybeAutoCheckpoint(payloadBytes: basePrepared.body.count, source: request.source)
        if prepared.isStreaming {
            return await executeStreaming(request: request, prepared: prepared, endpoint: .responses) { upstream, record, started in
                let transformed = ResponsesTranslator.streamingResponse(
                    upstream: upstream,
                    route: prepared.route,
                    request: request,
                    estimateInputTokens: prepared.estimatedInputTokens
                )
                let instrumented = self.instrumentStream(transformed, record: record, started: started)
                return HTTPStreamingResponse(status: 200, headers: SSEWriter.headers, chunks: instrumented)
            }
        }
        return await executeBuffered(request: request, prepared: prepared, endpoint: .responses) { upstream in
            .buffered(ResponsesTranslator.transformBufferedResponse(upstream, route: prepared.route, request: request))
        }
    }

    // MARK: - Tokens

    private func handleCountTokens(_ request: HTTPRequest) async -> ProxyHTTPResponse {
        let route = ModelRouter.route(
            requestedModel: request.requestedModel ?? "",
            source: request.source,
            configuration: configuration
        )
        do {
            let prepared = try AnthropicTranslator.prepare(request: request, route: route, configuration: configuration)
            return finalize(.buffered(.json(.object(["input_tokens": .int(prepared.estimatedInputTokens)]))))
        } catch {
            return finalize(.buffered(TranslationCore.anthropicError(message: String(describing: error))))
        }
    }

    // MARK: - Upstream execution

    /// Run only when the client is approaching the transport ceiling. The
    /// summarizer is an independent completion; it never recurses through the
    /// proxy and therefore cannot deadlock the listener.
    /// One checkpoint per five-minute burst. The threshold is deliberately below
    /// the transport ceiling so the snapshot exists before the agent starts the
    /// batch of edits that a large reasoning turn usually triggers.
    private func maybeAutoCheckpoint(payloadBytes: Int, source: CLISource) async {
        guard configuration.gitCheckpointsEnabled,
              let path = configuration.checkpointProjectPath,
              payloadBytes >= 96_000 else { return }
        if let last = lastAutoCheckpoint, Date().timeIntervalSince(last) < 300 { return }
        lastAutoCheckpoint = Date()
        _ = try? await GitCheckpointService.shared.create(
            repositoryPath: path,
            reason: "Automatic checkpoint before a large (source.rawValue) request",
            automatic: true
        )
    }

    private func smartCompact(_ prepared: PreparedUpstreamRequest) async -> PreparedUpstreamRequest {
        let outcome = await compactor.compact(
            prepared: prepared,
            configuration: configuration,
            upstream: upstream
        )
        return outcome.prepared
    }

    private enum Endpoint {
        case chat
        case anthropic
        case responses
    }

    private func executeBuffered(
        request: HTTPRequest,
        prepared: PreparedUpstreamRequest,
        endpoint: Endpoint,
        transform: @escaping @Sendable (UpstreamBufferedResponse) -> ProxyHTTPResponse
    ) async -> ProxyHTTPResponse {
        var record = baseRecord(request: request, prepared: prepared, upstreamPath: "/chat/completions")
        observer(.started(record))
        let started = Date()
        do {
            let upstream = try await self.upstream.buffered(
                path: "/chat/completions",
                body: prepared.body,
                affinity: request.affinity
            )
            record.statusCode = upstream.statusCode
            record.latencyMilliseconds = Int(Date().timeIntervalSince(started) * 1000)
            record.responseBytes = upstream.body.count
            record.responseJSON = Self.preview(upstream.body, limit: 48_000)
            record.outcome = .success
            record.finishedAt = Date()
            observer(.updated(record))
            return finalize(transform(upstream))
        } catch let failure as UpstreamHTTPFailure {
            record.statusCode = failure.statusCode
            record.latencyMilliseconds = Int(Date().timeIntervalSince(started) * 1000)
            record.outcome = .upstreamError
            record.errorMessage = failure.description
            record.responseJSON = failure.body
            record.finishedAt = Date()
            observer(.updated(record))
            return finalize(.buffered(failureResponse(failure, endpoint: endpoint)))
        } catch {
            record.statusCode = 502
            record.latencyMilliseconds = Int(Date().timeIntervalSince(started) * 1000)
            record.outcome = .upstreamError
            record.errorMessage = String(describing: error)
            record.finishedAt = Date()
            observer(.updated(record))
            return finalize(.buffered(failureResponse(error, endpoint: endpoint)))
        }
    }

    private func executeStreaming(
        request: HTTPRequest,
        prepared: PreparedUpstreamRequest,
        endpoint: Endpoint,
        transform: @escaping @Sendable (UpstreamLineStream, TrafficRecord, Date) -> HTTPStreamingResponse
    ) async -> ProxyHTTPResponse {
        let record = baseRecord(request: request, prepared: prepared, upstreamPath: "/chat/completions")
        observer(.started(record))
        let started = Date()
        do {
            let upstream = try await self.upstream.stream(
                path: "/chat/completions",
                body: prepared.body,
                affinity: request.affinity
            )
            return finalize(.stream(transform(upstream, record, started)))
        } catch let failure as UpstreamHTTPFailure {
            var finished = record
            finished.statusCode = failure.statusCode
            finished.latencyMilliseconds = Int(Date().timeIntervalSince(started) * 1000)
            finished.outcome = .upstreamError
            finished.errorMessage = failure.description
            finished.responseJSON = failure.body
            finished.finishedAt = Date()
            observer(.updated(finished))
            return finalize(.buffered(failureResponse(failure, endpoint: endpoint)))
        } catch {
            var finished = record
            finished.statusCode = 502
            finished.latencyMilliseconds = Int(Date().timeIntervalSince(started) * 1000)
            finished.outcome = .upstreamError
            finished.errorMessage = String(describing: error)
            finished.finishedAt = Date()
            observer(.updated(finished))
            return finalize(.buffered(failureResponse(error, endpoint: endpoint)))
        }
    }

    nonisolated private func instrumentStream(
        _ source: AsyncThrowingStream<Data, any Error>,
        record: TrafficRecord,
        started: Date
    ) -> AsyncThrowingStream<Data, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                var updated = record
                var captured = Data()
                var byteCount = 0
                do {
                    for try await chunk in source {
                        if Task.isCancelled { break }
                        byteCount += chunk.count
                        if captured.count < 48_000 {
                            captured.append(chunk.prefix(48_000 - captured.count))
                        }
                        continuation.yield(chunk)
                    }
                    updated.outcome = .success
                    updated.statusCode = 200
                } catch {
                    updated.outcome = Task.isCancelled ? .cancelled : .upstreamError
                    updated.statusCode = 200
                    updated.errorMessage = String(describing: error)
                }
                updated.responseBytes = byteCount
                updated.latencyMilliseconds = Int(Date().timeIntervalSince(started) * 1000)
                updated.finishedAt = Date()
                updated.responseJSON = Self.preview(captured, limit: 48_000)
                self.observer(.updated(updated))
                continuation.finish()
            }
            continuation.onTermination = { termination in
                if case .cancelled = termination { task.cancel() }
            }
        }
    }

    // MARK: - Records

    private func baseRecord(
        request: HTTPRequest,
        prepared: PreparedUpstreamRequest,
        upstreamPath: String
    ) -> TrafficRecord {
        TrafficRecord(
            source: request.source,
            method: request.method,
            path: request.path,
            upstreamPath: upstreamPath,
            requestedModel: prepared.route.requestedModel,
            routedModel: prepared.route.upstreamModel,
            payloadBytes: prepared.body.count,
            streaming: prepared.isStreaming,
            sanitizerNotes: prepared.notes,
            requestJSON: prepared.payload.encodedString(pretty: true)
        )
    }

    private func failureResponse(_ failure: UpstreamHTTPFailure, endpoint: Endpoint) -> HTTPResponse {
        let status = (400...599).contains(failure.statusCode) ? failure.statusCode : 502
        let message = failure.upstreamMessage.isEmpty ? failure.description : failure.upstreamMessage
        switch endpoint {
        case .chat, .responses:
            return TranslationCore.openAIError(
                message: message,
                type: failure.statusCode == 401 ? "authentication_error" : (failure.statusCode == 429 ? "rate_limit_error" : "upstream_error"),
                code: String(failure.statusCode),
                status: status
            )
        case .anthropic:
            let type: String
            switch failure.statusCode {
            case 401, 403: type = "authentication_error"
            case 429: type = "rate_limit_error"
            default: type = "api_error"
            }
            return TranslationCore.anthropicError(message: message, type: type, status: status)
        }
    }

    private func failureResponse(_ error: any Error, endpoint: Endpoint) -> HTTPResponse {
        let message = String(describing: error)
        switch endpoint {
        case .chat, .responses:
            return TranslationCore.openAIError(message: message, type: "upstream_error", status: 502)
        case .anthropic:
            return TranslationCore.anthropicError(message: message, type: "api_error", status: 502)
        }
    }

    // MARK: - Metadata endpoints

    private func healthResponse() -> HTTPResponse {
        let body: [String: JSONValue] = [
            "name": .string(AppInfo.name),
            "version": .string(AppInfo.version),
            "status": .string("ok"),
            "port": .int(configuration.port),
            "hasAPIKey": .bool(configuration.hasAPIKey),
            "upstream": .string(configuration.upstreamBaseURL.absoluteString),
            "machineSource": .string(configuration.machineSource),
            "models": .int(ModelCatalog.models.count)
        ]
        return .json(.object(body))
    }

    private func modelsResponse() -> HTTPResponse {
        let data = ModelCatalog.models.map { model -> JSONValue in
            .object(modelJSON(model))
        }
        let body: [String: JSONValue] = [
            "object": .string("list"),
            "data": .array(data),
            "has_more": .bool(false)
        ]
        return .json(.object(body))
    }

    private func modelJSON(_ model: DeepAIModel) -> [String: JSONValue] {
        var object: [String: JSONValue] = [
            "id": .string(model.id),
            "object": .string("model"),
            "created": .int(createdAt),
            "owned_by": .string(model.provider),
            "display_name": .string(model.displayName),
            "type": .string("model"),
            "description": .string(model.blurb),
            "context_window": .int(model.contextWindow),
            "unmetered": .bool(model.isUnmetered)
        ]
        object["capabilities"] = .object([
            "reasoning": .bool(model.supportsReasoningEffort),
            "thinking": .bool(model.supportsThinking),
            "tools": .bool(model.supportsTools),
            "responses_api": .bool(model.supportsResponsesAPI)
        ])
        return object
    }

    private func singleModelResponse(path: String) -> HTTPResponse {
        let prefix = path.hasPrefix("/v1/models/") ? "/v1/models/" : "/models/"
        let rawID = String(path.dropFirst(prefix.count)).removingPercentEncoding ?? ""
        if let model = ModelCatalog.model(withID: rawID) {
            return .json(.object(modelJSON(model)))
        }
        return TranslationCore.openAIError(message: "Model '\(rawID)' was not found.", type: "not_found_error", status: 404)
    }

    // MARK: - Helpers

    private var missingKeyMessage: String {
        "DeepCodeBridge has no DeepAI Code API key. Open Settings → Credentials, detect the desktop session, or paste a key. Then restart the proxy."
    }

    private func missingKeyResponse() -> HTTPResponse {
        TranslationCore.openAIError(message: missingKeyMessage, type: "authentication_error", status: 401)
    }

    private func normalize(path: String) -> String {
        if path.count > 1, path.hasSuffix("/") { return String(path.dropLast()) }
        return path
    }

    private func finalize(_ response: ProxyHTTPResponse) -> ProxyHTTPResponse {
        // No CORS headers: the bridge is a loopback API for local CLIs, not a
        // browser endpoint. A wildcard origin would let any web page consume
        // the user's DeepAI session through 127.0.0.1.
        response
    }

    private static func preview(_ data: Data, limit: Int) -> String {
        let prefix = data.prefix(limit)
        var text = String(decoding: prefix, as: UTF8.self)
        if data.count > limit { text += "\n…[truncated \(data.count - limit) bytes]" }
        return text
    }
}
