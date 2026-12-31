import AppKit
import PuntoCore

// * -- Глобальні гарячі клавіші --
final class HotKeyController {
    struct Actions {
        var main: () -> Void
        var letterCase: () -> Void
        var transliteration: () -> Void
        var pause: () -> Void
        var interaction: () -> Void = {}
    }

    private let settingsProvider: () -> PuntoSettings
    private let actions: Actions
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var controlIsDown = false
    private var singleControlCandidate: (key: Int64, time: TimeInterval)?
    private static let singleControlMaxTapDuration: TimeInterval = 0.35

    /// Тимчасово пропускає всі події під час запису гарячих клавіш у вікні налаштувань.
    var isSuspended = false {
        didSet { resetSingleControlState() }
    }

    var isRunning: Bool {
        guard let eventTap, runLoopSource != nil else { return false }
        return CFMachPortIsValid(eventTap) && CGEvent.tapIsEnabled(tap: eventTap)
    }

    init(settingsProvider: @escaping () -> PuntoSettings, actions: Actions) {
        self.settingsProvider = settingsProvider
        self.actions = actions
    }

    // * -- Підключення глобального перехоплювача клавіш --
    @discardableResult
    func start(showErrorDialog: Bool = false) -> Bool {
        stop()

        let mask =
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.flagsChanged.rawValue) |
            (1 << CGEventType.leftMouseDown.rawValue) |
            (1 << CGEventType.rightMouseDown.rawValue) |
            (1 << CGEventType.otherMouseDown.rawValue) |
            (1 << CGEventType.scrollWheel.rawValue) |
            (1 << CGEventType.tapDisabledByTimeout.rawValue) |
            (1 << CGEventType.tapDisabledByUserInput.rawValue)

        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else {
                return Unmanaged.passUnretained(event)
            }

