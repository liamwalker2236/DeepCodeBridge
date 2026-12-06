import SwiftUI

public struct TrafficRowView: View {
    public let record: TrafficRecord
    public var showsChevron: Bool = true

    public init(record: TrafficRecord, showsChevron: Bool = true) {
        self.record = record
        self.showsChevron = showsChevron
    }

    public var body: some View {
        HStack(spacing: 12) {
            SourcePill(record.source)
                .frame(width: 76, alignment: .leading)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(record.modelDescription)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    if record.streaming {
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .font(.system(size: 8))
                            .foregroundStyle(Theme.textTertiary)
                    }
                }
                Text("\(record.method) \(record.path)")
                    .monoText(9.5)
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Text(record.payloadDescription)
                .monoText(9.5)
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 62, alignment: .trailing)

            Text(record.latencyDescription)
                .monoText(9.5)
                .foregroundStyle(Theme.textTertiary)
                .frame(width: 58, alignment: .trailing)

            outcome
                .frame(width: 62, alignment: .trailing)

            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }

    private var outcome: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(outcomeColor)
                .frame(width: 5, height: 5)
            Text(outcomeLabel)
                .monoText(9, weight: .medium)
                .foregroundStyle(outcomeColor)
        }
    }

    private var outcomeLabel: String {
        if let status = record.statusCode { return "\(status)" }
        return record.outcome.label
    }

    private var outcomeColor: Color {
        switch record.outcome {
        case .inFlight: Theme.info
        case .success: Theme.positive
        case .upstreamError: Theme.danger
        case .clientError: Theme.warning
        case .cancelled: Theme.textTertiary
        }
    }
}

public struct TrafficDetailView: View {
    public let record: TrafficRecord
    @Environment(\.dismiss) private var dismiss
    @State private var tab: Tab = .request

    public enum Tab: String, CaseIterable, Identifiable {
        case request = "Request"
        case response = "Response"
        case notes = "Route & notes"

        public var id: String { rawValue }
    }

    public init(record: TrafficRecord) {
        self.record = record
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                SourcePill(record.source)
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.modelDescription)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("\(record.method) \(record.path) · \(UIFormat.time(record.timestamp))")
                        .monoText(10)
                        .foregroundStyle(Theme.textTertiary)
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(IconButtonStyle())
            }
            .padding(20)

            DividerLine()

            HStack(spacing: 18) {
                detailMetric("Status", record.statusCode.map(String.init) ?? record.outcome.label)
                detailMetric("Payload", record.payloadDescription)
                detailMetric("Response", UIFormat.bytes(record.responseBytes))
                detailMetric("Latency", record.latencyDescription)
                detailMetric("Streaming", record.streaming ? "Yes" : "No")
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 13)

            DividerLine()

            HStack(spacing: 4) {
                ForEach(Tab.allCases) { item in
                    Button {
                        tab = item
                    } label: {
                        Text(item.rawValue)
                            .font(.system(size: 11, weight: tab == item ? .semibold : .regular))
                            .foregroundStyle(tab == item ? Theme.textPrimary : Theme.textSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(tab == item ? Theme.elevated : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                if tab != .notes {
                    CopyButton(tab == .request ? record.requestJSON : record.responseJSON)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)

            DividerLine()

            Group {
                switch tab {
                case .request:
                    jsonView(record.requestJSON, empty: "No request body was captured.")
                case .response:
                    jsonView(record.responseJSON, empty: "No response body was captured.")
                case .notes:
                    notesView
                }
            }
        }
        .frame(minWidth: 760, minHeight: 520)
        .background(Theme.background)
        .preferredColorScheme(.dark)
    }

    private func detailMetric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .monoText(8.5, weight: .medium)
                .textCase(.uppercase)
                .tracking(0.5)
                .foregroundStyle(Theme.textTertiary)
            Text(value)
                .monoText(10.5, weight: .medium)
                .foregroundStyle(Theme.textPrimary)
        }
    }

    private func jsonView(_ text: String, empty: String) -> some View {
        ScrollView([.vertical, .horizontal]) {
            Text(text.isEmpty ? empty : text)
                .monoText(10.5)
                .foregroundStyle(text.isEmpty ? Theme.textTertiary : Theme.textPrimary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
        }
        .background(Theme.inset)
    }

    private var notesView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let error = record.errorMessage {
                    detailBlock("Error", error, tint: Theme.danger)
                }
                detailBlock("Requested model", record.requestedModel.isEmpty ? "—" : record.requestedModel)
                detailBlock("Routed upstream model", record.routedModel.isEmpty ? "—" : record.routedModel)
                detailBlock("Upstream endpoint", record.upstreamPath)
                detailBlock("Timestamp", record.timestamp.formatted(date: .complete, time: .standard))
                if let finished = record.finishedAt {
                    detailBlock("Finished", finished.formatted(date: .complete, time: .standard))
                }
                DividerLine()
                Text("Sanitizer notes")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                if record.sanitizerNotes.isEmpty {
                    Text("No parameters were rewritten on this request.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textTertiary)
                } else {
                    ForEach(Array(record.sanitizerNotes.enumerated()), id: \.offset) { index, note in
                        HStack(alignment: .top, spacing: 8) {
                            Text(String(format: "%02d", index + 1))
                                .monoText(9)
                                .foregroundStyle(Theme.textTertiary)
                            Text(note)
                                .font(.system(size: 11.5))
                                .foregroundStyle(Theme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func detailBlock(_ title: String, _ value: String, tint: Color = Theme.textPrimary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .monoText(8.5, weight: .medium)
                .textCase(.uppercase)
                .tracking(0.5)
                .foregroundStyle(Theme.textTertiary)
            Text(value)
                .monoText(10.5)
                .foregroundStyle(tint)
                .textSelection(.enabled)
        }
    }
}
