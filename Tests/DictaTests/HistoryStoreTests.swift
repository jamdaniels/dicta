import AVFoundation
import Foundation
import GRDB
import Testing
@testable import Dicta

@Suite struct HistoryStoreTests {
    @Test func insertFetchAndWordCount() throws {
        let store = try HistoryStore(inMemoryInsteadOf: nil)
        try store.insert(Transcript(text: "one two\nthree", durationSec: 1))
        let recent = try store.fetchRecent()
        #expect(recent.count == 1)
        #expect(recent[0].wordCount == 3)
        #expect(recent[0].rawText == nil)
    }

    @Test func insertFetchAndSearchRawText() throws {
        let store = try HistoryStore(inMemoryInsteadOf: nil)
        try store.insert(Transcript(text: "Clean final text", rawText: "raw filler phrase", durationSec: 1))

        let recent = try store.fetchRecent()
        #expect(recent.count == 1)
        #expect(recent[0].text == "Clean final text")
        #expect(recent[0].rawText == "raw filler phrase")
        #expect(try store.search(matching: "filler").map(\.text) == ["Clean final text"])
    }

    @Test func pruneRemovesOldRows() throws {
        let store = try HistoryStore(inMemoryInsteadOf: nil)
        let now = Date()
        try store.insert(Transcript(createdAt: now.addingTimeInterval(-31 * 24 * 60 * 60), text: "old", durationSec: 1))
        try store.insert(Transcript(createdAt: now.addingTimeInterval(-29 * 24 * 60 * 60), text: "new", durationSec: 1))
        try store.prune(now: now)
        #expect(try store.fetchRecent().map(\.text) == ["new"])
    }

