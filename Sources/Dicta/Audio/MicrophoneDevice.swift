import AudioToolbox
import CoreAudio
import Foundation

extension AudioObjectPropertyAddress {
    init(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) {
        self.init(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
}

struct MicrophoneDevice: Identifiable, Equatable {
    let id: AudioDeviceID
    let uid: String
    let name: String

    static func defaultInputDevice(in devices: [MicrophoneDevice] = allInputDevices()) -> MicrophoneDevice? {
        guard let defaultID = defaultInputDeviceID() else { return nil }
        return devices.first { $0.id == defaultID } ?? devices.first
    }

    static func defaultInputDeviceID() -> AudioDeviceID? {
        guard let device = try? AudioHardwareSystem.shared.defaultInputDevice, device.id != 0 else { return nil }
        return device.id
    }

    /// Calls `handler` whenever a device is connected or disconnected or the
    /// default input changes, for as long as the app runs.
    static func onDevicesChanged(_ handler: @escaping @MainActor @Sendable () -> Void) {
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice] {
            var address = AudioObjectPropertyAddress(selector)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { _, _ in
                MainActor.assumeIsolated { handler() }
            }
        }
    }

    static func allInputDevices() -> [MicrophoneDevice] {
        userFacingDevices(from: rawInputDevices())
    }

    static func userFacingDevices(from devices: [MicrophoneDevice]) -> [MicrophoneDevice] {
        devices.filter(\.isUserFacing)
    }

    private static func rawInputDevices() -> [MicrophoneDevice] {
        guard let devices = try? AudioHardwareSystem.shared.devices else { return [] }
        return devices.compactMap { device in
            guard (try? device.inputStreamConfiguration.contains { $0.mNumberChannels > 0 }) == true else { return nil }
            let id = device.id
            let name = humanReadableName(try? device.name, fallbackID: id)
            return MicrophoneDevice(id: id, uid: (try? device.uid) ?? String(id), name: name)
        }
    }

    private static func humanReadableName(_ name: String?, fallbackID id: AudioDeviceID) -> String {
        guard let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return "Microphone \(id)"
        }
        return trimmed
    }

    private var isUserFacing: Bool {
        !Self.isInternalCoreAudioIdentifier(uid) && !Self.isInternalCoreAudioIdentifier(name)
    }

    private static func isInternalCoreAudioIdentifier(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("CADefaultDeviceAggregate-")
    }
}

struct MicrophoneSelectionPolicy {
    let devices: [MicrophoneDevice]
    let defaultDevice: MicrophoneDevice?

    /// The policy for the devices connected right now.
    static func current() -> Self {
        let devices = MicrophoneDevice.allInputDevices()
        return Self(devices: devices, defaultDevice: MicrophoneDevice.defaultInputDevice(in: devices))
    }

    /// The stored microphone, or the default while that is disconnected.
    func device(for storedUID: String) -> MicrophoneDevice? {
        devices.first { $0.uid == storedUID } ?? defaultDevice
    }
}
