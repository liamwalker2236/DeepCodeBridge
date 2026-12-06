import Foundation

/// One-click routing recipes. The preset only describes the intended mapping;
/// the explicit model overrides remain the source of truth so a user can switch
/// to Custom and keep editing them.
public enum RoutingPreset: String, CaseIterable, Codable, Sendable, Identifiable {
    case unmetered
    case hybrid
    case custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .unmetered: "Unmetered Max Intelligence"
        case .hybrid: "Dual-Speed Hybrid"
        case .custom: "Custom Mapping"
        }
    }

    public var shortTitle: String {
        switch self {
        case .unmetered: "Max intelligence"
        case .hybrid: "Dual-speed"
        case .custom: "Custom"
        }
    }

    public var subtitle: String {
        switch self {
        case .unmetered:
            "Every agent uses DeepSeek V4.1 Flash with native high/xhigh reasoning."
        case .hybrid:
            "Planning and architecture stay on DeepSeek; quick search and subagent CLIs use GPT-6 Luna."
        case .custom:
            "Keep your explicit global and per-CLI mappings."
        }
    }

    public var symbol: String {
        switch self {
        case .unmetered: "brain.head.profile"
        case .hybrid: "bolt.horizontal.circle"
        case .custom: "slider.horizontal.3"
        }
    }

    public static let planningModel = "deepseek-v4.1-flash"
    public static let fastModel = "gpt-6-luna"

    /// Returns nil for Custom, which deliberately leaves mappings untouched.
    public var mapping: (global: String?, overrides: [CLISource: String])? {
        switch self {
        case .unmetered:
            return (Self.planningModel, [:])
        case .hybrid:
            return (
                nil,
                [
                    .claudeCode: Self.planningModel,
                    .codex: Self.planningModel,
                    .openCode: Self.fastModel,
                    .aider: Self.fastModel,
                    .generic: Self.fastModel
                ]
            )
        case .custom:
            return nil
        }
    }
}
