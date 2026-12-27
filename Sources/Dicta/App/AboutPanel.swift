import AppKit

enum AboutPanel {
    /// The standard panel with a few short lines. The full license texts ship
    /// in the app as ThirdPartyNotices.txt.
    @MainActor static func show() {
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }

    private static var credits: NSAttributedString {
        let text = """
        [MIT License](https://github.com/jamdaniels/dicta/blob/main/LICENSE) · [GitHub](https://github.com/jamdaniels/dicta)

        [Cohere](https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano) model: Apache 2.0
        [Parakeet](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) model: CC BY 4.0
        """
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard let markdown = try? AttributedString(markdown: text, options: options) else { return NSAttributedString() }
        let credits = NSMutableAttributedString(markdown)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        credits.addAttributes([
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: paragraph,
        ], range: NSRange(location: 0, length: credits.length))
        return credits
    }
}
