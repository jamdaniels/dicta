import AppKit
import SwiftUI

/// A click-to-record shortcut keycap: shows one bound hotkey, and on click
/// captures the next key combination (or the Fn key) pressed. A `nil` spec is a
/// brand-new slot that starts capturing immediately.
struct HotkeyRecorderField: View {
    @EnvironmentObject private var state: AppState

    /// The hotkey this field shows, or nil for an uncommitted new slot.
    let spec: HotkeySpec?
    /// Whether the remove (✕) affordance is offered.
    var canRemove = false
    let onCapture: (HotkeySpec) -> Void
    var onRemove: () -> Void = {}

    @State private var monitor: Any?
    @State private var pendingModifierKeyCode: UInt16?
    /// The last keys pressed can't be a hotkey.
    @State private var wasRejected = false

    private var isRecording: Bool { monitor != nil }

    var body: some View {
        HStack(spacing: 6) {
            keycap
            if isRecording {
                Button {
                    stopRecording()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.hover)
                .help("Cancel (Esc)")
                .accessibilityLabel("Cancel shortcut recording")
            } else if canRemove {
                Button {
                    onRemove()
                } label: {
                    Image(systemName: "minus.circle.fill")
                }
                .buttonStyle(.hover)
                .help("Remove this hotkey")
                .accessibilityLabel("Remove shortcut \(spec?.displayName ?? "")")
            }
        }
        .onAppear { if spec == nil { startRecording() } }
        .onDisappear { stopRecording() }
        // The global hotkey is off while recording, so don't leave it that way.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            stopRecording()
        }
    }

    private var keycap: some View {
        Button {
            isRecording ? stopRecording() : startRecording()
        } label: {
            Text(label)
                .textSelection(.disabled)
                .lineLimit(1)
                .fixedSize()
                .font(.system(.body, design: .rounded).weight(.medium))
                .foregroundStyle(isRecording || spec == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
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
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isRecording ? "Cancel shortcut recording" : "Change shortcut \(spec?.displayName ?? "")")
        .help(isRecording ? "Cancel shortcut recording" : "Click to record a different shortcut")
    }

    private var label: String {
        if isRecording { return wasRejected ? "Add ⌃ or ⌥" : "Press keys…" }
        if let spec { return spec.displayName }
        return "Set a shortcut…"
    }

    private func startRecording() {
        // Don't start a second capture while another field is already recording.
        guard monitor == nil, !state.isCapturingHotkey else { return }
        state.isCapturingHotkey = true
        wasRejected = false
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            handle(event) ? nil : event
        }
    }

    private func stopRecording() {
        // A new slot that never captured anything should disappear on cancel.
        if endCapture(), spec == nil { onRemove() }
    }

    private func commit(_ newSpec: HotkeySpec) {
        if endCapture() { onCapture(newSpec) }
    }

    /// Only the field that owns the local monitor may end global capture.
    /// Other fields also receive onDisappear and must not unsuspend the tap.
    private func endCapture() -> Bool {
        guard let monitor else { return false }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        pendingModifierKeyCode = nil
        state.isCapturingHotkey = false
        return true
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
            if let newSpec = HotkeySpec(modifiers: .init(event.cgFlags), keyCode: event.keyCode) {
                commit(newSpec)
            } else {
                wasRejected = true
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
                commit(pending == HotkeySpec.fnKeyCode ? .fn : .modifierKey(pending))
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
        return HotkeySpec.isModifierKeyDown(event.keyCode, flags: event.cgFlags) ?? false
    }
}

private extension NSEvent {
    /// Both flag types use the same bits.
    var cgFlags: CGEventFlags { CGEventFlags(rawValue: UInt64(modifierFlags.rawValue)) }
}
