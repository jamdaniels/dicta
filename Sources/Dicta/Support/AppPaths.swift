import Foundation

enum AppPaths {
    static var applicationSupportDirectory: URL {
        URL.applicationSupportDirectory.appendingPathComponent(AppIdentity.name, isDirectory: true)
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
