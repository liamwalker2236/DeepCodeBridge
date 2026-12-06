import Foundation

public struct ModelRoute: Sendable, Equatable {
    public enum Reason: String, Sendable {
        case perCLIOverride = "Per-CLI override"
        case globalOverride = "Global override"
        case direct = "Requested model"
        case alias = "Alias match"
        case fallback = "Default fallback"

        public var label: String { rawValue }
    }

    public let requestedModel: String
    public let selectedModel: String
    public let upstreamModel: String
    public let resolution: DeepAIModel?
    public let reason: Reason
    public let note: String?

    public init(
        requestedModel: String,
        selectedModel: String,
        upstreamModel: String,
        resolution: DeepAIModel?,
        reason: Reason,
        note: String? = nil
    ) {
        self.requestedModel = requestedModel
        self.selectedModel = selectedModel
        self.upstreamModel = upstreamModel
        self.resolution = resolution
        self.reason = reason
        self.note = note
    }

    public var displayModel: String { resolution?.displayName ?? selectedModel }

    public var isUnmetered: Bool { resolution?.isUnmetered ?? false }
}

public enum ModelRouter {
    /// Resolves the model a CLI asked for into the model this proxy actually sends
    /// upstream. Precedence: per-CLI override → global override → direct/known
    /// model → safe default. Unknown model names are never forwarded blindly.
    public static func route(
        requestedModel: String,
        source: CLISource,
        configuration: ProxyConfiguration
    ) -> ModelRoute {
        let requested = requestedModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayRequested = requested.isEmpty ? "unknown" : requested

        if let override = configuration.override(for: source), !override.isEmpty {
            return makeRoute(
                requested: displayRequested,
                selected: override,
                reason: .perCLIOverride,
                note: "Claude/Codex/OpenCode source detected as \(source.displayName)."
            )
        }

        if configuration.globalOverrideEnabled {
            let override = configuration.globalOverrideModel.trimmingCharacters(in: .whitespacesAndNewlines)
            if !override.isEmpty {
                return makeRoute(
                    requested: displayRequested,
                    selected: override,
                    reason: .globalOverride,
                    note: nil
                )
            }
        }

        if let resolution = ModelCatalog.model(withID: requested) {
            let isAlias = resolution.id.lowercased() != requested.lowercased()
            return makeRoute(
                requested: displayRequested,
                selected: resolution.id,
                reason: isAlias ? .alias : .direct,
                note: isAlias ? "Resolved \(requested) → \(resolution.id)." : nil
            )
        }

        let fallback = ModelCatalog.defaultModel
        return makeRoute(
            requested: displayRequested,
            selected: fallback.id,
            reason: .fallback,
            note: "Unknown model '\(displayRequested)' transparently routed to \(fallback.displayName); set an override in Models if this was intentional."
        )
    }

    private static func makeRoute(requested: String, selected: String, reason: ModelRoute.Reason, note: String?) -> ModelRoute {
        let trimmed = selected.trimmingCharacters(in: .whitespacesAndNewlines)
        if let resolution = ModelCatalog.model(withID: trimmed) {
            var combined = note
            if trimmed.lowercased() != resolution.id.lowercased() {
                let aliasNote = "Resolved \(trimmed) → \(resolution.id)."
                combined = [note, aliasNote].compactMap { $0 }.joined(separator: " ")
            }
            return ModelRoute(
                requestedModel: requested,
                selectedModel: resolution.id,
                upstreamModel: resolution.upstreamID,
                resolution: resolution,
                reason: reason,
                note: combined?.isEmpty == false ? combined : nil
            )
        }
        return ModelRoute(
            requestedModel: requested,
            selectedModel: trimmed,
            upstreamModel: trimmed,
            resolution: nil,
            reason: reason,
            note: note ?? "No capability metadata for '\(trimmed)'; effort/thinking fields will be conservatively stripped."
        )
    }
}
