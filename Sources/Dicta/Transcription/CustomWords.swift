import Foundation

/// The user's names and terms, which the models that support it recognize better.
enum CustomWords {
    /// The strictest limits of all providers, which reject requests beyond them.
    /// Longer lists also cost extra with ElevenLabs.
    static let maximumCount = 100
    private static let maximumLength = 50
    private static let maximumWordsPerTerm = 5
    private static let unsupportedCharacters = CharacterSet(charactersIn: "<>{}[]\\")

    /// One term per line, without empty lines and repetitions.
    static func parse(_ text: String) -> [String] {
        var seen: Set<String> = []
        return text.components(separatedBy: .newlines)
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// Why the providers wouldn't accept these terms.
    static func problem(with terms: [String]) -> String? {
        if terms.count > maximumCount { return "Use at most \(maximumCount) lines" }
        if let term = terms.first(where: { $0.unicodeScalars.count > maximumLength }) {
            return "\u{201C}\(term.prefix(20))…\u{201D} is longer than \(maximumLength) characters"
        }
        if let term = terms.first(where: { $0.split(separator: " ").count > maximumWordsPerTerm }) {
            return "\u{201C}\(term)\u{201D} has more than \(maximumWordsPerTerm) words"
        }
        if terms.contains(where: { $0.rangeOfCharacter(from: unsupportedCharacters) != nil }) {
            return "These characters aren't supported: < > { } [ ] \\"
        }
        return nil
    }
}
