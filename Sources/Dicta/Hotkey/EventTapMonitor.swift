import AppKit
import Foundation

final class EventTapMonitor {
    var onHotkeyDown: (() -> Void)?
    var onHotkeyUp: (() -> Void)?
    var onEscape: (() -> Void)?

    /// While true, events pass through without triggering the hotkey
    /// (used while Settings is capturing a new shortcut).
    var isSuspended = false

    private var spec: HotkeySpec
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var fnWasDown = false
    private var keyIsDown = false

    init(spec: HotkeySpec = .defaultHotkey) {
        self.spec = spec
    }

    func update(spec: HotkeySpec) {
        self.spec = spec
        fnWasDown = false
        keyIsDown = false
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
        guard let eventTap else { return }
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
    }

    private func handle(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout, let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: true)
            return Unmanaged.passUnretained(event)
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
                onEscape?()
                break
            }
            // While the hotkey is held, swallow autorepeat events so they
            // neither retrigger the engine nor type into the focused app.
            if keyIsDown, keyCode == spec.keyCode {
                return nil
            }
            let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            if !isRepeat, spec.matches(keyCode: keyCode, flags: event.flags) {
                keyIsDown = true
                onHotkeyDown?()
                return nil
            }
        case .keyUp:
            let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            // Match the key code alone: modifiers are often released before
            // the key itself, so flags may no longer match the spec here.
            if keyIsDown, keyCode == spec.keyCode {
                keyIsDown = false
                onHotkeyUp?()
                return nil
            }
        default:
            break
        }
        return Unmanaged.passUnretained(event)
    }

    private func handleFlags(_ event: CGEvent) {
        let isDown: Bool
        switch spec {
        case .fn:
            isDown = event.flags.contains(.maskSecondaryFn)
        case let .modifierKey(code):
            guard UInt16(event.getIntegerValueField(.keyboardEventKeycode)) == code,
                  let bit = HotkeySpec.modifierKeyFlagBits[code] else { return }
            isDown = event.flags.rawValue & bit != 0
        default:
            return
        }
        if isDown && !fnWasDown {
            fnWasDown = true
            onHotkeyDown?()
        } else if !isDown && fnWasDown {
            fnWasDown = false
            onHotkeyUp?()
        }
    }
}
