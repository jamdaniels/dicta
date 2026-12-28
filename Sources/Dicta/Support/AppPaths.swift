import Foundation

enum AppPaths {
    static var applicationSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent(AppIdentity.name, isDirectory: true)
    }

    static var historyDatabaseURL: URL {
        applicationSupportDirectory.appendingPathComponent("history.sqlite")
    }
}
