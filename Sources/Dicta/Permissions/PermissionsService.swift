import AVFoundation
import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import IOKit.hid

enum Permission: String, CaseIterable, Identifiable {
    case microphone = "Microphone"
    case accessibility = "Accessibility"
    case inputMonitoring = "Input Monitoring"

    var id: Self { self }

    /// The name of its page in System Settings, which macOS 27 changed twice.
    var title: String {
        guard self == .accessibility else { return rawValue }
        if Self.accessibilityIsOverride { return "System & App Protection Override" }
        if #available(macOS 27.0, *) { return "Device Control and Data Access" }
        return rawValue
    }

    /// From macOS 27.3 on, users add the app by hand and confirm a list of
    /// warnings. The permission then includes Input Monitoring.
    static let accessibilityIsOverride: Bool = {
        if #available(macOS 27.3, *) { return true }
        return false
    }()

    /// The ones to show. Where Input Monitoring comes with the override, it
    /// only appears if it is still missing afterwards.
    static func needed(
        granted: Set<Permission>,
        accessibilityIsOverride: Bool = Self.accessibilityIsOverride
    ) -> [Permission] {
        allCases.filter {
            $0 != .inputMonitoring || !accessibilityIsOverride
                || (granted.contains(.accessibility) && !granted.contains(.inputMonitoring))
        }
    }

    /// Its page under Privacy & Security in System Settings.
    var settingsAnchor: String {
        switch self {
        case .microphone: return "Privacy_Microphone"
        case .accessibility: return "Privacy_Accessibility"
        case .inputMonitoring: return "Privacy_ListenEvent"
        }
    }
}

@MainActor
final class PermissionsService: ObservableObject {
    @Published private(set) var granted: Set<Permission> = []

    var needed: [Permission] { Permission.needed(granted: granted) }

    var missingCount: Int {
        needed.filter { !granted.contains($0) }.count
    }

    var allGranted: Bool { missingCount == 0 }

    func isGranted(_ permission: Permission) -> Bool {
        granted.contains(permission)
    }

    private var requestedInputMonitoring = false
    /// Runs only while something is missing, to notice it being granted in
    /// System Settings.
    private var refreshTimer: Timer?

    // String value of kAXTrustedCheckOptionPrompt; the C global is not concurrency-safe to reference.
    private static let axTrustedCheckOptionPromptKey = "AXTrustedCheckOptionPrompt"

    init() {
        refresh()
        _ = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refresh()
            }
        }
    }

    func refresh() {
        var current: Set<Permission> = []
        if Self.isMicrophoneGranted() { current.insert(.microphone) }
        if Self.isAccessibilityGranted() { current.insert(.accessibility) }
        if Self.isInputMonitoringGranted() { current.insert(.inputMonitoring) }
        // macOS keeps giving the app its old answer until it asks once. With the
        // override granted, asking shows no prompt.
        if Permission.accessibilityIsOverride, !requestedInputMonitoring,
           current.contains(.accessibility), !current.contains(.inputMonitoring) {
            requestedInputMonitoring = true
            _ = CGRequestListenEventAccess()
            if Self.isInputMonitoringGranted() { current.insert(.inputMonitoring) }
        }
        defer { updateRefreshTimer() }
        guard current != granted else { return }
        granted = current
        AppLog.permissions.info("permissions mic=\(current.contains(.microphone), privacy: .public) ax=\(current.contains(.accessibility), privacy: .public) input=\(current.contains(.inputMonitoring), privacy: .public)")
    }

    private func updateRefreshTimer() {
        if allGranted {
            refreshTimer?.invalidate()
            refreshTimer = nil
        } else if refreshTimer == nil {
            refreshTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
    }

    func request(_ permission: Permission) {
        switch permission {
        case .microphone:
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                Task {
                    _ = await AVCaptureDevice.requestAccess(for: .audio)
                    refresh()
                }
            } else {
                openSettings(for: .microphone)
            }
        case .accessibility:
            let options = [Self.axTrustedCheckOptionPromptKey: true] as CFDictionary
            AXIsProcessTrustedWithOptions(options)
            openSettings(for: .accessibility)
        case .inputMonitoring:
            if !CGRequestListenEventAccess() {
                openSettings(for: .inputMonitoring)
            }
            refresh()
        }
    }

    func openSettings(for permission: Permission) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(permission.settingsAnchor)")!)
    }

    func openKeyboardSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!)
    }

    private static func isMicrophoneGranted() -> Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    private static func isAccessibilityGranted() -> Bool {
        AXIsProcessTrusted()
    }

    private static func isInputMonitoringGranted() -> Bool {
        // CGPreflightListenEventAccess can cache a stale false after a grant;
        // IOHIDCheckAccess reflects the live status without restarting.
        CGPreflightListenEventAccess() || IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    }
}
