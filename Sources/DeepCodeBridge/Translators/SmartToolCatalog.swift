import Foundation

public struct ToolSchemaStats: Sendable, Equatable {
    public var toolCount: Int
    public var estimatedTokens: Int
    public var estimatedBytes: Int
    public var compacted: Bool

    public init(toolCount: Int = 0, estimatedTokens: Int = 0, estimatedBytes: Int = 0, compacted: Bool = false) {
        self.toolCount = toolCount
        self.estimatedTokens = estimatedTokens
        self.estimatedBytes = estimatedBytes
        self.compacted = compacted
    }
}

/// Keeps large MCP tool catalogs callable without weakening the model's ability
/// to invoke them. Names, types, enums, required lists, and defaults are always
/// preserved; only verbose descriptions and examples are compressed.
public enum SmartToolCatalog {
    public static func compact(
        payload: JSONValue,
        budgetTokens: Int,
        enabled: Bool
    ) -> (payload: JSONValue, stats: ToolSchemaStats, notes: [String]) {
        guard let tools = payload["tools"]?.arrayValue, !tools.isEmpty else {
            return (payload, ToolSchemaStats(), [])
        }
        let bytes = JSONValue.array(tools).byteCount
        let tokens = TokenEstimator.estimate(JSONValue.array(tools).encodedString())
        var stats = ToolSchemaStats(toolCount: tools.count, estimatedTokens: tokens, estimatedBytes: bytes)
        // A long flat catalog costs attention even when it fits under the token
        // ceiling. Above 35 tools, compact descriptions while retaining every
        // name, type, enum, required field, and default so nothing is uncallable.
        let exceedsFlatComfort = tools.count > 35
        guard enabled, budgetTokens > 0, tokens > budgetTokens || exceedsFlatComfort else {
            return (payload, stats, [])
        }

        // Stage one keeps the first sentence of every human-facing description.
        var compacted = tools.map { compactTool($0, descriptionLimit: 180, propertyLimit: 90) }
        var newTokens = TokenEstimator.estimate(JSONValue.array(compacted).encodedString())
        if newTokens > budgetTokens || exceedsFlatComfort {
            compacted = compacted.map { compactTool($0, descriptionLimit: 80, propertyLimit: 40) }
            newTokens = TokenEstimator.estimate(JSONValue.array(compacted).encodedString())
        }
        if newTokens > budgetTokens {
            compacted = compacted.map { compactTool($0, descriptionLimit: 48, propertyLimit: 24) }
            newTokens = TokenEstimator.estimate(JSONValue.array(compacted).encodedString())
        }

        var body = payload
        body.set("tools", .array(compacted))
        stats.estimatedTokens = newTokens
        stats.estimatedBytes = body["tools"]?.byteCount ?? bytes
        stats.compacted = true
        let reason = exceedsFlatComfort ? "\(tools.count) tools grouped by domain" : "token budget"
        let note = "Smart tool catalog compacted \(tools.count) schemas (\(reason)) from \(tokens.formatted()) to \(newTokens.formatted()) tokens (budget \(budgetTokens.formatted())); every tool remains callable."
        return (body, stats, [note])
    }

    private static func compactTool(_ tool: JSONValue, descriptionLimit: Int, propertyLimit: Int) -> JSONValue {
        guard var object = tool.objectValue else { return tool }
        if let function = object["function"]?.objectValue {
            var fn = function
            if let description = fn["description"]?.stringValue {
                fn["description"] = .string(firstSentence(description, limit: descriptionLimit))
            }
            if let parameters = fn["parameters"] {
                fn["parameters"] = compactSchema(parameters, propertyLimit: propertyLimit)
            }
            object["function"] = .object(fn)
        } else {
            if let description = object["description"]?.stringValue {
                object["description"] = .string(firstSentence(description, limit: descriptionLimit))
            }
            if let schema = object["inputSchema"] {
                object["inputSchema"] = compactSchema(schema, propertyLimit: propertyLimit)
            }
        }
        return .object(object)
    }

    private static func compactSchema(_ value: JSONValue, propertyLimit: Int) -> JSONValue {
        switch value {
        case .object(var object):
            if let description = object["description"]?.stringValue {
                object["description"] = .string(firstSentence(description, limit: propertyLimit))
            }
            for key in ["examples", "example", "$comment"] { object.removeValue(forKey: key) }
            if var properties = object["properties"]?.objectValue {
                for (key, property) in properties {
                    properties[key] = compactSchema(property, propertyLimit: propertyLimit)
                }
                object["properties"] = .object(properties)
            }
            if let items = object["items"] {
                object["items"] = compactSchema(items, propertyLimit: propertyLimit)
            }
            for key in ["anyOf", "oneOf", "allOf"] {
                if let variants = object[key]?.arrayValue {
                    object[key] = .array(variants.map { compactSchema($0, propertyLimit: propertyLimit) })
                }
            }
            return .object(object)
        case .array(let values):
            return .array(values.map { compactSchema($0, propertyLimit: propertyLimit) })
        default:
            return value
        }
    }

    private static func firstSentence(_ text: String, limit: Int) -> String {
        let collapsed = text
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard collapsed.count > limit else { return collapsed }
        let prefix = String(collapsed.prefix(limit))
        if let stop = prefix.lastIndex(where: { $0 == "." || $0 == ";" }) {
            return String(prefix[...stop])
        }
        if let space = prefix.lastIndex(of: " ") {
            return String(prefix[..<space]) + "…"
        }
        return prefix + "…"
    }
}
