import AppKit
import SwiftUI

/// A magnifying glass that turns into a search field when clicked. Not
/// `searchable`, whose field pushes the tabs aside when it becomes active.
struct ToolbarSearch: View {
    @Binding var text: String
    let prompt: String
    @State private var isExpanded = false
    @State private var isFocused = false
    @State private var isHovered = false
    @State private var focusRequest = 0
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.controlActiveState) private var controlActiveState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            Button {
                setExpanded(true)
                focusRequest += 1
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: isExpanded ? 13 : 16.5, weight: isExpanded ? .regular : .medium))
                    .foregroundStyle(isExpanded ? .secondary : .primary)
                    .frame(width: isExpanded ? 32 : 36, height: 36)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .keyboardShortcut("f")
            .accessibilityLabel(prompt)
            .help(prompt)
            if isExpanded {
                Group {
                    SearchField(text: $text, isFocused: $isFocused, focusRequest: focusRequest, prompt: prompt, onClose: close)
                    if !text.isEmpty {
                        Button("Clear", systemImage: "xmark.circle.fill", action: close)
                            .labelStyle(.iconOnly)
                            .buttonStyle(.hover)
                            .help("Clear search")
                            .padding(.horizontal, 8)
                    }
                }
                .transition(.asymmetric(insertion: .opacity, removal: .identity))
            }
        }
        // Expanded, it fits beside the centered tabs in the smallest window.
        .modifier(AnimatedWidth(width: isExpanded ? 180 : 36))
        .background {
            // The toolbar's glass doesn't react to the pointer for a custom view
            // like this one, so light it up as much as Finder's search button.
            if isHovered, !isExpanded {
                Capsule().fill(.primary.opacity(colorScheme == .dark ? 0.12 : 0.06))
            }
        }
        .onHover { isHovered = $0 }
        .overlay {
            // Inside the edge, because the toolbar clips to the glass. The field's
            // own focus ring would only go around the text.
            if isFocused, controlActiveState == .key {
                Capsule()
                    .strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 3)
                    .allowsHitTesting(false)
                    .transition(.asymmetric(insertion: .opacity, removal: .identity))
            }
        }
    }

    private func close() {
        text = ""
        isFocused = false
        setExpanded(false)
    }

    private func setExpanded(_ expanded: Bool) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) { isExpanded = expanded }
    }
}

/// Lays out every step of the width, so the toolbar's glass grows along.
private struct AnimatedWidth: ViewModifier, Animatable {
    var width: CGFloat

    nonisolated var animatableData: CGFloat {
        get { width }
        set { width = newValue }
    }

    func body(content: Content) -> some View {
        content.frame(width: width, alignment: .leading).clipped()
    }
}

/// An AppKit field because SwiftUI's focus state doesn't reach toolbar items.
private struct SearchField: NSViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    let focusRequest: Int
    let prompt: String
    /// Called when the field is left empty, or on Escape.
    let onClose: () -> Void

    func makeNSView(context: Context) -> NSTextField {
        let field = FocusedTextField()
        field.onFocus = { withAnimation(.smooth(duration: 0.2)) { isFocused = true } }
        field.placeholderString = prompt
        field.stringValue = text
        field.delegate = context.coordinator
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        field.lineBreakMode = .byTruncatingTail
        // The toolbar draws the glass around it.
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
        if context.coordinator.lastFocusRequest != focusRequest {
            context.coordinator.lastFocusRequest = focusRequest
            field.window?.makeFirstResponder(field)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: SearchField
        var lastFocusRequest: Int

        init(parent: SearchField) {
            self.parent = parent
            self.lastFocusRequest = parent.focusRequest
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            parent.isFocused = false
            guard let field = notification.object as? NSTextField, field.stringValue.isEmpty else { return }
            parent.onClose()
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.cancelOperation(_:)) {
                parent.onClose()
                return true
            }
            if selector == #selector(NSResponder.insertNewline(_:)) {
                return true
            }
            return false
        }
    }
}

private final class FocusedTextField: NSTextField {
    var onFocus: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onFocus?() }
        return accepted
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // The toolbar is still placing the field at this point.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self)
        }
    }
}
