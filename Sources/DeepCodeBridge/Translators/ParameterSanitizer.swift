import Foundation

public struct SanitizerResult: Sendable {
    public var payload: JSONValue
    public var notes: [String]
    public var reasoning: ExtractedReasoning
    public var injectedHint: Bool

    public init(payload: JSONValue, notes: [String], reasoning: ExtractedReasoning, injectedHint: Bool) {
        self.payload = payload
        self.notes = notes
        self.reasoning = reasoning
        self.injectedHint = injectedHint
    }
}

public enum ParameterSanitizer {
    /// Preserves native reasoning controls for models that advertise them. Only
    /// schema-rejecting targets receive the structured verification directive.
    public static func sanitize(
        payload: JSONValue,
        route: ModelRoute,
        injectHints: Bool,
        extraNotes: [String] = []
    ) -> SanitizerResult {
        var body = payload
        var notes = extraNotes
        if let note = route.note, !note.isEmpty { notes.append(note) }

        let reasoning = ReasoningNormalizer.extract(from: body)
        let supportsEffort = route.resolution?.supportsReasoningEffort ?? false
        let supportsThinking = route.resolution?.supportsThinking ?? false
        let preservesNativeReasoning = supportsEffort || supportsThinking

        // Cache the exact string before stripping. An explicit "xhigh" must stay
        // "xhigh"; normalizing it to a smaller tier silently weakens reasoning.
        let explicitEffort = explicitReasoningString(in: body)

        let nativeThinking = body["thinking"]
        var injected = false
        if preservesNativeReasoning {
            ReasoningNormalizer.strip(from: &body)
            if supportsEffort, let explicitEffort, ReasoningEffort(raw: explicitEffort) != nil {
                body.set("reasoning_effort", .string(explicitEffort))
                notes.append("Preserved native reasoning_effort=\(explicitEffort) for \(route.displayModel).")
            } else if supportsEffort, let effort = reasoning.effort, effort != .none {
                body.set("reasoning_effort", .string(effort.upstreamValue))
                notes.append("Mapped \(reasoning.source ?? "reasoning block") → native reasoning_effort=\(effort.upstreamValue) for \(route.displayModel).")
            } else if supportsThinking, let nativeThinking {
                // Leave an Anthropic thinking block untouched for targets whose
                // schema natively accepts it. Never replace it with prose.
                body.set("thinking", nativeThinking)
                notes.append("Preserved native Anthropic thinking block for \(route.displayModel).")
            }
        } else {
            let requested = explicitEffort ?? reasoning.effort?.upstreamValue
            ReasoningNormalizer.strip(from: &body)
            if injectHints, let requested, ReasoningEffort(raw: requested) != ReasoningEffort.none {
                let hint = structuredDirective(effort: requested, source: reasoning.source ?? "request")
                body.set("messages", .array(JSONValue.appendingSystemHint(hint, to: body["messages"]?.arrayValue ?? [])))
                injected = true
                notes.append("Target has no native reasoning schema; added a structured thinking/verification directive at \(requested) depth.")
            } else if let requested {
                notes.append("Removed unsupported reasoning controls (\(requested)) for \(route.displayModel).")
            }
        }

        if body["top_k"] != nil {
            body.remove("top_k")
            notes.append("Removed top_k (not part of the OpenAI chat schema).")
        }

        // These are Anthropic/OpenAI-SDK bookkeeping fields that some upstream
        // model adapters reject. The proxy owns them.
        for key in ["metadata", "stream_options"] where body[key] != nil {
            if key == "stream_options", let options = body[key]?.objectValue, options["include_usage"] != nil {
                body.set(key, .object(["include_usage": options["include_usage"] ?? .bool(true)]))
                continue
            }
            body.remove(key)
        }

        return SanitizerResult(payload: body, notes: notes, reasoning: reasoning, injectedHint: injected)
    }

    private static func explicitReasoningString(in payload: JSONValue) -> String? {
        if let raw = payload["reasoning_effort"]?.stringValue { return raw.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let raw = payload["reasoningEffort"]?.stringValue { return raw.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let raw = payload["reasoning"]?.stringValue { return raw.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let raw = payload["thinking"]?["effort"]?.stringValue { return raw.trimmingCharacters(in: .whitespacesAndNewlines) }
        return nil
    }

    private static func structuredDirective(effort: String, source: String) -> String {
        let depth = ReasoningEffort(raw: effort) ?? .high
        return """
        <deepcodebridge_reasoning_directive depth="\(depth.rawValue)">
        The client requested \(effort) reasoning depth (\(source)). The selected target does not expose a native effort parameter, so preserve that intelligence with a structured internal verification pass:
        1. Restate the task and every hard constraint before changing code.
        2. Inspect all relevant files, symbols, and prior tool results; never assume an API signature.
        3. Enumerate edge cases and the smallest correct plan.
        4. Implement, compile, and test the change; inspect failures before retrying.
        5. Verify the final state end to end and report only the outcome, not hidden chain-of-thought.
        \(depth.instruction)
        </deepcodebridge_reasoning_directive>
        """
    }
}
