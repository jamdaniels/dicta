import SwiftUI

/// An orange tile with embers that wander around its edge and cast a soft,
/// flickering glow.
struct BurningTile: View {
    let cornerRadius: CGFloat
    /// Keeps several burning tiles from moving in step.
    var phase: Double = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let fill = Color(light: 0xF08A42, dark: 0xD9783F)
    private static let ember = Color(light: 0xFFD27A, dark: 0xFFE0A8)
    private static let glow = Color(light: 0xFF7A1F, dark: 0xFF8A3D)

    var body: some View {
        // Outside the timelines, so the shaded face isn't redrawn every frame.
        shape
            .pressedFill(Self.fill)
            .background {
                animated { time in
                    // Two sines that never line up, so the glow doesn't visibly repeat.
                    let flicker = 0.75 + 0.15 * sin(time * 2.3) + 0.1 * sin(time * 5.9)
                    ZStack {
                        shape.fill(Self.glow).opacity(0.3)
                        shape.stroke(flames(Self.glow, at: time), lineWidth: 5)
                    }
                    .blur(radius: 5)
                    .opacity(flicker)
                }
            }
            .overlay {
                animated { time in
                    shape
                        .strokeBorder(flames(Self.ember, at: time), lineWidth: 2)
                        .blur(radius: 0.6)
                }
            }
    }

    private func animated(@ViewBuilder _ content: @escaping (Double) -> some View) -> some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
            content(reduceMotion ? phase : context.date.timeIntervalSinceReferenceDate + phase)
        }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: cornerRadius) }

    /// One long and one short flame, circling the tile about every 5 seconds.
    private func flames(_ color: Color, at time: Double) -> AngularGradient {
        let short = 0.45 + 0.2 * sin(time * 1.7)
        return AngularGradient(
            stops: [
                .init(color: color.opacity(0), location: 0),
                .init(color: color.opacity(0.9), location: 0.3),
                .init(color: color.opacity(0), location: 0.42),
                .init(color: color.opacity(short), location: 0.72),
                .init(color: color.opacity(0), location: 0.85),
                .init(color: color.opacity(0), location: 1),
            ],
            center: .center,
            angle: .degrees((time * 70).truncatingRemainder(dividingBy: 360))
        )
    }
}
