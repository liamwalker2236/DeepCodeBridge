import SwiftUI

public struct InspectorView: View {
    @Environment(AppState.self) private var app
    @State private var selected: TrafficRecord?
    @State private var search = ""
    @State private var sourceFilter: CLISource?

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader("Live Inspector", subtitle: "Every request, route, payload, and translated response.") {
                    HStack(spacing: 9) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(app.serverState.isRunning ? Theme.positive : Theme.textTertiary)
                                .frame(width: 5, height: 5)
                            Text(app.serverState.isRunning ? "Listening" : "Offline")
                                .monoText(9.5, weight: .medium)
                                .foregroundStyle(Theme.textSecondary)
                        }
                        Button("Clear") { app.clearTraffic() }
                            .buttonStyle(SecondaryActionButtonStyle())
                            .disabled(app.traffic.isEmpty)
                    }
                }

                payloadStrip
                filterBar
                trafficTable
            }
            .padding(Theme.pagePadding)
        }
        .background(Theme.background)
        .sheet(item: $selected) { record in
            TrafficDetailView(record: record)
        }
    }

    private var payloadStrip: some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Last payload")
                    .monoText(8.5, weight: .medium)
                    .textCase(.uppercase)
                    .tracking(0.5)
                    .foregroundStyle(Theme.textTertiary)
                Text(app.traffic.first?.payloadDescription ?? "—")
                    .monoText(16, weight: .semibold)
                    .foregroundStyle(Theme.textPrimary)
            }
            .frame(width: 100, alignment: .leading)

            PayloadGauge(
                currentBytes: app.traffic.first?.payloadBytes ?? 0,
                budgetBytes: app.settings.payloadBudgetBytes,
                limitBytes: AppInfo.hardPayloadLimit
            )

            Divider()
                .frame(height: 34)
                .overlay(Theme.borderSoft)

            VStack(alignment: .leading, spacing: 4) {
                Text("Trim threshold")
                    .monoText(8.5, weight: .medium)
                    .textCase(.uppercase)
                    .tracking(0.5)
                    .foregroundStyle(Theme.textTertiary)
                Text("\(app.settings.payloadBudgetKB) KB")
                    .monoText(10.5, weight: .medium)
                    .foregroundStyle(Theme.textSecondary)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Hard limit")
                    .monoText(8.5, weight: .medium)
                    .textCase(.uppercase)
                    .tracking(0.5)
                    .foregroundStyle(Theme.textTertiary)
                Text("196 KB")
                    .monoText(10.5, weight: .medium)
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .matteCard(padding: 14)
    }

    private var filterBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textTertiary)
                TextField("Filter by model, path, or source", text: $search)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))
                if !search.isEmpty {
                    Button {
                        search = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(Theme.textTertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: 320)
            .background(Theme.inset, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Theme.border, lineWidth: 1)
            )

            MatteSelect(
                selection: $sourceFilter,
                options: [(value: Optional<CLISource>.none, label: "All sources")]
                    + CLISource.allCases.map { (value: Optional($0), label: $0.displayName) },
                width: 170
            )

            Spacer()

            Text("\(filtered.count) of \(app.traffic.count) requests")
                .monoText(9.5)
                .foregroundStyle(Theme.textTertiary)
        }
    }

    private var filtered: [TrafficRecord] {
        app.traffic.filter { record in
            if let sourceFilter, record.source != sourceFilter { return false }
            let query = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !query.isEmpty else { return true }
            return record.requestedModel.lowercased().contains(query)
                || record.routedModel.lowercased().contains(query)
                || record.path.lowercased().contains(query)
                || record.source.displayName.lowercased().contains(query)
                || (record.statusCode.map(String.init) ?? "").contains(query)
        }
    }

    private var trafficTable: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("Source").frame(width: 76, alignment: .leading)
                Text("Route")
                Spacer(minLength: 8)
                Text("Payload").frame(width: 62, alignment: .trailing)
                Text("Latency").frame(width: 58, alignment: .trailing)
                Text("Status").frame(width: 62, alignment: .trailing)
                Color.clear.frame(width: 8)
            }
            .monoText(8.5, weight: .medium)
            .textCase(.uppercase)
            .tracking(0.5)
            .foregroundStyle(Theme.textTertiary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            DividerLine()

            if filtered.isEmpty {
                EmptyState(
                    icon: app.traffic.isEmpty ? "waveform.path.ecg" : "line.3.horizontal.decrease.circle",
                    title: app.traffic.isEmpty ? "Waiting for traffic" : "No matching requests",
                    message: app.traffic.isEmpty
                        ? "Send a prompt through any configured CLI. Requests are captured live with payload and response JSON."
                        : "Adjust the search or source filter to see more requests."
                )
                .frame(height: 240)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(Array(filtered.enumerated()), id: \.element.id) { index, record in
                        Button {
                            selected = record
                        } label: {
                            TrafficRowView(record: record)
                        }
                        .buttonStyle(.plain)
                        if index < filtered.count - 1 {
                            DividerLine().padding(.leading, 12)
                        }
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
