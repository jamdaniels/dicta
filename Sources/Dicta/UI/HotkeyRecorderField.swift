import AppKit
import SwiftUI

/// A click-to-record shortcut field: shows the current hotkey as a keycap,
/// and on click captures the next key combination (or the Fn key) pressed.
struct HotkeyRecorderField: View {
    @EnvironmentObject private var state: AppState
    @State private var isRecording = false
    @State private var monitor: Any?
    @State private var pendingModifierKeyCode: UInt16?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(isRecording ? "Press a key or combination…" : state.hotkeySpec.displayName)
                .textSelection(.disabled)
                .font(.system(.body, design: .rounded).weight(.medium))
                .foregroundStyle(isRecording ? .secondary : .primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7)
                        .fill(Color(nsColor: .controlBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7)
                        .strokeBorder(isRecording ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator), lineWidth: 1)
                )
                .contentShape(Rectangle())
                .onTapGesture { isRecording ? stopRecording() : startRecording() }

            Button(isRecording ? "Cancel" : "Change") {
                isRecording ? stopRecording() : startRecording()
            }

            if isRecording {
                Text("Esc to cancel")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .onDisappear { stopRecording() }
    }

    private func startRecording() {
        guard monitor == nil else { return }
        isRecording = true
        state.isCapturingHotkey = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            handle(event) ? nil : event
        }
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        isRecording = false
        pendingModifierKeyCode = nil
        state.isCapturingHotkey = false
    }

    /// Returns true when the event was consumed by the recorder.
    private func handle(_ event: NSEvent) -> Bool {
        switch event.type {
        case .keyDown:
            pendingModifierKeyCode = nil
            if event.keyCode == HotkeySpec.escapeKeyCode {
                stopRecording()
                return true
            }
            var modifiers: HotkeySpec.ModifierSet = []
            if event.modifierFlags.contains(.command) { modifiers.insert(.command) }
            if event.modifierFlags.contains(.option) { modifiers.insert(.option) }
            if event.modifierFlags.contains(.control) { modifiers.insert(.control) }
            if event.modifierFlags.contains(.shift) { modifiers.insert(.shift) }
            if let spec = try? HotkeySpec(modifiers: modifiers, keyCode: event.keyCode) {
                state.hotkeySpec = spec
                stopRecording()
            }
            return true
        case .flagsChanged:
            // A modifier alone is only captured on release, so pressing one on
            // the way to a combination (e.g. ⌘ before ⌘C) doesn't end recording.
            if isModifierDown(event) {
                pendingModifierKeyCode = event.keyCode
                return true
            }
            if let pending = pendingModifierKeyCode, pending == event.keyCode {
                state.hotkeySpec = pending == HotkeySpec.fnKeyCode ? .fn : .modifierKey(pending)
                stopRecording()
                return true
            }
            pendingModifierKeyCode = nil
            return false
        default:
            return false
        }
    }

    /// Whether this flagsChanged event is the press (vs. release) of the
    /// modifier key it reports, using device-specific flag bits to tell
    /// left and right variants apart.
    private func isModifierDown(_ event: NSEvent) -> Bool {
        if event.keyCode == HotkeySpec.fnKeyCode {
            return event.modifierFlags.contains(.function)
        }
        guard let bit = HotkeySpec.modifierKeyFlagBits[event.keyCode] else { return false }
        return UInt64(event.modifierFlags.rawValue) & bit != 0
    }
}
