import AppKit
import Foundation

final class EventTapMonitor {
    var onHotkeyDown: (() -> Void)?
    var onHotkeyUp: (() -> Void)?
    var onEscape: (() -> Void)?

    private var spec: HotkeySpec
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var fnWasDown = false

    init(spec: HotkeySpec = .defaultHotkey) {
        self.spec = spec
    }

    func update(spec: HotkeySpec) {
        self.spec = spec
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

        switch type {
        case .flagsChanged:
            handleFlags(event.flags)
        case .keyDown:
            let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            if keyCode == HotkeySpec.escapeKeyCode {
                onEscape?()
            } else if spec.matches(keyCode: keyCode, flags: event.flags) {
                onHotkeyDown?()
            }
        case .keyUp:
            let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            if spec.matches(keyCode: keyCode, flags: event.flags) {
                onHotkeyUp?()
            }
        default:
            break
        }
        return Unmanaged.passUnretained(event)
    }

    private func handleFlags(_ flags: CGEventFlags) {
        guard spec == .fn else { return }
        let isDown = flags.contains(.maskSecondaryFn)
        if isDown && !fnWasDown {
            fnWasDown = true
            onHotkeyDown?()
        } else if !isDown && fnWasDown {
            fnWasDown = false
            onHotkeyUp?()
        }
    }
}
