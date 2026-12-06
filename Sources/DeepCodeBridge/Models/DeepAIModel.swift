import Foundation

public struct DeepAIModel: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let upstreamID: String
    public let displayName: String
    public let provider: String
    public let isUnmetered: Bool
    public let contextWindow: Int
    public let maxOutputTokens: Int
    public let supportsReasoningEffort: Bool
    public let supportsThinking: Bool
    public let supportsTools: Bool
    public let supportsResponsesAPI: Bool
    public let aliases: [String]
    public let blurb: String

    public init(
        id: String,
        upstreamID: String? = nil,
        displayName: String,
        provider: String,
        isUnmetered: Bool,
        contextWindow: Int = 200_000,
        maxOutputTokens: Int = 131_072,
        supportsReasoningEffort: Bool = false,
        supportsThinking: Bool = false,
        supportsTools: Bool = true,
        supportsResponsesAPI: Bool = false,
        aliases: [String] = [],
        blurb: String = ""
    ) {
        self.id = id
        self.upstreamID = upstreamID ?? id
        self.displayName = displayName
        self.provider = provider
        self.isUnmetered = isUnmetered
        self.contextWindow = contextWindow
        self.maxOutputTokens = maxOutputTokens
        self.supportsReasoningEffort = supportsReasoningEffort
        self.supportsThinking = supportsThinking
        self.supportsTools = supportsTools
        self.supportsResponsesAPI = supportsResponsesAPI
        self.aliases = aliases
        self.blurb = blurb
    }

    public var providerSymbol: String {
        switch provider.lowercased() {
        case "deepseek": "fish"
        case "anthropic": "a.circle"
        case "openai": "o.circle"
        case "zai": "z.circle"
        case "alibaba": "cloud"
        case "google": "g.circle"
        case "moonshot": "moon"
        case "meta": "m.circle"
        case "minimax": "square.stack.3d.up"
        case "xiaomi": "x.square"
        case "stepfun": "s.circle"
        case "deepai": "sparkles"
        case "x-ai", "xai": "x.circle"
        default: "cpu"
        }
    }
}

/// The model directory exposed by the bridge. IDs match DeepAI Code's upstream
/// directory exactly so a requested model can be forwarded without guessing.
public enum ModelCatalog {
    private struct ModelSpec {
        let id: String
        let name: String
        let provider: String
        let context: Int
        let maxOutput: Int
        let unmetered: Bool
        let aliases: [String]
        let blurb: String
        let responsesAPI: Bool

        init(
            _ id: String,
            _ name: String,
            _ provider: String,
            context: Int = 320_000,
            maxOutput: Int = 131_072,
            unmetered: Bool = false,
            aliases: [String] = [],
            blurb: String = "",
            responsesAPI: Bool = false
        ) {
            self.id = id
            self.name = name
            self.provider = provider
            self.context = context
            self.maxOutput = maxOutput
            self.unmetered = unmetered
            self.aliases = aliases
            self.blurb = blurb.isEmpty ? (unmetered ? "Unmetered flash tier." : "Metered frontier model.") : blurb
            self.responsesAPI = responsesAPI
        }
    }

