import SwiftUI

public struct SkillsView: View {
    @State private var manager = SkillsManager()
    @State private var showingCreator = false
    @State private var preview: SkillDefinition?
    @State private var pendingRemoval: InstalledSkill?

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader("Skills", subtitle: "Reusable engineering workflows, installed once and shared by Claude Code and OpenCode.") {
                    HStack(spacing: 9) {
                        Button {
                            showingCreator = true
                        } label: {
                            Label("New skill", systemImage: "plus")
                        }
                        .buttonStyle(SecondaryActionButtonStyle())

                        Button {
                            manager.installCurated()
                        } label: {
                            Label("Install curated", systemImage: "square.and.arrow.down")
                        }
                        .buttonStyle(PrimaryActionButtonStyle())
                    }
                }

                statusBanner

                VStack(alignment: .leading, spacing: 12) {
                    SectionHeading(
                        "Curated workflows",
                        subtitle: "Four opinionated workflows that preserve repository context instead of replacing it."
                    ) {
                        Text("\(manager.curated.count) skills")
                            .monoText(9.5)
                            .foregroundStyle(Theme.textTertiary)
                    }

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 12)], spacing: 12) {
                        ForEach(manager.curated) { skill in
                            curatedCard(skill)
                        }
                    }
                }

                customSection

                installTargetsCard
            }
            .padding(Theme.pagePadding)
        }
        .background(Theme.background)
        .sheet(isPresented: $showingCreator) {
            SkillCreatorSheet(manager: manager)
        }
        .sheet(item: $preview) { skill in
            SkillPreviewSheet(skill: skill)
        }
        .alert("Remove skill?", isPresented: Binding(
            get: { pendingRemoval != nil },
            set: { if !$0 { pendingRemoval = nil } }
        )) {
            Button("Cancel", role: .cancel) { pendingRemoval = nil }
            Button("Remove", role: .destructive) {
                if let skill = pendingRemoval { manager.remove(slug: skill.slug) }
                pendingRemoval = nil
            }
        } message: {
            Text("This deletes the SKILL.md folder from both install targets. It does not touch project files.")
        }
    }

    @ViewBuilder
    private var statusBanner: some View {
        if let error = manager.lastError {
            banner(icon: "exclamationmark.triangle.fill", tint: Theme.danger, text: error)
        } else if let message = manager.lastMessage {
            banner(icon: "checkmark.circle.fill", tint: Theme.positive, text: message)
        }
    }

    private func banner(icon: String, tint: Color, text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 11))
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.textSecondary)
            Spacer()
            Button {
                manager.clearMessages()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
            }
            .buttonStyle(IconButtonStyle())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(tint.opacity(0.28), lineWidth: 1)
        )
    }

    private func curatedCard(_ skill: SkillDefinition) -> some View {
        let claude = manager.isInstalled(skill, in: .claude)
        let opencode = manager.isInstalled(skill, in: .opencode)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Theme.inset)
                    Image(systemName: skillIcon(skill.slug))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                }
                .frame(width: 30, height: 30)

                VStack(alignment: .leading, spacing: 2) {
                    Text(skill.name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text(skill.slug)
                        .monoText(8.5)
                        .foregroundStyle(Theme.textTertiary)
                }
                Spacer(minLength: 4)
                Badge("Curated", tint: Theme.info)
            }

            Text(skill.summary)
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .lineLimit(3)

            HStack(spacing: 6) {
                targetBadge("Claude Code", installed: claude)
                targetBadge("OpenCode", installed: opencode)
            }

            HStack(spacing: 7) {
                Button("Preview") { preview = skill }
                    .buttonStyle(SecondaryActionButtonStyle(compact: true))
                Spacer()
                if claude, opencode {
                    Text("Installed")
                        .monoText(9)
                        .foregroundStyle(Theme.positive)
                } else {
                    Button("Install") {
                        for target in SkillTarget.allCases where !manager.isInstalled(skill, in: target) {
                            manager.install(skill, to: target)
                        }
                    }
                    .buttonStyle(PrimaryActionButtonStyle(compact: true))
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.elevated, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .strokeBorder(claude && opencode ? Theme.positive.opacity(0.28) : Theme.border, lineWidth: 1)
        )
    }

    private func targetBadge(_ title: String, installed: Bool) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(installed ? Theme.positive : Theme.textTertiary.opacity(0.5))
                .frame(width: 5, height: 5)
            Text(title)
                .monoText(8.5)
                .foregroundStyle(installed ? Theme.textSecondary : Theme.textTertiary)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2.5)
        .background(Theme.inset, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }

    private var customSection: some View {
        let custom = manager.installed.filter { !$0.isCurated }
        return VStack(alignment: .leading, spacing: 12) {
            SectionHeading(
                "Your skills",
                subtitle: "Custom SKILL.md workflows created here or already present in either skill directory."
            ) {
                Text("\(custom.count) custom")
                    .monoText(9.5)
                    .foregroundStyle(Theme.textTertiary)
            }

            if custom.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textTertiary)
                    Text("No custom skills yet. Create one to capture a team workflow with explicit steps and guardrails.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.textTertiary)
                    Spacer()
                }
                .padding(12)
                .background(Theme.elevated, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Theme.border, lineWidth: 1)
                )
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(custom.enumerated()), id: \.element.id) { index, skill in
                        HStack(spacing: 10) {
                            Image(systemName: "doc.text")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.textSecondary)
                                .frame(width: 16)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(skill.name)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(Theme.textPrimary)
                                Text(skill.summary)
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(Theme.textTertiary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            HStack(spacing: 4) {
                                ForEach(Array(skill.targets).sorted(by: { $0.rawValue < $1.rawValue })) { target in
                                    Badge(target.title, tint: Theme.textSecondary)
                                }
                            }
                            Button("Remove") { pendingRemoval = skill }
                                .buttonStyle(SecondaryActionButtonStyle(compact: true))
                        }
                        .padding(.horizontal, 13)
                        .padding(.vertical, 9)
                        if index < custom.count - 1 { DividerLine().padding(.leading, 39) }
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

    private var installTargetsCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            SectionHeading("Install locations")
            ForEach(SkillTarget.allCases) { target in
                HStack(alignment: .top, spacing: 8) {
                    Badge(target.title, tint: target == .claude ? Theme.info : Theme.positive)
                        .frame(width: 82, alignment: .leading)
                    Text(target.displayPath)
                        .monoText(9)
                        .foregroundStyle(Theme.textTertiary)
                        .textSelection(.enabled)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                }
            }
            Text("Skills are plain SKILL.md folders. Existing project files and unrelated skills are never rewritten.")
                .font(.system(size: 9.5))
                .foregroundStyle(Theme.textTertiary)
                .padding(.top, 2)
        }
        .padding(14)
        .background(Theme.elevated, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .strokeBorder(Theme.border, lineWidth: 1)
        )
    }

    private func skillIcon(_ slug: String) -> String {
        switch slug {
        case "safe-refactor": "arrow.triangle.2.circlepath"
        case "ship-feature": "shippingbox"
        case "debug-production": "ladybug"
        case "code-review": "checklist"
        default: "doc.text"
        }
    }
}

