import Foundation

public struct ConfiguratorInput: Sendable {
    public let baseURL: String
    public let selectedModel: DeepAIModel
    public let codexWireAPI: String

    public init(baseURL: String, selectedModel: DeepAIModel, codexWireAPI: String = "chat") {
        self.baseURL = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        self.selectedModel = selectedModel
        self.codexWireAPI = codexWireAPI == "responses" ? "responses" : "chat"
    }
}

public enum CLIConfigurator {
    public static func configure(tool: CLITool, input: ConfiguratorInput) throws -> ConfigChange {
        switch tool.source {
        case .claudeCode:
            return try configureClaude(tool: tool, input: input)
        case .openCode:
            return try configureOpenCode(tool: tool, input: input)
        case .codex:
            return try configureCodex(tool: tool, input: input)
        case .aider:
            return try configureAider(tool: tool, input: input)
        case .generic:
            throw ConfigError.other("No configurator is available for this tool.")
        }
    }

    // MARK: - Claude Code

    private static func configureClaude(tool: CLITool, input: ConfiguratorInput) throws -> ConfigChange {
        let url = CLIToolPaths.expand(tool.configPath)
        let backup = try ConfigBackup.backup(url, label: tool.id)
        var root = try ConfigFile.readJSONObject(url)
        var env = root["env"]?.objectValue ?? [:]
        env["ANTHROPIC_BASE_URL"] = .string(input.baseURL)
        env["ANTHROPIC_API_KEY"] = .string("deepcode-bridge")
        env["ANTHROPIC_AUTH_TOKEN"] = .string("deepcode-bridge")
        env["ANTHROPIC_MODEL"] = .string(input.selectedModel.id)
        env["ANTHROPIC_SMALL_FAST_MODEL"] = .string(input.selectedModel.id)
        env["ANTHROPIC_DEFAULT_SONNET_MODEL"] = .string(input.selectedModel.id)
        env["ANTHROPIC_DEFAULT_OPUS_MODEL"] = .string(input.selectedModel.id)
        env["ANTHROPIC_DEFAULT_HAIKU_MODEL"] = .string(input.selectedModel.id)
        root["env"] = .object(env)
        try ConfigFile.writeJSON(root, to: url, userOnly: true)
        return ConfigChange(
            toolID: tool.id,
            path: url.path,
            backupPath: backup?.path,
            summary: "Claude Code now points at DeepCodeBridge.",
            details: [
                "ANTHROPIC_BASE_URL = \(input.baseURL)",
                "ANTHROPIC_MODEL = \(input.selectedModel.id)",
                "API key = deepcode-bridge (local placeholder)",
                "Config: \(url.path)"
            ]
        )
    }

    // MARK: - OpenCode

    private static func configureOpenCode(tool: CLITool, input: ConfiguratorInput) throws -> ConfigChange {
        let url = CLIToolPaths.expand(tool.configPath)
        let backup = try ConfigBackup.backup(url, label: tool.id)
        var root = try ConfigFile.readJSONObject(url)

        // OpenCode 2.4 reads a "providers" object whose package/settings/model
        // shape differs from the older singular "provider" schema. The numeric
        // version is not exposed through the config API, so the current schema is
        // used for new and existing files; legacy files are still understood by
        // the inspector below.
        var providers = root["providers"]?.objectValue ?? [:]
        var provider = providers["deepaicode"]?.objectValue ?? [:]
        provider["name"] = .string("DeepAI Code")
        provider["package"] = .string("aisdk:@ai-sdk/openai-compatible")
        var settings = provider["settings"]?.objectValue ?? [:]
        settings["baseURL"] = .string(input.baseURL + "/v1")
        settings["apiKey"] = .string("deepcode-bridge")
        provider["settings"] = .object(settings)

        var models = provider["models"]?.objectValue ?? [:]
        for model in ModelCatalog.models {
            var entry = models[model.upstreamID]?.objectValue ?? [:]
            entry["name"] = .string(model.displayName + (model.isUnmetered ? " · unmetered" : ""))
            entry["modelID"] = .string(model.upstreamID)
            entry["limit"] = .object([
                "context": .int(model.contextWindow),
                "output": .int(model.maxOutputTokens)
            ])
            if model.supportsReasoningEffort {
                entry["variants"] = .array(["low", "medium", "high"].map { effort in
                    .object([
                        "id": .string(effort),
                        "settings": .object(["reasoningEffort": .string(effort)])
                    ])
                })
            }
            models[model.upstreamID] = .object(entry)
        }
        provider["models"] = .object(models)
        providers["deepaicode"] = .object(provider)
        root["providers"] = .object(providers)
        if root["$schema"] == nil {
            root["$schema"] = .string("https://opencode.ai/config.json")
        }
        let modelReference = "deepaicode/\(input.selectedModel.upstreamID)"
        root["model"] = .string(modelReference)
        try ConfigFile.writeJSON(root, to: url, userOnly: true)
        return ConfigChange(
            toolID: tool.id,
            path: url.path,
            backupPath: backup?.path,
            summary: "OpenCode gained a DeepAI Code provider with \(ModelCatalog.models.count) models.",
            details: [
                "Provider = deepaicode (aisdk:@ai-sdk/openai-compatible)",
                "baseURL = \(input.baseURL)/v1",
                "Default model = \(modelReference)",
                "Config: \(url.path)"
            ]
        )
    }

