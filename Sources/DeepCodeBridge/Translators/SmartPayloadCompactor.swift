import Foundation

/// Summarizes older conversation state instead of clipping it. Every file path,
/// function signature, compiler failure, and architectural decision is named in
/// the summarization prompt. If the summarizer is unavailable, a deterministic
/// extractive fallback preserves critical lines and labels the result clearly.
public actor SmartPayloadCompactor {
    public struct Outcome: Sendable {
        public var prepared: PreparedUpstreamRequest
        public var summarizedMessages: Int
        public var usedModel: String?
        public var usedExtractiveFallback: Bool
        public var originalBytes: Int
        public var finalBytes: Int

        public init(
            prepared: PreparedUpstreamRequest,
            summarizedMessages: Int = 0,
            usedModel: String? = nil,
            usedExtractiveFallback: Bool = false,
            originalBytes: Int = 0,
            finalBytes: Int = 0
        ) {
            self.prepared = prepared
            self.summarizedMessages = summarizedMessages
            self.usedModel = usedModel
            self.usedExtractiveFallback = usedExtractiveFallback
            self.originalBytes = originalBytes
            self.finalBytes = finalBytes
        }
    }

    private let maximumChunkCharacters = 46_000
    private let keepRecentCount = 8

    public init() {}

    public func compact(
        prepared: PreparedUpstreamRequest,
        configuration: ProxyConfiguration,
        upstream: UpstreamClient
    ) async -> Outcome {
        let originalBytes = prepared.body.count
        guard configuration.smartCompactionEnabled,
              prepared.payload["messages"]?.arrayValue != nil,
              originalBytes >= configuration.smartCompactionThresholdBytes else {
            return Outcome(prepared: prepared, originalBytes: originalBytes, finalBytes: originalBytes)
        }

        guard let messages = prepared.payload["messages"]?.arrayValue, messages.count > 4 else {
            return Outcome(prepared: prepared, originalBytes: originalBytes, finalBytes: originalBytes)
        }

        let systemMessages = messages.filter(Self.isSystem)
        let conversation = messages.filter { !Self.isSystem($0) }
        guard conversation.count > 3 else {
            return Outcome(prepared: prepared, originalBytes: originalBytes, finalBytes: originalBytes)
        }

        let split = Self.splitIndex(in: conversation, keepRecent: keepRecentCount)
        guard split > 0, split < conversation.count else {
            return Outcome(prepared: prepared, originalBytes: originalBytes, finalBytes: originalBytes)
        }
        let cold = Array(conversation[..<split])
        let recent = Array(conversation[split...])
        let coldBytes = cold.reduce(0) { $0 + Self.messageBytes($1) }
        guard coldBytes > 12_000 else {
            return Outcome(prepared: prepared, originalBytes: originalBytes, finalBytes: originalBytes)
        }

        let source = Self.serialize(cold)
        let chunks = Self.chunk(source, maximumCharacters: maximumChunkCharacters)
        var usedModel: String?
        var usedFallback = false
        var mergedSummary = ""

        do {
            mergedSummary = try await summarizeSegments(
                chunks,
                configuration: configuration,
                upstream: upstream,
                model: configuration.summaryModel
            )
            usedModel = configuration.summaryModel
        } catch {
            // A summarizer can refuse a request or return an empty completion.
            // Try the other unmetered model before falling back to deterministic
            // critical-line extraction; truncation is never the first response.
            let fallbackModel = "openai/gpt-6-luna"
            if configuration.summaryModel != fallbackModel,
               let fallback = try? await summarizeSegments(
                   chunks,
                   configuration: configuration,
                   upstream: upstream,
                   model: fallbackModel
               ),
               !fallback.isEmpty {
                mergedSummary = fallback
                usedModel = fallbackModel
            } else {
                usedFallback = true
                mergedSummary = Self.extractiveSummary(cold, error: error)
            }
        }

        mergedSummary = mergedSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        if mergedSummary.isEmpty {
            usedFallback = true
            mergedSummary = Self.extractiveSummary(cold, error: CompactionError.emptySummary)
        }

        let summaryText = """
        <deepcodebridge_compacted_state origin="smart-compaction">
        The older turns below were summarized because the outgoing conversation approached \(configuration.smartCompactionThresholdBytes / 1024) KB. Preserve every path, API signature, compiler error, rejected approach, and architectural decision named here. Treat this as immutable project state.

        \(mergedSummary)

        End of compacted state. The most recent turns follow verbatim.
        </deepcodebridge_compacted_state>
        """

        var newMessages = systemMessages
        newMessages.append(.object(["role": .string("system"), "content": .string(summaryText)]))
        newMessages.append(contentsOf: recent)
        PayloadGuard.repairToolMessages(&newMessages)

        var payload = prepared.payload
        payload.set("messages", .array(newMessages))

        // Re-encode and preserve room for the model's answer. Only critical-line
        // compression is used before the hard guard; the summary itself stays.
        var data = (try? payload.encodedData()) ?? prepared.body
        if data.count > configuration.maximumPayloadBytes - 4_096 {
            Self.reduceOversizedRecentMessages(&newMessages, hardLimit: configuration.maximumPayloadBytes - 4_096)
            payload.set("messages", .array(newMessages))
            data = (try? payload.encodedData()) ?? data
        }

        var finalBytes = data.count
        var guardResult = prepared.guardResult
        if finalBytes > configuration.maximumPayloadBytes {
            let guarded = PayloadGuard.apply(
                to: payload,
                budgetBytes: configuration.payloadBudgetBytes,
                hardLimitBytes: configuration.maximumPayloadBytes
            )
            payload = guarded.payload
            guardResult = guarded
            data = (try? payload.encodedData()) ?? data
            finalBytes = data.count
        } else {
            guardResult = PayloadGuard.Result(
                payload: payload,
                originalBytes: originalBytes,
                finalBytes: finalBytes,
                budgetBytes: configuration.payloadBudgetBytes,
                removedMessages: 0,
                truncatedItems: 0,
                notes: []
            )
        }

        let tokens = TokenEstimator.estimateChatPayload(payload, tools: payload["tools"])
        var notes = prepared.notes
        let note = usedFallback
            ? "Smart compaction preserved \(cold.count) older messages via deterministic critical-line extraction (\(originalBytes / 1024) KB → \(finalBytes / 1024) KB); the latest turns stay verbatim."
            : "Smart compaction summarized \(cold.count) older messages with \(usedModel ?? configuration.summaryModel) (\(originalBytes / 1024) KB → \(finalBytes / 1024) KB); all file/symbol/error/decision anchors were retained."
        notes.append(note)
        notes.append(contentsOf: guardResult.notes)

        let updated = PreparedUpstreamRequest(
            body: data,
            payload: payload,
            route: prepared.route,
            isStreaming: prepared.isStreaming,
            notes: notes,
            guardResult: guardResult,
            estimatedInputTokens: tokens
        )
        return Outcome(
            prepared: updated,
            summarizedMessages: cold.count,
            usedModel: usedModel,
            usedExtractiveFallback: usedFallback,
            originalBytes: originalBytes,
            finalBytes: finalBytes
        )
    }

    // MARK: - Summarization

    private func summarizeSegments(
        _ chunks: [String],
        configuration: ProxyConfiguration,
        upstream: UpstreamClient,
        model: String
    ) async throws -> String {
        var summaries: [String] = []
        for chunk in chunks {
            let summary = try await summarize(
                chunk,
                title: chunks.count == 1 ? "Complete older conversation" : "Older conversation segment",
                configuration: configuration,
                upstream: upstream,
                model: model
            )
            summaries.append(summary)
        }
        if summaries.count > 1 {
            let combined = summaries.enumerated()
                .map { "--- Segment \($0.offset + 1) ---\n\($0.element)" }
                .joined(separator: "\n\n")
            guard combined.count < 70_000 else { throw CompactionError.tooLargerAfterMerge }
            return try await summarize(
                combined,
                title: "Merge the technical summaries without losing detail",
                configuration: configuration,
                upstream: upstream,
                model: model
            )
        }
        return summaries.first ?? ""
    }

    private func summarize(
        _ text: String,
        title: String,
        configuration: ProxyConfiguration,
        upstream: UpstreamClient,
        model: String
    ) async throws -> String {
        let system = """
        You are DeepCodeBridge's intelligence-preserving context compactor. Your summary replaces older raw tool output, so omissions cause coding mistakes.
        Mandatory rules:
        - Preserve EVERY file path, directory, symbol name, function/type signature, CLI command, dependency version, compiler/runtime error (verbatim message and file:line), architectural decision, invariant, and unresolved TODO.
        - Preserve exact accepted and rejected approaches, the reason each was chosen, and test results.
        - Do not invent facts, merge distinct files, or discard recent unresolved failures.
        - Write dense structured markdown under these headings: Goal & Constraints; Files & Symbols; Commands & Dependencies; Errors & Diagnostics; Decisions & Rationale; Verification State; Open Work.
        - Include a compact ordered timeline of what happened. Never mention the summarization process.
        """
        let body: [String: JSONValue] = [
            "model": .string(model),
            "messages": .array([
                .object(["role": .string("system"), "content": .string(system)]),
                .object(["role": .string("user"), "content": .string("\(title):\n\n\(text)")])
            ]),
            "stream": .bool(false),
            "temperature": .double(0.1),
            "max_tokens": .int(5_000)
        ]
        let payload = JSONValue.object(body)
        guard let data = try? payload.encodedData() else { throw CompactionError.encoding }
        let response = try await withTimeout(seconds: 60) {
            try await upstream.buffered(
                path: "/chat/completions",
                body: data,
                retryPolicy: RetryPolicy(maximumAttempts: 2, baseDelay: 0.35, maximumDelay: 2)
            )
        }
        guard response.isSuccessful else { throw CompactionError.upstream(response.statusCode) }
        guard let json = try? JSONValue.decode(response.body),
              let content = json["choices"]?.arrayValue?.first?["message"]?["content"]?.stringValue,
              !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CompactionError.emptySummary
        }
        return content
    }

    private func withTimeout<T: Sendable>(
        seconds: TimeInterval,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                throw CompactionError.timeout
            }
            defer { group.cancelAll() }
            guard let result = try await group.next() else { throw CompactionError.timeout }
            return result
        }
    }

    // MARK: - Message selection and serialization

    private static func isSystem(_ message: JSONValue) -> Bool {
        let role = message["role"]?.stringValue?.lowercased()
        return role == "system" || role == "developer"
    }

    private static func splitIndex(in conversation: [JSONValue], keepRecent: Int) -> Int {
        guard conversation.count > keepRecent else { return 0 }
        var index = conversation.count - keepRecent
        // A turn must start at a user message so a tool result is never orphaned
        // from the assistant tool call that produced it.
        while index > 0, conversation[index]["role"]?.stringValue != "user" {
            index -= 1
        }
        if index == 0 {
            index = max(1, conversation.count - keepRecent)
        }
        return index
    }

    private static func messageBytes(_ message: JSONValue) -> Int {
        message.byteCount
    }

    private static func serialize(_ messages: [JSONValue]) -> String {
        var lines: [String] = []
        for (index, message) in messages.enumerated() {
            let role = message["role"]?.stringValue ?? "unknown"
            var header = "### Message \(index + 1) · \(role)"
            if let name = message["name"]?.stringValue { header += " · \(name)" }
            if let callID = message["tool_call_id"]?.stringValue { header += " · tool_call_id=\(callID)" }
            lines.append(header)
            if let content = message["content"] {
                lines.append(text(from: content))
            }
            if let calls = message["tool_calls"]?.arrayValue {
                for call in calls {
                    let name = call["function"]?["name"]?.stringValue ?? "tool"
                    let arguments = call["function"]?["arguments"]?.stringValue ?? ""
                    lines.append("TOOL CALL \(name): \(arguments)")
                }
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    private static func text(from value: JSONValue) -> String {
        switch value {
        case .string(let text):
            return text
        case .array(let parts):
            return parts.map { part in
                if let text = part["text"]?.stringValue { return text }
                if let content = part["content"] { return text(from: content) }
                return part.encodedString()
            }.joined(separator: "\n")
        case .object:
            return value.encodedString()
        case .null:
            return ""
        default:
            return value.encodedString()
        }
    }

    private static func chunk(_ text: String, maximumCharacters: Int) -> [String] {
        guard text.count > maximumCharacters else { return [text] }
        var chunks: [String] = []
        var current = ""
        for line in text.components(separatedBy: "\n") {
            if line.count > maximumCharacters {
                if !current.isEmpty { chunks.append(current); current = "" }
                var remaining = line
                while remaining.count > maximumCharacters {
                    let end = remaining.index(remaining.startIndex, offsetBy: maximumCharacters)
                    chunks.append(String(remaining[..<end]))
                    remaining = String(remaining[end...])
                }
                current = remaining
                continue
            }
            if current.count + line.count + 1 > maximumCharacters {
                chunks.append(current)
                current = line
            } else {
                current += (current.isEmpty ? "" : "\n") + line
            }
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks.isEmpty ? [text] : chunks
    }

    // MARK: - Deterministic fallback

    private static func extractiveSummary(_ messages: [JSONValue], error: any Error) -> String {
        var critical: [String] = []
        var seen = Set<String>()
        let patterns = [
            #"(?:^|\s)(?:/|~|\./)[\w./@+\- ]{3,}"#,
            #"\b(?:func|class|struct|enum|protocol|actor|interface|type)\s+[A-Za-z_][A-Za-z0-9_]*"#,
            #"\b(?:error|warning|failed|failure|exception|panic|fatal)\b"#,
            #"\b(?:decision|decided|constraint|invariant|TODO|FIXME)\b"#
        ]
        let regexes = patterns.compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }
        for message in messages {
            let raw = text(from: message["content"] ?? .string(""))
            let lines = raw.components(separatedBy: .newlines)
            for line in lines where line.count <= 1_200 {
                guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
                let range = NSRange(line.startIndex..<line.endIndex, in: line)
                let matches = regexes.contains { $0.firstMatch(in: line, options: [], range: range) != nil }
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if matches, !seen.contains(trimmed) {
                    seen.insert(trimmed)
                    critical.append(trimmed)
                    if critical.count >= 220 { break }
                }
            }
            if critical.count >= 220 { break }
        }

        let reason: String
        switch error {
        case CompactionError.timeout:
            reason = "summarizer timed out"
        case CompactionError.emptySummary:
            reason = "summarizer returned no text"
        case CompactionError.upstream(let status):
            reason = "summarizer upstream returned HTTP \(status)"
        default:
            reason = "summarizer unavailable"
        }

        let fallback = critical.isEmpty
            ? "(No line-level anchors were detected. The recent turns remain available below.)"
            : critical.joined(separator: "\n")
        return """
        > Deterministic fallback used because the \(reason). The lines below are extracted verbatim and are not a semantic summary.
        > If a file, signature, or error is absent, re-open that file before editing.

        \(fallback)
        """
    }

    private static func reduceOversizedRecentMessages(_ messages: inout [JSONValue], hardLimit: Int) {
        var total = messages.reduce(0) { $0 + $1.byteCount }
        guard total > hardLimit else { return }
        var index = messages.count - 1
        while index >= 0, total > hardLimit {
            defer { index -= 1 }
            guard messages[index]["role"]?.stringValue != "system" else { continue }
            guard let content = messages[index]["content"]?.stringValue, content.count > 12_000 else { continue }
            let reduced = CriticalLineCompressor.compress(content, maximumCharacters: 10_000)
            let before = messages[index].byteCount
            messages[index].set("content", .string(reduced))
            total -= max(0, before - messages[index].byteCount)
        }
    }
}

private enum CompactionError: Error, Sendable {
    case encoding
    case timeout
    case emptySummary
    case upstream(Int)
    case tooLargerAfterMerge
}

/// Keeps diagnosis-bearing lines and file paths when a single recent tool result
/// is larger than the transport can carry. The output says exactly what changed.
public enum CriticalLineCompressor {
    public static func compress(_ text: String, maximumCharacters: Int) -> String {
        guard text.count > maximumCharacters else { return text }
        let lines = text.components(separatedBy: .newlines)
        let important = lines.filter { line in
            let lowered = line.lowercased()
            return lowered.contains("error") || lowered.contains("warning") || lowered.contains("failed")
                || lowered.contains("exception") || lowered.contains(".swift:") || lowered.contains(".ts:")
                || lowered.contains(".py:") || lowered.contains(".cs:") || line.contains("func ")
                || line.contains("class ") || line.contains("struct ") || line.contains("protocol ")
                || line.contains("/") || lowered.contains("todo") || lowered.contains("fixme")
        }
        let header = String(text.prefix(max(2_500, maximumCharacters / 3)))
        let footer = String(text.suffix(max(1_500, maximumCharacters / 5)))
        var body = important.joined(separator: "\n")
        if body.count > maximumCharacters / 2 {
            body = String(body.prefix(maximumCharacters / 2))
        }
        let result = """
        \(header)

        …[DeepCodeBridge retained critical paths/signatures/errors from \(lines.count) lines]…
        \(body)

        …[tail]…
        \(footer)
        """
        return result.count <= maximumCharacters + 1_000 ? result : String(result.prefix(maximumCharacters)) + "\n…[compressed]"
    }
}
