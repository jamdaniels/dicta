import AudioToolbox
import Testing
@testable import Dicta

@Suite struct MicrophoneSelectionTests {
    @Test func emptySelectionChoosesDefaultDevice() {
        let builtIn = microphone(id: 1, uid: "built-in", name: "MacBook Pro Microphone")
        let external = microphone(id: 2, uid: "external", name: "Shure MV7")
        let policy = MicrophoneSelectionPolicy(devices: [builtIn, external], defaultDevice: builtIn)

        #expect(policy.device(for: "")?.uid == "built-in")
        #expect(policy.device(for: "")?.id == 1)
    }

    @Test func validSelectionRemainsSelected() {
        let builtIn = microphone(id: 1, uid: "built-in", name: "MacBook Pro Microphone")
        let external = microphone(id: 2, uid: "external", name: "Shure MV7")
        let policy = MicrophoneSelectionPolicy(devices: [builtIn, external], defaultDevice: builtIn)

        #expect(policy.device(for: "external")?.uid == "external")
        #expect(policy.device(for: "external")?.id == 2)
    }

    @Test func missingSelectionFallsBackToDefaultDevice() {
        let builtIn = microphone(id: 1, uid: "built-in", name: "MacBook Pro Microphone")
        let policy = MicrophoneSelectionPolicy(devices: [builtIn], defaultDevice: builtIn)

        #expect(policy.device(for: "unplugged")?.uid == "built-in")
        #expect(policy.device(for: "unplugged")?.id == 1)
    }

    @Test func noDefaultOrAvailableDeviceLeavesSelectionEmpty() {
        let policy = MicrophoneSelectionPolicy(devices: [], defaultDevice: nil)

        #expect(policy.device(for: "") == nil)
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

    @Test func microphoneTestFailsOnAnotherMicrophone() {
        #expect(AppState.micTestProblem(.success("external"), expectedUID: "external") == nil)
        #expect(AppState.micTestProblem(.success("built-in"), expectedUID: "external") != nil)
        #expect(AppState.micTestProblem(.failure(AudioRecorder.RecorderError.inputStalled), expectedUID: "external") != nil)
    }

    private func microphone(id: AudioDeviceID, uid: String, name: String) -> MicrophoneDevice {
        MicrophoneDevice(id: id, uid: uid, name: name)
    }
}
