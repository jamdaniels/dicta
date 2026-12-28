import FluidAudio
import Foundation

enum AppPaths {
    static var applicationSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent(AppIdentity.name, isDirectory: true)
    }

    static var historyDatabaseURL: URL {
        applicationSupportDirectory.appendingPathComponent("history.sqlite")
    }

    /// Dicta Dev keeps its own models, so trying a first launch or deleting a
    /// model there leaves the installed Dicta's alone.
    static var modelsDirectory: URL {
        #if DEBUG
        applicationSupportDirectory.appendingPathComponent("Models", isDirectory: true)
        #else
        MLModelConfigurationUtils.defaultModelsDirectory()
        #endif
    }
}
