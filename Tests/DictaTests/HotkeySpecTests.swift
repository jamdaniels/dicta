import CoreGraphics
import Foundation
import Testing
@testable import Dicta

@Suite struct HotkeySpecTests {
    @Test func escapeCannotBeAssigned() {
        #expect(HotkeySpec(modifiers: [], keyCode: HotkeySpec.escapeKeyCode) == nil)
        #expect(HotkeySpec(modifiers: [.command], keyCode: HotkeySpec.escapeKeyCode) == nil)
    }

    @Test func refusesKeysThatTypeOrBelongToApps() {
        #expect(HotkeySpec(modifiers: [], keyCode: 9) == nil)
        #expect(HotkeySpec(modifiers: [.shift], keyCode: 9) == nil)
        #expect(HotkeySpec(modifiers: [.command], keyCode: 9) == nil)
        #expect(HotkeySpec(modifiers: [.option], keyCode: 49) != nil)
        #expect(HotkeySpec(modifiers: [.command, .shift], keyCode: 49) != nil)
        #expect(HotkeySpec(modifiers: [], keyCode: 96) != nil)
    }

    @Test func noticesOtherModifiersThanTheHotkey() {
        let leftShift: UInt64 = 0x2, leftCommand: UInt64 = 0x8, rightCommand: UInt64 = 0x10
        let hotkey: UInt16 = 54
        func isOther(_ bits: UInt64) -> Bool {
            HotkeySpec.isOtherModifierDown(than: hotkey, flags: CGEventFlags(rawValue: bits))
        }
        #expect(!isOther(rightCommand))
        #expect(isOther(rightCommand | leftShift))
        #expect(isOther(rightCommand | leftCommand))
        #expect(isOther(rightCommand | CGEventFlags.maskSecondaryFn.rawValue))
        #expect(!HotkeySpec.isOtherModifierDown(than: HotkeySpec.fnKeyCode, flags: .maskSecondaryFn))
    }

    @Test func codableRoundTripForFnAndCombo() throws {
        let values: [HotkeySpec] = [
            .fn,
            .modifiedKey(modifiers: [.command, .shift], keyCode: 49)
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

    @Test func namesHighFunctionKeys() {
        #expect(HotkeySpec.key(105).displayName == "F13")
        #expect(HotkeySpec.key(107).displayName == "F14")
        #expect(HotkeySpec.key(113).displayName == "F15")
        #expect(HotkeySpec.key(106).displayName == "F16")
        #expect(HotkeySpec.key(64).displayName == "F17")
        #expect(HotkeySpec.key(79).displayName == "F18")
        #expect(HotkeySpec.key(80).displayName == "F19")
        #expect(HotkeySpec.key(90).displayName == "F20")
    }
}
