import Foundation

/// Keeps every upstream request below DeepAI Code's 196 KB JSON ceiling.
///
/// The system prompt is never removed. Compaction first drops the oldest middle
/// messages, then truncates bulky old tool output, and only as a last resort
/// shrinks the newest turn. Every removed/truncated item is reported to the UI.
public enum PayloadGuard {
    public struct Result: Sendable {
        public var payload: JSONValue
        public var originalBytes: Int
        public var finalBytes: Int
        public var budgetBytes: Int
        public var removedMessages: Int
        public var truncatedItems: Int
        public var notes: [String]

        public var wasCompacted: Bool { removedMessages > 0 || truncatedItems > 0 }
    }

    public static let marker = "\n…[older content trimmed by DeepCodeBridge]"

    public static func apply(
        to payload: JSONValue,
        budgetBytes: Int,
        hardLimitBytes: Int = AppInfo.hardPayloadLimit
    ) -> Result {
        var body = payload
        let originalBytes = body.byteCount
        let safeBudget = max(32_000, min(budgetBytes, hardLimitBytes))
        var removed = 0
        var truncated = 0
        var notes: [String] = []

        guard var messages = body["messages"]?.arrayValue, originalBytes > safeBudget else {
            return Result(
                payload: payload,
                originalBytes: originalBytes,
                finalBytes: originalBytes,
                budgetBytes: safeBudget,
                removedMessages: 0,
                truncatedItems: 0,
                notes: []
            )
        }

        func applyMessages() {
            body.set("messages", .array(messages))
        }

        func size() -> Int { body.byteCount }

        applyMessages()

        // Pass 1: drop the oldest non-system turns, always retaining the newest six.
        let keepRecent = 6
        while size() > safeBudget {
            let systemCount = messages.reduce(0) { $0 + (isSystemMessage($1) ? 1 : 0) }
            guard messages.count - systemCount > keepRecent else { break }
            guard let index = firstRemovableIndex(in: messages, keepRecent: keepRecent) else { break }
            messages.remove(at: index)
            removed += 1
            repairToolMessages(&messages)
            applyMessages()
        }
        if removed > 0 {
            notes.append("Removed \(removed) older middle message(s) to fit the \(safeBudget / 1024) KB trim budget.")
        }

        // Pass 2: truncate bulky historical content outside the newest four turns.
        if size() > safeBudget {
            truncated += truncateHistoricalMessages(&messages, keepRecent: 4, maxCharacters: 6_000)
            applyMessages()
            if truncated > 0 {
                notes.append("Truncated \(truncated) bulky older message/tool result(s).")
            }
        }

        // Pass 3: shrink tool-call arguments on old assistant turns.
        if size() > safeBudget {
            truncated += truncateHistoricalToolArguments(&messages, keepRecent: 3, maxCharacters: 2_000)
            applyMessages()
            if truncated > 0 {
                notes.append("Compressed \(truncated) old tool-call argument payload(s).")
            }
        }

        // Hard-limit fallback: keep the system prompt and the newest exchange only.
        if size() > min(hardLimitBytes, safeBudget) {
            let systemCount = messages.reduce(0) { $0 + (isSystemMessage($1) ? 1 : 0) }
            while size() > hardLimitBytes, messages.count - systemCount > 2 {
                guard let index = firstRemovableIndex(in: messages, keepRecent: 2) else { break }
                messages.remove(at: index)
                removed += 1
                repairToolMessages(&messages)
                applyMessages()
            }
            if size() > hardLimitBytes {
                truncated += truncateHistoricalMessages(&messages, keepRecent: 1, maxCharacters: 24_000)
                applyMessages()
            }
            // Tool schemas can themselves be large. Dropping them is a last resort
            // because it disables agent tools for the turn.
            if size() > hardLimitBytes, body["tools"] != nil {
                body.remove("tools")
                body.remove("tool_choice")
                notes.append("Dropped tool schemas as a last resort to stay below the 196 KB hard cap.")
            }
            if size() > hardLimitBytes, let lastIndex = messages.indices.last {
                truncated += truncateMessageContent(&messages[lastIndex], maxCharacters: 48_000) ? 1 : 0
                applyMessages()
            }
            if removed > 0 || truncated > 0 {
                notes.append("Hard-cap compaction engaged (196 KB upstream limit).")
            }
        }

        let finalBytes = size()
        if originalBytes > safeBudget {
            notes.append("Payload \(originalBytes / 1024) KB → \(finalBytes / 1024) KB.")
        }
        return Result(
            payload: body,
            originalBytes: originalBytes,
            finalBytes: finalBytes,
            budgetBytes: safeBudget,
            removedMessages: removed,
            truncatedItems: truncated,
            notes: notes
        )
    }

    // MARK: - Helpers

    private static func isSystemMessage(_ message: JSONValue) -> Bool {
        let role = message["role"]?.stringValue?.lowercased()
        return role == "system" || role == "developer"
    }

    private static func firstRemovableIndex(in messages: [JSONValue], keepRecent: Int) -> Int? {
        guard messages.count > keepRecent else { return nil }
        let boundary = messages.count - keepRecent
        return messages.indices.first { $0 < boundary && !isSystemMessage(messages[$0]) }
    }

