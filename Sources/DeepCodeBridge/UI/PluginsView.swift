import AppKit
import SwiftUI

public struct PluginsView: View {
    @Environment(AppState.self) private var app
    @State private var secretServer: MCPServerDefinition?
    @State private var showingCustomForm = false
    @State private var expandedDomains: Set<String> = []

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader("Plugins & MCP", subtitle: "Install MCP servers once and write them into every agent.") {
                    HStack(spacing: 9) {
                        Button {
                            showingCustomForm = true
                        } label: {
                            Label("Custom server", systemImage: "plus")
                        }
                        .buttonStyle(SecondaryActionButtonStyle())

                        Button {
                            Task { await app.syncMCP() }
                        } label: {
                            if app.isSyncingMCP {
                                ProgressView().controlSize(.small)
                            } else {
                                Label("Sync all", systemImage: "arrow.triangle.2.circlepath")
                            }
                        }
                        .buttonStyle(PrimaryActionButtonStyle())
                        .disabled(app.isSyncingMCP)
                    }
                }

                clientSyncStrip

                MCPDiscoverySection()

                VStack(alignment: .leading, spacing: 12) {
                    SectionHeading("MCP catalog", subtitle: "Curated servers, ready for Claude Code, OpenCode, and Codex CLI.") {
                        Text("\(app.mcp.enabledIDs.count) enabled")
                            .monoText(9.5)
                            .foregroundStyle(Theme.textTertiary)
                    }

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 12)], spacing: 12) {
                        ForEach(MCPCatalog.servers) { server in
                            serverCard(server)
                        }
                    }
                }

                if !app.mcp.customServers.isEmpty {
                    customServers
                }

                toolCatalog

                securityNote
            }
            .padding(Theme.pagePadding)
        }
        .background(Theme.background)
        .sheet(item: $secretServer) { server in
            MCPSecretSheet(server: server)
                .environment(app)
        }
        .sheet(isPresented: $showingCustomForm) {
            CustomMCPSheet()
                .environment(app)
        }
    }

    // MARK: - Sync strip

    private var clientSyncStrip: some View {
        HStack(spacing: 12) {
            ForEach(MCPClient.allCases) { client in
                let result = app.mcpSyncResults.first(where: { $0.client == client })
                HStack(spacing: 9) {
                    Image(systemName: client == .claude ? "c.circle" : client == .openCode ? "chevron.left.forwardslash.chevron.right" : "terminal")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 17)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(client.label)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Theme.textPrimary)
                        Text(client.configPath)
                            .monoText(8.5)
                            .foregroundStyle(Theme.textTertiary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if app.isSyncingMCP {
                        ProgressView().controlSize(.mini)
                    } else if let result {
                        Image(systemName: result.success ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(result.success ? Theme.positive : Theme.danger)
                            .help(result.message)
                    } else {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(Theme.textTertiary)
                                .frame(width: 4, height: 4)
                            Text("Not synced")
                                .monoText(8)
                                .foregroundStyle(Theme.textTertiary)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.elevated, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Theme.border, lineWidth: 1)
                )
            }
        }
    }

    // MARK: - Cards

    private func verificationLine(_ probe: MCPProbeResult) -> some View {
        Group {
            if let error = probe.error {
                HStack(alignment: .top, spacing: 5) {
                    Image(systemName: "xmark.octagon.fill")
                        .font(.system(size: 8.5))
                        .foregroundStyle(Theme.danger)
                    Text(error)
                        .font(.system(size: 9))
                        .foregroundStyle(Theme.danger)
                        .lineLimit(2)
                }
                .help(error)
            } else {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 8.5))
                        .foregroundStyle(Theme.positive)
                    Text("\(probe.toolCount) tools · ~\(probe.estimatedTokens.formatted()) tokens · \(probe.durationMilliseconds) ms")
                        .monoText(8.5)
                        .foregroundStyle(Theme.textSecondary)
                    Spacer(minLength: 2)
                    Badge("Verified", tint: Theme.positive)
                }
            }
        }
    }

    private func serverCard(_ server: MCPServerDefinition) -> some View {
        let enabled = app.mcp.isEnabled(server.id)
        let missing = requiredSecretsMissing(server)
        let hasSecrets = !server.envFields.isEmpty
        let probe = app.mcpInspector.result(for: server.id)
        let testing = app.mcpInspector.isRunning(server.id)

        return VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Theme.inset)
                    Image(systemName: server.symbol)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(enabled ? Theme.positive : Theme.textSecondary)
                }
                .frame(width: 32, height: 32)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(server.name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                        Badge(server.category, tint: Theme.textTertiary)
                    }
                    Text(server.summary)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }

            Text(server.invocation)
                .monoText(8.5)
                .foregroundStyle(Theme.textTertiary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)

            if let note = server.note {
                Text(note)
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(2)
            }

            if testing {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Launching, initializing, reading tools/list…")
                        .monoText(8.5)
                        .foregroundStyle(Theme.textTertiary)
                }
            } else if let probe {
                verificationLine(probe)
            }

            DividerLine()

            HStack(spacing: 7) {
                if enabled {
                    Badge("Enabled", tint: Theme.positive)
                } else if missing {
                    Badge("Needs key", tint: Theme.warning)
                } else {
                    Badge("Available", tint: Theme.textTertiary)
                }
                Spacer(minLength: 6)

                if hasSecrets {
                    Button {
                        secretServer = server
                    } label: {
                        Image(systemName: "key")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .buttonStyle(IconButtonStyle())
                    .help("Configure credentials")
                }

                if let docs = server.docsURL, let url = URL(string: docs) {
                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .buttonStyle(IconButtonStyle())
                    .help("Open documentation")
                }

                Button {
                    Task { await app.verifyMCP(server) }
                } label: {
                    Text("Test & Verify")
                }
                .buttonStyle(SecondaryActionButtonStyle(compact: true))
                .disabled(testing)

                Button {
                    toggle(server)
                } label: {
                    Text(enabled ? "Remove" : "Install")
                }
                .buttonStyle(
                    enabled
                        ? AnyButtonStyle(SecondaryActionButtonStyle(compact: true))
                        : AnyButtonStyle(PrimaryActionButtonStyle(compact: true))
                )
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.elevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(enabled ? Theme.positive.opacity(0.3) : Theme.border, lineWidth: 1)
        )
    }

    private var customServers: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading("Custom servers", subtitle: "Anything that speaks MCP over stdio or HTTP.") {
                Button("Add") { showingCustomForm = true }
                    .buttonStyle(SecondaryActionButtonStyle())
            }

            VStack(spacing: 0) {
                ForEach(Array(app.mcp.customServers.enumerated()), id: \.element.id) { index, server in
                    HStack(spacing: 11) {
                        Image(systemName: server.symbol)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                            .frame(width: 18)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(server.name)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Theme.textPrimary)
                            Text(server.invocation)
                                .monoText(8.5)
                                .foregroundStyle(Theme.textTertiary)
                                .lineLimit(1)
                        }
                        Spacer()
                        if let probe = app.mcpInspector.result(for: server.id) {
                            if let error = probe.error {
                                Image(systemName: "xmark.octagon.fill")
                                    .font(.system(size: 9))
                                    .foregroundStyle(Theme.danger)
                                    .help(error)
                            } else {
                                Text("\(probe.toolCount) tools")
                                    .monoText(8.5)
                                    .foregroundStyle(Theme.positive)
                                    .help("~\(probe.estimatedTokens.formatted()) tokens of tool schema")
                            }
                        }
                        Badge(app.mcp.isEnabled(server.id) ? "Enabled" : "Disabled",
                              tint: app.mcp.isEnabled(server.id) ? Theme.positive : Theme.textTertiary)
                        Button {
                            Task { await app.verifyMCP(server) }
                        } label: {
                            if app.mcpInspector.isRunning(server.id) {
                                ProgressView().controlSize(.mini)
                            } else {
                                Text("Test")
                            }
                        }
                        .buttonStyle(SecondaryActionButtonStyle(compact: true))
                        .disabled(app.mcpInspector.isRunning(server.id))
                        Button {
                            app.removeCustomMCP(id: server.id)
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 10))
                        }
                        .buttonStyle(IconButtonStyle())
                        .help("Remove custom server")
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    if index < app.mcp.customServers.count - 1 {
                        DividerLine().padding(.leading, 42)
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

    // MARK: - Smart Tool Catalog

    private struct VerifiedTool: Identifiable {
        let server: MCPServerDefinition
        let tool: MCPToolInfo
        var id: String { server.id + "/" + tool.name }
    }

    private var activeProbes: [(server: MCPServerDefinition, result: MCPProbeResult)] {
        app.mcp.allServers
            .filter { app.mcp.isEnabled($0.id) }
            .compactMap { server in
                guard let result = app.mcpInspector.result(for: server.id), result.isSuccess else { return nil }
                return (server, result)
            }
    }

    private var verifiedTools: [VerifiedTool] {
        activeProbes.flatMap { pair in
            pair.result.tools.map { VerifiedTool(server: pair.server, tool: $0) }
        }
    }

    private var toolCatalog: some View {
        let tools = verifiedTools
        let groups = Dictionary(grouping: tools, by: { $0.tool.domain })
        let tokens = activeProbes.reduce(0) { $0 + $1.result.estimatedTokens }
        let domains = groups.keys.sorted()
        return VStack(alignment: .leading, spacing: 12) {
            SectionHeading(
                "Smart Tool Catalog",
                subtitle: "Live schema weight, grouped by domain. Above 35 tools, descriptions compact while every tool stays callable."
            ) {
                HStack(spacing: 12) {
                    Toggle("Smart catalog", isOn: Binding(
                        get: { app.settings.mcpSmartCatalog },
                        set: { app.settings.mcpSmartCatalog = $0 }
                    ))
                    .toggleStyle(MatteSwitchStyle())
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textSecondary)
                    Text("\(tokens.formatted()) / \(app.settings.mcpToolBudget.formatted()) tok")
                        .monoText(9)
                        .foregroundStyle(tokens > app.settings.mcpToolBudget ? Theme.warning : Theme.textTertiary)
                }
            }

            if tools.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "square.stack.3d.up")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textTertiary)
                    Text("Run Test & Verify on an enabled server to load its real schemas and measure exact token overhead.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.textTertiary)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.elevated, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Theme.border, lineWidth: 1)
                )
            } else {
                VStack(spacing: 8) {
                    ForEach(domains, id: \.self) { domain in
                        let domainTools = groups[domain] ?? []
                        let expanded = expandedDomains.contains(domain)
                        VStack(alignment: .leading, spacing: 7) {
                            Button {
                                if expanded { expandedDomains.remove(domain) }
                                else { expandedDomains.insert(domain) }
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                                        .font(.system(size: 8, weight: .bold))
                                        .foregroundStyle(Theme.textTertiary)
                                        .frame(width: 10)
                                    Text(domain.capitalized)
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(Theme.textPrimary)
                                    Text("\(domainTools.count)")
                                        .monoText(8.5)
                                        .foregroundStyle(Theme.textTertiary)
                                    Spacer()
                                    Text(Set(domainTools.map { $0.server.id }).count == 1
                                         ? (domainTools.first?.server.name ?? "")
                                         : "\(Set(domainTools.map { $0.server.id }).count) servers")
                                        .monoText(8.5)
                                        .foregroundStyle(Theme.textTertiary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if expanded {
                                ForEach(domainTools) { item in
                                    HStack(alignment: .top, spacing: 8) {
                                        Text(item.tool.name)
                                            .monoText(9)
                                            .foregroundStyle(Theme.textSecondary)
                                            .frame(width: 150, alignment: .leading)
                                        Text(item.tool.summary)
                                            .font(.system(size: 9.5))
                                            .foregroundStyle(Theme.textTertiary)
                                            .lineLimit(1)
                                        Spacer(minLength: 4)
                                        Text(item.server.name)
                                            .monoText(8)
                                            .foregroundStyle(Theme.textTertiary)
                                            .lineLimit(1)
                                    }
                                    .padding(.leading, 17)
                                }
                            } else if let first = domainTools.first {
                                HStack(spacing: 5) {
                                    Text(first.tool.name)
                                        .monoText(8.5)
                                        .foregroundStyle(Theme.textTertiary)
                                    if domainTools.count > 1 {
                                        Text("+ \(domainTools.count - 1) more")
                                            .monoText(8.5)
                                            .foregroundStyle(Theme.textTertiary)
                                    }
                                }
                                .padding(.leading, 17)
                            }
                        }
                        .padding(10)
                        .background(Theme.elevated, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Theme.border, lineWidth: 1)
                        )
                    }
                }
            }
        }
    }

    private var securityNote: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "lock.shield")
                .font(.system(size: 11))
                .foregroundStyle(Theme.positive)
            VStack(alignment: .leading, spacing: 3) {
                Text("Secrets stay in the macOS Keychain")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                Text("MCP credentials are never written to UserDefaults or shown in the inspector. DeepCodeBridge injects them only into the generated client configuration files.")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Theme.elevated.opacity(0.6), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func toggle(_ server: MCPServerDefinition) {
        if app.mcp.isEnabled(server.id) {
            app.setMCPEnabled(false, serverID: server.id)
            return
        }
        if requiredSecretsMissing(server) {
            secretServer = server
        } else {
            app.setMCPEnabled(true, serverID: server.id)
        }
    }

    private func requiredSecretsMissing(_ server: MCPServerDefinition) -> Bool {
        server.envFields.contains { field in
            field.required && !app.mcp.hasSecret(serverID: server.id, key: field.key)
        }
    }
}

