import SwiftUI

/// For buttons without a background: the icon or label gets stronger on hover
/// (lighter in dark mode, darker in light mode) and dims while pressed.
struct HoverButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Content(configuration: configuration)
    }

    private struct Content: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .foregroundStyle(style)
                .contentShape(Rectangle())
                .onHover { isHovered = $0 }
        }

        private var style: HierarchicalShapeStyle {
            if !isEnabled || configuration.isPressed { return .tertiary }
            return isHovered ? .primary : .secondary
        }
    }
}

extension ButtonStyle where Self == HoverButtonStyle {
    static var hover: HoverButtonStyle { HoverButtonStyle() }
}
