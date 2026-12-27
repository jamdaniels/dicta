import AppKit

enum AboutPanel {
    /// The standard panel, with the licenses of everything Dicta includes.
    @MainActor static func show() {
        let notices = Bundle.main.url(forResource: "ThirdPartyNotices", withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        let credits = NSAttributedString(string: notices, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.labelColor,
        ])
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }
}
