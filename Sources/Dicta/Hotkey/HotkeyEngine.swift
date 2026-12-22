import Foundation

/// Turns raw hotkey presses into recording commands.
///
/// Recording starts on the very first key-down so the app reacts instantly.
/// What the press *means* is decided afterwards, while audio is already being
/// captured: held past the double-press window it is push-to-talk, pressed
/// twice it continues hands-free, and a lone tap is discarded.
struct HotkeyEngine {
    enum Output: Equatable {
        case startRecording
        case stopAndTranscribe
        case cancelRecording
    }

    private enum Mode: Equatable {
        case idle
        case pressed(Date)
        /// Released quickly; still recording until a second press or `timeout`.
        case pendingSecondPress
        case handsFree
        case canceled
    }

    let doublePressWindow: TimeInterval = 0.350
    private var mode: Mode = .idle

    /// True after a quick tap; the caller must then call `timeout()` once
    /// `doublePressWindow` has passed.
    var isAwaitingSecondPress: Bool { mode == .pendingSecondPress }

    mutating func keyDown(now: Date) -> [Output] {
        switch mode {
        case .idle:
            mode = .pressed(now)
            return [.startRecording]
        case .pendingSecondPress:
            mode = .handsFree
            return []
        case .handsFree:
            mode = .idle
            return [.stopAndTranscribe]
        case .pressed, .canceled:
            return []
        }
    }

    mutating func keyUp(now: Date) -> [Output] {
        switch mode {
        case let .pressed(down):
            if now.timeIntervalSince(down) >= doublePressWindow {
                mode = .idle
                return [.stopAndTranscribe]
            }
            mode = .pendingSecondPress
            return []
        case .canceled:
            mode = .idle
            return []
        case .idle, .pendingSecondPress, .handsFree:
            return []
        }
    }

    /// The double-press window closed without a second press.
    mutating func timeout() -> [Output] {
        guard mode == .pendingSecondPress else { return [] }
        mode = .idle
        return [.cancelRecording]
    }

    /// Another key went down while a modifier-only hotkey is held. Right after
    /// the press that means a shortcut such as Fn-Delete, not a dictation.
    mutating func otherKeyDown(now: Date) -> [Output] {
        guard case let .pressed(down) = mode,
              now.timeIntervalSince(down) < doublePressWindow else { return [] }
        mode = .canceled
        return [.cancelRecording]
    }

    /// Returns the engine to idle; call when recording ends outside the
    /// engine's control (e.g. the recorder auto-stops at max duration), so
    /// the next press starts a new cycle instead of acting as a stale stop.
    mutating func reset() {
        mode = .idle
    }

    mutating func escPressed() -> [Output] {
        switch mode {
        case .pressed:
            mode = .canceled
            return [.cancelRecording]
        case .pendingSecondPress, .handsFree:
            // The key is usually already up, so waiting for its release (as
            // .canceled does) would swallow the next press.
            mode = .idle
            return [.cancelRecording]
        case .idle, .canceled:
            return []
        }
    }
}
