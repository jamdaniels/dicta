import AppKit
import Carbon.HIToolbox
import Foundation

struct PasteDecision: Equatable {
    enum Action: Equatable {
        case pasteAndRestore
        case copyOnlySecureInput
    }

    let action: Action
}

struct PastePolicy {
    func decision(isSecureInputEnabled: Bool) -> PasteDecision {
        PasteDecision(action: isSecureInputEnabled ? .copyOnlySecureInput : .pasteAndRestore)
    }

    func shouldRestorePasteboard(expectedChangeCount: Int, currentChangeCount: Int) -> Bool {
        expectedChangeCount == currentChangeCount
    }
}

@MainActor
final class PasteService {
    /// How long the target app gets to read the transcript. Restoring too
    /// early makes a busy app paste the old clipboard instead.
    private static let restoreDelay: Duration = .seconds(1)
    /// Asks clipboard managers not to record the transcript (nspasteboard.org).
    private static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    private let policy = PastePolicy()
    private var pendingRestore: (snapshot: PasteboardSnapshot, changeCount: Int)?

    func insert(_ text: String) {
        let decision = policy.decision(isSecureInputEnabled: IsSecureEventInputEnabled())
        switch decision.action {
        case .copyOnlySecureInput:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            AppNotification.secureInputBlockedInsertion()
            AppLog.paste.info("secure input fallback")
        case .pasteAndRestore:
            let snapshot = snapshotOfUserContents()
            // currentHostOnly keeps the transcript off Universal Clipboard.
            NSPasteboard.general.prepareForNewContents(with: .currentHostOnly)
            NSPasteboard.general.setString(text, forType: .string)
            NSPasteboard.general.setData(Data(), forType: Self.transientType)
            let transcriptChangeCount = NSPasteboard.general.changeCount
            pendingRestore = (snapshot, transcriptChangeCount)
            synthesizePaste()
            Task { [self] in
                try? await Task.sleep(for: Self.restoreDelay)
                if pendingRestore?.changeCount == transcriptChangeCount { pendingRestore = nil }
                guard policy.shouldRestorePasteboard(
                    expectedChangeCount: transcriptChangeCount,
                    currentChangeCount: NSPasteboard.general.changeCount
                ) else {
                    AppLog.paste.info("pasteboard changed before restore; preserving newer contents")
                    return
                }
                snapshot.restore()
            }
            AppLog.paste.info("paste inserted")
        }
    }

    /// While a restore is pending the clipboard holds the previous transcript,
    /// so keep carrying the user's own contents instead of capturing that.
    private func snapshotOfUserContents() -> PasteboardSnapshot {
        if let pendingRestore, pendingRestore.changeCount == NSPasteboard.general.changeCount {
            return pendingRestore.snapshot
        }
        return .capture()
    }

    private func synthesizePaste() {
        let source = CGEventSource(stateID: .hidSystemState)
        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true)
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
        keyDown?.flags = .maskCommand
        keyUp?.flags = .maskCommand
        keyDown?.post(tap: .cghidEventTap)
        keyUp?.post(tap: .cghidEventTap)
    }
}

struct PasteboardSnapshot {
    private let items: [[NSPasteboard.PasteboardType: Data]]

    static func capture() -> PasteboardSnapshot {
        let items = NSPasteboard.general.pasteboardItems?.map { item in
            Dictionary<NSPasteboard.PasteboardType, Data>(uniqueKeysWithValues: item.types.compactMap { type in
                guard let data = item.data(forType: type) else { return nil }
                return (type, data)
            })
        } ?? []
        return PasteboardSnapshot(items: items)
    }

    func restore() {
        NSPasteboard.general.clearContents()
        let restored = items.map { entry in
            let item = NSPasteboardItem()
            for (type, data) in entry {
                item.setData(data, forType: type)
            }
            return item
        }
        NSPasteboard.general.writeObjects(restored)
    }
}
