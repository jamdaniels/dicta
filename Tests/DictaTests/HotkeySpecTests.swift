import Foundation
import Testing
@testable import Dicta

@Suite struct HotkeySpecTests {
    @Test func escapeCannotBeAssigned() {
        do {
            _ = try HotkeySpec(singleKey: HotkeySpec.escapeKeyCode)
            Issue.record("Escape should not be assignable")
        } catch {
            #expect(error as? HotkeySpecError == .escapeNotAssignable)
        }

        do {
            _ = try HotkeySpec(modifiers: [.command], keyCode: HotkeySpec.escapeKeyCode)
            Issue.record("Escape should not be assignable with modifiers")
        } catch {
            #expect(error as? HotkeySpecError == .escapeNotAssignable)
        }
    }

    @Test func codableRoundTripForFnAndCombo() throws {
        let values: [HotkeySpec] = [
            .fn,
            try HotkeySpec(modifiers: [.command, .shift], keyCode: 49)
        ]

        for value in values {
            let data = try JSONEncoder().encode(value)
            let decoded = try JSONDecoder().decode(HotkeySpec.self, from: data)
            #expect(decoded == value)
        }
    }

    @Test func normalizationRemovesDuplicatesLimitsCountAndKeepsDefault() {
        #expect(HotkeySpec.normalized([]) == [.fn])
        #expect(HotkeySpec.normalized([.fn, .fn, .key(49)]) == [.fn, .key(49)])
        #expect(HotkeySpec.normalized([.fn, .key(49), .key(36)]) == [.fn, .key(49)])
    }
}
