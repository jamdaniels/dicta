import Foundation

struct HotkeyEngine {
    enum Output: Equatable {
        case startRecording
        case stopAndTranscribe
        case cancelRecording
    }

    private enum Mode: Equatable {
        case idle
        case pendingFirstTap(Date)
        case pressed(Date)
        case pushToTalk
        case handsFree
        case canceled
    }

    private let doublePressWindow: TimeInterval
    private var mode: Mode = .idle

    init(doublePressWindow: TimeInterval = 0.350) {
        self.doublePressWindow = doublePressWindow
    }

    mutating func keyDown(now: Date) -> [Output] {
        switch mode {
        case .idle:
            mode = .pressed(now)
            return []
        case let .pendingFirstTap(first) where now.timeIntervalSince(first) <= doublePressWindow:
            mode = .handsFree
            return [.startRecording]
        case .pendingFirstTap:
            mode = .pressed(now)
            return []
        case .handsFree:
            mode = .idle
            return [.stopAndTranscribe]
        case .pressed, .pushToTalk, .canceled:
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
            mode = .pendingFirstTap(now)
            return []
        case .pushToTalk:
            mode = .idle
            return [.stopAndTranscribe]
        case .canceled:
            mode = .idle
            return []
        case .idle, .pendingFirstTap, .handsFree:
            return []
        }
    }

    mutating func timeout(now: Date) -> [Output] {
        switch mode {
        case let .pressed(down) where now.timeIntervalSince(down) >= doublePressWindow:
            mode = .pushToTalk
            return [.startRecording]
        case let .pendingFirstTap(tap) where now.timeIntervalSince(tap) > doublePressWindow:
            mode = .idle
            return []
        default:
            return []
        }
    }

    /// Returns the engine to idle; call when recording ends outside the
    /// engine's control (e.g. the recorder auto-stops at max duration), so
    /// the next press starts a new cycle instead of acting as a stale stop.
    mutating func reset() {
        mode = .idle
    }

    mutating func escPressed(now: Date) -> [Output] {
        switch mode {
        case .pushToTalk:
            mode = .canceled
            return [.cancelRecording]
        case .handsFree:
            // The key is usually already up, so waiting for its release (as
            // .canceled does) would swallow the next press.
            mode = .idle
            return [.cancelRecording]
        case .pressed:
            mode = .canceled
            return []
        default:
            return []
        }
    }
}
