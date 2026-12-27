import SwiftUI

struct OverviewView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        OverviewContent(state: state, store: state.historyStore, permissions: state.permissions)
    }
}

private struct OverviewContent: View {
    @ObservedObject var state: AppState
    @ObservedObject var store: HistoryStore
    @ObservedObject var permissions: PermissionsService
    @State private var stats = HistoryStore.OverviewStats()

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if !permissions.allGranted {
                    NoticeCard(message: "Dicta needs your permission before you can dictate.", systemImage: "checkmark.shield", tint: .orange) {
                        state.openSettings(.permissions)
                    }
                }
                modelNotice
                if !state.savesHistory {
                    NoticeCard(message: "New dictations aren't saved or counted here.", systemImage: "clock.badge.xmark", tint: .secondary) {
                        state.openSettings(.history)
                    }
                }

                HStack(spacing: 14) {
                    todayTile
                    Tile(title: "Last \(HistoryStore.retentionDays) days") {
                        HeatMap(days: stats.days) { state.openHistory(on: $0) }
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    // The heat map's tooltip can reach over the tile next to it.
                    .zIndex(1)
                }
                .fixedSize(horizontal: false, vertical: true)

                timeSavedTile
                lastDictationTile
            }
            .frame(maxWidth: 760)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .task { refresh() }
        .onChange(of: store.recent) { refresh() }
        // Start a new day even if the window stays open past midnight.
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
            refresh()
        }
    }

    private var todayTile: some View {
        Tile(title: "Words today") {
            Text(stats.todayWords, format: .number)
                .font(.system(size: 48, weight: .semibold, design: .rounded))
                .contentTransition(.numericText())
            Spacer(minLength: 16)
            HStack(spacing: 32) {
                figure(stats.todayTranscriptions, label: stats.todayTranscriptions == 1 ? "dictation" : "dictations")
                figure(stats.wordsPerMinute, label: "words per minute")
            }
        }
        .overlay(alignment: .topTrailing) {
            TileField()
                .padding(18)
        }
    }

    private func figure(_ value: Int, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value, format: .number)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
            Text(label)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var timeSavedTile: some View {
        Tile {
            HStack(spacing: 32) {
                VStack(alignment: .leading, spacing: 6) {
                    TileTitle("Saved in \(HistoryStore.retentionDays) days")
                    Text(Self.duration(stats.timeSaved))
                        .font(.system(size: 32, weight: .semibold, design: .rounded))
                        .contentTransition(.numericText())
                }
                .fixedSize()
                .accessibilityElement(children: .combine)
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                    durationBar("Speaking", stats.speakingTime, color: .dictaLavender)
                    durationBar("Typing", stats.typingTime, color: Color(light: 0xB5B5B5, dark: 0x606160))
                }
                .help("Typing is estimated at \(Int(HistoryStore.OverviewStats.typingWordsPerMinute)) words per minute")
            }
        }
    }

    private func durationBar(_ label: String, _ time: TimeInterval, color: Color) -> some View {
        let longest = max(stats.speakingTime, stats.typingTime)
        return GridRow {
            Text(label)
            GeometryReader { proxy in
                HStack(spacing: 10) {
                    // The rest of the width is left for the duration label.
                    UnevenRoundedRectangle(bottomTrailingRadius: 4, topTrailingRadius: 4)
                        .pressedFill(color, depth: 4)
                        .frame(width: longest > 0 ? max(2, (proxy.size.width - 80) * time / longest) : 2)
                    Text(Self.duration(time))
                        .monospacedDigit()
                        .fixedSize()
                }
            }
            .frame(height: 16)
        }
        .accessibilityElement(children: .combine)
    }

    private static func duration(_ time: TimeInterval) -> String {
        Duration.seconds(time).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
    }

    @ViewBuilder private var lastDictationTile: some View {
        if let last = store.recent.first {
            Tile {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        TileTitle("Last dictation, \(Self.timestamp(last.createdAt))")
                        Text(last.text)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    CopyButton(text: last.text)
                }
            }
        } else {
            Tile(title: "Last dictation") {
                Text("Hold \(hotkeyList) to dictate, or double-press for hands-free.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private static func timestamp(_ date: Date) -> String {
        Calendar.current.isDateInToday(date)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.weekday(.wide).hour().minute())
    }

    /// Bound hotkeys joined for prose, e.g. "Fn / Globe or Right ⌃".
    private var hotkeyList: String {
        state.hotkeySpecs.map(\.displayName).formatted(.list(type: .or))
    }

    @ViewBuilder private var modelNotice: some View {
        switch state.modelState {
        case .ready:
            EmptyView()
        case let .downloading(progress):
            let message = progress.flatMap { $0 < 1 ? "Downloading the transcription model… \(Int(($0 * 100).rounded()))%" : nil }
                ?? "Preparing the transcription model…"
            NoticeCard(message: message, tint: .secondary)
        case .notDownloaded where !state.transcriptionProvider.isLocal:
            NoticeCard(message: "Add an \(state.transcriptionProvider.displayName) API key in Settings.", systemImage: "key.fill", tint: .orange) {
                state.openSettings(.transcription)
            }
        case .notDownloaded:
            NoticeCard(message: "The transcription model isn't downloaded yet.", systemImage: "arrow.down.circle", tint: .orange) {
                state.openSettings(.transcription)
            }
        case let .failed(message):
            NoticeCard(message: message, systemImage: "exclamationmark.triangle.fill", tint: .orange) {
                state.openSettings(.transcription)
            }
        }
    }

    private func refresh() {
        stats = (try? store.overviewStats()) ?? HistoryStore.OverviewStats()
    }
}

private struct TileTitle: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.subheadline)
            .foregroundStyle(.secondary)
    }
}

private struct Tile<Content: View>: View {
    var title: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title { TileTitle(title) }
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct NoticeCard: View {
    let message: String
    /// Nil shows a spinner instead.
    var systemImage: String?
    let tint: Color
    var action: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.title3)
                    .foregroundStyle(tint)
            } else {
                ProgressView()
                    .controlSize(.small)
            }
            Text(message)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            if let action {
                Button("Open Settings", action: action)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(tint.opacity(0.35), lineWidth: 1)
        )
    }
}
