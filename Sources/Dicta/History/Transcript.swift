import Foundation
import GRDB

struct Transcript: Codable, FetchableRecord, PersistableRecord, Identifiable, Equatable {
    static let databaseTableName = "transcripts"

    var id: Int64?
    var createdAt: Date
    var text: String
    var rawText: String?
    var wordCount: Int
    var durationSec: Double
    /// Name of the saved audio in the recordings folder; nil when there is none.
    var audioFileName: String?

    init(
        id: Int64? = nil,
        createdAt: Date = Date(),
        text: String,
        rawText: String? = nil,
        wordCount: Int? = nil,
        durationSec: Double,
        audioFileName: String? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.text = text
        self.rawText = rawText
        self.wordCount = wordCount ?? Self.countWords(in: text)
        self.durationSec = durationSec
        self.audioFileName = audioFileName
    }

    static func countWords(in text: String) -> Int {
        text.split(whereSeparator: \.isWhitespace).count
    }

    mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
