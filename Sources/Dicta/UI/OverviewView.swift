import SwiftUI

struct OverviewView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        OverviewContent(state: state, store: state.historyStore)
    }
}

private struct OverviewContent: View {
    @ObservedObject var state: AppState
    @ObservedObject var store: HistoryStore
    @State private var stats = HistoryStore.OverviewStats()
    @State private var totals: [(Date, Int)] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                modelNotice

                HStack(spacing: 16) {
                    StatCard(title: "Transcriptions Today", value: "\(stats.todayTranscriptions)")
                    StatCard(title: "Words Today", value: "\(stats.todayWords)")
                }

                topWordsCard

                HStack(spacing: 16) {
                    StatCard(title: "Words per Transcription", value: "\(stats.averageWordsPerTranscription)", unit: "avg")
                    StatCard(title: "Speaking Speed", value: "\(stats.averageWordsPerMinute)", unit: "wpm")
                }

                weeklyCard

                Text("Hold \(state.hotkeySpec.displayName) to dictate, or double-press for hands-free. Press Esc to cancel.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
            }
            .padding(24)
        }
        .task { refresh() }
        .onChange(of: store.recent) { refresh() }
    }

    private var topWordsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Most Used Words")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if stats.topWords.isEmpty {
                Text("Dictate a few times to see your most used words here.")
                    .font(.callout)
                    .foregroundStyle(.tertiary)
            } else {
                let maxCount = stats.topWords.map(\.count).max() ?? 1
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                    ForEach(Array(stats.topWords.enumerated()), id: \.element.id) { index, entry in
                        GridRow {
                            Text("\(index + 1)")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                .gridColumnAlignment(.trailing)
                            Text(entry.word)
                                .font(.body.weight(.medium))
                            WordBar(fraction: CGFloat(entry.count) / CGFloat(maxCount))
                            Text("\(entry.count)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .gridColumnAlignment(.trailing)
                        }
                    }
                }
            }
        }
        .cardStyle()
    }

    private var weeklyCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Last 7 Days")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            let maxCount = max(totals.map(\.1).max() ?? 1, 1)
            HStack(alignment: .bottom, spacing: 10) {
                ForEach(Array(totals.enumerated()), id: \.offset) { _, item in
                    VStack(spacing: 6) {
                        Spacer(minLength: 0)
                        RoundedRectangle(cornerRadius: 4)
                            .fill(item.1 > 0 ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary))
                            .frame(maxWidth: 36)
                            .frame(height: max(4, CGFloat(item.1) / CGFloat(maxCount) * 100))
                        Text(item.0, format: .dateTime.weekday(.narrow))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 130)
        }
        .cardStyle()
    }

    @ViewBuilder private var modelNotice: some View {
        switch state.modelState {
        case .ready:
            EmptyView()
        case .downloading:
            NoticeCard(message: "Preparing the transcription model…", systemImage: "arrow.down.circle.dotted", tint: .secondary)
        case .notDownloaded:
            NoticeCard(message: "The transcription model isn't downloaded yet.", systemImage: "arrow.down.circle", tint: .orange) {
                state.selectedSection = .settings
            }
        case .failed:
            NoticeCard(message: "The model download failed.", systemImage: "exclamationmark.triangle.fill", tint: .yellow) {
                state.selectedSection = .settings
            }
        }
    }

    private func refresh() {
        stats = (try? store.overviewStats()) ?? HistoryStore.OverviewStats()
        totals = (try? store.lastSevenDailyTotals()) ?? []
    }
}

private struct StatCard: View {
    let title: String
    let value: String
    var unit: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(value)
                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                    .contentTransition(.numericText())
                if let unit {
                    Text(unit)
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .cardStyle()
    }
}

private struct WordBar: View {
    let fraction: CGFloat

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(.tint)
                    .frame(width: max(6, proxy.size.width * fraction))
            }
        }
        .frame(height: 6)
        .frame(maxWidth: .infinity)
    }
}

private struct NoticeCard: View {
    let message: String
    let systemImage: String
    let tint: Color
    var openSettings: (() -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
            Text(message)
            if let openSettings {
                Button("Open Settings", action: openSettings)
                    .buttonStyle(.link)
            }
            Spacer(minLength: 0)
        }
        .font(.callout)
        .cardStyle()
    }
}

private extension View {
    func cardStyle() -> some View {
        padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
    }
}
