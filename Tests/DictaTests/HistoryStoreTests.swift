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
    }

    @Test func pruneRemovesOldRows() throws {
        let store = try HistoryStore(inMemory: true)
        let now = Date()
        try store.insert(text: "old", durationSec: 1, createdAt: now.addingTimeInterval(-31 * 24 * 60 * 60))
        try store.insert(text: "new", durationSec: 1, createdAt: now.addingTimeInterval(-29 * 24 * 60 * 60))
        try store.prune(now: now)
        #expect(try store.fetchRecent().map(\.text) == ["new"])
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
