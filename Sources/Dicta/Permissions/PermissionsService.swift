import AVFoundation
import AppKit
import ApplicationServices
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

    init() {
        refresh()
    }

    func refresh() {
        microphone = Self.microphoneState()
        accessibility = AXIsProcessTrusted() ? .granted : .denied
        inputMonitoring = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted ? .granted : .denied
        AppLog.permissions.info("permissions mic=\(self.microphone.rawValue, privacy: .public) ax=\(self.accessibility.rawValue, privacy: .public) input=\(self.inputMonitoring.rawValue, privacy: .public)")
    }

    func requestMicrophone() async {
        _ = await AVCaptureDevice.requestAccess(for: .audio)
        refresh()
    }

    func requestAccessibility() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        AXIsProcessTrustedWithOptions(options)
        refresh()
    }

    func requestInputMonitoring() {
        IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        refresh()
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
}
