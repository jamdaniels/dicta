import AudioToolbox
import Testing
@testable import Dicta

@Suite struct MicrophoneSelectionTests {
    @Test func emptySelectionChoosesDefaultDevice() {
        let builtIn = microphone(id: 1, uid: "built-in", name: "MacBook Pro Microphone")
        let external = microphone(id: 2, uid: "external", name: "Shure MV7")
        let policy = MicrophoneSelectionPolicy(devices: [builtIn, external], defaultDevice: builtIn)

        #expect(policy.repairedSelection(from: "") == "built-in")
        #expect(policy.selectedDeviceID(for: "") == 1)
    }

    @Test func validSelectionRemainsSelected() {
        let builtIn = microphone(id: 1, uid: "built-in", name: "MacBook Pro Microphone")
        let external = microphone(id: 2, uid: "external", name: "Shure MV7")
        let policy = MicrophoneSelectionPolicy(devices: [builtIn, external], defaultDevice: builtIn)

        #expect(policy.repairedSelection(from: "external") == "external")
        #expect(policy.selectedDeviceID(for: "external") == 2)
    }

    @Test func missingSelectionFallsBackToDefaultDevice() {
        let builtIn = microphone(id: 1, uid: "built-in", name: "MacBook Pro Microphone")
        let policy = MicrophoneSelectionPolicy(devices: [builtIn], defaultDevice: builtIn)

        #expect(policy.repairedSelection(from: "unplugged") == "built-in")
        #expect(policy.selectedDeviceID(for: "unplugged") == 1)
    }

    @Test func noDefaultOrAvailableDeviceLeavesSelectionEmpty() {
        let policy = MicrophoneSelectionPolicy(devices: [], defaultDevice: nil)

        #expect(policy.repairedSelection(from: "") == "")
        #expect(policy.selectedDeviceID(for: "") == nil)
        #expect(!policy.canRecord)
    }

    @Test func coreAudioDefaultDeviceAggregateIsHiddenFromUserFacingList() {
        let aggregate = microphone(
            id: 1,
            uid: "CADefaultDeviceAggregate-56943-18",
            name: "CADefaultDeviceAggregate-56943-18"
        )
        let builtIn = microphone(id: 2, uid: "built-in", name: "MacBook Pro Microphone")

        #expect(MicrophoneDevice.userFacingDevices(from: [aggregate, builtIn]) == [builtIn])
    }

    private func microphone(id: AudioDeviceID, uid: String, name: String) -> MicrophoneDevice {
        MicrophoneDevice(id: id, uid: uid, name: name)
    }
}
