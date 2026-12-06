import AppKit
import SwiftUI

struct MCPDiscoverySection: View {
    @Environment(AppState.self) private var app
    @State private var store = MCPRegistryStore()
    @State private var installing: MCPRegistryEntry?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading(
                "Discovery Store",
                subtitle: "Live Official MCP Registry. Trust scoring uses publisher identity, GitHub stars, license, and maintenance recency."
            ) {
                HStack(spacing: 8) {
                    if store.isSearching {
                        ProgressView().controlSize(.small)
                    }
                    Button {
                        Task { await store.refresh() }
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(SecondaryActionButtonStyle(compact: true))
                    .disabled(store.isSearching)
                }
            }

            searchBar
            categoryChips

            if let error = store.error {
                inlineError(error)
            }

            if !store.hasLoaded {
                loadingGrid
            } else if store.filtered.isEmpty {
                emptyState
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 330), spacing: 12)], spacing: 12) {
                    ForEach(store.filtered) { entry in
                        registryCard(entry)
                    }
                }

                if store.hasMore {
                    HStack {
                        Spacer()
                        Button {
                            Task { await store.loadMore() }
                        } label: {
                            if store.isLoadingMore {
                                ProgressView().controlSize(.small)
                            } else {
                                Label("Load more servers", systemImage: "chevron.down")
                            }
                        }
                        .buttonStyle(SecondaryActionButtonStyle())
                        .disabled(store.isLoadingMore)
                        Spacer()
                    }
                    .padding(.top, 2)
                }
            }
        }
        .padding(14)
        .background(Theme.elevated.opacity(0.55), in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .strokeBorder(Theme.border, lineWidth: 1)
        )
        .task(id: store.query) {
            if store.hasLoaded {
                try? await Task.sleep(for: .milliseconds(450))
            }
            guard !Task.isCancelled else { return }
            await store.refresh()
        }
        .sheet(item: $installing) { entry in
            RegistryInstallSheet(entry: entry)
                .environment(app)
        }
    }

    private var searchBar: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.textTertiary)
            TextField(
                "Search filesystem, GitHub, browser, Unity…",
                text: Binding(get: { store.query }, set: { store.query = $0 })
            )
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .foregroundStyle(Theme.textPrimary)
            if !store.query.isEmpty {
                Button {
                    store.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.textTertiary)
                }
                .buttonStyle(.plain)
            }
            if store.isSearching {
                ProgressView().controlSize(.mini)
            } else if store.hasLoaded {
                Text("\(store.total) indexed")
                    .monoText(9)
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .padding(.horizontal, 11)
        .frame(height: 34)
        .background(Theme.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Theme.border, lineWidth: 1)
        )
    }

    private var categoryChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(store.categories, id: \.self) { category in
                    let selected = store.category == category
                    Button {
                        store.setCategory(category)
                    } label: {
                        Text(category)
                            .font(.system(size: 10, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Theme.background : Theme.textSecondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(
                                selected ? Theme.textPrimary : Theme.inset,
                                in: Capsule(style: .continuous)
                            )
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(selected ? Color.clear : Theme.border, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var loadingGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 330), spacing: 12)], spacing: 12) {
            ForEach(0..<6, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 10) {
                    RoundedRectangle(cornerRadius: 5).fill(Theme.inset).frame(width: 130, height: 13)
                    RoundedRectangle(cornerRadius: 4).fill(Theme.inset).frame(height: 9)
                    RoundedRectangle(cornerRadius: 4).fill(Theme.inset).frame(width: 210, height: 9)
                    RoundedRectangle(cornerRadius: 6).fill(Theme.inset).frame(height: 28)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.elevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Theme.border, lineWidth: 1)
                )
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 7) {
            Image(systemName: "shippingbox")
                .font(.system(size: 18, weight: .light))
                .foregroundStyle(Theme.textTertiary)
            Text(store.query.isEmpty ? "No servers published yet" : "No registry match for “\(store.query)”")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
            Text("Try a broader capability, publisher, or transport keyword.")
                .font(.system(size: 10))
                .foregroundStyle(Theme.textTertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 34)
        .background(Theme.elevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Theme.border, lineWidth: 1)
        )
    }

    private func inlineError(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10))
                .foregroundStyle(Theme.warning)
            Text(message)
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Retry") { Task { await store.refresh() } }
                .buttonStyle(SecondaryActionButtonStyle(compact: true))
        }
        .padding(10)
        .background(Theme.warning.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Theme.warning.opacity(0.3), lineWidth: 1)
        )
    }

    private func registryCard(_ entry: MCPRegistryEntry) -> some View {
        let tint = trustTint(entry.trust)
        let definition = entry.definition
        let installed = definition.map { definition in
            app.mcp.customServers.contains(where: { $0.id == definition.id })
        } ?? false
        let probe = definition.flatMap { app.mcpInspector.result(for: $0.id) }
        let probing = definition.map { app.mcpInspector.isRunning($0.id) } ?? false
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Theme.inset)
                    Image(systemName: entry.categories.first == "Game Dev" ? "gamecontroller" : "shippingbox")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                }
                .frame(width: 32, height: 32)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(entry.displayName)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                        Badge(entry.trust.rawValue, tint: tint)
                    }
                    Text(entry.publisher)
                        .monoText(8.5)
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if let github = entry.github, github.stars > 0 {
                    HStack(spacing: 3) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 7.5))
                        Text(formatStars(github.stars))
                            .monoText(8.5)
                    }
                    .foregroundStyle(Theme.warning)
                }
            }

            Text(entry.summary)
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            if !entry.capabilities.isEmpty {
                HStack(spacing: 5) {
                    ForEach(entry.capabilities.prefix(3), id: \.self) { capability in
                        Text(capability)
                            .monoText(8)
                            .foregroundStyle(Theme.textSecondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(Theme.inset, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                }
            }

            Text(entry.commandPreview)
                .monoText(8.5)
                .foregroundStyle(Theme.textTertiary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)

            if let probe {
                HStack(spacing: 5) {
                    Image(systemName: probe.isSuccess ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 8.5))
                    Text(probe.isSuccess
                         ? "\(probe.toolCount) tools · \(probe.estimatedTokens.formatted()) token overhead · \(probe.durationMilliseconds) ms"
                         : (probe.error ?? "Verification failed"))
                        .monoText(8.5)
                        .lineLimit(2)
                }
                .foregroundStyle(probe.isSuccess ? Theme.positive : Theme.danger)
            }

            HStack(spacing: 7) {
                Text(entry.version)
                    .monoText(8.5)
                    .foregroundStyle(Theme.textTertiary)
                if let license = entry.github?.license, !license.isEmpty {
                    Text("·").foregroundStyle(Theme.textTertiary)
                    Text(license)
                        .monoText(8.5)
                        .foregroundStyle(Theme.textTertiary)
                }
                if let updated = entry.updatedAt {
                    Text("·").foregroundStyle(Theme.textTertiary)
                    Text(relative(updated))
                        .monoText(8.5)
                        .foregroundStyle(Theme.textTertiary)
                }
                Spacer(minLength: 4)
                if let definition {
                    Button {
                        Task { await app.verifyMCP(definition) }
                    } label: {
                        if probing {
                            ProgressView().controlSize(.mini)
                        } else {
                            Text("Test")
                        }
                    }
                    .buttonStyle(SecondaryActionButtonStyle(compact: true))
                    .disabled(probing)
                }
                if installed {
                    Badge("Installed", tint: Theme.positive)
                } else {
                    Button("Install") { installing = entry }
                        .buttonStyle(PrimaryActionButtonStyle(compact: true))
                        .disabled(!entry.canInstall)
                }
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.elevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(entry.trust == .reviewRequired ? Theme.warning.opacity(0.35) : Theme.border, lineWidth: 1)
        )
    }

    private func trustTint(_ trust: MCPTrustBadge) -> Color {
        switch trust {
        case .official: Theme.info
        case .highTrust: Theme.positive
        case .community: Theme.textSecondary
        case .reviewRequired: Theme.warning
        }
    }

    private func formatStars(_ value: Int) -> String {
        if value >= 1_000 { return String(format: "%.1fk", Double(value) / 1_000) }
        return "\(value)"
    }

    private func relative(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

// MARK: - Install sheet

struct RegistryInstallSheet: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss

    let entry: MCPRegistryEntry
    @State private var values: [String: String] = [:]
    @State private var confirmedReview = false
    @State private var isInstalling = false
    @State private var error: String?

    private var definition: MCPServerDefinition? { entry.definition }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            DividerLine()

            if let definition {
                details(definition)
                if !definition.envFields.isEmpty {
                    credentials(definition)
                }
                dryRunNote

                if entry.trust == .reviewRequired {
                    reviewWarning
                }

                if let error {
                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.danger)
                        Text(error)
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.danger.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }

                HStack {
                    if let urlString = definition.docsURL, let url = URL(string: urlString) {
                        Button("Publisher docs") { NSWorkspace.shared.open(url) }
                            .buttonStyle(.plain)
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.info)
                    }
                    Spacer()
                    Button("Cancel") { dismiss() }
                        .buttonStyle(SecondaryActionButtonStyle())
                        .disabled(isInstalling)
                    Button {
                        Task { await install(definition) }
                    } label: {
                        if isInstalling {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("Verifying…")
                            }
                        } else {
                            Label("Install & Sync", systemImage: "square.and.arrow.down")
                        }
                    }
                    .buttonStyle(PrimaryActionButtonStyle())
                    .disabled(!canInstall(definition) || isInstalling)
                }
            } else {
                Text("This registry entry exposes no supported npm, PyPI, OCI, or remote MCP transport.")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.danger)
                HStack {
                    Spacer()
                    Button("Close") { dismiss() }
                        .buttonStyle(PrimaryActionButtonStyle())
                }
            }
        }
        .padding(20)
        .frame(width: 560)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.background)
        .preferredColorScheme(.dark)
        .task {
            guard let definition else { return }
            for field in definition.envFields {
                values[field.key] = app.mcp.secret(serverID: definition.id, key: field.key)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Theme.inset)
                Image(systemName: entry.categories.first == "Game Dev" ? "gamecontroller" : "shippingbox")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.textPrimary)
            }
            .frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(entry.displayName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Badge(entry.trust.rawValue, tint: trustTint)
                }
                Text(entry.registryName)
                    .monoText(9)
                    .foregroundStyle(Theme.textTertiary)
                    .textSelection(.enabled)
            }
            Spacer()
            Button { dismiss() } label: { Image(systemName: "xmark") }
                .buttonStyle(IconButtonStyle())
        }
    }

    private var trustTint: Color {
        switch entry.trust {
        case .official: Theme.info
        case .highTrust: Theme.positive
        case .community: Theme.textSecondary
        case .reviewRequired: Theme.warning
        }
    }

    private func details(_ definition: MCPServerDefinition) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(entry.summary)
                .font(.system(size: 11))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                detailPair("Version", entry.version)
                if let github = entry.github {
                    detailPair("GitHub", "★ \(github.stars)")
                    detailPair("License", github.license ?? "Unknown")
                }
                detailPair("Transport", definition.transport == .http ? "HTTP" : "stdio")
            }
            VStack(alignment: .leading, spacing: 4) {
                FieldLabel("Exact command")
                Text(definition.invocation)
                    .monoText(9)
                    .foregroundStyle(Theme.textSecondary)
                    .textSelection(.enabled)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(9)
                    .background(Theme.inset, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Theme.border, lineWidth: 1)
                    )
            }
        }
    }

    private func detailPair(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .monoText(8)
                .textCase(.uppercase)
                .foregroundStyle(Theme.textTertiary)
            Text(value)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
        }
    }

    private func credentials(_ definition: MCPServerDefinition) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            FieldLabel("Required credentials")
            ForEach(definition.envFields) { field in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(field.label)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Theme.textPrimary)
                        if field.required {
                            Text("Required")
                                .monoText(8)
                                .foregroundStyle(Theme.warning)
                        } else {
                            Text("Optional")
                                .monoText(8)
                                .foregroundStyle(Theme.textTertiary)
                        }
                        Spacer()
                        if app.mcp.hasSecret(serverID: definition.id, key: field.key) {
                            Label("Saved in Keychain", systemImage: "checkmark")
                                .font(.system(size: 8.5))
                                .foregroundStyle(Theme.positive)
                        }
                    }
                    SecureField(field.placeholder, text: Binding(
                        get: { values[field.key] ?? "" },
                        set: { values[field.key] = $0 }
                    ))
                    .textFieldStyle(.plain)
                    .font(.system(size: 11, design: .monospaced))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .background(Theme.inset, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Theme.border, lineWidth: 1)
                    )
                }
            }
        }
    }

    private var dryRunNote: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "checkmark.shield")
                .font(.system(size: 10))
                .foregroundStyle(Theme.positive)
            Text("Installation launches the server, completes the MCP handshake, and calls tools/list. Claude Code, OpenCode, and Codex configs are written only after that dry run succeeds.")
                .font(.system(size: 9.5))
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var reviewWarning: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.warning)
                Text("Review Required: this publisher is not verified and the repository has weak maintenance or licensing signals. Inspect the exact command before enabling it.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Toggle("I reviewed the publisher and command", isOn: $confirmedReview)
                .toggleStyle(MatteSwitchStyle())
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.textPrimary)
        }
        .padding(9)
        .background(Theme.warning.opacity(0.07), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Theme.warning.opacity(0.3), lineWidth: 1)
        )
    }

    private func canInstall(_ definition: MCPServerDefinition) -> Bool {
        if entry.trust == .reviewRequired, !confirmedReview { return false }
        return definition.envFields.allSatisfy { field in
            !field.required || !(values[field.key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private func install(_ definition: MCPServerDefinition) async {
        isInstalling = true
        error = nil
        let failure = await app.installRegistryServer(entry, environment: values)
        isInstalling = false
        if let failure {
            error = failure
        } else {
            dismiss()
        }
    }
}
