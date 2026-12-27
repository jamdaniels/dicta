import AVFoundation
import Foundation
import Testing
@testable import Dicta

@Suite struct HistoryStoreTests {
    @Test func insertFetchAndWordCount() throws {
        let store = try HistoryStore(inMemoryInsteadOf: nil)
        try store.insert(text: "one two\nthree", durationSec: 1)
        let recent = try store.fetchRecent()
        #expect(recent.count == 1)
        #expect(recent[0].wordCount == 3)
        #expect(recent[0].rawText == nil)
    }

    @Test func insertFetchAndSearchRawText() throws {
        let store = try HistoryStore(inMemoryInsteadOf: nil)
        try store.insert(text: "Clean final text", rawText: "raw filler phrase", durationSec: 1)

        let recent = try store.fetchRecent()
        #expect(recent.count == 1)
        #expect(recent[0].text == "Clean final text")
        #expect(recent[0].rawText == "raw filler phrase")
        #expect(try store.search(matching: "filler").map(\.text) == ["Clean final text"])
    }

    @Test func pruneRemovesOldRows() throws {
        let store = try HistoryStore(inMemoryInsteadOf: nil)
        let now = Date()
        try store.insert(text: "old", durationSec: 1, createdAt: now.addingTimeInterval(-31 * 24 * 60 * 60))
        try store.insert(text: "new", durationSec: 1, createdAt: now.addingTimeInterval(-29 * 24 * 60 * 60))
        try store.prune(now: now)
        #expect(try store.fetchRecent().map(\.text) == ["new"])
    }

    @Test func deletedTranscriptsAreErasedFromTheFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("history.sqlite")
        let store = try HistoryStore(url: url)
        let now = Date()
        for index in 0..<200 {
            let isOld = index.isMultiple(of: 2)
            try store.insert(
                text: isOld ? "secretmarker \(index)" : "kept \(index)",
                durationSec: 1,
                createdAt: isOld ? now.addingTimeInterval(-31 * 24 * 60 * 60) : now
            )
        }
        #expect(try Data(contentsOf: url).range(of: Data("secretmarker".utf8)) != nil)
        try store.prune(now: now)
        #expect(try Data(contentsOf: url).range(of: Data("secretmarker".utf8)) == nil)
    }

    @Test func deleteAllLeavesNoTranscriptsRecordingsOrCorruptCopies() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("history.sqlite")
        try Data("not a database".utf8).write(to: url)
        let store = HistoryStore.openWithRecovery(url: url)
        let fileName = try RecordingFile.write(samples: Array(repeating: 0.1, count: 16_000), to: store.recordingsDirectory)
        try store.insert(text: "secretmarker", durationSec: 1, audioFileName: fileName)

        try store.deleteAll()

        #expect(store.recent.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["history.sqlite"])
        #expect(try Data(contentsOf: url).range(of: Data("secretmarker".utf8)) == nil)
        try store.insert(text: "new", durationSec: 1)
        #expect(store.recent.map(\.text) == ["new"])
    }

    @Test func savedRecordingIsPlayableUntilPruned() throws {
        let store = try HistoryStore(inMemoryInsteadOf: nil)
        defer { try? FileManager.default.removeItem(at: store.recordingsDirectory) }
        let samples = (0..<32_000).map { Float(sin(Double($0) * 2 * .pi * 440 / 16_000)) * 0.5 }
        let fileName = try RecordingFile.write(samples: samples, to: store.recordingsDirectory)
        try store.insert(text: "spoken", durationSec: 2, audioFileName: fileName)

        let url = try #require(store.recordingURL(for: try store.fetchRecent()[0]))
        #expect(abs(try AVAudioPlayer(contentsOf: url).duration - 2) < 0.2)

        try store.prune()
        #expect(FileManager.default.fileExists(atPath: url.path))
        try store.prune(now: Date().addingTimeInterval(31 * 24 * 60 * 60))
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func overviewStatsAggregatesDaysAndTimeSaved() throws {
        let store = try HistoryStore(inMemoryInsteadOf: nil)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        try store.insert(text: "alpha beta gamma delta", durationSec: 2, createdAt: now)
        try store.insert(text: "alpha beta", durationSec: 1, createdAt: now)
        try store.insert(text: "yesterday words", durationSec: 1, createdAt: calendar.date(byAdding: .day, value: -1, to: now)!)
        let stats = try store.overviewStats(now: now, calendar: calendar)
        #expect(stats.days.count == 30)
        #expect(stats.days.suffix(3).map(\.words) == [0, 2, 6])
        #expect(stats.todayTranscriptions == 2)
        #expect(stats.todayWords == 6)
        // 8 words in 4 seconds = 120 wpm; typing them at 40 wpm takes 12 seconds.
        #expect(stats.wordsPerMinute == 120)
        #expect(abs(stats.timeSaved - 8) < 0.001)
    }

    @Test func loadLatestPagesBackToThatDay() throws {
        let store = try HistoryStore(inMemoryInsteadOf: nil)
        let calendar = Calendar.current
        let now = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        let day = calendar.date(byAdding: .day, value: -3, to: now)!
        try store.insert(text: "earlier", durationSec: 1, createdAt: day.addingTimeInterval(-60))
        try store.insert(text: "latest", durationSec: 1, createdAt: day)
        for _ in 0..<(HistoryStore.pageSize + 5) {
            try store.insert(text: "today", durationSec: 1, createdAt: now)
        }
        #expect(!store.recent.contains { $0.text == "latest" })
        #expect(try store.loadLatest(on: day)?.text == "latest")
    }

    @Test func openWithRecoveryStartsFreshAndKeepsTheCorruptFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("history.sqlite")
        let garbage = Data("not a database".utf8)
        try garbage.write(to: url)

        let store = HistoryStore.openWithRecovery(url: url)
        try store.insert(text: "recovered", durationSec: 1)
        #expect(try store.fetchRecent().map(\.text) == ["recovered"])

        let preserved = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .filter { $0.hasPrefix("history.sqlite.corrupt-") }
        #expect(preserved.count == 1)
        if let name = preserved.first {
            #expect(try Data(contentsOf: dir.appendingPathComponent(name)) == garbage)
        }
    }

    @Test func openWithRecoveryLeavesHealthyDatabaseAlone() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("history.sqlite")
        try HistoryStore(url: url).insert(text: "existing row", durationSec: 1)

        let store = HistoryStore.openWithRecovery(url: url)
        #expect(try store.fetchRecent().map(\.text) == ["existing row"])
        let corrupt = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .filter { $0.contains(".corrupt-") }
        #expect(corrupt.isEmpty)
    }

    @Test func corruptDatabaseIsPrunedLikeTheRest() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("history.sqlite")
        try Data("not a database".utf8).write(to: url)
        let store = HistoryStore.openWithRecovery(url: url)

        try store.prune()
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).count == 2)
        try store.prune(now: Date().addingTimeInterval(31 * 24 * 60 * 60))
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["history.sqlite"])
    }

    /// The database can be neither opened nor moved aside.
    @Test func deleteAllCoversTheDatabaseBehindAnInMemoryStore() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
            try? FileManager.default.removeItem(at: dir)
        }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("history.sqlite")
        try Data("not a database".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir.path)
        let store = HistoryStore.openWithRecovery(url: url)

        #expect(throws: (any Error).self) { try store.deleteAll() }
        #expect(FileManager.default.fileExists(atPath: url.path))
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        try store.deleteAll()
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
    }
}
