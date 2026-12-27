import Foundation
import Testing
@testable import Dicta

@Suite struct LocalModelsTests {
    @Test func cutOffCohereTextCarriesANotice() {
        #expect(CohereTranscriber.result(text: " all ", cappedWindows: 0) == TranscriptionResult(text: "all"))
        #expect(CohereTranscriber.result(text: "part", cappedWindows: 1).notice != nil)
    }

    @Test func neverKeepsBothModelsLoaded() async throws {
        let (models, parakeet, cohere, memory) = make()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<20 {
                let provider: TranscriptionProvider = index.isMultiple(of: 2) ? .localParakeet : .localCohere
                group.addTask {
                    let output = try await models.transcribe([0], with: provider)
                    #expect(output.used == provider)
                    #expect(output.result.text == provider.rawValue)
                }
            }
            try await group.waitForAll()
        }
        #expect(await memory.peak == 1)
        #expect(await parakeet.isLoaded != cohere.isLoaded)
    }

    @Test func modelThatFailsToLoadIsReplacedByTheOther() async throws {
        let (models, _, cohere, _) = make()
        try await models.prepare(.localParakeet) { true }
        await cohere.set(failsToLoad: true)
        await #expect(throws: LocalModels.ModelError.self) { try await models.prepare(.localCohere) { true } }

        #expect(try await models.transcribe([0], with: .localCohere).used == .localParakeet)

        await cohere.set(failsToLoad: false)
        try await models.prepare(.localCohere) { true }
        #expect(try await models.transcribe([0], with: .localCohere).used == .localCohere)
    }

    @Test func missingModelLeavesTheLoadedOneInPlace() async throws {
        let (models, parakeet, cohere, _) = make()
        await cohere.set(isDownloaded: false)
        try await models.prepare(.localParakeet) { true }
        #expect(try await models.transcribe([0], with: .localCohere).used == .localParakeet)
        #expect(await parakeet.loadCount == 1)
    }

    @Test func skipsAModelTheUserSwitchedAwayFrom() async throws {
        let (models, parakeet, _, _) = make()
        try await models.prepare(.localParakeet) { false }
        #expect(await parakeet.loadCount == 0)
    }

    @Test func retryKeepsAnIntactModelThatFailsToLoad() async throws {
        let (models, _, cohere, _) = make()
        await cohere.set(failsToLoad: true)
        await #expect(throws: LocalModels.ModelError.loadFailed) {
            try await models.downloadAndLoad(.localCohere) { true } progress: { _ in }
        }
        #expect(await !cohere.wasDeleted)
    }

    @Test func retryReplacesADamagedModel() async throws {
        let (models, _, cohere, _) = make()
        await cohere.set(isDamaged: true)
        try await models.downloadAndLoad(.localCohere) { true } progress: { _ in }
        #expect(await cohere.isLoaded)
    }

    private func make() -> (LocalModels, StubTranscriber, StubTranscriber, Memory) {
        let memory = Memory()
        let parakeet = StubTranscriber(text: TranscriptionProvider.localParakeet.rawValue, memory: memory)
        let cohere = StubTranscriber(text: TranscriptionProvider.localCohere.rawValue, memory: memory)
        return (LocalModels([.localParakeet: parakeet, .localCohere: cohere]), parakeet, cohere, memory)
    }
}

private actor Memory {
    private var count = 0
    private(set) var peak = 0

    func add(_ change: Int) {
        count += change
        peak = max(peak, count)
    }
}

private actor StubTranscriber: LocalTranscriber {
    private struct NotLoaded: Error {}

    private let text: String
    private let memory: Memory
    private var isDownloaded = true
    private var failsToLoad = false
    private var isDamaged = false
    private(set) var wasDeleted = false
    private(set) var isLoaded = false
    private(set) var loadCount = 0

    init(text: String, memory: Memory) {
        self.text = text
        self.memory = memory
    }

    func set(isDownloaded: Bool) { self.isDownloaded = isDownloaded }
    func set(failsToLoad: Bool) { self.failsToLoad = failsToLoad }
    func set(isDamaged: Bool) { self.isDamaged = isDamaged }

    func isModelDownloaded() -> Bool { isDownloaded }

    func load() async throws {
        if failsToLoad { throw NotLoaded() }
        if isDamaged { throw ModelFiles.VerificationError.mismatch("weights.bin") }
        await memory.add(1)
        isLoaded = true
        loadCount += 1
    }

    func unload() async {
        guard isLoaded else { return }
        isLoaded = false
        await memory.add(-1)
    }

    func transcribe(samples: [Float]) async throws -> TranscriptionResult {
        await Task.yield()
        guard isLoaded else { throw NotLoaded() }
        return TranscriptionResult(text: text)
    }

    func deleteModelFiles() {
        isDownloaded = false
        wasDeleted = true
    }

    /// Like FluidAudio, which skips files that are already there.
    func downloadModel(progress: @escaping @Sendable (Double) -> Void) {
        guard !isDownloaded else { return }
        isDownloaded = true
        isDamaged = false
    }
}
