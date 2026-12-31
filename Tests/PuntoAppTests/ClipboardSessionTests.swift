import AppKit
import Testing
@testable import FreePunto

@MainActor
@Suite struct ClipboardSessionTests {
    @Test func preservesItemsAndTypeOrder() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let first = NSPasteboardItem()
        let second = NSPasteboardItem()
        let formats = [NSPasteboard.PasteboardType.html, .string, .rtf]
        for type in formats { try #require(first.setString(type.rawValue, forType: type)) }
        try #require(second.setString("next", forType: .string))
        try #require(board.writeObjects([first, second]))
        let original = try #require(board.pasteboardItems?.first)
        let types = original.types
        let data = try types.map { type in
            if let bytes = original.data(forType: type) { return bytes }
            #expect(type.rawValue == "public.utf16-external-plain-text")
            return try #require(original.string(forType: .string)?.data(using: .utf16))
        }
        let session = try #require(ClipboardSession(pasteboard: board))
        try #require(session.write("temporary"))
        #expect(board.string(forType: .string) == "temporary")
        session.restoreIfOwned()
        let items = try #require(board.pasteboardItems)
        try #require(items.count == 2)
        #expect(items[0].types == types)
        for (type, bytes) in zip(types, data) { #expect(items[0].data(forType: type) == bytes) }
        #expect(items[1].string(forType: .string) == "next")
    }

    @Test func refusesPartialSnapshot() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let missing = NSPasteboard.PasteboardType("dev.freepunto.unavailable")
        board.declareTypes([.string, missing], owner: nil)
        try #require(board.setString("keep", forType: .string))
        #expect(ClipboardSession(pasteboard: board) == nil)
        #expect(board.string(forType: .string) == "keep")
    }

    @Test func externalCopyWins() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let session = try #require(ClipboardSession(pasteboard: board))
        try #require(session.write("temporary"))
        board.clearContents()
        try #require(board.setString("external", forType: .string))
        session.restoreIfOwned()
        #expect(board.string(forType: .string) == "external")
    }
}
