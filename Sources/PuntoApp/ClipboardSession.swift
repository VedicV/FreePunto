import AppKit
import PuntoCore

/// Доступ до pasteboard лише з головного потоку; зберігаються доступні формати даних
/// із пропуском порожніх promised-типів, якщо для непорожнього елемента збережено хоча б один формат.
final class ClipboardSession {
    private let pasteboard: NSPasteboard
    private let snapshot: [[NSPasteboard.PasteboardType: Data]]
    let snapshotChangeCount: Int
    private var ownership = ClipboardOwnership()

    init?(pasteboard: NSPasteboard) {
        if #available(macOS 15.4, *), pasteboard.accessBehavior == .alwaysDeny { return nil }
        let revision = pasteboard.changeCount
        let items: [NSPasteboardItem]
        if let existingItems = pasteboard.pasteboardItems {
            items = existingItems
        } else if pasteboard.types?.isEmpty != false {
            items = []
        } else {
            return nil
        }
        var snapshot: [[NSPasteboard.PasteboardType: Data]] = []
        snapshot.reserveCapacity(items.count)
        for item in items {
            let types = item.types
            if types.isEmpty {
                continue
            }
            var representations: [NSPasteboard.PasteboardType: Data] = [:]
            representations.reserveCapacity(types.count)
            for type in types {
                if let data = item.data(forType: type) {
                    representations[type] = data
                } else if items.count == 1, let data = pasteboard.data(forType: type) {
                    representations[type] = data
                }
            }
            // Якщо елемент має типи, але жодного формату не вдалося прочитати — не ризикуємо буфером.
            if !types.isEmpty && representations.isEmpty {
                return nil
            }
            snapshot.append(representations)
        }
        guard pasteboard.changeCount == revision else { return nil }
        self.pasteboard = pasteboard
        self.snapshotChangeCount = revision
        self.snapshot = snapshot
    }

    var isOwned: Bool { ownership.canRestore(currentChangeCount: pasteboard.changeCount) }

    func write(_ text: String) -> Bool {
        let item = NSPasteboardItem()
        guard item.setString(text, forType: .string),
              item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType")),
              item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")),
              pasteboard.changeCount == snapshotChangeCount else { return false }
        let revision = pasteboard.prepareForNewContents(with: .currentHostOnly)
        guard revision != snapshotChangeCount, pasteboard.changeCount == revision else { return false }
        guard pasteboard.writeObjects([item]) else { return false }
        let afterWrite = pasteboard.changeCount
        guard afterWrite == revision || afterWrite == revision + 1 else { return false }
        ownership.recordOwnedWrite(changeCount: afterWrite)
        return isOwned
    }

    func adoptVerifiedCopy(changeCount: Int) {
        guard pasteboard.changeCount == changeCount else { return }
        ownership.recordOwnedWrite(changeCount: changeCount)
    }

    func restoreIfOwned() {
        guard isOwned else { return }
        var items: [NSPasteboardItem] = []
        items.reserveCapacity(snapshot.count)
        for data in snapshot {
            let item = NSPasteboardItem()
            for (type, value) in data {
                guard item.setData(value, forType: type) else { return }
            }
            items.append(item)
        }
        guard isOwned else { return }
        let revision = pasteboard.clearContents()
        if !items.isEmpty, pasteboard.changeCount == revision { pasteboard.writeObjects(items) }
    }
}
