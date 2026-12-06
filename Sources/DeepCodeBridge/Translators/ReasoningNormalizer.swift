import Foundation

public enum ReasoningEffort: String, Sendable, CaseIterable {
    case none
    case low
    case medium
    case high
    case xhigh

    public init?(raw: String?) {
        guard let raw else { return nil }
        switch raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) {
        case "off", "none", "disabled", "false", "0": self = .none
        case "minimal", "low", "light": self = .low
        case "medium", "moderate", "auto", "default": self = .medium
        case "high", "deep", "extended": self = .high
        case "xhigh", "max", "maximum", "ultra": self = .xhigh
        default: return nil
        }
    }

    public static func fromBudget(_ tokens: Int) -> ReasoningEffort {
        switch tokens {
        case ..<1_025: .low
        case 1_025..<6_145: .medium
        case 6_145..<20_481: .high
        default: .xhigh
        }
    }

    public var upstreamValue: String { rawValue }

    public var title: String {
        switch self {
        case .none: "None"
        case .low: "Low"
        case .medium: "Medium"
        case .high: "High"
        case .xhigh: "Extra high"
        }
    }

    public var instruction: String {
        switch self {
        case .none:
            "Answer directly without extended internal reasoning."
        case .low:
            "Think briefly before acting. Prefer the shortest correct path."
        case .medium:
            "Reason carefully before acting, then implement the smallest correct change."
        case .high:
            "Reason deeply before acting. Explore edge cases and verify each edit, while keeping the final answer concise."
        case .xhigh:
            "Use maximum reasoning depth. Decompose the problem, check assumptions, test edge cases, and verify the final result end to end. Keep internal reasoning private."
        }
    }
}

public struct ExtractedReasoning: Sendable, Equatable {
    public var effort: ReasoningEffort?
    public var source: String?

    public init(effort: ReasoningEffort? = nil, source: String? = nil) {
        self.effort = effort
        self.source = source
    }
}

public enum ReasoningNormalizer {
    public static let schemaKeys: Set<String> = [
        "reasoning_effort",
        "reasoningEffort",
        "reasoning",
        "thinking",
        "thinking_budget",
        "thinking_budget_tokens",
        "max_thinking_tokens",
        "enable_thinking",
        "thinking_config",
        "thinkingConfig",
        "top_k"
    ]

    public static func extract(from payload: JSONValue) -> ExtractedReasoning {
        if let raw = payload["reasoning_effort"]?.stringValue, let effort = ReasoningEffort(raw: raw) {
            return ExtractedReasoning(effort: effort, source: "reasoning_effort=\(raw)")
        }
        if let raw = payload["reasoningEffort"]?.stringValue, let effort = ReasoningEffort(raw: raw) {
            return ExtractedReasoning(effort: effort, source: "reasoningEffort=\(raw)")
        }
        if let reasoning = payload["reasoning"] {
            if let raw = reasoning.stringValue, let effort = ReasoningEffort(raw: raw) {
                return ExtractedReasoning(effort: effort, source: "reasoning=\(raw)")
            }
            if let raw = reasoning["effort"]?.stringValue, let effort = ReasoningEffort(raw: raw) {
                return ExtractedReasoning(effort: effort, source: "reasoning.effort=\(raw)")
            }
            if let budget = reasoning["budget_tokens"]?.intValue ?? reasoning["max_tokens"]?.intValue {
                return ExtractedReasoning(effort: .fromBudget(budget), source: "reasoning budget=\(budget)")
            }
        }
        if let thinking = payload["thinking"] {
            if let type = thinking["type"]?.stringValue?.lowercased(), type == "disabled" {
                return ExtractedReasoning(effort: ReasoningEffort.none, source: "thinking disabled")
            }
            if let budget = thinking["budget_tokens"]?.intValue {
                return ExtractedReasoning(effort: .fromBudget(budget), source: "thinking budget=\(budget)")
            }
            if let raw = thinking["effort"]?.stringValue, let effort = ReasoningEffort(raw: raw) {
                return ExtractedReasoning(effort: effort, source: "thinking.effort=\(raw)")
            }
        }
        for key in ["thinking_budget", "thinking_budget_tokens", "max_thinking_tokens"] {
            if let budget = payload[key]?.intValue {
                return ExtractedReasoning(effort: .fromBudget(budget), source: "\(key)=\(budget)")
            }
        }
        if let enabled = payload["enable_thinking"]?.boolValue {
            return ExtractedReasoning(effort: enabled ? ReasoningEffort.medium : ReasoningEffort.none, source: "enable_thinking=\(enabled)")
        }
        return ExtractedReasoning()
    }

    public static func strip(from payload: inout JSONValue) {
        for key in schemaKeys {
            payload.remove(key)
        }
    }
}
