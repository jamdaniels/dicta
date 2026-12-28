import Foundation

enum AppPaths {
    static var applicationSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent(AppIdentity.name, isDirectory: true)
    }

    static var historyDatabaseURL: URL {
        applicationSupportDirectory.appendingPathComponent("history.sqlite")
    }

    /// Not FluidAudio's default folder, which every app using it shares and
    /// could change.
    static var modelsDirectory: URL {
        applicationSupportDirectory.appendingPathComponent("Models", isDirectory: true)
    }
}
