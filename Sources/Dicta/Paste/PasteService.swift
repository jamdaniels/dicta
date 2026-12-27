import AppKit
import Carbon.HIToolbox
import Foundation

struct PastePolicy {
    func shouldRestorePasteboard(expectedChangeCount: Int, currentChangeCount: Int) -> Bool {
        expectedChangeCount == currentChangeCount
    }

    /// Whether a key press is the user's own paste shortcut (including variants
    /// like Shift-Command-V) rather than the one Dicta synthesizes.
    func isUserPaste(keyCode: UInt16, pasteKeyCode: UInt16, flags: CGEventFlags, sourceUserData: Int64) -> Bool {
        keyCode == pasteKeyCode
            && flags.contains(.maskCommand)
            && !flags.contains(.maskControl)
            && sourceUserData != Self.synthesizedPasteMarker
    }

    /// Tags Dicta's own Command-V so the event tap can tell it from the user's.
    static let synthesizedPasteMarker: Int64 = 0x4469_6374_61
}

@MainActor
final class PasteService {
    /// How long the target app gets to read the transcript. Restoring too
    /// early makes a busy app paste the old clipboard instead.
    private static let restoreDelay: Duration = .seconds(1)
    /// Asks clipboard managers not to record the transcript (nspasteboard.org).
    private static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    private let policy = PastePolicy()
    private let pasteboard: NSPasteboard
    private let isSecureInputEnabled: () -> Bool
    private let pressPaste: @MainActor () -> Void
    private var pendingRestore: (snapshot: PasteboardSnapshot, changeCount: Int)?

    init(
        pasteboard: NSPasteboard = .general,
        isSecureInputEnabled: @escaping () -> Bool = IsSecureEventInputEnabled,
        pressPaste: @escaping @MainActor () -> Void = PasteService.synthesizePaste
    ) {
        self.pasteboard = pasteboard
        self.isSecureInputEnabled = isSecureInputEnabled
        self.pressPaste = pressPaste
    }

    /// Returns false if macOS blocks typing, as in password fields. The text is
    /// then only on the clipboard.
    func insert(_ text: String) -> Bool {
        guard !isSecureInputEnabled() else {
            pasteboard.setText(text, onlyOnThisMac: true)
            AppLog.paste.info("secure input fallback")
            return false
        }
        let snapshot = snapshotOfUserContents()
        // currentHostOnly keeps the transcript off Universal Clipboard.
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        pasteboard.setString(text, forType: .string)
        pasteboard.setData(Data(), forType: Self.transientType)
        let transcriptChangeCount = pasteboard.changeCount
        pendingRestore = (snapshot, transcriptChangeCount)
        pressPaste()
        Task { [self] in
            try? await Task.sleep(for: Self.restoreDelay)
            // Already restored by a user paste, or replaced by a newer dictation.
            guard pendingRestore?.changeCount == transcriptChangeCount else { return }
            restorePendingContents()
        }
        AppLog.paste.info("paste inserted")
        return true
    }

    /// Puts the user's own clipboard back if the transcript is still on it.
    /// Called when the restore delay ends, or earlier when the user pastes, so
    /// that their paste gets their contents instead of the transcript again.
    func restorePendingContents() {
        guard let pending = pendingRestore else { return }
        pendingRestore = nil
        guard policy.shouldRestorePasteboard(
            expectedChangeCount: pending.changeCount,
            currentChangeCount: pasteboard.changeCount
        ) else {
            AppLog.paste.info("pasteboard changed before restore; preserving newer contents")
            return
        }
        pending.snapshot.restore(to: pasteboard)
    }

    /// While a restore is pending the clipboard holds the previous transcript,
    /// so keep carrying the user's own contents instead of capturing that.
    private func snapshotOfUserContents() -> PasteboardSnapshot {
        if let pendingRestore, pendingRestore.changeCount == pasteboard.changeCount {
            return pendingRestore.snapshot
        }
        return .capture(from: pasteboard)
    }

    private static func synthesizePaste() {
        let source = CGEventSource(stateID: .hidSystemState)
        let key = CGKeyCode(KeyboardLayout.pasteKeyCode())
        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true)
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false)
        keyDown?.flags = .maskCommand
        keyUp?.flags = .maskCommand
        keyDown?.setIntegerValueField(.eventSourceUserData, value: PastePolicy.synthesizedPasteMarker)
        keyUp?.setIntegerValueField(.eventSourceUserData, value: PastePolicy.synthesizedPasteMarker)
        keyDown?.post(tap: .cghidEventTap)
        keyUp?.post(tap: .cghidEventTap)
    }
}

extension NSPasteboard {
    /// Replaces the contents with plain text. `onlyOnThisMac` keeps it off
    /// Universal Clipboard.
    func setText(_ text: String, onlyOnThisMac: Bool = false) {
        prepareForNewContents(with: onlyOnThisMac ? .currentHostOnly : [])
        setString(text, forType: .string)
    }
}

struct PasteboardSnapshot {
    /// How password managers mark what they copy (nspasteboard.org).
    private static let privateTypes: Set<NSPasteboard.PasteboardType> = [
        .init("org.nspasteboard.ConcealedType"),
        .init("org.nspasteboard.TransientType"),
    ]

    private let items: [[NSPasteboard.PasteboardType: Data]]

    /// Whether the contents are a password or similar, which must not reach
    /// Universal Clipboard.
    let isConcealed: Bool

    static func capture(from pasteboard: NSPasteboard) -> PasteboardSnapshot {
        let isConcealed = !privateTypes.isDisjoint(with: pasteboard.types ?? [])
        let items = pasteboard.pasteboardItems?.map { item in
            Dictionary<NSPasteboard.PasteboardType, Data>(uniqueKeysWithValues: item.types.compactMap { type in
                guard let data = item.data(forType: type) else { return nil }
                return (type, data)
            })
        } ?? []
        return PasteboardSnapshot(items: items, isConcealed: isConcealed)
    }

    func restore(to pasteboard: NSPasteboard) {
        // Everything else stays available to the user's other devices.
        pasteboard.prepareForNewContents(with: isConcealed ? .currentHostOnly : [])
        let restored = items.map { entry in
            let item = NSPasteboardItem()
            for (type, data) in entry {
                item.setData(data, forType: type)
            }
            return item
        }
        pasteboard.writeObjects(restored)
    }
}