    // MARK: - Codex

    private static func configureCodex(tool: CLITool, input: ConfiguratorInput) throws -> ConfigChange {
        let url = CLIToolPaths.expand(tool.configPath)
        let backup = try ConfigBackup.backup(url, label: tool.id)
        let existing = try ConfigFile.readText(url)
        let section = "model_providers.deepaicode"
        var rootValues: [(String, String?)] = [
            ("model", input.selectedModel.upstreamID),
            ("model_provider", "deepaicode")
        ]
        if input.selectedModel.supportsReasoningEffort {
            rootValues.append(("model_reasoning_effort", "medium"))
        } else {
            rootValues.append(("model_reasoning_effort", nil))
        }
        let sectionLines = [
            "[model_providers.deepaicode]",
            "name = \"DeepCodeBridge\"",
            "base_url = \"\(TOML.escape(input.baseURL + "/v1"))\"",
            "wire_api = \"\(input.codexWireAPI)\""
        ]
        let updated = TOMLPatch.apply(existing: existing, rootValues: rootValues, sectionName: section, sectionLines: sectionLines)
        try ConfigFile.writeText(updated, to: url, userOnly: true)
        return ConfigChange(
            toolID: tool.id,
            path: url.path,
            backupPath: backup?.path,
            summary: "Codex CLI now uses a DeepAI Code model provider.",
            details: [
                "model = \(input.selectedModel.upstreamID)",
                "model_provider = deepaicode",
                "base_url = \(input.baseURL)/v1",
                "wire_api = \(input.codexWireAPI)",
                "Config: \(url.path)"
            ]
        )
    }

    // MARK: - Aider

    private static func configureAider(tool: CLITool, input: ConfiguratorInput) throws -> ConfigChange {
        let url = CLIToolPaths.expand(tool.configPath)
        let backup = try ConfigBackup.backup(url, label: tool.id)
        let existing = try ConfigFile.readText(url)
        let values = [
            ("openai-api-base", input.baseURL + "/v1"),
            ("openai-api-key", "deepcode-bridge"),
            ("model", "openai/\(input.selectedModel.upstreamID)")
        ]
        let updated = YAMLPatch.apply(existing: existing, values: values)
        try ConfigFile.writeText(updated, to: url, userOnly: true)
        return ConfigChange(
            toolID: tool.id,
            path: url.path,
            backupPath: backup?.path,
            summary: "Aider now calls DeepCodeBridge through its OpenAI-compatible interface.",
            details: [
                "openai-api-base = \(input.baseURL)/v1",
                "model = openai/\(input.selectedModel.upstreamID)",
                "Config: \(url.path)"
            ]
        )
    }
}

// MARK: - TOML

public enum TOML {
    public static func escape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
    }
}

public enum TOMLPatch {
    public static func apply(
        existing: String,
        rootValues: [(String, String?)],
        sectionName: String,
        sectionLines: [String]
    ) -> String {
        var lines = existing.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        if lines.count == 1 && lines[0].isEmpty {
            lines = []
        }

        let firstSectionIndex = lines.firstIndex { $0.trimmingCharacters(in: .whitespaces).hasPrefix("[") } ?? lines.count

        for (key, value) in rootValues {
            var indexes: [Int] = []
            for index in 0..<firstSectionIndex {
                let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix(key), trimmed.dropFirst(key.count).trimmingCharacters(in: .whitespaces).hasPrefix("=") {
                    indexes.append(index)
                }
            }
            if let first = indexes.first {
                if let value {
                    lines[first] = "\(key) = \"\(TOML.escape(value))\""
                    for duplicate in indexes.dropFirst().reversed() { lines.remove(at: duplicate) }
                } else {
                    for duplicate in indexes.reversed() { lines.remove(at: duplicate) }
                }
            } else if let value {
                lines.insert("\(key) = \"\(TOML.escape(value))\"", at: firstSectionIndex)
            }
        }

        // Remove any existing copy of the managed section.
        var updated: [String] = []
        var skipping = false
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
                let name = String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                skipping = (name == sectionName)
                if skipping { continue }
            }
            if !skipping { updated.append(line) }
        }
        while updated.last?.trimmingCharacters(in: .whitespaces).isEmpty == true {
            updated.removeLast()
        }
        if !updated.isEmpty { updated.append("") }
        updated.append(contentsOf: sectionLines)
        updated.append("")
        return updated.joined(separator: "\n")
    }
}

