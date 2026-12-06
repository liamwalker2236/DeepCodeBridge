import SwiftUI

public struct ModelsView: View {
    @Environment(AppState.self) private var app

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader("Models", subtitle: "Route every client to the DeepAI Code model you trust.") {
                    HStack(spacing: 9) {
                        Button("Reset mappings") {
                            app.resetModelOverrides()
                        }
                        .buttonStyle(SecondaryActionButtonStyle())
                        .disabled(app.settings.cliOverrides.isEmpty)
                    }
                }

                presetStrip
                globalOverrideCard
                perCLIRouting
                catalog
            }
            .padding(Theme.pagePadding)
        }
        .background(Theme.background)
    }

    private var presetStrip: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeading(
                "Routing presets",
                subtitle: "One click applies a complete mapping. Editing any model switches back to Custom."
            ) {
                Text(app.settings.currentRoutingPreset.title)
                    .monoText(9.5, weight: .medium)
                    .foregroundStyle(Theme.textSecondary)
            }

            HStack(spacing: 10) {
                ForEach(RoutingPreset.allCases) { preset in
                    let selected = app.settings.currentRoutingPreset == preset
                    Button {
                        app.applyRoutingPreset(preset)
                    } label: {
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(spacing: 7) {
                                Image(systemName: preset.symbol)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(selected ? Theme.positive : Theme.textSecondary)
                                Text(preset.title)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(Theme.textPrimary)
                                Spacer(minLength: 4)
                                if selected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 11))
                                        .foregroundStyle(Theme.positive)
                                }
                            }
                            Text(preset.subtitle)
                                .font(.system(size: 9.5))
                                .foregroundStyle(Theme.textTertiary)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, minHeight: 28, alignment: .topLeading)
                        }
                        .padding(11)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(selected ? Theme.actionSurface : Theme.elevated)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(selected ? Theme.positive.opacity(0.55) : Theme.border, lineWidth: 1)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var globalOverrideCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Global model override")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("When enabled, every request is routed to this model before provider aliases are resolved. Per-CLI mappings still win.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 16)
                Toggle("", isOn: Binding(
                    get: { app.settings.globalOverrideEnabled },
                    set: { app.setGlobalOverrideEnabled($0) }
                ))
                .labelsHidden()
                .toggleStyle(MatteSwitchStyle())
            }

            DividerLine()

            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(UIFormat.providerColor(app.selectedGlobalModel.provider).opacity(0.12))
                    Image(systemName: app.selectedGlobalModel.providerSymbol)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(UIFormat.providerColor(app.selectedGlobalModel.provider))
                }
                .frame(width: 44, height: 44)

                VStack(alignment: .leading, spacing: 3) {
                    Text(app.selectedGlobalModel.displayName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text(app.selectedGlobalModel.id)
                        .monoText(9.5)
                        .foregroundStyle(Theme.textTertiary)
                        .textSelection(.enabled)
                }

                Spacer(minLength: 12)

                MatteSelect(
                    selection: Binding(
                        get: { app.settings.globalOverrideModel },
                        set: { app.setGlobalModel($0) }
                    ),
                    options: ModelCatalog.models.map { (value: $0.id, label: $0.displayName) },
                    width: 250,
                    enabled: app.settings.globalOverrideEnabled
                )
            }
            .padding(.vertical, 2)

            HStack(spacing: 8) {
                Badge(app.selectedGlobalModel.provider.uppercased(), tint: UIFormat.providerColor(app.selectedGlobalModel.provider))
                if app.selectedGlobalModel.isUnmetered { Badge("Unmetered", tint: Theme.positive) }
                Badge("\(app.selectedGlobalModel.contextWindow / 1_000)K context", tint: Theme.textSecondary)
                if app.selectedGlobalModel.supportsReasoningEffort { Badge("Reasoning", tint: Theme.info) }
                if app.selectedGlobalModel.supportsThinking { Badge("Thinking", tint: Theme.info) }
                Spacer()
                Text(app.settings.globalOverrideEnabled ? "Override active" : "Catalog default")
                    .monoText(9.5, weight: .medium)
                    .foregroundStyle(app.settings.globalOverrideEnabled ? Theme.positive : Theme.textTertiary)
            }
        }
        .matteCard(padding: 20)
    }

    private var perCLIRouting: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading("Per-CLI routing", subtitle: "Pin a model for one agent without changing the others.") {
                Text("Per-CLI beats global")
                    .monoText(9)
                    .foregroundStyle(Theme.textTertiary)
            }

            VStack(spacing: 0) {
                ForEach(Array(CLIToolCatalog.tools.enumerated()), id: \.element.id) { index, tool in
                    HStack(spacing: 12) {
                        Image(systemName: tool.symbol)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(UIFormat.color(hex: tool.accent))
                            .frame(width: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(tool.displayName)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Theme.textPrimary)
                            Text(app.effectiveModel(for: tool.source).displayName)
                                .monoText(9)
                                .foregroundStyle(Theme.textTertiary)
                        }
                        Spacer(minLength: 12)
                        MatteSelect(
                            selection: overrideBinding(for: tool.source),
                            options: [(value: "", label: "Automatic")]
                                + ModelCatalog.models.map { (value: $0.id, label: $0.displayName) },
                            width: 240
                        )
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    if index < CLIToolCatalog.tools.count - 1 {
                        DividerLine().padding(.leading, 48)
                    }
                }
            }
            .background(Theme.elevated, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .strokeBorder(Theme.border, lineWidth: 1)
            )
        }
    }

    private var catalog: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading("Model catalog", subtitle: "All models exposed on /v1/models. Unmetered flash models are highlighted.") {
                Text("\(ModelCatalog.models.count) models")
                    .monoText(9.5)
                    .foregroundStyle(Theme.textTertiary)
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 330), spacing: 12)], spacing: 12) {
                ForEach(ModelCatalog.models) { model in
                    modelCard(model)
                }
            }
        }
    }

    private func modelCard(_ model: DeepAIModel) -> some View {
        let isActive = app.settings.globalOverrideEnabled && app.settings.globalOverrideModel == model.id
        return VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(UIFormat.providerColor(model.provider).opacity(0.11))
                    Image(systemName: model.providerSymbol)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(UIFormat.providerColor(model.provider))
                }
                .frame(width: 30, height: 30)

                VStack(alignment: .leading, spacing: 1) {
                    Text(model.displayName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text(model.provider)
                        .monoText(9)
                        .foregroundStyle(Theme.textTertiary)
                }
                Spacer(minLength: 6)
                if isActive {
                    Badge("Active", tint: Theme.positive)
                } else if model.isUnmetered {
                    Badge("Unmetered", tint: Theme.positive)
                } else {
                    Badge("Premier", tint: Theme.warning)
                }
            }

            Text(model.id)
                .monoText(9)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .textSelection(.enabled)

            Text(model.blurb)
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.textTertiary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 8) {
                miniCapability(icon: "text.alignleft", value: "\(model.contextWindow / 1_000)K")
                if model.supportsReasoningEffort { miniCapability(icon: "brain", value: "Effort") }
                if model.supportsThinking { miniCapability(icon: "bubble.left.and.text.bubble.right", value: "Thinking") }
                if model.supportsTools { miniCapability(icon: "hammer", value: "Tools") }
                Spacer()
                Button {
                    app.setGlobalModel(model.id, enabled: true)
                } label: {
                    Text(isActive ? "Selected" : "Use")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(isActive ? Theme.positive : Theme.textPrimary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Theme.inset, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isActive)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.elevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isActive ? Theme.positive.opacity(0.45) : Theme.border, lineWidth: 1)
        )
    }

    private func miniCapability(icon: String, value: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 8.5))
            Text(value)
                .monoText(8.5)
        }
        .foregroundStyle(Theme.textTertiary)
        .padding(.horizontal, 5)
        .padding(.vertical, 2.5)
        .background(Theme.inset, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }

    private func overrideBinding(for source: CLISource) -> Binding<String> {
        Binding(
            get: { app.settings.cliOverrides[source.rawValue] ?? "" },
            set: { app.setOverride($0.isEmpty ? nil : $0, for: source) }
        )
    }
}

public extension UIFormat {
    static func providerColor(_ provider: String) -> Color {
        switch provider.lowercased() {
        case "deepseek": Color(hex: 0x7C9CFF)
        case "anthropic": Color(hex: 0xD97757)
        case "openai": Color(hex: 0x56C7A4)
        case "zai": Color(hex: 0xE0B15C)
        case "alibaba": Color(hex: 0x8FB8FF)
        case "google": Color(hex: 0x9AB0FF)
        case "moonshot": Color(hex: 0xC2A6FF)
        case "meta": Color(hex: 0x7FC8FF)
        case "minimax": Color(hex: 0xFF9F6E)
        case "xiaomi": Color(hex: 0xFF8A5B)
        case "stepfun": Color(hex: 0x6FA8FF)
        case "deepai": Color(hex: 0x56C7A4)
        case "ergo": Color(hex: 0xB59CFF)
        case "inkling": Color(hex: 0x6FD6D0)
        case "glyph": Color(hex: 0xA7B4C8)
        case "x-ai", "xai": Color(hex: 0xD8D8DE)
        default: Color(hex: 0x9A9AA3)
        }
    }
}
