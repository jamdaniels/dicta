import Testing
@testable import Dicta

struct CustomWordsTests {
    @Test func parsingKeepsOneCleanTermPerLine() {
        #expect(CustomWords.parse(" Zephyrix \r\n\n Kasimir   Dworzak\nZephyrix\n") == ["Zephyrix", "Kasimir Dworzak"])
    }

    /// Providers reject the whole request when one term is over their limits.
    @Test func termsThatProvidersRejectAreReported() {
        #expect(CustomWords.problem(with: ["Zephyrix", "one two three four five", String(repeating: "x", count: 50)]) == nil)
        #expect(CustomWords.problem(with: [String(repeating: "x", count: 51)]) != nil)
        #expect(CustomWords.problem(with: ["one two three four five six"]) != nil)
        #expect(CustomWords.problem(with: ["a[b]"]) != nil)
        #expect(CustomWords.problem(with: (0...100).map { "term\($0)" }) != nil)
    }
}