    private static let specs: [ModelSpec] = [
        ModelSpec("deepseek-v4.1-flash", "DeepSeek V4.1 Flash", "deepseek", unmetered: true,
                  aliases: ["deepseek/deepseek-v4.1-flash-1017", "deepseek-chat", "deepseek/deepseek-chat", "deepseek-v4-flash"],
                  blurb: "Fast general-purpose agent model. Vision and reasoning, unmetered."),
        ModelSpec("claude-haiku-5-5", "Claude Haiku 5.5", "anthropic", context: 95_000, maxOutput: 64_000, unmetered: true,
                  aliases: ["claude-haiku-5.5", "anthropic/claude-haiku-5.5", "claude-3-5-haiku", "claude-haiku"],
                  blurb: "Low-latency Anthropic model for tight edit loops. Unmetered."),
        ModelSpec("glm-5.3-flash", "GLM 5.3 Flash", "zai", unmetered: true,
                  aliases: ["zai/glm-5.3-flash", "glm-4.6", "zai/glm"],
                  blurb: "Reliable multilingual coding and tool use. Unmetered."),
        ModelSpec("qwen-3.8-flash", "Qwen 3.8 Flash", "alibaba", maxOutput: 128_000, unmetered: true,
                  aliases: ["alibaba/qwen-3.8-flash", "qwen3-coder", "qwen/qwen3-coder"],
                  blurb: "High-throughput open-weight coder. Unmetered."),
        ModelSpec("gpt-6-luna", "GPT-6 Luna", "openai", maxOutput: 128_000, unmetered: true,
                  aliases: ["openai/gpt-6-luna", "gpt-6", "gpt-4.1-mini", "gpt-4o"],
                  blurb: "OpenAI's efficient agentic model. Unmetered.",
                  responsesAPI: true),
        ModelSpec("minimax-m3.1-flash", "MiniMax M3.1 Flash", "minimax", unmetered: true,
                  blurb: "Fast MiniMax agent model. Unmetered."),
        ModelSpec("muse-ember", "Muse Ember", "meta", unmetered: true,
                  blurb: "Warm, fast Meta model. Unmetered."),
        ModelSpec("mimo-2.6-pro", "MiMo 2.6 Pro", "xiaomi", unmetered: true,
                  blurb: "Xiaomi's coding-focused model. Unmetered."),
        ModelSpec("inkling-2-mini", "Inkling 2 Mini", "inkling", unmetered: true,
                  blurb: "Small, quick model for short turns. Unmetered."),
        ModelSpec("glyph-cluster", "Glyph Cluster", "glyph", context: 256_000, unmetered: true,
                  blurb: "Text-only model for dense repository context. Unmetered."),
        ModelSpec("deepai-cyber", "DeepAI Cyber", "deepai", unmetered: true,
                  blurb: "DeepAI's in-house coding model. Unmetered."),
        ModelSpec("deepseek-v4.1-flash-fast", "DeepSeek V4.1 Flash Fast", "deepseek",
                  aliases: ["deepseek-v4-flash-fast"], blurb: "Priority lane for the fastest DeepSeek responses."),
        ModelSpec("minimax-m3", "MiniMax M3", "minimax", maxOutput: 131_000, blurb: "Strong agentic reasoning and long-context edits."),
        ModelSpec("ergo-1.0", "Ergo 1.0", "ergo", blurb: "Deliberate reasoning model for difficult changes."),
        ModelSpec("gpt-6.2-sol", "GPT-6.2 Sol", "openai", aliases: ["gpt-6.2", "gpt-6.2-sol"],
                  blurb: "OpenAI frontier model with strong tool discipline.", responsesAPI: true),
        ModelSpec("gemini-4-neon", "Gemini 4 Neon", "google", aliases: ["gemini-4", "gemini-pro"],
                  blurb: "Google frontier model for broad multimodal tasks."),
        ModelSpec("glm-5.3", "GLM 5.3", "zai", blurb: "Flagship GLM reasoning with robust tool calls."),
        ModelSpec("kimi-k3", "Kimi K3", "moonshot", blurb: "Long-horizon agent model from Moonshot."),
        ModelSpec("kimi-k3.1-pro", "Kimi K3.1 Pro", "moonshot", aliases: ["kimi-k3.1", "moonshot/kimi-k3.1-pro"],
                  blurb: "Kimi's premium coding and planning model."),
        ModelSpec("minimax-m4", "MiniMax M4", "minimax", blurb: "Next-generation MiniMax agent model."),
        ModelSpec("step-5", "Step 5", "stepfun", maxOutput: 64_000, blurb: "StepFun's frontier coding model."),
        ModelSpec("glm-5.4", "GLM 5.4", "zai", maxOutput: 128_000, blurb: "Newest GLM flagship for complex repositories."),
        ModelSpec("muse-spark-1.3", "Muse Spark 1.3", "meta", aliases: ["muse-spark"],
                  blurb: "Fast, creative Meta model for exploratory work."),
        ModelSpec("gemini-4-hydrogen", "Gemini 4 Hydrogen", "google", blurb: "Balanced Gemini frontier tier."),
        ModelSpec("gemini-4-carbon", "Gemini 4 Carbon", "google", blurb: "High-capability Gemini frontier tier."),
        ModelSpec("claude-sonnet-5-5", "Claude Sonnet 5.5", "anthropic",
                  aliases: ["claude-sonnet-5.5", "anthropic/claude-sonnet-4.6", "claude-sonnet-4-6", "claude-3-7-sonnet", "claude-3-5-sonnet"],
                  blurb: "Balanced Anthropic reasoning for everyday coding."),
        ModelSpec("claude-opus-5-5", "Claude Opus 5.5", "anthropic",
                  aliases: ["claude-opus-5.5", "claude-opus-4-5", "claude-opus-4.5", "claude-3-opus"],
                  blurb: "Deep Anthropic reasoning for hard architecture work."),
        ModelSpec("muse-wonder", "Muse Wonder", "meta", blurb: "Meta's premium long-context model."),
        ModelSpec("qwen-3.8-max-prime", "Qwen 3.8 Max Prime", "alibaba",
                  aliases: ["qwen-3.8-max"], blurb: "Qwen's premium coding model."),
        ModelSpec("claude-fable-5-2", "Claude Fable 5.2", "anthropic", aliases: ["claude-fable-5.2"],
                  blurb: "Anthropic's creative long-form coding model."),
        ModelSpec("gpt-6.2-astra", "GPT-6.2 Astra", "openai", aliases: ["gpt-6.2-astra"],
                  blurb: "OpenAI's top-end agent model.", responsesAPI: true)
    ]

    /// Models surfaced by /v1/models. The first entry is the bridge default.
    public static let models: [DeepAIModel] = specs.map { spec in
        DeepAIModel(
            id: spec.id,
            upstreamID: spec.id,
            displayName: spec.name,
            provider: spec.provider,
            isUnmetered: spec.unmetered,
            contextWindow: spec.context,
            maxOutputTokens: spec.maxOutput,
            supportsReasoningEffort: true,
            supportsThinking: true,
            supportsTools: true,
            supportsResponsesAPI: spec.responsesAPI,
            aliases: spec.aliases,
            blurb: spec.blurb
        )
    }

    public static let unmetered = models.filter(\.isUnmetered)

    public static let defaultModel = models[0]

    public static func model(withID id: String) -> DeepAIModel? {
        let normalized = id.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.isEmpty { return nil }
        if let exact = models.first(where: { $0.id.lowercased() == normalized }) { return exact }
        return models.first { model in
            model.aliases.contains { normalized == $0.lowercased() || normalized.hasSuffix("/" + $0.lowercased()) }
        }
    }

    public static var allIDs: [String] { models.map(\.id) }
}
