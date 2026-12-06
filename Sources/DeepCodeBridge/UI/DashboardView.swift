import SwiftUI

public struct DashboardView: View {
    @Environment(AppState.self) private var app
    @Binding var selection: SidebarItem

    public init(selection: Binding<SidebarItem>) {
        _selection = selection
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader("Overview", subtitle: "One local endpoint for every coding agent.") {
                    HStack(spacing: 9) {
                        Button {
                            Task { await app.checkHealth() }
                        } label: {
                            if app.isCheckingHealth {
                                ProgressView().controlSize(.small)
                            } else {
                                Label("Check session", systemImage: "arrow.clockwise")
                            }
                        }
                        .buttonStyle(SecondaryActionButtonStyle())
                        .disabled(app.isCheckingHealth)

                        serverButton
                    }
                }

                EngineBridgeCard()
                bridgeHero
                metricsGrid

                HStack(alignment: .top, spacing: 14) {
                    sessionCard
                    routingCard
                }

                connectedCLIs
                recentTraffic
            }
            .padding(Theme.pagePadding)
        }
        .background(Theme.background)
        .task {
            if app.cliStatuses.allSatisfy({ !$0.installed }) {
                await app.detectCLIs()
            }
        }
    }

    // MARK: - Hero

    private var bridgeHero: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        ServerStateDot(app.serverState)
                        Text(app.serverState.isRunning ? "Bridge is live" : "Bridge is offline")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                        if app.serverState.isRunning {
                            Badge("127.0.0.1", tint: Theme.positive)
                        }
                    }
                    HStack(spacing: 8) {
                        Text(app.localBaseURL)
                            .monoText(15, weight: .medium)
                            .foregroundStyle(Theme.textPrimary)
                            .textSelection(.enabled)
                        CopyButton(app.localBaseURL)
                    }
                    Text("OpenAI Chat Completions · Anthropic Messages · OpenAI Responses")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer(minLength: 12)
                VStack(alignment: .trailing, spacing: 8) {
                    Text(app.serverState.label)
                        .monoText(10.5, weight: .medium)
                        .foregroundStyle(app.serverState.isRunning ? Theme.positive : Theme.textSecondary)
                    if app.serverState.isRunning {
                        Text("Bound to loopback only")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.textTertiary)
                    }
                }
            }
            .padding(20)

            DividerLine()

            HStack(spacing: 20) {
                endpointFact(icon: "lock.shield", title: "Auth", value: app.hasAPIKey ? "DeepAI session" : "Key required")
                endpointFact(icon: "cpu", title: "Machine", value: app.hardware.isHardwareBacked ? "IOPlatformUUID" : app.hardware.source)
                endpointFact(icon: "square.stack.3d.up", title: "Models", value: "\(ModelCatalog.models.count) available")
                endpointFact(icon: "arrow.left.arrow.right", title: "Routes", value: "4 CLIs + MCP")
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 13)
        }
        .background(Theme.elevated, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .strokeBorder(Theme.border, lineWidth: 1)
        )
    }

    private func endpointFact(icon: String, title: String, value: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 10))
                .foregroundStyle(Theme.textTertiary)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .monoText(8.5, weight: .medium)
                    .textCase(.uppercase)
                    .tracking(0.5)
                    .foregroundStyle(Theme.textTertiary)
                Text(value)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
        }
    }

    private var serverButton: some View {
        Button {
            Task {
                if app.serverState.isRunning {
                    app.stopServer()
                } else {
                    await app.startServer()
                }
            }
        } label: {
            if case .starting = app.serverState {
                ProgressView().controlSize(.small)
            } else {
                Label(app.serverState.isRunning ? "Stop" : "Start bridge",
                      systemImage: app.serverState.isRunning ? "stop.fill" : "play.fill")
            }
        }
        .buttonStyle(PrimaryActionButtonStyle())
        .disabled({ if case .starting = app.serverState { return true }; return false }())
    }

    // MARK: - Metrics

    private var completedTraffic: [TrafficRecord] {
        app.traffic.filter { $0.outcome != .inFlight }
    }

    private var successRate: String {
        let completed = completedTraffic
        guard !completed.isEmpty else { return "—" }
        let successes = completed.filter { $0.outcome == .success }.count
        return String(format: "%.0f%%", Double(successes) / Double(completed.count) * 100)
    }

    private var averageLatency: String {
        let values = completedTraffic.compactMap(\.latencyMilliseconds)
        guard !values.isEmpty else { return "—" }
        let average = values.reduce(0, +) / values.count
        return average < 1_000 ? "\(average) ms" : String(format: "%.1f s", Double(average) / 1_000)
    }

    private var largestPayload: String {
        guard let max = app.traffic.map(\.payloadBytes).max() else { return "—" }
        return UIFormat.bytes(max)
    }

    private var metricsGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
            MetricTile(label: "Requests", value: "\(app.traffic.count)", detail: "This session", icon: "arrow.up.arrow.down")
            MetricTile(label: "Success", value: successRate, detail: "Completed requests", tint: completedTraffic.isEmpty ? Theme.textSecondary : Theme.positive, icon: "checkmark.circle")
            MetricTile(label: "Avg latency", value: averageLatency, detail: "Full response", icon: "stopwatch")
            MetricTile(label: "Largest payload", value: largestPayload, detail: "Budget \(app.settings.payloadBudgetKB) KB", tint: Theme.warning, icon: "shippingbox")
        }
    }

    // MARK: - Cards

    private var sessionCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeading("DeepAI session", subtitle: "Credential and hardware identity.") {
                Button {
                    Task { await app.checkHealth() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(IconButtonStyle())
                .disabled(app.isCheckingHealth)
            }

            HStack(spacing: 6) {
                Image(systemName: app.credentialScan.isAutoDetected ? "sparkles" : "key.horizontal")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(app.credentialScan.isAutoDetected ? Theme.positive : Theme.warning)
                Text(app.credentialScan.title)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }

            HStack(spacing: 8) {
                Circle()
                    .fill(healthColor)
                    .frame(width: 7, height: 7)
                    .shadow(color: healthColor.opacity(0.6), radius: 4)
                Text(app.health.state.label)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Text(app.health.latencyDescription)
                    .monoText(10)
                    .foregroundStyle(Theme.textTertiary)
            }

            Text(app.health.message)
                .font(.system(size: 11))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)

            DividerLine()

            KeyValueRow("Credential", app.maskedAPIKey, valueColor: app.hasAPIKey ? Theme.positive : Theme.warning)
            KeyValueRow("Source", app.credentialSourceDescription)
            KeyValueRow("Machine", app.hardware.maskedFingerprint)

            HStack {
                if !app.hasAPIKey {
                    Button("Open credentials") { selection = .settings }
                        .buttonStyle(SecondaryActionButtonStyle())
                }
                Spacer()
                Text(app.health.lastCheckedDescription)
                    .monoText(9)
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .matteCard(padding: 18)
    }

    private var routingCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeading("Model routing", subtitle: app.settings.currentRoutingPreset.subtitle) {
                Button("Manage") { selection = .models }
                    .buttonStyle(SecondaryActionButtonStyle())
            }

            MatteSegmented(
                selection: Binding(
                    get: { app.settings.currentRoutingPreset.rawValue },
                    set: { raw in
                        guard let preset = RoutingPreset(rawValue: raw) else { return }
                        app.applyRoutingPreset(preset)
                    }
                ),
                options: RoutingPreset.allCases.map { (value: $0.rawValue, label: $0.shortTitle) }
            )

            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Theme.inset)
                    Image(systemName: app.selectedGlobalModel.providerSymbol)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                }
                .frame(width: 40, height: 40)

                VStack(alignment: .leading, spacing: 3) {
                    Text(app.settings.globalOverrideEnabled ? app.selectedGlobalModel.displayName : ModelCatalog.defaultModel.displayName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text(app.settings.globalOverrideEnabled ? "Global override active" : "Catalog default · no override")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer(minLength: 0)
                if app.selectedGlobalModel.isUnmetered, app.settings.globalOverrideEnabled {
                    Badge("Unmetered", tint: Theme.positive)
                }
            }

            HStack {
                Text("Force model for all clients")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textSecondary)
                Spacer(minLength: 12)
                Toggle("", isOn: Binding(
                    get: { app.settings.globalOverrideEnabled },
                    set: { app.setGlobalOverrideEnabled($0) }
                ))
                .labelsHidden()
                .toggleStyle(MatteSwitchStyle())
            }

            HStack {
                Text("Payload trim budget")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textTertiary)
                Spacer()
                Text("\(app.settings.payloadBudgetKB) KB")
                    .monoText(10, weight: .medium)
                    .foregroundStyle(Theme.textSecondary)
            }

            PayloadGauge(
                currentBytes: app.traffic.first?.payloadBytes ?? 0,
                budgetBytes: app.settings.payloadBudgetBytes,
                limitBytes: AppInfo.hardPayloadLimit
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .matteCard(padding: 18)
    }

    private var healthColor: Color {
        switch app.health.state {
        case .healthy: Theme.positive
        case .degraded, .checking: Theme.warning
        case .unauthorized, .unreachable: Theme.danger
        case .unknown: Theme.textTertiary
        }
    }

    // MARK: - CLIs

    private var connectedCLIs: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading("Coding agents", subtitle: "Detected integrations on this Mac.") {
                Button("Manage CLIs") { selection = .clis }
                    .buttonStyle(SecondaryActionButtonStyle())
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
                ForEach(app.cliStatuses) { status in
                    Button { selection = .clis } label: {
                        VStack(alignment: .leading, spacing: 9) {
                            HStack(spacing: 7) {
                                Image(systemName: status.tool.symbol)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(UIFormat.color(hex: status.tool.accent))
                                Text(status.tool.displayName)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(Theme.textPrimary)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                                Circle()
                                    .fill(status.installed ? Theme.positive : Theme.textTertiary)
                                    .frame(width: 5, height: 5)
                            }
                            Text(status.installed ? (status.version ?? "Installed") : "Not installed")
                                .monoText(9.5)
                                .foregroundStyle(Theme.textTertiary)
                                .lineLimit(1)
                            HStack(spacing: 5) {
                                Text(status.configState.label)
                                    .monoText(9, weight: .medium)
                                    .foregroundStyle(status.configState == .configured ? Theme.positive : Theme.textTertiary)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 8, weight: .semibold))
                                    .foregroundStyle(Theme.textTertiary)
                            }
                        }
                        .padding(13)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.elevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Theme.border, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Traffic

    private var recentTraffic: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading("Recent traffic", subtitle: "Requests routed through the bridge.") {
                Button("Open inspector") { selection = .inspector }
                    .buttonStyle(SecondaryActionButtonStyle())
            }

            VStack(spacing: 0) {
                if app.traffic.isEmpty {
                    EmptyState(
                        icon: "waveform.path.ecg",
                        title: "No requests yet",
                        message: "Point a CLI at the bridge, then send a prompt. Every routed request appears here."
                    )
                    .frame(height: 150)
                } else {
                    ForEach(Array(app.traffic.prefix(6).enumerated()), id: \.element.id) { index, record in
                        TrafficRowView(record: record, showsChevron: false)
                        if index < min(5, app.traffic.count - 1) {
                            DividerLine().padding(.leading, 12)
                        }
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
}
