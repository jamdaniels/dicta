import AppKit
import Foundation

final class EventTapMonitor {
    var onHotkeyDown: (() -> Void)?
    var onHotkeyUp: (() -> Void)?
    /// Another key was pressed while a modifier-only hotkey is held, e.g. the
    /// Delete in Fn-Delete. The event still reaches the frontmost app.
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
                releaseActiveHotkey()
            }
        }
    }

    private var specs: [HotkeySpec]
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    /// The hotkey currently held down, if any. Only this hotkey's release
    /// fires `onHotkeyUp`, so binding several hotkeys never crosses wires.
    private var activeSpec: HotkeySpec?

    init(specs: [HotkeySpec] = [.defaultHotkey]) {
        self.specs = HotkeySpec.normalized(specs)
    }

    func update(specs: [HotkeySpec]) {
        releaseActiveHotkey()
        self.specs = HotkeySpec.normalized(specs)
    }

    func start() {
        guard eventTap == nil else { return }
        let mask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
        let callback: CGEventTapCallBack = { proxy, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let monitor = Unmanaged<EventTapMonitor>.fromOpaque(refcon).takeUnretainedValue()
            return monitor.handle(proxy: proxy, type: type, event: event)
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
            return
        }
        runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, eventTap, 0)
        if let runLoopSource {
            CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        CGEvent.tapEnable(tap: eventTap, enable: true)
    }

    func stop() {
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        if let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: false)
        }
        self.eventTap = nil
        self.runLoopSource = nil
        activeSpec = nil
    }

    private func handle(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if (type == .tapDisabledByTimeout || type == .tapDisabledByUserInput), let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: true)
            // The release may have gone by while the tap was off; without this
            // the hotkey would stay logically held.
            if let activeSpec, !activeSpec.isPhysicallyDown {
                releaseActiveHotkey()
            }
            return Unmanaged.passUnretained(event)
        }
        if type == .keyDown, PastePolicy().isUserPaste(
            keyCode: UInt16(event.getIntegerValueField(.keyboardEventKeycode)),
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
            let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            if keyCode == HotkeySpec.escapeKeyCode {
                if onEscape?() == true { return nil }
                break
            }
            // While the hotkey is held, swallow autorepeat events so they
            // neither retrigger the engine nor type into the focused app.
            if let activeSpec {
                if keyCode == activeSpec.keyCode { return nil }
                if activeSpec.keyCode == nil { onOtherKeyDown?() }
            }
            let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            if activeSpec == nil, !isRepeat,
               let match = specs.first(where: { $0.matches(keyCode: keyCode, flags: event.flags) }) {
                activeSpec = match
                onHotkeyDown?()
                return nil
            }
        case .keyUp:
            let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            // Match the key code alone: modifiers are often released before
            // the key itself, so flags may no longer match the spec here.
            if let activeSpec, keyCode == activeSpec.keyCode {
                self.activeSpec = nil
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
        // session. Events from other modifiers aren't relevant to it.
        if let activeSpec {
            if let isDown = modifierDown(for: activeSpec, event: event), !isDown {
                self.activeSpec = nil
                onHotkeyUp?()
            }
            return
        }
        for spec in specs where modifierDown(for: spec, event: event) == true {
            activeSpec = spec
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
            guard UInt16(event.getIntegerValueField(.keyboardEventKeycode)) == code,
                  let bit = HotkeySpec.modifierKeyFlagBits[code] else { return nil }
            return event.flags.rawValue & bit != 0
        default:
            return nil
        }
    }

    private func releaseActiveHotkey() {
        guard activeSpec != nil else { return }
        activeSpec = nil
        onHotkeyUp?()
    }
}
