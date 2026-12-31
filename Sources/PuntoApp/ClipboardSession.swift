import AppKit
import PuntoCore

/// Перед зміною буфера зберігаємо всі формати у вихідному порядку.
final class ClipboardSession {
    private let pasteboard: NSPasteboard
    private let snapshot: [[(NSPasteboard.PasteboardType, Data)]]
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
        var snapshot: [[(NSPasteboard.PasteboardType, Data)]] = []
        snapshot.reserveCapacity(items.count)
        for item in items {
            let types = item.types
            guard !types.isEmpty else { return nil }
            var representations: [(NSPasteboard.PasteboardType, Data)] = []
            representations.reserveCapacity(types.count)
            for type in types {
                var bytes = item.data(forType: type)
                if bytes == nil, items.count == 1 { bytes = pasteboard.data(forType: type) }
                // AppKit іноді оголошує похідний UTF-16 для RTF без власних даних.
                if bytes == nil, type.rawValue == "public.utf16-external-plain-text" {
                    bytes = item.string(forType: .string)?.data(using: .utf16)
                }
                guard let data = bytes else { return nil }
                representations.append((type, data))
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
        let marker = NSPasteboard.PasteboardType("dev.freepunto.transaction")
        let token = UUID().uuidString
        guard item.setString(text, forType: .string),
              item.setString(token, forType: marker),
              item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType")),
              item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")),
              pasteboard.changeCount == snapshotChangeCount else { return false }
        let revision = pasteboard.prepareForNewContents(with: .currentHostOnly)
        guard revision != snapshotChangeCount, pasteboard.changeCount == revision else { return false }
        // prepareForNewContents вже очистив буфер. Якщо запис не вдався,
        // відновлюємо знімок лише поки ця ревізія належить нам.
        ownership.recordOwnedWrite(changeCount: revision)
        guard pasteboard.writeObjects([item]) else {
            restoreIfOwned()
            return false
        }
        let afterWrite = pasteboard.changeCount
        guard afterWrite == revision || afterWrite == revision &+ 1,
              pasteboard.string(forType: marker) == token,
              pasteboard.changeCount == afterWrite else { return false }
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
        let revision = pasteboard.prepareForNewContents(with: .currentHostOnly)
        if !items.isEmpty, pasteboard.changeCount == revision { pasteboard.writeObjects(items) }
    }
}
