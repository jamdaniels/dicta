import Foundation

/// Runs the local models and keeps at most one of them in memory. Everything
/// here happens one after the other, so a model is never unloaded while it is
/// transcribing, and a dictation during a switch waits for the new model.
actor LocalModels {
    enum ModelError: Error {
        case notDownloaded
        case downloadFailed
        case loadFailed
        /// Downloading again helps, unlike with other load failures.
        case filesDamaged
    }

    private let models: [TranscriptionProvider: any LocalTranscriber]
    private var loaded: TranscriptionProvider?
    /// Couldn't be loaded, so dictations stay with the other model until the
    /// user selects or retries it.
    private var broken: TranscriptionProvider?
    /// Finishes when everything requested so far is done.
    private var queue: Task<Void, Never>?

    init(_ models: [TranscriptionProvider: any LocalTranscriber]) {
        self.models = models
    }

    func isDownloaded(_ provider: TranscriptionProvider) async -> Bool {
        await models[provider]?.isModelDownloaded() ?? false
    }

    func isAnyDownloaded() async -> Bool {
        for model in models.values where await model.isModelDownloaded() { return true }
        return false
    }

    /// Also retries a model that couldn't be loaded. Its files are only
    /// replaced if they are damaged. The model in memory stays usable meanwhile.
    func downloadAndLoad(
        _ provider: TranscriptionProvider,
        ifStill isWanted: @escaping @MainActor @Sendable () -> Bool,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        if await isDownloaded(provider) {
            do {
                return try await prepare(provider, ifStill: isWanted)
            } catch ModelError.filesDamaged {
                await models[provider]?.deleteModelFiles()
            }
        }
        try await models[provider]?.downloadModel(progress: progress)
        try await prepare(provider, ifStill: isWanted)
    }

    /// Loads the model ahead of the first dictation, unless the user has
    /// switched away again by the time it is its turn.
    func prepare(_ provider: TranscriptionProvider, ifStill isWanted: @escaping @MainActor @Sendable () -> Bool) async throws {
        try await exclusively {
            guard await isWanted() else { return }
            try await self.load(provider)
        }
    }

    /// Transcribes with `provider`, or with the other model if that one is
    /// missing or broken. Returns the one that was used.
    func transcribe(
        _ samples: [Float],
        with provider: TranscriptionProvider
    ) async throws -> (result: TranscriptionResult, used: TranscriptionProvider) {
        try await exclusively {
            try Task.checkCancellation()
            let used = try await self.loadBest(for: provider)
            try Task.checkCancellation()
            guard let model = self.models[used] else { throw ModelError.notDownloaded }
            return (try await model.transcribe(samples: samples), used)
        }
    }

    private func loadBest(for provider: TranscriptionProvider) async throws -> TranscriptionProvider {
        if provider == broken, let loaded { return loaded }
        do {
            try await load(provider)
            return provider
        } catch {
            try Task.checkCancellation()
            for other in models.keys where other != provider {
                guard await isDownloaded(other) else { continue }
                AppLog.model.error("\(provider.rawValue, privacy: .public) unavailable, using \(other.rawValue, privacy: .public)")
                try await load(other)
                return other
            }
            throw error
        }
    }

    private func load(_ provider: TranscriptionProvider) async throws {
        guard loaded != provider else { return }
        // Before unloading the current model, which is better than none.
        guard let model = models[provider], await model.isModelDownloaded() else { throw ModelError.notDownloaded }
        if let current = loaded {
            await models[current]?.unload()
            loaded = nil
        }
        do {
            try await model.load()
        } catch {
            AppLog.model.error("\(provider.rawValue, privacy: .public) load failed: \(String(describing: error), privacy: .public)")
            broken = provider
            throw error is ModelFiles.VerificationError ? ModelError.filesDamaged : ModelError.loadFailed
        }
        loaded = provider
        if broken == provider { broken = nil }
        AppLog.model.info("\(provider.rawValue, privacy: .public) loaded")
    }

    private func exclusively<Value: Sendable>(
        _ operation: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        let previous = queue
        let task = Task {
            await previous?.value
            return try await operation()
        }
        queue = Task { _ = await task.result }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }
}
