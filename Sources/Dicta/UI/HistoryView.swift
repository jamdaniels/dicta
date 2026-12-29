import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        HistoryBrowser(
            store: state.historyStore,
            player: state.recordingPlayer,
            savesHistory: state.savesHistory,
            selection: $state.selectedTranscriptID
        )
    }
}

/// Dictations on the left, the selected one in full on the right.
private struct HistoryBrowser: View {
    @ObservedObject var store: HistoryStore
    let player: RecordingPlayer
    let savesHistory: Bool
    @Binding var selection: Int64?
    @State private var searchText = ""
    @State private var searchResults: [Transcript] = []
    @State private var wordsByDay: [Date: Int] = [:]

    private var query: String {
        searchText.trimmingCharacters(in: .whitespaces)
    }

    private var displayed: [Transcript] {
        query.isEmpty ? store.recent : searchResults
    }

    private var selected: Transcript? {
        displayed.first { $0.id == selection }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let warning = store.openWarning {
                ErrorLabel(warning)
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(.quaternary.opacity(0.5))
                Divider()
            }
            if store.recent.isEmpty {
                EmptyPane {
                    ContentUnavailableView(
                        "No History",
                        systemImage: "text.bubble",
                        description: Text(savesHistory
                            ? "Completed dictations will appear here."
                            : "Saving is turned off in Settings.")
                    )
                }
            } else {
                HStack(spacing: 0) {
                    list
                        .sidebarPane(width: 250)
                    if displayed.isEmpty {
                        EmptyPane { ContentUnavailableView.search(text: searchText) }
                    } else if let selected {
                        TranscriptDetail(transcript: selected, store: store, player: player)
                            // Start each dictation with its clean text.
                            .id(selected.id)
                    } else {
                        Color.clear
                    }
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ToolbarSearch(text: $searchText, prompt: "Search history")
            }
        }
        .task { refresh() }
        .onDisappear { player.stop() }
        .onChange(of: selection) { player.stop() }
        .onChange(of: query) { refreshSearch() }
        .onChange(of: store.recent) { refresh() }
    }

    private var list: some View {
        ScrollViewReader { proxy in
            List(selection: $selection) {
                ForEach(days, id: \.date) { day in
                    Section {
                        ForEach(day.transcripts) { transcript in
                            TranscriptRow(transcript: transcript)
                                .tag(transcript.id ?? 0)
                                .contextMenu {
                                    Button("Copy") { NSPasteboard.general.setText(transcript.text) }
                                }
                        }
                    } header: {
                        DayHeader(date: day.date, words: query.isEmpty ? wordsByDay[day.date] : nil)
                    }
                }
                if store.hasMore, query.isEmpty {
                    Button("Load More") { loadMore() }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
            }
            .onAppear {
                // Coming from the heat map, the selected day can be far down.
                if let selection, selection != store.recent.first?.id {
                    proxy.scrollTo(selection, anchor: .center)
                }
            }
        }
    }

    private var days: [(date: Date, transcripts: [Transcript])] {
        Dictionary(grouping: displayed) { Calendar.current.startOfDay(for: $0.createdAt) }
            .sorted { $0.key > $1.key }
            .map { (date: $0.key, transcripts: $0.value) }
    }

    private func loadMore() {
        do {
            try store.loadMore()
        } catch {
            AppLog.history.error("loading more history failed: \(String(describing: error), privacy: .public)")
        }
    }

    private func refresh() {
        do {
            let totals = try store.overviewStats().days
            wordsByDay = Dictionary(uniqueKeysWithValues: totals.map { ($0.date, $0.words) })
        } catch {
            AppLog.history.error("loading history day totals failed: \(String(describing: error), privacy: .public)")
        }
        refreshSearch()
    }

    private func refreshSearch() {
        if query.isEmpty {
            searchResults = []
        } else {
            do {
                searchResults = try store.search(matching: query)
            } catch {
                AppLog.history.error("searching history failed: \(String(describing: error), privacy: .public)")
                searchResults = []
            }
        }
        if selected == nil { selection = displayed.first?.id }
    }
}

/// A scroll view, so the title bar looks the same as above other content.
private struct EmptyPane<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                content.frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

private struct DayHeader: View {
    let date: Date
    let words: Int?

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            if let words {
                Text(wordCountLabel(words))
                    .fontWeight(.regular)
                    .monospacedDigit()
            }
        }
        .padding(.trailing, 8)
    }

    private var title: String {
        if Calendar.current.isDateInToday(date) { return "Today" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }
}

