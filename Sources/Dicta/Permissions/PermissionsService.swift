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

    var missingCount: Int {
        Permission.allCases.filter { states[$0] != .granted }.count
    }

    var allGranted: Bool { missingCount == 0 }

    /// Runs only while something is missing, to notice it being granted in
    /// System Settings.
    private nonisolated(unsafe) var refreshTimer: Timer?
    private nonisolated(unsafe) var activationObserver: NSObjectProtocol?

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

    deinit {
        refreshTimer?.invalidate()
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
        }
    }

    func refresh() {
        let current: [Permission: PermissionState] = [
            .microphone: Self.microphoneState(),
            .accessibility: Self.accessibilityState(),
            .inputMonitoring: Self.inputMonitoringState(),
        ]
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
            Task {
                _ = await AVCaptureDevice.requestAccess(for: .audio)
                refresh()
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
