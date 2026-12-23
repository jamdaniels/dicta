import AudioToolbox
import Foundation

struct MicrophoneDevice: Identifiable, Equatable {
    let id: AudioDeviceID
    let uid: String
    let name: String

    /// Resolves a persisted device UID to the current (transient) device ID.
    /// CoreAudio device IDs change across reboots and replugs, so only the
    /// UID is safe to store.
    static func deviceID(forUID uid: String) -> AudioDeviceID? {
        allInputDevices().first { $0.uid == uid }?.id
    }

    static func defaultInputDevice(in devices: [MicrophoneDevice] = allInputDevices()) -> MicrophoneDevice? {
        guard let defaultID = defaultInputDeviceID() else { return nil }
        return devices.first { $0.id == defaultID } ?? devices.first
    }

    static func defaultInputDeviceID() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID)
        return status == noErr && deviceID != 0 ? deviceID : nil
    }

    /// Calls `handler` whenever a device is connected or disconnected or the
    /// default input changes, for as long as the app runs.
    static func onDevicesChanged(_ handler: @escaping @MainActor @Sendable () -> Void) {
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice] {
            var address = AudioObjectPropertyAddress(
                mSelector: selector,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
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
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return [] }
        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            guard hasInputStreams(id) else { return nil }
            let name = humanReadableName(deviceName(id), fallbackID: id)
            return MicrophoneDevice(id: id, uid: deviceUID(id) ?? String(id), name: name)
        }
    }

    private static func humanReadableName(_ name: String?, fallbackID id: AudioDeviceID) -> String {
        guard let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return "Microphone \(id)"
        }
        return trimmed
    }

    private static func deviceUID(_ id: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var uid: CFString = "" as CFString
        var size = UInt32(MemoryLayout<CFString>.size)
        let status = withUnsafeMutablePointer(to: &uid) {
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, $0)
        }
        return status == noErr ? uid as String : nil
    }

    private static func hasInputStreams(_ id: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr else { return false }
        let bufferList = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { bufferList.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, bufferList) == noErr else { return false }
        let list = bufferList.assumingMemoryBound(to: AudioBufferList.self)
        let buffers = UnsafeMutableAudioBufferListPointer(list)
        return buffers.contains { $0.mNumberChannels > 0 }
    }

    private static func deviceName(_ id: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var name: CFString = "" as CFString
        var size = UInt32(MemoryLayout<CFString>.size)
        let status = withUnsafeMutablePointer(to: &name) {
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, $0)
        }
        return status == noErr ? name as String : nil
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

    func repairedSelection(from storedUID: String) -> String {
        if let selected = devices.first(where: { $0.uid == storedUID }) {
            return selected.uid
        }
        return defaultDevice?.uid ?? ""
    }

    func selectedDeviceID(for storedUID: String) -> AudioDeviceID? {
        let repairedUID = repairedSelection(from: storedUID)
        return devices.first { $0.uid == repairedUID }?.id
    }

    var canRecord: Bool {
        !devices.isEmpty && defaultDevice != nil
    }
}