private struct TranscriptRow: View {
    let transcript: Transcript

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(transcript.createdAt.formatted(date: .omitted, time: .shortened)), \(wordCountLabel(transcript.wordCount))")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Text(transcript.text)
                .lineLimit(2)
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct TranscriptDetail: View {
    let transcript: Transcript
    let store: HistoryStore
    let player: RecordingPlayer
    @State private var showsRaw = false

    private var displayedText: String {
        (showsRaw ? transcript.rawText : nil) ?? transcript.text
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(transcript.createdAt, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
                            .font(.headline)
                        Text(wordCountLabel(Transcript.countWords(in: displayedText)))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Spacer()
                    if transcript.rawText != nil {
                        Picker("Version", selection: $showsRaw) {
                            Text("Clean").tag(false)
                            Text("Raw").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                    CopyButton(text: displayedText)
                }
                if let url = store.recordingURL(for: transcript) {
                    PlaybackBar(url: url, duration: transcript.durationSec, player: player)
                }
                Text(displayedText)
                    .font(.title3)
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: 620)
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct PlaybackBar: View {
    let url: URL
    let duration: TimeInterval
    @ObservedObject var player: RecordingPlayer
    @State private var audio: PlaybackAudio?

    private var isPlaying: Bool { player.playingURL == url }

    var body: some View {
        HStack(spacing: 10) {
            Button {
                if let audio { player.toggle(url, audio: audio) }
            } label: {
                Image(systemName: isPlaying ? "stop.fill" : "play.fill")
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.hover)
            .disabled(audio == nil)
            .help(isPlaying ? "Stop" : "Play recording")
            .accessibilityLabel(isPlaying ? "Stop" : "Play recording")

            TimelineView(.animation(paused: !isPlaying)) { _ in
                Waveform(levels: audio?.levels ?? [], progress: isPlaying ? min(1, player.progress) : 0)
            }
            .frame(height: 32)
            .accessibilityHidden(true)

            Text(Duration.seconds(duration), format: .time(pattern: .minuteSecond))
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
        .task {
            do {
                audio = try await PlaybackAudio.load(url)
            } catch is CancellationError {
            } catch {
                AppLog.history.error("loading recording failed: \(String(describing: error), privacy: .public)")
            }
        }
    }
}

/// Loudness over time as bars, with the played part in the accent color.
private struct Waveform: View {
    let levels: [Float]
    let progress: Double

    private static let barWidth: CGFloat = 2
    private static let spacing: CGFloat = 2

    var body: some View {
        Canvas { context, size in
            let count = Int((size.width + Self.spacing) / (Self.barWidth + Self.spacing))
            for index in 0..<max(0, count) {
                let height = max(Self.barWidth, size.height * level(at: index, of: count))
                let bar = CGRect(
                    x: CGFloat(index) * (Self.barWidth + Self.spacing),
                    y: (size.height - height) / 2,
                    width: Self.barWidth,
                    height: height
                )
                let isPlayed = (Double(index) + 0.5) / Double(count) <= progress
                context.fill(
                    Path(roundedRect: bar, cornerRadius: Self.barWidth / 2),
                    with: isPlayed ? .color(.accentColor) : .style(.tertiary)
                )
            }
        }
    }

    /// The loudest level in the part a bar covers.
    private func level(at index: Int, of count: Int) -> CGFloat {
        guard !levels.isEmpty else { return 0 }
        let start = levels.count * index / count
        let end = max(start + 1, levels.count * (index + 1) / count)
        return CGFloat(levels[start..<min(end, levels.count)].max() ?? 0)
    }
}

func wordCountLabel(_ count: Int) -> String {
    count == 1 ? "1 word" : "\(count.formatted()) words"
}
