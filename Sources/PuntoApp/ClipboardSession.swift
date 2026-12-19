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
        guard let items = pasteboard.pasteboardItems else { return nil }
        var snapshot: [[NSPasteboard.PasteboardType: Data]] = []
        snapshot.reserveCapacity(items.count)
        for item in items {
            let types = item.types
            var representations: [NSPasteboard.PasteboardType: Data] = [:]
            representations.reserveCapacity(types.count)
            for type in types {
                if let data = item.data(forType: type) {
                    representations[type] = data
                }
            }
            // Якщо елемент має типи, але жодного формату не вдалося прочитати — не ризикуємо буфером.
            if !types.isEmpty && representations.isEmpty {
                return nil
            }
            guard !representations.isEmpty else { return nil }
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
        guard revision != snapshotChangeCount else { return false }
        ownership.recordOwnedWrite(changeCount: revision)
        return pasteboard.changeCount == revision && pasteboard.writeObjects([item]) && isOwned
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