    /// Keeps tool history internally consistent after compaction. OpenAI-compatible
    /// APIs reject a tool result without its assistant call, and some reject an
    /// assistant call that has no matching result. Drop both halves of a pair
    /// rather than leaving the model with an invalid conversation.
    static func repairToolMessages(_ messages: inout [JSONValue]) {
        var knownToolCallIDs = Set<String>()
        for message in messages {
            guard let calls = message["tool_calls"]?.arrayValue else { continue }
            for call in calls {
                if let id = call["id"]?.stringValue {
                    knownToolCallIDs.insert(id)
                }
            }
        }
        messages.removeAll { message in
            guard message["role"]?.stringValue == "tool" else { return false }
            guard let id = message["tool_call_id"]?.stringValue else { return true }
            return !knownToolCallIDs.contains(id)
        }

        let answeredIDs = Set(messages.compactMap { message -> String? in
            guard message["role"]?.stringValue == "tool" else { return nil }
            return message["tool_call_id"]?.stringValue
        })
        var removals: [Int] = []
        for index in messages.indices {
            guard case .object(var message) = messages[index],
                  let calls = message["tool_calls"]?.arrayValue else { continue }
            let kept = calls.filter { call in
                guard let id = call["id"]?.stringValue else { return false }
                return answeredIDs.contains(id)
            }
            guard kept.count != calls.count else { continue }
            if kept.isEmpty {
                let content = message["content"]
                let hasContent = !(content?.stringValue ?? "").isEmpty ||
                    !(content?.arrayValue ?? []).isEmpty
                if hasContent {
                    message.removeValue(forKey: "tool_calls")
                    messages[index] = .object(message)
                } else {
                    removals.append(index)
                }
            } else {
                message["tool_calls"] = .array(kept)
                messages[index] = .object(message)
            }
        }
        for index in removals.sorted(by: >) {
            messages.remove(at: index)
        }
    }

    private static func truncateHistoricalMessages(_ messages: inout [JSONValue], keepRecent: Int, maxCharacters: Int) -> Int {
        guard messages.count > keepRecent else { return 0 }
        let boundary = messages.count - keepRecent
        var count = 0
        for index in messages.indices where index < boundary && !isSystemMessage(messages[index]) {
            if truncateMessageContent(&messages[index], maxCharacters: maxCharacters) {
                count += 1
            }
        }
        return count
    }

    private static func truncateHistoricalToolArguments(_ messages: inout [JSONValue], keepRecent: Int, maxCharacters: Int) -> Int {
        guard messages.count > keepRecent else { return 0 }
        let boundary = messages.count - keepRecent
        var count = 0
        for index in messages.indices where index < boundary {
            guard case .object(var message) = messages[index],
                  var calls = message["tool_calls"]?.arrayValue else { continue }
            var changed = false
            for callIndex in calls.indices {
                guard case .object(var call) = calls[callIndex],
                      case .object(var function) = call["function"] else { continue }
                if let arguments = function["arguments"]?.stringValue, arguments.count > maxCharacters {
                    let shortened = String(arguments.prefix(maxCharacters)) + marker
                    function["arguments"] = .string(shortened)
                    call["function"] = .object(function)
                    calls[callIndex] = .object(call)
                    changed = true
                }
            }
            if changed {
                message["tool_calls"] = .array(calls)
                messages[index] = .object(message)
                count += 1
            }
        }
        return count
    }

    private static func truncateMessageContent(_ message: inout JSONValue, maxCharacters: Int) -> Bool {
        guard case .object(var dictionary) = message else { return false }
        var changed = false
        if let content = dictionary["content"] {
            var mutableContent = content
            if truncateContentValue(&mutableContent, maxCharacters: maxCharacters) {
                dictionary["content"] = mutableContent
                changed = true
            }
        }
        if changed {
            message = .object(dictionary)
        }
        return changed
    }

    private static func truncateContentValue(_ content: inout JSONValue, maxCharacters: Int) -> Bool {
        switch content {
        case .string(let text):
            guard text.count > maxCharacters else { return false }
            content = .string(String(text.prefix(maxCharacters)) + marker)
            return true
        case .array(var parts):
            var changed = false
            for index in parts.indices {
                guard case .object(var part) = parts[index] else { continue }
                let type = part["type"]?.stringValue?.lowercased()
                if type == "image" || type == "image_url" || type == "input_image" {
                    // Old images are the largest and least useful payload in a
                    // long session. Replace their binary data with a marker.
                    if part["image_url"] != nil || part["source"] != nil || part["data"] != nil {
                        parts[index] = .object(["type": .string("text"), "text": .string("[older image omitted by DeepCodeBridge]")])
                        changed = true
                        continue
                    }
                }
                if let text = part["text"]?.stringValue, text.count > maxCharacters {
                    part["text"] = .string(String(text.prefix(maxCharacters)) + marker)
                    parts[index] = .object(part)
                    changed = true
                } else if var nested = part["content"] {
                    if truncateContentValue(&nested, maxCharacters: maxCharacters) {
                        part["content"] = nested
                        parts[index] = .object(part)
                        changed = true
                    }
                }
            }
            if changed { content = .array(parts) }
            return changed
        case .object(var dictionary):
            if let text = dictionary["text"]?.stringValue, text.count > maxCharacters {
                dictionary["text"] = .string(String(text.prefix(maxCharacters)) + marker)
                content = .object(dictionary)
                return true
            }
            if var nested = dictionary["content"], truncateContentValue(&nested, maxCharacters: maxCharacters) {
                dictionary["content"] = nested
                content = .object(dictionary)
                return true
            }
            return false
        default:
            return false
        }
    }
}
