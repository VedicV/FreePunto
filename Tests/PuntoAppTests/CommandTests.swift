import AppKit
import Testing
@testable import FreePunto

@MainActor
@Suite struct CommandTests {
    @Test func onlyIsolatedShortControlTapsTrigger() {
        let hotKeys = HotKeyController(settingsProvider: { .default }, actions: .init(
            main: {}, letterCase: {}, transliteration: {}, pause: {}))
        func change(_ key: Int64, _ flags: CGEventFlags, _ time: TimeInterval) -> Bool {
            hotKeys.consumeControlChange(key: key, flags: flags, settings: .default, time: time)
        }
        #expect(!change(59, .maskControl, 1))
        #expect(change(59, [], 1.1))
        #expect(!change(62, .maskControl, 2))
        #expect(!change(62, [], 2.5))
        #expect(!change(59, .maskControl, 3))
        #expect(!change(62, .maskControl, 3.05))
        #expect(!change(59, .maskControl, 3.1))
        #expect(!change(62, [], 3.15))
        #expect(!change(62, .maskControl, 4))
        hotKeys.isSuspended = true
        hotKeys.isSuspended = false
        #expect(!change(62, [], 4.1))
        #expect(!change(62, .maskControl, 5))
        #expect(change(62, [], 5.1))
    }

    @Test func onlyCompleteSelectionsMatch() {
        #expect(!TextIOController.selectionMatches("hello", "hell", web: true))
        #expect(!TextIOController.selectionMatches("hell", "hello", web: true))
        #expect(!TextIOController.selectionMatches("é", "e\u{301}", web: true))
        #expect(TextIOController.selectionMatches("a b\r\nc", "a\u{a0}b\nc", web: true))
        #expect(!TextIOController.selectionMatches("a b", "a\u{a0}b", web: false))
    }

    @Test func queuedRepeatRequiresTheSameFieldWindowAndProcess() {
        let io = TextIOController()
        let first = AXUIElementCreateApplication(101)
        let other = AXUIElementCreateApplication(102)
        let bundle = "com.openai.codex"
        #expect(io.beginCommand(bundleIdentifier: bundle, focus: (101, bundle, first, first)))
        io.endCommand()
        #expect(!io.beginCommand(bundleIdentifier: bundle, focus: (101, bundle, first, other), isRepeat: true))
        #expect(!io.beginCommand(bundleIdentifier: bundle, focus: (101, bundle, other, first), isRepeat: true))
        #expect(!io.beginCommand(bundleIdentifier: bundle, focus: (102, bundle, first, first), isRepeat: true))
        #expect(io.beginCommand(bundleIdentifier: bundle, focus: (101, bundle, first, first), isRepeat: true))
        io.endCommand()
        io.cancelCurrentCommand()
        #expect(!io.beginCommand(bundleIdentifier: bundle, focus: (101, bundle, first, first), isRepeat: true))
    }
}
