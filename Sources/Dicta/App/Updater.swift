import Combine
import Sparkle
import SwiftUI

/// Updates through Sparkle, with its standard windows. The feed and the key that
/// signs updates are in Info.plist. Dicta Dev has neither and never updates.
@MainActor
final class Updater: NSObject, ObservableObject {
    static let currentVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""

    let isAvailable = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") != nil
    @Published private(set) var canCheck = false
    @Published private(set) var checksAutomatically = false
    /// Found by a scheduled check, and not yet shown to the user.
    @Published private(set) var availableVersion: String?

    private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: nil, userDriverDelegate: self
    )

    func start() {
        guard isAvailable else { return }
        controller.updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
        controller.updater.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$checksAutomatically)
        controller.startUpdater()
    }

    func check() {
        controller.checkForUpdates(nil)
    }

    func setChecksAutomatically(_ enabled: Bool) {
        controller.updater.automaticallyChecksForUpdates = enabled
    }
}

/// Sparkle opens its window behind other apps when a menu bar app finds an update
/// while running. A notification and the menu say it instead.
extension Updater: @preconcurrency SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        immediateFocus
    }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        guard !handleShowingUpdate else { return }
        availableVersion = update.displayVersionString
        AppNotification.updateAvailable(version: update.displayVersionString)
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        availableVersion = nil
    }

    func standardUserDriverWillFinishUpdateSession() {
        availableVersion = nil
    }
}

struct UpdateButton: View {
    @ObservedObject var updater: Updater

    var body: some View {
        if updater.isAvailable {
            Button(updater.availableVersion.map { "Update to \($0)…" } ?? "Check for Updates…") { updater.check() }
                .disabled(!updater.canCheck)
        }
    }
}
