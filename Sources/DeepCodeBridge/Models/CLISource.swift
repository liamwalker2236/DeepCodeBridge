import Foundation

/// Identifies which agentic coding client originated a proxy request.
public enum CLISource: String, CaseIterable, Codable, Sendable, Identifiable {
    case claudeCode
    case openCode
    case codex
    case aider
    case generic

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .claudeCode: "Claude Code"
        case .openCode: "OpenCode"
        case .codex: "Codex CLI"
        case .aider: "Aider"
        case .generic: "Direct API"
        }
    }

    public var shortName: String {
        switch self {
        case .claudeCode: "Claude"
        case .openCode: "OpenCode"
        case .codex: "Codex"
        case .aider: "Aider"
        case .generic: "API"
        }
    }

    public var symbolName: String {
        switch self {
        case .claudeCode: "asterisk"
        case .openCode: "chevron.left.forwardslash.chevron.right"
        case .codex: "terminal"
        case .aider: "pencil.and.outline"
        case .generic: "network"
        }
    }

    public var accent: String {
        switch self {
        case .claudeCode: "D97757"
        case .openCode: "6C8CFF"
        case .codex: "10A37F"
        case .aider: "9B8AFB"
        case .generic: "8A8A93"
        }
    }

    public static func detect(userAgent: String?, model: String?, path: String, headers: [String: String]) -> CLISource {
        let ua = (userAgent ?? "").lowercased()
        let originator = (headers["originator"] ?? "").lowercased()
        let requestedModel = (model ?? "").lowercased()
        if ua.contains("claude-code") || ua.contains("claude-cli") || originator.contains("claude") { return .claudeCode }
        if ua.contains("opencode") || headers["x-opencode"] != nil { return .openCode }
        if ua.contains("codex") || originator.contains("codex") || path.hasPrefix("/v1/responses") { return .codex }
        if ua.contains("aider") { return .aider }
        if requestedModel.contains("claude") { return .claudeCode }
        if requestedModel.contains("gpt") || requestedModel.contains("o3") || requestedModel.contains("o4") { return .codex }
        return .generic
    }
}
