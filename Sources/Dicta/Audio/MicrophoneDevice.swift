import AudioToolbox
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
        var address = AudioObjectPropertyAddress(kAudioHardwarePropertyDefaultInputDevice)
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID)
        return status == noErr && deviceID != 0 ? deviceID : nil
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
        var address = AudioObjectPropertyAddress(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return [] }
        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            guard hasInputStreams(id) else { return nil }
            let name = humanReadableName(stringProperty(kAudioObjectPropertyName, of: id), fallbackID: id)
            return MicrophoneDevice(id: id, uid: stringProperty(kAudioDevicePropertyDeviceUID, of: id) ?? String(id), name: name)
        }
    }

    private static func humanReadableName(_ name: String?, fallbackID id: AudioDeviceID) -> String {
        guard let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return "Microphone \(id)"
        }
        return trimmed
    }

    private static func stringProperty(_ selector: AudioObjectPropertySelector, of id: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(selector)
        var value: CFString = "" as CFString
        var size = UInt32(MemoryLayout<CFString>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, $0)
        }
        return status == noErr ? value as String : nil
    }

    private static func hasInputStreams(_ id: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(kAudioDevicePropertyStreamConfiguration, scope: kAudioObjectPropertyScopeInput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr else { return false }
        let bufferList = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { bufferList.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, bufferList) == noErr else { return false }
        let list = bufferList.assumingMemoryBound(to: AudioBufferList.self)
        let buffers = UnsafeMutableAudioBufferListPointer(list)
        return buffers.contains { $0.mNumberChannels > 0 }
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
