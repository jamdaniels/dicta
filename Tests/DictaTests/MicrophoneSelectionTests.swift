import Testing
@testable import Dicta

@Suite struct MicrophoneSelectionTests {
    @Test func emptySelectionChoosesDefaultDevice() {
        let builtIn = MicrophoneDevice(id: 1, uid: "built-in", name: "MacBook Pro Microphone")
        let external = MicrophoneDevice(id: 2, uid: "external", name: "Shure MV7")
        let policy = MicrophoneSelectionPolicy(devices: [builtIn, external], defaultDevice: builtIn)

        #expect(policy.device(for: "")?.uid == "built-in")
    }

    @Test func validSelectionRemainsSelected() {
        let builtIn = MicrophoneDevice(id: 1, uid: "built-in", name: "MacBook Pro Microphone")
        let external = MicrophoneDevice(id: 2, uid: "external", name: "Shure MV7")
        let policy = MicrophoneSelectionPolicy(devices: [builtIn, external], defaultDevice: builtIn)

        #expect(policy.device(for: "external")?.uid == "external")
    }

    @Test func missingSelectionFallsBackToDefaultDevice() {
        let builtIn = MicrophoneDevice(id: 1, uid: "built-in", name: "MacBook Pro Microphone")
        let policy = MicrophoneSelectionPolicy(devices: [builtIn], defaultDevice: builtIn)

        #expect(policy.device(for: "unplugged")?.uid == "built-in")
    }

    @Test func coreAudioDefaultDeviceAggregateIsHiddenFromUserFacingList() {
        let aggregate = MicrophoneDevice(
            id: 1,
            uid: "CADefaultDeviceAggregate-56943-18",
            name: "CADefaultDeviceAggregate-56943-18"
        )
        let builtIn = MicrophoneDevice(id: 2, uid: "built-in", name: "MacBook Pro Microphone")

        #expect(MicrophoneDevice.userFacingDevices(from: [aggregate, builtIn]) == [builtIn])
    }

    @Test func microphoneTestFailsOnAnotherMicrophone() {
        #expect(AppState.micTestProblem(.success("external"), expectedUID: "external") == nil)
        #expect(AppState.micTestProblem(.success("built-in"), expectedUID: "external") != nil)
        #expect(AppState.micTestProblem(.failure(AudioRecorder.RecorderError.inputStalled), expectedUID: "external") != nil)
    }
}