private struct SkillPreviewSheet: View {
    let skill: SkillDefinition
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(skill.name)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text(skill.slug + "/SKILL.md")
                        .monoText(9)
                        .foregroundStyle(Theme.textTertiary)
                }
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(IconButtonStyle())
            }
            DividerLine()
            ScrollView {
                Text(skill.markdown)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Theme.textSecondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(20)
        .frame(width: 620, height: 520)
        .background(Theme.background)
        .preferredColorScheme(.dark)
    }
}

private struct SkillCreatorSheet: View {
    let manager: SkillsManager
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var summary = ""
    @State private var triggers = ""
    @State private var instructions = ""
    @State private var targets: Set<SkillTarget> = [.claude, .opencode]
    @State private var overwrite = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Create custom skill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("A SKILL.md workflow the agent can invoke by name.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.textTertiary)
                }
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(IconButtonStyle())
            }

            DividerLine()

            formField("Name", placeholder: "Release verification", text: $name)
            formField("Summary", placeholder: "Verify a release candidate before publishing.", text: $summary)
            formField("When to use", placeholder: "Use when preparing a tagged release...", text: $triggers)

            VStack(alignment: .leading, spacing: 5) {
                Text("Workflow")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                TextEditor(text: $instructions)
                    .font(.system(size: 10.5, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .frame(height: 150)
                    .background(Theme.inset, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Theme.border, lineWidth: 1)
                    )
                Text("Numbered steps work best. The installer adds shared guardrails automatically.")
                    .font(.system(size: 9))
                    .foregroundStyle(Theme.textTertiary)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Install targets")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                HStack(spacing: 8) {
                    ForEach(SkillTarget.allCases) { target in
                        Button {
                            if targets.contains(target) { targets.remove(target) }
                            else { targets.insert(target) }
                        } label: {
                            Label(target.title, systemImage: targets.contains(target) ? "checkmark.circle.fill" : "circle")
                        }
                        .buttonStyle(targets.contains(target)
                                     ? AnyButtonStyle(InvertedActionButtonStyle(compact: true))
                                     : AnyButtonStyle(SecondaryActionButtonStyle(compact: true)))
                    }
                    Spacer()
                    Toggle("Overwrite", isOn: $overwrite)
                        .toggleStyle(MatteSwitchStyle())
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.textTertiary)
                }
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
                Button("Create skill") { save() }
                    .buttonStyle(PrimaryActionButtonStyle())
                    .disabled(name.isEmpty || summary.isEmpty || instructions.isEmpty || targets.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 560)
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
        do {
            try manager.createCustom(
                name: name,
                summary: summary,
                instructions: instructions,
                triggers: triggers,
                targets: targets,
                overwrite: overwrite
            )
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
