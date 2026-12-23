import SwiftUI

extension Shape {
    /// Fills the shape so it looks slightly pushed in, like a rubber button: a
    /// little darker in the middle and lighter toward its edges.
    func pressedFill(_ color: Color, depth: CGFloat = 5) -> some View {
        fill(
            color.shaded(light: (1.12, 0.95), dark: (1, 0.89))
                .shadow(.inner(color: color.shaded(light: (0.8, 1.08), dark: (0.85, 1.2)), radius: depth))
        )
    }
}

private extension Color {
    typealias Shade = (saturation: CGFloat, brightness: CGFloat)

    /// Another shade of the same hue. Light mode's pale colors turn muddy when
    /// darkened as much as in dark mode, so each mode has its own factors.
    func shaded(light: Shade, dark: Shade) -> Color {
        let base = NSColor(self)
        return Color(nsColor: NSColor(name: nil) { appearance in
            let factors = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            var shade = base
            appearance.performAsCurrentDrawingAppearance {
                guard let color = base.usingColorSpace(.sRGB) else { return }
                shade = NSColor(
                    colorSpace: .sRGB,
                    hue: color.hueComponent,
                    saturation: min(1, color.saturationComponent * factors.saturation),
                    brightness: min(1, color.brightnessComponent * factors.brightness),
                    alpha: color.alphaComponent
                )
            }
            return shade
        })
    }
}
