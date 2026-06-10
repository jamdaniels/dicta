import AppKit
import Foundation
import GRDB

final class HistoryStore: ObservableObject {
    private let dbQueue: DatabaseQueue
    @Published private(set) var recent: [Transcript] = []

    init(url: URL = AppPaths.historyDatabaseURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        dbQueue = try DatabaseQueue(path: url.path)
        try migrator.migrate(dbQueue)
    }

    init(inMemory: Bool) throws {
        dbQueue = try DatabaseQueue()
        try migrator.migrate(dbQueue)
    }

    private var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("createTranscripts") { db in
            try db.create(table: "transcripts") { table in
                table.autoIncrementedPrimaryKey("id")
                table.column("createdAt", .datetime).notNull().indexed()
                table.column("text", .text).notNull()
                table.column("wordCount", .integer).notNull()
                table.column("durationSec", .double).notNull()
            }
        }
        return migrator
    }

    @discardableResult
    func insert(text: String, durationSec: Double, createdAt: Date = Date()) throws -> Transcript {
        let inserted = try dbQueue.write { db -> Transcript in
            let transcript = Transcript(createdAt: createdAt, text: text, durationSec: durationSec)
            try transcript.insert(db)
            return transcript
        }
        try loadRecent()
        return inserted
    }

    func fetchRecent(limit: Int = 100) throws -> [Transcript] {
        try dbQueue.read { db in
            try Transcript
                .order(Column("createdAt").desc)
                .limit(limit)
                .fetchAll(db)
        }
    }

    func loadRecent(limit: Int = 100) throws {
        recent = try fetchRecent(limit: limit)
    }

    func prune(now: Date = Date(), calendar: Calendar = .current) throws {
        let cutoff = calendar.date(byAdding: .day, value: -30, to: now) ?? now.addingTimeInterval(-30 * 24 * 60 * 60)
        _ = try dbQueue.write { db in
            try Transcript.filter(Column("createdAt") < cutoff).deleteAll(db)
        }
        try loadRecent()
    }

    func todayWordCount(now: Date = Date(), calendar: Calendar = .current) throws -> Int {
        let start = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(24 * 60 * 60)
        return try dbQueue.read { db in
            try Int.fetchOne(
                db,
                sql: "SELECT COALESCE(SUM(wordCount), 0) FROM transcripts WHERE createdAt >= ? AND createdAt < ?",
                arguments: [start, end]
            ) ?? 0
        }
    }

    func lastSevenDailyTotals(now: Date = Date(), calendar: Calendar = .current) throws -> [(Date, Int)] {
        let today = calendar.startOfDay(for: now)
        return try dbQueue.read { db in
            try (0..<7).reversed().map { offset in
                let day = calendar.date(byAdding: .day, value: -offset, to: today) ?? today
                let next = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(24 * 60 * 60)
                let count = try Int.fetchOne(
                    db,
                    sql: "SELECT COALESCE(SUM(wordCount), 0) FROM transcripts WHERE createdAt >= ? AND createdAt < ?",
                    arguments: [day, next]
                ) ?? 0
                return (day, count)
            }
        }
    }

    func copy(_ transcript: Transcript) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(transcript.text, forType: .string)
    }
}
