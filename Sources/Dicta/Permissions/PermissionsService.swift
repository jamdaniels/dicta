import AVFoundation
import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import IOKit.hid

@MainActor
final class PermissionsService: ObservableObject {
    enum PermissionState: String {
        case granted
        case denied
        case notDetermined
        case unknown
    }

    @Published private(set) var microphone: PermissionState = .unknown
    @Published private(set) var accessibility: PermissionState = .unknown
    @Published private(set) var inputMonitoring: PermissionState = .unknown

    var missingCount: Int {
        [microphone, accessibility, inputMonitoring].filter { $0 != .granted }.count
    }

    var allGranted: Bool { missingCount == 0 }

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
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
        }
    }

    func refresh() {
        microphone = Self.microphoneState()
        accessibility = Self.accessibilityState()
        inputMonitoring = Self.inputMonitoringState()
        AppLog.permissions.info("permissions mic=\(self.microphone.rawValue, privacy: .public) ax=\(self.accessibility.rawValue, privacy: .public) input=\(self.inputMonitoring.rawValue, privacy: .public)")
    }

    func requestMicrophone() async {
        _ = await AVCaptureDevice.requestAccess(for: .audio)
        refresh()
    }

    func requestAccessibility() {
        let options = [Self.axTrustedCheckOptionPromptKey: true] as CFDictionary
        AXIsProcessTrustedWithOptions(options)
        openAccessibilitySettings()
    }

    func requestInputMonitoring() {
        if !CGPreflightListenEventAccess() {
            _ = CGRequestListenEventAccess()
        }
        if !CGPreflightListenEventAccess() {
            openInputMonitoringSettings()
        }
        refresh()
    }

    func openMicrophoneSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
    }

    func openAccessibilitySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    func openInputMonitoringSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!)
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
