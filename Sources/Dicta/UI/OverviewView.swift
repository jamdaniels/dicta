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

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 14) {
                    HStack(spacing: 14) {
                        todayTile
                        Tile(title: today.formatted(.dateTime.month(.wide))) {
                            HeatMap(today: today, days: stats.days) { state.openHistory(on: $0) }
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        // The heat map's tooltip can reach over the tile next to it.
                        .zIndex(1)
                    }
                    .fixedSize(horizontal: false, vertical: true)

                    timeSavedTile
                        .fixedSize(horizontal: false, vertical: true)
                    lastDictationTile
                }
                .frame(maxWidth: 760)
                .padding(24)
                // The last dictation fills what the other tiles leave free.
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
        }
        .task { refresh() }
        .onChange(of: store.recent) { refresh() }
        // Start a new day even if the window stays open past midnight.
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
            refresh()
        }
    }

    private var today: Date { stats.days.last?.date ?? Calendar.current.startOfDay(for: Date()) }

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
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        TileTitle("Last dictation, \(Self.timestamp(last.createdAt))")
                        Text(last.text)
                            // At least two lines, and more when there is room.
                            .frame(maxWidth: .infinity, minHeight: 32, idealHeight: 32, maxHeight: .infinity, alignment: .topLeading)
                        savingOffNote
                    }
                    CopyButton(text: last.text)
                }
            }
        } else {
            Tile(title: "Last dictation") {
                Text("Hold \(hotkeyList) to dictate, or double-press for hands-free.")
                    .foregroundStyle(.secondary)
                savingOffNote
            }
        }
    }

    @ViewBuilder private var savingOffNote: some View {
        if !state.savesHistory {
            Text("New dictations aren't saved or counted here.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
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

    private func refresh() {
        do {
            stats = try store.overviewStats()
        } catch {
            AppLog.history.error("loading overview stats failed: \(String(describing: error), privacy: .public)")
        }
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