// MARK: - YAML

public enum YAMLPatch {
    public static func apply(existing: String, values: [(String, String)]) -> String {
        var lines = existing.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        if lines.count == 1 && lines[0].isEmpty { lines = [] }

        for (key, value) in values {
            var found = false
            var indexes: [Int] = []
            for (index, line) in lines.enumerated() {
                guard !line.hasPrefix(" "), !line.hasPrefix("\t") else { continue }
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix(key + ":") {
                    indexes.append(index)
                }
            }
            if let first = indexes.first {
                lines[first] = "\(key): \(value)"
                for duplicate in indexes.dropFirst().reversed() { lines.remove(at: duplicate) }
                found = true
            }
            if !found {
                lines.append("\(key): \(value)")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

// MARK: - Inspection

public enum CLIConfigInspector {
    public static func state(for tool: CLITool) -> CLIConfigState {
        let url = CLIToolPaths.expand(tool.configPath)
        guard FileManager.default.fileExists(atPath: url.path) else { return .notConfigured }
        do {
            switch tool.source {
            case .claudeCode:
                let root = try ConfigFile.readJSONObject(url)
                let env = root["env"]?.objectValue ?? [:]
                let base = env["ANTHROPIC_BASE_URL"]?.stringValue ?? ""
                let key = env["ANTHROPIC_API_KEY"]?.stringValue
                    ?? env["ANTHROPIC_AUTH_TOKEN"]?.stringValue
                    ?? ""
                let model = env["ANTHROPIC_MODEL"]?.stringValue ?? ""
                let ours = isBridgeBase(base, expectsV1: false)
                    && key == "deepcode-bridge"
                    && ModelCatalog.model(withID: model) != nil
                return ours ? .configured : .notConfigured
            case .openCode:
                let root = try ConfigFile.readJSONObject(url)
                if let modern = root["providers"]?["deepaicode"]?.objectValue {
                    let base = modern["settings"]?["baseURL"]?.stringValue ?? ""
                    let key = modern["settings"]?["apiKey"]?.stringValue ?? ""
                    return isBridgeBase(base, expectsV1: true) && key == "deepcode-bridge"
                        ? .configured : .notConfigured
                }
                if let legacy = root["provider"]?["deepaicode"]?.objectValue {
                    let base = legacy["options"]?["baseURL"]?.stringValue ?? ""
                    let key = legacy["options"]?["apiKey"]?.stringValue ?? ""
                    return isBridgeBase(base, expectsV1: true) && key == "deepcode-bridge"
                        ? .configured : .notConfigured
                }
                return .notConfigured
            case .codex:
                let text = try ConfigFile.readText(url)
                let provider = hasMatch(#"(?m)^\s*model_provider\s*=\s*"deepaicode"\s*$"#, in: text)
                let base = hasMatch(#"(?m)^\s*base_url\s*=\s*"http://(?:127\.0\.0\.1|localhost):[0-9]+/v1"\s*$"#, in: text)
                return provider && base ? .configured : .notConfigured
            case .aider:
                let text = try ConfigFile.readText(url)
                let base = hasMatch(#"(?m)^\s*openai-api-base\s*:\s*["']?http://(?:127\.0\.0\.1|localhost):[0-9]+/v1["']?\s*$"#, in: text)
                let key = hasMatch(#"(?m)^\s*openai-api-key\s*:\s*["']?deepcode-bridge["']?\s*$"#, in: text)
                return base && key ? .configured : .notConfigured
            case .generic:
                return .unknown
            }
        } catch {
            return .unknown
        }
    }

    /// A bridge URL always uses loopback HTTP, includes an explicit port, and has
    /// either no path (Anthropic) or exactly /v1 (OpenAI-compatible clients).
    private static func isBridgeBase(_ value: String, expectsV1: Bool) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              url.scheme?.lowercased() == "http",
              let host = url.host?.lowercased(),
              host == "127.0.0.1" || host == "localhost",
              url.port != nil else {
            return false
        }
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return expectsV1 ? path == "v1" : path.isEmpty
    }

    private static func hasMatch(_ pattern: String, in text: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
}
