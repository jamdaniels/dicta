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
        states: [Permission: PermissionsService.PermissionState],
        accessibilityIsOverride: Bool = Self.accessibilityIsOverride
    ) -> [Permission] {
        allCases.filter {
            $0 != .inputMonitoring || !accessibilityIsOverride
                || (states[.accessibility] == .granted && states[.inputMonitoring] != .granted)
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
    enum PermissionState: String {
        case granted
        case denied
        case notDetermined
        case unknown
    }

    @Published private(set) var states: [Permission: PermissionState] = [:]

    var needed: [Permission] { Permission.needed(states: states) }

    var missingCount: Int {
        needed.filter { states[$0] != .granted }.count
    }

    var allGranted: Bool { missingCount == 0 }

    private var requestedInputMonitoring = false
    /// Runs only while something is missing, to notice it being granted in
    /// System Settings.
    private var refreshTimer: Timer?
    private var activationObserver: NSObjectProtocol?

    // String value of kAXTrustedCheckOptionPrompt; the C global is not concurrency-safe to reference.
    private static let axTrustedCheckOptionPromptKey = "AXTrustedCheckOptionPrompt"

    init() {
        refresh()
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refresh()
            }
        }
    }

    isolated deinit {
        refreshTimer?.invalidate()
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
        }
    }

    func refresh() {
        var current: [Permission: PermissionState] = [
            .microphone: Self.microphoneState(),
            .accessibility: Self.accessibilityState(),
            .inputMonitoring: Self.inputMonitoringState(),
        ]
        // macOS keeps giving the app its old answer until it asks once. With the
        // override granted, asking shows no prompt.
        if Permission.accessibilityIsOverride, !requestedInputMonitoring,
           current[.accessibility] == .granted, current[.inputMonitoring] != .granted {
            requestedInputMonitoring = true
            _ = CGRequestListenEventAccess()
            current[.inputMonitoring] = Self.inputMonitoringState()
        }
        defer { updateRefreshTimer() }
        guard current != states else { return }
        states = current
        AppLog.permissions.info("permissions mic=\(self.states[.microphone]!.rawValue, privacy: .public) ax=\(self.states[.accessibility]!.rawValue, privacy: .public) input=\(self.states[.inputMonitoring]!.rawValue, privacy: .public)")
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
            if !CGPreflightListenEventAccess() {
                _ = CGRequestListenEventAccess()
            }
            if !CGPreflightListenEventAccess() {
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

    private static func microphoneState() -> PermissionState {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return .granted
        case .denied, .restricted:
            return .denied
        case .notDetermined:
            return .notDetermined
        @unknown default:
            return .unknown
        }
    }

    private static func accessibilityState() -> PermissionState {
        AXIsProcessTrusted() ? .granted : .denied
    }

    private static func inputMonitoringState() -> PermissionState {
        if CGPreflightListenEventAccess() {
            return .granted
        }

        // CGPreflightListenEventAccess can cache a stale false after a grant;
        // IOHIDCheckAccess reflects the live status without restarting.
        switch IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) {
        case kIOHIDAccessTypeGranted:
            return .granted
        case kIOHIDAccessTypeDenied:
            return .denied
        default:
            return .notDetermined
        }
    }
}
