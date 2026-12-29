import AppKit
import Foundation

final class EventTapMonitor {
    var onHotkeyDown: (() -> Void)?
    var onHotkeyUp: (() -> Void)?
    /// Another key was pressed while a modifier-only hotkey is held, e.g. the
    /// Delete in Fn-Delete or the Shift in Shift-Command. The event still
    /// reaches the frontmost app.
    var onOtherKeyDown: (() -> Void)?
    /// Called on the main thread from the tap callback. Returns true when the
    /// Esc press canceled an active dictation and must not reach the frontmost
    /// app; false lets the event pass through untouched.
    var onEscape: (() -> Bool)?
    /// Called on the main thread from the tap callback when the user presses
    /// the paste shortcut, before the frontmost app receives it.
    var onUserPaste: (() -> Void)?

    /// While true, events pass through without triggering the hotkey
    /// (used while Settings is capturing a new shortcut).
    var isSuspended = false {
        didSet {
            // If capture begins while a shortcut is held, its physical release
            // is intentionally passed through. End our logical press now so it
            // cannot remain stuck after capture finishes.
            if isSuspended, !oldValue {
                swallowingEscape = false
                releaseActiveHotkey()
            }
        }
    }

    private var specs: [HotkeySpec] = [.defaultHotkey]
    private var eventTap: CFMachPort?
    /// The hotkey currently held down, if any. Only this hotkey's release
    /// fires `onHotkeyUp`, so binding several hotkeys never crosses wires.
    private var activeSpec: HotkeySpec?
    /// True after `onOtherKeyDown` canceled the current modifier-only press.
    private var activeSpecCanceled = false
    /// Swallows autorepeat and keyUp after an Escape canceled a dictation so
    /// holding Esc doesn't leak into the frontmost app.
    private var swallowingEscape = false

    func update(specs: [HotkeySpec]) {
        releaseActiveHotkey()
        self.specs = specs
    }

    /// Returns whether it is listening.
    func start() -> Bool {
        guard eventTap == nil else { return true }
        let mask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let monitor = Unmanaged<EventTapMonitor>.fromOpaque(refcon).takeUnretainedValue()
            return monitor.handle(type: type, event: event)
        }
        eventTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        )
        guard let eventTap else {
            AppLog.app.error("event tap creation failed; Accessibility or Input Monitoring not granted yet")
            return false
        }
        let runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, eventTap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: eventTap, enable: true)
        return true
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if (type == .tapDisabledByTimeout || type == .tapDisabledByUserInput), let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: true)
            // The release may have gone by while the tap was off; without this
            // the hotkey would stay logically held.
            if let activeSpec, !activeSpec.isPhysicallyDown {
                releaseActiveHotkey()
            }
            if swallowingEscape, !CGEventSource.keyState(.hidSystemState, key: HotkeySpec.escapeKeyCode) {
                swallowingEscape = false
            }
            return Unmanaged.passUnretained(event)
        }
        let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        if type == .keyDown, event.flags.contains(.maskCommand), PastePolicy.isUserPaste(
            keyCode: keyCode,
            pasteKeyCode: KeyboardLayout.pasteKeyCode(),
            flags: event.flags,
            sourceUserData: event.getIntegerValueField(.eventSourceUserData)
        ) {
            onUserPaste?()
        }
        if isSuspended {
            return Unmanaged.passUnretained(event)
        }

        switch type {
        case .flagsChanged:
            handleFlags(event)
        case .keyDown:
            let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            if keyCode == HotkeySpec.escapeKeyCode {
                if swallowingEscape, isRepeat { return nil }
                if !isRepeat, onEscape?() == true {
                    swallowingEscape = true
                    return nil
                }
                swallowingEscape = false
                break
            }
            // While a key hotkey is held, swallow autorepeat events so they
            // neither retrigger the engine nor type into the focused app.
            if let activeSpec, keyCode == activeSpec.keyCode { return nil }
            // Also allow a modified-key hotkey (e.g. ⌥Space) to take over when
            // its modifier alone (e.g. Right ⌥) is also bound.
            if activeSpec == nil || activeSpec?.keyCode == nil, !isRepeat,
               let match = specs.first(where: { $0.matches(keyCode: keyCode, flags: event.flags) }) {
                if activeSpec == nil {
                    activeSpec = match
                    activeSpecCanceled = false
                    onHotkeyDown?()
                } else if activeSpecCanceled {
                    onHotkeyUp?()
                    activeSpec = match
                    activeSpecCanceled = false
                    onHotkeyDown?()
                } else {
                    activeSpec = match
                }
                return nil
            }
            if let activeSpec, activeSpec.keyCode == nil {
                activeSpecCanceled = true
                onOtherKeyDown?()
            }
        case .keyUp:
            if keyCode == HotkeySpec.escapeKeyCode, swallowingEscape {
                swallowingEscape = false
                return nil
            }
            // Match the key code alone: modifiers are often released before
            // the key itself, so flags may no longer match the spec here.
            if let activeSpec, keyCode == activeSpec.keyCode {
                self.activeSpec = nil
                activeSpecCanceled = false
                onHotkeyUp?()
                return nil
            }
        default:
            break
        }
        return Unmanaged.passUnretained(event)
    }

    private func handleFlags(_ event: CGEvent) {
        // A modifier-only hotkey is already held: only its own release ends the
        // session.
        if let activeSpec {
            if let isDown = modifierDown(for: activeSpec, event: event), !isDown {
                self.activeSpec = nil
                activeSpecCanceled = false
                onHotkeyUp?()
            } else if let code = activeSpec.modifierKeyCode,
                      HotkeySpec.isOtherModifierDown(than: code, flags: event.flags) {
                activeSpecCanceled = true
                onOtherKeyDown?()
            }
            return
        }
        // Only the key's own press starts a dictation, not another modifier's
        // release while it is held.
        let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        guard !HotkeySpec.isOtherModifierDown(than: keyCode, flags: event.flags) else { return }
        for spec in specs where spec.modifierKeyCode == keyCode && modifierDown(for: spec, event: event) == true {
            activeSpec = spec
            activeSpecCanceled = false
            onHotkeyDown?()
            return
        }
    }

    /// Whether `spec` (a modifier-only hotkey) is currently held, given this
    /// flagsChanged event, or nil if the event doesn't bear on `spec`.
    private func modifierDown(for spec: HotkeySpec, event: CGEvent) -> Bool? {
        switch spec {
        case .fn:
            return event.flags.contains(.maskSecondaryFn)
        case let .modifierKey(code):
            guard UInt16(event.getIntegerValueField(.keyboardEventKeycode)) == code else { return nil }
            return HotkeySpec.isModifierKeyDown(code, flags: event.flags)
        default:
            return nil
        }
    }

    private func releaseActiveHotkey() {
        guard activeSpec != nil else { return }
        activeSpec = nil
        activeSpecCanceled = false
        onHotkeyUp?()
    }
}
