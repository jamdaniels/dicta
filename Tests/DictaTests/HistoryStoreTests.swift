import Foundation
import Testing
@testable import Dicta

@Suite struct HistoryStoreTests {
    @Test func insertFetchAndWordCount() throws {
        let store = try HistoryStore(inMemory: true)
        try store.insert(text: "one two\nthree", durationSec: 1)
        let recent = try store.fetchRecent()
        #expect(recent.count == 1)
        #expect(recent[0].wordCount == 3)
        #expect(recent[0].rawText == nil)
    }

    @Test func insertFetchAndSearchRawText() throws {
        let store = try HistoryStore(inMemory: true)
        try store.insert(text: "Clean final text", rawText: "raw filler phrase", durationSec: 1)

        let recent = try store.fetchRecent()
        #expect(recent.count == 1)
        #expect(recent[0].text == "Clean final text")
        #expect(recent[0].rawText == "raw filler phrase")
        #expect(try store.search(matching: "filler").map(\.text) == ["Clean final text"])
    }

    @Test func pruneRemovesOldRows() throws {
        let store = try HistoryStore(inMemory: true)
        let now = Date()
        try store.insert(text: "old", durationSec: 1, createdAt: now.addingTimeInterval(-31 * 24 * 60 * 60))
        try store.insert(text: "new", durationSec: 1, createdAt: now.addingTimeInterval(-29 * 24 * 60 * 60))
        try store.prune(now: now)
        #expect(try store.fetchRecent().map(\.text) == ["new"])
    }

    @Test func overviewStatsAggregatesTodayAndAverages() throws {
        let store = try HistoryStore(inMemory: true)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        try store.insert(text: "alpha beta gamma delta", durationSec: 2, createdAt: now)
        try store.insert(text: "alpha beta", durationSec: 1, createdAt: now)
        try store.insert(text: "yesterday words", durationSec: 1, createdAt: calendar.date(byAdding: .day, value: -1, to: now)!)
        let stats = try store.overviewStats(now: now, calendar: calendar)
        #expect(stats.todayTranscriptions == 2)
        #expect(stats.todayWords == 6)
        // 8 words across 3 transcripts ≈ 3; 8 words in 4 seconds = 120 wpm.
        #expect(stats.averageWordsPerTranscription == 3)
        #expect(stats.averageWordsPerMinute == 120)
    }

    @Test func overviewStatsOnEmptyStoreIsZeroed() throws {
        let store = try HistoryStore(inMemory: true)
        let stats = try store.overviewStats()
        #expect(stats == HistoryStore.OverviewStats())
    }

    @Test func topWordsSkipsStopWordsAndShortTokens() {
        let top = HistoryStore.topWords(in: [
            "The application needs everything, and the application needs it now.",
            "Everything in the application — it's ready to go!",
        ])
        #expect(top.first?.word == "application")
        #expect(top.first?.count == 3)
        let words = top.map(\.word)
        #expect(words.contains("everything"))
        #expect(words.contains("needs"))
        #expect(!words.contains("the"))
        #expect(!words.contains("and"))
        #expect(!words.contains("it's"))
        #expect(!words.contains("to"))
    }

    @Test func topWordsLimitsAndBreaksTiesAlphabetically() {
        let top = HistoryStore.topWords(in: ["zebra apple zebra apple banana"], limit: 2)
        #expect(top.map(\.word) == ["apple", "zebra"])
        #expect(top.map(\.count) == [2, 2])
    }

    @Test func todayWordCountUsesLocalDay() throws {
        let store = try HistoryStore(inMemory: true)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        try store.insert(text: "today words", durationSec: 1, createdAt: now)
        try store.insert(text: "yesterday words ignored", durationSec: 1, createdAt: calendar.date(byAdding: .day, value: -1, to: now)!)
        #expect(try store.todayWordCount(now: now, calendar: calendar) == 2)
    }
}
