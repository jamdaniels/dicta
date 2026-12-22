import Foundation
import Testing
@testable import Dicta

@Suite struct HotkeyEngineTests {
    @Test func holdReleaseStartsAndStops() {
        var engine = HotkeyEngine()
        let start = Date()
        #expect(engine.keyDown(now: start) == [])
        #expect(engine.timeout(now: start.addingTimeInterval(0.36)) == [.startRecording])
        #expect(engine.keyUp(now: start.addingTimeInterval(0.7)) == [.stopAndTranscribe])
    }

    @Test func doublePressTogglesOnAndOff() {
        var engine = HotkeyEngine()
        let t = Date()
        #expect(engine.keyDown(now: t) == [])
        #expect(engine.keyUp(now: t.addingTimeInterval(0.05)) == [])
        #expect(engine.keyDown(now: t.addingTimeInterval(0.2)) == [.startRecording])
        #expect(engine.keyDown(now: t.addingTimeInterval(0.5)) == [.stopAndTranscribe])
    }

    @Test func singleShortTapDoesNothing() {
        var engine = HotkeyEngine()
        let t = Date()
        #expect(engine.keyDown(now: t) == [])
        #expect(engine.keyUp(now: t.addingTimeInterval(0.04)) == [])
        #expect(engine.timeout(now: t.addingTimeInterval(0.5)) == [])
    }

    @Test func resetAfterExternalStopAllowsNewCycle() {
        var engine = HotkeyEngine()
        let t = Date()
        _ = engine.keyDown(now: t)
        _ = engine.keyUp(now: t.addingTimeInterval(0.05))
        #expect(engine.keyDown(now: t.addingTimeInterval(0.2)) == [.startRecording])
        // Recording ends outside the engine (auto-stop at max duration).
        engine.reset()
        // The next press must start a new cycle, not act as a hands-free stop.
        #expect(engine.keyDown(now: t.addingTimeInterval(1.0)) == [])
        #expect(engine.timeout(now: t.addingTimeInterval(1.4)) == [.startRecording])
    }

    @Test func escapeCancelsRecording() {
        var engine = HotkeyEngine()
        let t = Date()
        _ = engine.keyDown(now: t)
        _ = engine.timeout(now: t.addingTimeInterval(0.36))
        #expect(engine.escPressed(now: t.addingTimeInterval(0.5)) == [.cancelRecording])
    }

    @Test func escapeWhileIdleProducesNoOutputs() {
        var engine = HotkeyEngine()
        #expect(engine.escPressed(now: Date()) == [])
    }

    @Test func escapeDuringHandsFreeCancels() {
        var engine = HotkeyEngine()
        let t = Date()
        _ = engine.keyDown(now: t)
        _ = engine.keyUp(now: t.addingTimeInterval(0.05))
        _ = engine.keyDown(now: t.addingTimeInterval(0.2))   // double-press → hands-free
        #expect(engine.escPressed(now: t.addingTimeInterval(0.5)) == [.cancelRecording])
        // The very next hold must start a new dictation.
        #expect(engine.keyDown(now: t.addingTimeInterval(1.0)) == [])
        #expect(engine.timeout(now: t.addingTimeInterval(1.4)) == [.startRecording])
    }

    @Test func escapeWhilePressedPassesThroughButCancelsPendingPress() {
        var engine = HotkeyEngine()
        let t = Date()
        _ = engine.keyDown(now: t)
        #expect(engine.escPressed(now: t.addingTimeInterval(0.1)) == [])
        // The canceled press must not start a recording on timeout.
        #expect(engine.timeout(now: t.addingTimeInterval(0.4)) == [])
    }
}
