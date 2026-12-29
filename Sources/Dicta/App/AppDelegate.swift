import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    var reopen: (() -> Void)?

    /// Opening Dicta again while it runs, e.g. from Spotlight.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        reopen?()
        return false
    }
}