            let controller = Unmanaged<HotKeyController>.fromOpaque(refcon).takeUnretainedValue()
            return controller.handle(type: type, event: event)
        }

        // Пробуємо session event tap, якщо не вдалося — hid event tap
        var tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        )
        if tap == nil {
            tap = CGEvent.tapCreate(
                tap: .cghidEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: CGEventMask(mask),
                callback: callback,
                userInfo: Unmanaged.passUnretained(self).toOpaque()
            )
        }

        guard let createdTap = tap else {
            rawLog("HotKeyController: не вдалося створити CGEventTap (потрібен дозвіл Accessibility / Input Monitoring)")
            if showErrorDialog {
                let language = settingsProvider().interfaceLanguage
                Diagnostics.showError(
                    AppText.get(.globalHotkeysUnavailable, language),
                    detail: AppText.get(.globalHotkeysUnavailableDetail, language),
                    language: language
                )
            }
            return false
        }

        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, createdTap, 0) else { return false }
        eventTap = createdTap
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: createdTap, enable: true)
        rawLog("HotKeyController: глобальний event tap успішно активовано")
        return true
    }

    // * -- Вимкнення глобального перехоплювача клавіш --
    func stop() {
        if let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: false)
        }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
        resetSingleControlState()
    }

    private func resetSingleControlState() {
        singleControlCandidate = nil
        controlIsDown = false
    }

    // * -- Обробка події клавіатури --
    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // Відновлюємо tap після системного таймауту обробки подій.
        if type == .tapDisabledByTimeout {
            resetSingleControlState()
            if let eventTap {
                CGEvent.tapEnable(tap: eventTap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        // Якщо tap вимкнено користувачем або системою (наприклад, відкликано дозвіл TCC),
        // у жодному разі не викликаємо tapEnable, щоб не спричинити дедлок із WindowServer.
        if type == .tapDisabledByUserInput {
            rawLog("HotKeyController: tap вимкнено користувачем або системою (tapDisabledByUserInput). Зупиняємо перехоплювач.")
            DispatchQueue.main.async { [weak self] in
                self?.stop()
            }
            return Unmanaged.passUnretained(event)
        }

        // Ігноруємо власні синтетичні події FreePunto, щоб не ретригерити команди.
        if event.getIntegerValueField(.eventSourceUserData) == freePuntoSyntheticEventMarker {
            return Unmanaged.passUnretained(event)
        }

        // Під час запису комбінації у налаштуваннях не перехоплюємо події.
        if isSuspended {
            resetSingleControlState()
            return Unmanaged.passUnretained(event)
        }

        // Прокручування з затиснутим Control (наприклад, zoom) скасовує одиночний Control.
        if type == .scrollWheel {
            resetSingleControlState()
            return Unmanaged.passUnretained(event)
        }

        let settings = settingsProvider()

        // Будь-який клік миші скасовує кандидата на одиночне натискання Control.
        if type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown {
            resetSingleControlState()
            actions.interaction()
            return Unmanaged.passUnretained(event)
        }

        // Одиночний Control відстежується через flagsChanged, а не через keyDown.
        if type == .flagsChanged {
            if consumeControlChange(key: event.getIntegerValueField(.keyboardEventKeycode),
                                    flags: event.flags, settings: settings,
                                    time: ProcessInfo.processInfo.systemUptime) {
                rawLog("HotKeyController: main action triggered (singleControl)")
                DispatchQueue.main.async(execute: actions.main)
            }
            return Unmanaged.passUnretained(event)
        }

        guard type == .keyDown else {
            return Unmanaged.passUnretained(event)
        }

        resetSingleControlState()

        // Pause працює навіть при вимкненому FreePunto.
        if matches(settings.pauseHotKey, event: event) {
            guard event.getIntegerValueField(.keyboardEventAutorepeat) == 0 else { return nil }
            DispatchQueue.main.async(execute: actions.pause)
            return nil
        }

        // Інші команди доступні тільки в увімкненому стані.
        guard settings.isEnabled else {
            return Unmanaged.passUnretained(event)
        }

        if matches(settings.mainHotKey, event: event) {
            guard event.getIntegerValueField(.keyboardEventAutorepeat) == 0 else { return nil }
            rawLog("HotKeyController: main action triggered (keyCombo)")
            DispatchQueue.main.async(execute: actions.main)
            return nil
        }

        if matches(settings.caseHotKey, event: event) {
            guard event.getIntegerValueField(.keyboardEventAutorepeat) == 0 else { return nil }
            DispatchQueue.main.async(execute: actions.letterCase)
            return nil
        }

        if matches(settings.transliterationHotKey, event: event) {
            guard event.getIntegerValueField(.keyboardEventAutorepeat) == 0 else { return nil }
            DispatchQueue.main.async(execute: actions.transliteration)
            return nil
        }

        actions.interaction()
        return Unmanaged.passUnretained(event)
    }

    // Відстежуємо коротке натискання і відпускання одиночного Control.
    func consumeControlChange(key: Int64, flags: CGEventFlags, settings: PuntoSettings, time: TimeInterval) -> Bool {
        let modifiers = normalizedFlags(flags)
        let wasDown = controlIsDown
        controlIsDown = modifiers.contains(.maskControl)
        let candidate = singleControlCandidate
        singleControlCandidate = nil

        guard settings.isEnabled, settings.mainHotKey.kind == .singleControl,
              key == 59 || key == 62 else { return false }
        switch settings.singleControlSide {
        case .left where key != 59, .right where key != 62: return false
        default: break
        }

        // При одночасному натисканні обох Control загальний прапорець
        // залишається активним аж до відпускання останньої клавіші.
        if !wasDown && modifiers == .maskControl {
            singleControlCandidate = (key, time)
            return false
        }
        guard modifiers.isEmpty, let candidate, candidate.key == key else { return false }
        return (0...Self.singleControlMaxTapDuration).contains(time - candidate.time)
    }

    // Порівнюємо keyCode і нормалізовані модифікатори.
    private func matches(_ hotKey: HotKey, event: CGEvent) -> Bool {
        guard hotKey.kind == .keyCombination,
              let keyCode = hotKey.keyCode,
              Int(event.getIntegerValueField(.keyboardEventKeycode)) == keyCode else {
            return false
        }

        // Захист: якщо комбінація не має модифікаторів і не є F-клавішею, не перехоплюємо її
        if hotKey.modifiers.isEmpty && !HotKey.isFunctionKey(keyCode) {
            return false
        }

        return HotKeyModifiers(eventFlags: normalizedFlags(event.flags)) == hotKey.modifiers
    }

    private func normalizedFlags(_ flags: CGEventFlags) -> CGEventFlags {
        flags.intersection([.maskControl, .maskAlternate, .maskShift, .maskCommand])
    }
}

// * -- Розширення для перетворення CGEventFlags у HotKeyModifiers --
private extension HotKeyModifiers {
    init(eventFlags: CGEventFlags) {
        var modifiers: HotKeyModifiers = []
        if eventFlags.contains(.maskControl) { modifiers.insert(.control) }
        if eventFlags.contains(.maskAlternate) { modifiers.insert(.option) }
        if eventFlags.contains(.maskShift) { modifiers.insert(.shift) }
        if eventFlags.contains(.maskCommand) { modifiers.insert(.command) }
        self = modifiers
    }
}