    @Test func historyIsExcludedFromBackups() async throws {
        try await withTemporaryDirectory { dir in
            let directory = dir.appendingPathComponent("Dicta", isDirectory: true)
            _ = try HistoryStore(url: directory.appendingPathComponent("history.sqlite"))
            #expect(try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        }
    }

    @Test func deletedTranscriptsAreErasedFromTheFile() async throws {
        try await withTemporaryDirectory { dir in
            let url = dir.appendingPathComponent("history.sqlite")
            let store = try HistoryStore(url: url)
            let now = Date()
            for index in 0..<200 {
                let isOld = index.isMultiple(of: 2)
                try store.insert(Transcript(
                    createdAt: isOld ? now.addingTimeInterval(-31 * 24 * 60 * 60) : now,
                    text: isOld ? "secretmarker \(index)" : "kept \(index)",
                    durationSec: 1
                ))
            }
            #expect(try Data(contentsOf: url).range(of: Data("secretmarker".utf8)) != nil)
            try store.prune(now: now)
            #expect(try Data(contentsOf: url).range(of: Data("secretmarker".utf8)) == nil)
        }
    }

    @Test func deleteAllLeavesNoTranscriptsRecordingsOrCorruptCopies() async throws {
        try await withTemporaryDirectory { dir in
            let url = dir.appendingPathComponent("history.sqlite")
            try Data("not a database".utf8).write(to: url)
            let store = HistoryStore.openWithRecovery(url: url)
            let fileName = try RecordingFile.write(samples: Array(repeating: 0.1, count: 16_000), to: store.recordingsDirectory)
            try store.insert(Transcript(text: "secretmarker", durationSec: 1, audioFileName: fileName))

            try store.deleteAll()

            #expect(store.recent.isEmpty)
            #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["history.sqlite"])
            #expect(try Data(contentsOf: url).range(of: Data("secretmarker".utf8)) == nil)
            try store.insert(Transcript(text: "new", durationSec: 1))
            #expect(store.recent.map(\.text) == ["new"])
        }
    }

    @Test func savedRecordingIsPlayableUntilPruned() throws {
        let store = try HistoryStore(inMemoryInsteadOf: nil)
        defer { try? FileManager.default.removeItem(at: store.recordingsDirectory) }
        let samples: [Float] = (0..<32_000).map { index in
            let phase = Double(index) * 2.0 * .pi * 440.0 / 16_000.0
            return Float(sin(phase)) * 0.5
        }
        let fileName = try RecordingFile.write(samples: samples, to: store.recordingsDirectory)
        try store.insert(Transcript(text: "spoken", durationSec: 2, audioFileName: fileName))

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
        try store.insert(Transcript(createdAt: now, text: "alpha beta gamma delta", durationSec: 2))
        try store.insert(Transcript(createdAt: now, text: "alpha beta", durationSec: 1))
        try store.insert(Transcript(createdAt: calendar.date(byAdding: .day, value: -1, to: now)!, text: "yesterday words", durationSec: 1))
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
        try store.insert(Transcript(createdAt: day.addingTimeInterval(-60), text: "earlier", durationSec: 1))
        try store.insert(Transcript(createdAt: day, text: "latest", durationSec: 1))
        for _ in 0..<(HistoryStore.pageSize + 5) {
            try store.insert(Transcript(createdAt: now, text: "today", durationSec: 1))
        }
        #expect(!store.recent.contains { $0.text == "latest" })
        #expect(try store.loadLatest(on: day)?.text == "latest")
    }

    @Test func openWithRecoveryStartsFreshAndKeepsTheCorruptFile() async throws {
        try await withTemporaryDirectory { dir in
            let url = dir.appendingPathComponent("history.sqlite")
            let garbage = Data("not a database".utf8)
            try garbage.write(to: url)

            let store = HistoryStore.openWithRecovery(url: url)
            try store.insert(Transcript(text: "recovered", durationSec: 1))
            #expect(try store.fetchRecent().map(\.text) == ["recovered"])

            let preserved = try FileManager.default.contentsOfDirectory(atPath: dir.path)
                .filter { $0.hasPrefix("history.sqlite.corrupt-") }
            #expect(preserved.count == 1)
            if let name = preserved.first {
                #expect(try Data(contentsOf: dir.appendingPathComponent(name)) == garbage)
            }
        }
    }

    @Test func openWithRecoveryLeavesHealthyDatabaseAlone() async throws {
        try await withTemporaryDirectory { dir in
            let url = dir.appendingPathComponent("history.sqlite")
            try HistoryStore(url: url).insert(Transcript(text: "existing row", durationSec: 1))

            let store = HistoryStore.openWithRecovery(url: url)
            #expect(try store.fetchRecent().map(\.text) == ["existing row"])
            let corrupt = try FileManager.default.contentsOfDirectory(atPath: dir.path)
                .filter { $0.contains(".corrupt-") }
            #expect(corrupt.isEmpty)
        }
    }

    @Test func corruptDatabaseIsPrunedLikeTheRest() async throws {
        try await withTemporaryDirectory { dir in
            let url = dir.appendingPathComponent("history.sqlite")
            try Data("not a database".utf8).write(to: url)
            let store = HistoryStore.openWithRecovery(url: url)

            try store.prune()
            #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).count == 2)
            try store.prune(now: Date().addingTimeInterval(31 * 24 * 60 * 60))
            #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["history.sqlite"])
        }
    }

    /// The database can be neither opened nor moved aside.
    @Test func deleteAllCoversTheDatabaseBehindAnInMemoryStore() async throws {
        try await withTemporaryDirectory { dir in
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path) }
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

    @Test func openWithRecoveryLeavesLockedHealthyDatabaseUntouched() async throws {
        try await withTemporaryDirectory { dir in
            let url = dir.appendingPathComponent("history.sqlite")
            try HistoryStore(url: url).insert(Transcript(text: "kept safely", durationSec: 1))

            let locker = try DatabaseQueue(path: url.path)
            let lockedStore: HistoryStore = try locker.writeWithoutTransaction { db in
                try db.execute(sql: "BEGIN EXCLUSIVE")
                defer { try? db.execute(sql: "ROLLBACK") }
                return HistoryStore.openWithRecovery(url: url)
            }

            #expect(lockedStore.openWarning != nil)
            let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            #expect(files.filter { $0.contains(".corrupt-") }.isEmpty)
            // Pruning an in-memory fallback must never delete the untouched database.
            try lockedStore.prune(now: Date().addingTimeInterval(31 * 24 * 60 * 60))
            #expect(FileManager.default.fileExists(atPath: url.path))

            let reopened = HistoryStore.openWithRecovery(url: url)
            #expect(reopened.openWarning == nil)
            #expect(try reopened.fetchRecent().map(\.text) == ["kept safely"])
        }
    }

    @Test func overviewStatsCountsEarlierDaysWhenMidnightIsSkippedByDST() throws {
        let store = try HistoryStore(inMemoryInsteadOf: nil)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Santiago"))
        // Chile springs forward at 00:00 -> 01:00 on 2026-09-06.
        let dstDay = try #require(calendar.date(from: DateComponents(year: 2026, month: 9, day: 6, hour: 12)))
        let previousDay = try #require(calendar.date(from: DateComponents(year: 2026, month: 9, day: 5, hour: 12)))
        try store.insert(Transcript(createdAt: previousDay, text: "one two three", durationSec: 1))
        try store.insert(Transcript(createdAt: dstDay, text: "four five", durationSec: 1))

        let stats = try store.overviewStats(now: dstDay, calendar: calendar)
        #expect(stats.days.suffix(2).map(\.words) == [3, 2])
    }
}