// MARK: - Secret sheet

struct MCPSecretSheet: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss

    let server: MCPServerDefinition
    @State private var values: [String: String] = [:]
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Theme.inset)
                    Image(systemName: server.symbol)
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.textPrimary)
                }
                .frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(server.name)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Credentials are stored in the macOS Keychain.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.textTertiary)
                }
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(IconButtonStyle())
            }

            DividerLine()

            VStack(alignment: .leading, spacing: 12) {
                ForEach(server.envFields) { field in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(field.label)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Theme.textPrimary)
                            if !field.required {
                                Text("Optional")
                                    .monoText(8.5)
                                    .foregroundStyle(Theme.textTertiary)
                            }
                            Spacer()
                            if app.mcp.hasSecret(serverID: server.id, key: field.key) {
                                Label("Saved", systemImage: "checkmark")
                                    .font(.system(size: 9))
                                    .foregroundStyle(Theme.positive)
                            }
                        }
                        SecureField(field.placeholder, text: Binding(
                            get: { values[field.key] ?? "" },
                            set: { values[field.key] = $0 }
                        ))
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5, design: .monospaced))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(Theme.inset, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(Theme.border, lineWidth: 1)
                        )
                    }
                }
            }

            if let error {
                Text(error)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.danger)
            }

            HStack {
                if let docs = server.docsURL, let url = URL(string: docs) {
                    Button("Where to get this") { NSWorkspace.shared.open(url) }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.info)
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(SecondaryActionButtonStyle())
                Button("Save & install") { save() }
                    .buttonStyle(PrimaryActionButtonStyle())
                    .disabled(!canSave)
            }
        }
        .padding(20)
        .frame(width: 480)
        .background(Theme.background)
        .preferredColorScheme(.dark)
        .task {
            for field in server.envFields {
                values[field.key] = app.mcp.secret(serverID: server.id, key: field.key)
            }
        }
    }

    private var canSave: Bool {
        server.envFields.allSatisfy { field in
            !field.required || !(values[field.key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private func save() {
        for field in server.envFields {
            app.saveMCPSecret(values[field.key] ?? "", serverID: server.id, key: field.key)
        }
        if let missing = server.envFields.first(where: { $0.required && !app.mcp.hasSecret(serverID: server.id, key: $0.key) }) {
            error = "Add \(missing.key) before installing."
            return
        }
        app.setMCPEnabled(true, serverID: server.id)
        dismiss()
    }
}

// MARK: - Custom form

struct CustomMCPSheet: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var command = "npx"
    @State private var args = ""
    @State private var environment = ""
    @State private var transport: MCPTransport = .stdio
    @State private var url = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Add custom MCP server")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Written into Claude Code, OpenCode, and Codex CLI.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.textTertiary)
                }
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(IconButtonStyle())
            }

            DividerLine()

            formField("Name", placeholder: "My MCP server", text: $name)

            VStack(alignment: .leading, spacing: 6) {
                FieldLabel("Transport")
                MatteSegmented(
                    selection: $transport,
                    options: [(MCPTransport.stdio, "Stdio"), (MCPTransport.http, "HTTP")]
                )
            }

            if transport == .stdio {
                formField("Command", placeholder: "npx", text: $command)
                formField("Arguments", placeholder: "-y @scope/server --flag", text: $args)
            } else {
                formField("URL", placeholder: "https://mcp.example.com/mcp", text: $url)
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("Environment")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                TextEditor(text: $environment)
                    .font(.system(size: 10.5, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .frame(height: 64)
                    .background(Theme.inset, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Theme.border, lineWidth: 1)
                    )
                Text("One KEY=value per line. Values are stored in the Keychain.")
                    .font(.system(size: 9))
                    .foregroundStyle(Theme.textTertiary)
            }

            if let error {
                Text(error)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.danger)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(SecondaryActionButtonStyle())
                Button("Add server") { save() }
                    .buttonStyle(PrimaryActionButtonStyle())
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 500)
        .background(Theme.background)
        .preferredColorScheme(.dark)
    }

    private func formField(_ label: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5, design: .monospaced))
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Theme.inset, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Theme.border, lineWidth: 1)
                )
        }
    }

    private func save() {
        let success = app.addCustomMCP(
            name: name,
            command: command,
            argsText: args,
            environmentText: environment,
            transport: transport,
            url: url
        )
        if success {
            dismiss()
        } else {
            error = app.lastError ?? "Could not add the server."
        }
    }
}
