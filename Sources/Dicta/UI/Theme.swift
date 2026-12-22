import SwiftUI

extension Color {
    /// The lavender from the top of the app icon's gradient
    /// (see script/generate_icon.swift). Also set as the app accent color
    /// via NSAccentColorName / Resources/Assets.xcassets.
    static let dictaLavender = Color(red: 0.42, green: 0.47, blue: 0.95)

    /// Heat map steps from few to many words. Busier days stand out more from
    /// the background, so they get darker in light mode and lighter in dark mode.
    static let heatMapSteps: [Color] = [
        Color(light: 0xD5D9FB, dark: 0x30345C),
        Color(light: 0xA9B1F5, dark: 0x474F94),
        Color(light: 0x7E89EF, dark: 0x6470CF),
        Color(light: 0x3B45B8, dark: 0xB9C0FF),
    ]

    private init(light: UInt32, dark: UInt32) {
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
