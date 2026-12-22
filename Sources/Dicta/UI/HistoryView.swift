import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        HistoryBrowser(store: state.historyStore, player: state.recordingPlayer, selection: $state.selectedTranscriptID)
    }
}

/// Dictations on the left, the selected one in full on the right.
private struct HistoryBrowser: View {
    @ObservedObject var store: HistoryStore
    let player: RecordingPlayer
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
        Group {
            if store.recent.isEmpty {
                EmptyPane {
                    ContentUnavailableView(
                        "No History",
                        systemImage: "text.bubble",
                        description: Text("Completed dictations will appear here.")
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
        .task {
            try? store.loadRecent()
            refresh()
        }
        .onDisappear { player.stop() }
        .onChange(of: selection) { player.stop() }
        .onChange(of: query) { refresh() }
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
                                    Button("Copy") { store.copy(transcript) }
                                }
                        }
                    } header: {
                        DayHeader(date: day.date, words: query.isEmpty ? wordsByDay[day.date] : nil)
                    }
                }
                if store.hasMore, query.isEmpty {
                    Button("Load More") { try? store.loadMore() }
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

    private func refresh() {
        searchResults = query.isEmpty ? [] : (try? store.search(matching: query)) ?? []
        let totals = (try? store.overviewStats().days) ?? []
        wordsByDay = Dictionary(uniqueKeysWithValues: totals.map { ($0.date, $0.words) })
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

    private var rawText: String? {
        transcript.rawText?.isEmpty == false ? transcript.rawText : nil
    }

    private var displayedText: String {
        showsRaw ? rawText ?? transcript.text : transcript.text
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(transcript.createdAt, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
                            .font(.headline)
                        Text(wordCountLabel(showsRaw ? Transcript.countWords(in: displayedText) : transcript.wordCount))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Spacer()
                    if rawText != nil {
                        Picker("Version", selection: $showsRaw) {
                            Text("Clean").tag(false)
                            Text("Raw").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                    CopyButton { store.copy(text: displayedText) }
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

    private var isPlaying: Bool { player.playingURL == url }

    var body: some View {
        HStack(spacing: 10) {
            Button {
                player.toggle(url)
            } label: {
                Image(systemName: isPlaying ? "stop.fill" : "play.fill")
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help(isPlaying ? "Stop" : "Play recording")
            .accessibilityLabel(isPlaying ? "Stop" : "Play recording")

            TimelineView(.animation(paused: !isPlaying)) { _ in
                ProgressView(value: isPlaying ? min(1, player.progress) : 0)
                    .progressViewStyle(.linear)
            }
            .accessibilityHidden(true)

            Text(Duration.seconds(duration), format: .time(pattern: .minuteSecond))
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }
}

private func wordCountLabel(_ count: Int) -> String {
    count == 1 ? "1 word" : "\(count.formatted()) words"
}
