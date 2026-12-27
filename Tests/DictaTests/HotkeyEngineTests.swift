import Foundation
import Testing
@testable import Dicta

@Suite struct HotkeyEngineTests {
    private let t = Date()

    @Test func holdStartsOnPressAndStopsOnRelease() {
        var engine = HotkeyEngine()
        #expect(engine.keyDown(now: t) == [.startRecording])
        #expect(engine.keyUp(now: t.addingTimeInterval(0.7)) == [.stopAndTranscribe])
        #expect(engine.keyDown(now: t.addingTimeInterval(1)) == [.startRecording])
    }

    @Test func doublePressKeepsRecordingUntilNextPress() {
        var engine = HotkeyEngine()
        #expect(engine.keyDown(now: t) == [.startRecording])
        #expect(engine.keyUp(now: t.addingTimeInterval(0.05)) == [])
        #expect(engine.isAwaitingSecondPress)
        #expect(engine.keyDown(now: t.addingTimeInterval(0.2)) == [])
        #expect(engine.keyUp(now: t.addingTimeInterval(0.25)) == [])
        #expect(engine.timeout() == [])
        #expect(engine.keyDown(now: t.addingTimeInterval(60)) == [.stopAndTranscribe])
        #expect(engine.keyUp(now: t.addingTimeInterval(60.1)) == [])
        #expect(engine.keyDown(now: t.addingTimeInterval(61)) == [.startRecording])
    }

    @Test func singleShortTapIsDiscarded() {
        var engine = HotkeyEngine()
        _ = engine.keyDown(now: t)
        _ = engine.keyUp(now: t.addingTimeInterval(0.04))
        #expect(engine.timeout() == [.cancelRecording])
        #expect(engine.keyDown(now: t.addingTimeInterval(1)) == [.startRecording])
    }

    @Test func resetAfterExternalStopAllowsNewCycle() {
        var engine = HotkeyEngine()
        _ = engine.keyDown(now: t)
        _ = engine.keyUp(now: t.addingTimeInterval(0.05))
        _ = engine.keyDown(now: t.addingTimeInterval(0.2))
        // Recording ends outside the engine (auto-stop at max duration).
        engine.reset()
        // The next press must start a new cycle, not act as a hands-free stop.
        #expect(engine.keyDown(now: t.addingTimeInterval(1)) == [.startRecording])
    }

    @Test func escapeWhileHoldingCancelsAndIgnoresRelease() {
        var engine = HotkeyEngine()
        _ = engine.keyDown(now: t)
        #expect(engine.escPressed() == [.cancelRecording])
        #expect(engine.keyUp(now: t.addingTimeInterval(0.7)) == [])
        #expect(engine.keyDown(now: t.addingTimeInterval(1)) == [.startRecording])
    }

    @Test func escapeWhileIdleProducesNoOutputs() {
        var engine = HotkeyEngine()
        #expect(engine.escPressed() == [])
    }

    @Test func escapeDuringHandsFreeCancels() {
        var engine = HotkeyEngine()
        _ = engine.keyDown(now: t)
        _ = engine.keyUp(now: t.addingTimeInterval(0.05))
        _ = engine.keyDown(now: t.addingTimeInterval(0.2))
        _ = engine.keyUp(now: t.addingTimeInterval(0.25))
        #expect(engine.escPressed() == [.cancelRecording])
        // The very next press must start a new dictation.
        #expect(engine.keyDown(now: t.addingTimeInterval(1)) == [.startRecording])
    }

    @Test func otherKeyCancelsOnlyRightAfterPress() {
        var shortcut = HotkeyEngine()
        _ = shortcut.keyDown(now: t)
        #expect(shortcut.otherKeyDown(now: t.addingTimeInterval(0.1)) == [.cancelRecording])
        #expect(shortcut.keyUp(now: t.addingTimeInterval(0.2)) == [])

        var dictation = HotkeyEngine()
        _ = dictation.keyDown(now: t)
        #expect(dictation.otherKeyDown(now: t.addingTimeInterval(1)) == [])
        #expect(dictation.keyUp(now: t.addingTimeInterval(2)) == [.stopAndTranscribe])
    }
}
