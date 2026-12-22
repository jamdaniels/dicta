import SwiftUI

extension Color {
    /// The lavender from the top of the app icon's gradient
    /// (see script/generate_icon.swift). Also set as the app accent color
    /// via NSAccentColorName / Resources/Assets.xcassets.
    static let dictaLavender = Color(red: 0.42, green: 0.47, blue: 0.95)

    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(
                srgbRed: CGFloat(hex >> 16 & 0xFF) / 255,
                green: CGFloat(hex >> 8 & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        })
    }
}
