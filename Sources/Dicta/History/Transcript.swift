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
        createdAt: Date = Date(),
        text: String,
        rawText: String? = nil,
        durationSec: Double,
        audioFileName: String? = nil
    ) {
        self.createdAt = createdAt
        self.text = text
        self.rawText = rawText
        self.wordCount = Self.countWords(in: text)
        self.durationSec = durationSec
        self.audioFileName = audioFileName
    }

    static func countWords(in text: String) -> Int {
        text.split(whereSeparator: \.isWhitespace).count
    }
}
