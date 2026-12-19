import AppKit
import PuntoCore

// * -- Вікно налаштувань --
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private enum HotKeySlot {
        case main
        case letterCase
        case transliteration
        case pause
    }

    private let state: AppState
    private let showPermissions: () -> Void
    private let onRecordingChanged: (Bool) -> Void
    private var recordingMonitor: Any?
    private weak var activeRecordingButton: NSButton?
    private var sleeves: [ClosureSleeve] = []
    private var isApplyingLocalEdit = false

    private weak var enabledCheckbox: NSButton?
    private weak var launchAtLoginCheckbox: NSButton?
    private weak var switchingModePopup: NSPopUpButton?
    private weak var fixedTargetPopup: NSPopUpButton?
    private weak var transliterationTargetPopup: NSPopUpButton?
    private weak var caseModePopup: NSPopUpButton?
    private weak var interfaceLanguagePopup: NSPopUpButton?
    private weak var singleControlSidePopup: NSPopUpButton?
    private weak var mainHotKeyLabel: NSTextField?
    private weak var restoreControlButton: NSButton?
    private weak var caseHotKeyLabel: NSTextField?
    private weak var transliterationHotKeyLabel: NSTextField?
    private weak var pauseHotKeyLabel: NSTextField?

    // * -- Створення вікна --
    init(
        state: AppState,
        showPermissions: @escaping () -> Void,
        onRecordingChanged: @escaping (Bool) -> Void
    ) {
        self.state = state
        self.showPermissions = showPermissions
        self.onRecordingChanged = onRecordingChanged
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 710, height: 570),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = AppText.get(.settingsTitle, state.settings.interfaceLanguage)
        window.center()
        super.init(window: window)
        window.delegate = self
        buildContent()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func refreshContent() {
        buildContent()
    }

    /// Синхронізує елементи вже відкритого вікна зі змінами з меню статус-бара.
    func syncControlsFromState() {
        guard !isApplyingLocalEdit, window?.isVisible == true else { return }
        enabledCheckbox?.state = state.settings.isEnabled ? .on : .off
        launchAtLoginCheckbox?.state = LaunchAtLoginController.isEnabled ? .on : .off
        selectPopupItem(switchingModePopup, matching: state.settings.switchingMode)
        selectPopupItem(fixedTargetPopup, matching: state.settings.fixedTargetLanguage)
        selectPopupItem(transliterationTargetPopup, matching: state.settings.transliterationTargetLanguage)
        selectPopupItem(caseModePopup, matching: state.settings.caseMode)
        selectPopupItem(interfaceLanguagePopup, matching: state.settings.interfaceLanguage)
        selectPopupItem(singleControlSidePopup, matching: state.settings.singleControlSide)
        singleControlSidePopup?.isEnabled = (state.settings.mainHotKey == .singleControl)
        mainHotKeyLabel?.stringValue = state.settings.mainHotKey.displayTitle
        restoreControlButton?.isEnabled = (state.settings.mainHotKey != .singleControl)
        caseHotKeyLabel?.stringValue = state.settings.caseHotKey.displayTitle
        transliterationHotKeyLabel?.stringValue = state.settings.transliterationHotKey.displayTitle
        pauseHotKeyLabel?.stringValue = state.settings.pauseHotKey.displayTitle
    }

    private func selectPopupItem<Value: Equatable>(_ popup: NSPopUpButton?, matching target: Value) {
        guard let popup else { return }
        for index in 0..<popup.numberOfItems {
            if let box = popup.item(at: index)?.representedObject as? Box<Value>, box.value == target {
                popup.selectItem(at: index)
                return
            }
        }
    }

    private func applyLocalEdit(_ body: () -> Void) {
        isApplyingLocalEdit = true
        defer { isApplyingLocalEdit = false }
        body()
    }

    // * -- Збирання вікна налаштувань --
    private func buildContent() {
        stopRecording()
        sleeves = []
        window?.title = t(.settingsTitle)
        window?.setContentSize(NSSize(width: 710, height: 570))

        // Створюємо стек для розміщення елементів налаштувань.
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 24, left: 24, bottom: 24, right: 24)
        stack.translatesAutoresizingMaskIntoConstraints = false

        // Основні налаштування застосунку.
        let enabledBox = makeCheckbox(
            title: t(.enabled),
            isOn: state.settings.isEnabled,
            action: { [weak self] isOn in
                self?.applyLocalEdit { self?.state.settings.isEnabled = isOn }
            }
        )
        enabledCheckbox = enabledBox
        stack.addArrangedSubview(enabledBox)

        let loginBox = makeLaunchAtLoginCheckbox()
        launchAtLoginCheckbox = loginBox
        stack.addArrangedSubview(loginBox)

        // Налаштування режимів роботи.
        let (switchingRow, switchingPopup) = makePopupRow(
            title: t(.switchingMode),
            values: SwitchingMode.allCases,
            selected: state.settings.switchingMode,
            titleProvider: { [weak self] mode in
                AppText.switchingModeTitle(mode, self?.state.settings.interfaceLanguage ?? .systemDefault)
            },
            action: { [weak self] mode in
                self?.applyLocalEdit {
                    self?.state.settings.switchingMode = mode
                    self?.state.engine.resetContext()
                }
            }
        )
        switchingModePopup = switchingPopup
        stack.addArrangedSubview(switchingRow)

        // Налаштування фіксованої цільової мови.
        let (fixedRow, fixedPopup) = makePopupRow(
            title: t(.fixedTarget),
            values: [.russian, .ukrainian],
            selected: state.settings.fixedTargetLanguage,
            titleProvider: { $0.statusTitle },
            action: { [weak self] language in
                self?.applyLocalEdit {
                    self?.state.settings.fixedTargetLanguage = language
                    self?.state.engine.resetContext()
                }
            }
        )
        fixedTargetPopup = fixedPopup
        stack.addArrangedSubview(fixedRow)

        // Налаштування мови для транслітерації.
        let (translitRow, translitPopup) = makePopupRow(
            title: t(.transliterationTarget),
            values: [.russian, .ukrainian],
            selected: state.settings.transliterationTargetLanguage,
            titleProvider: { $0.statusTitle },
            action: { [weak self] language in
                self?.applyLocalEdit {
                    self?.state.settings.transliterationTargetLanguage = language
                }
            }
        )
        transliterationTargetPopup = translitPopup
        stack.addArrangedSubview(translitRow)

        // Налаштування режиму зміни регістру.
        let (caseRow, casePopup) = makePopupRow(
            title: t(.caseMode),
            values: CaseMode.allCases,
            selected: state.settings.caseMode,
            titleProvider: { [weak self] mode in
                AppText.caseModeTitle(mode, self?.state.settings.interfaceLanguage ?? .systemDefault)
            },
            action: { [weak self] mode in
                self?.applyLocalEdit { self?.state.settings.caseMode = mode }
            }
        )
        caseModePopup = casePopup
        stack.addArrangedSubview(caseRow)

        // Налаштування мови інтерфейсу застосунку.
        let (interfaceRow, interfacePopup) = makePopupRow(
            title: t(.interfaceLanguage),
            values: InterfaceLanguage.allCases,
            selected: state.settings.interfaceLanguage,
            titleProvider: { $0.title },
            action: { [weak self] language in
                self?.applyLocalEdit { self?.state.settings.interfaceLanguage = language }
                DispatchQueue.main.async { [weak self] in
                    self?.buildContent()
                }
            }
        )
        interfaceLanguagePopup = interfacePopup
        stack.addArrangedSubview(interfaceRow)

        addSeparator(to: stack)

        // Налаштування гарячих клавіш.
        stack.addArrangedSubview(makeMainHotKeyRow())

        let (controlSideRow, controlSidePopup) = makePopupRow(
            title: t(.singleControlSide),
            values: SingleControlSide.allCases,
            selected: state.settings.singleControlSide,
            titleProvider: { [weak self] side in
                AppText.singleControlSideTitle(side, self?.state.settings.interfaceLanguage ?? .systemDefault)
            },
            action: { [weak self] side in
                self?.applyLocalEdit { self?.state.settings.singleControlSide = side }
            }
        )
        controlSidePopup.isEnabled = (state.settings.mainHotKey == .singleControl)
        singleControlSidePopup = controlSidePopup
        stack.addArrangedSubview(controlSideRow)

        let (caseHotKeyRow, caseLabel) = makeHotKeyRow(
            slot: .letterCase,
            title: t(.caseHotkey),
            hotKey: state.settings.caseHotKey,
            update: { [weak self] hotKey in
                self?.applyLocalEdit { self?.state.settings.caseHotKey = hotKey }
            }
        )
        caseHotKeyLabel = caseLabel
        stack.addArrangedSubview(caseHotKeyRow)

        let (translitHotKeyRow, translitLabel) = makeHotKeyRow(
            slot: .transliteration,
            title: t(.transliterationHotkey),
            hotKey: state.settings.transliterationHotKey,
            update: { [weak self] hotKey in
                self?.applyLocalEdit { self?.state.settings.transliterationHotKey = hotKey }
            }
        )
        transliterationHotKeyLabel = translitLabel
        stack.addArrangedSubview(translitHotKeyRow)

        let (pauseHotKeyRow, pauseLabel) = makeHotKeyRow(
            slot: .pause,
            title: t(.pauseHotkey),
            hotKey: state.settings.pauseHotKey,
            update: { [weak self] hotKey in
                self?.applyLocalEdit { self?.state.settings.pauseHotKey = hotKey }
            }
        )
        pauseHotKeyLabel = pauseLabel
        stack.addArrangedSubview(pauseHotKeyRow)

        // Налаштування доступів macOS.
        addSeparator(to: stack)
        let permissions = NSButton(title: t(.openPermissions), target: self, action: #selector(openPermissions))
        stack.addArrangedSubview(permissions)

        let contentView = NSView()
        contentView.addSubview(stack)
        window?.contentView = contentView
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        ])
    }

    // Базовий checkbox із closure-обробником.
    private func makeCheckbox(title: String, isOn: Bool, action: @escaping (Bool) -> Void) -> NSButton {
        let button = NSButton(checkboxWithTitle: title, target: nil, action: nil)
        button.state = isOn ? .on : .off
        let sleeve = retainSleeve {
            action(button.state == .on)
        }
        button.target = sleeve
        button.action = #selector(ClosureSleeve.invoke)
        return button
    }

    // Checkbox запуску при вході з синхронізацією реального статусу ServiceManagement.
    private func makeLaunchAtLoginCheckbox() -> NSButton {
        let button = NSButton(checkboxWithTitle: t(.launchAtLogin), target: nil, action: nil)
        button.state = LaunchAtLoginController.isEnabled ? .on : .off
        let sleeve = retainSleeve { [weak self, weak button] in
            guard let self, let button else { return }
            let requestedValue = button.state == .on
            do {
                let status = try LaunchAtLoginController.setEnabled(requestedValue)
                let enabled = (status == .enabled)
                self.applyLocalEdit { self.state.settings.launchAtLogin = enabled }
                button.state = enabled ? .on : .off
                if status == .requiresApproval {
                    Diagnostics.showLoginItemApprovalAlert(language: self.state.settings.interfaceLanguage)
                }
            } catch {
                self.applyLocalEdit { self.state.settings.launchAtLogin = LaunchAtLoginController.isEnabled }
                button.state = LaunchAtLoginController.isEnabled ? .on : .off
                Diagnostics.showError(self.t(.launchAtLoginUnavailable), detail: error.localizedDescription, language: self.state.settings.interfaceLanguage)
            }
        }
        button.target = sleeve
        button.action = #selector(ClosureSleeve.invoke)
        return button
    }

    // Універсальний рядок popup-вибору.
    private func makePopupRow<Value: Equatable>(
        title: String,
        values: [Value],
        selected: Value,
        titleProvider: @escaping (Value) -> String,
        action: @escaping (Value) -> Void
    ) -> (NSView, NSPopUpButton) {
        let row = rowStack()
        row.addArrangedSubview(label(title))

        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        for (index, value) in values.enumerated() {
            popup.addItem(withTitle: titleProvider(value))
            popup.item(at: index)?.representedObject = Box(value)
            if value == selected {
                popup.selectItem(at: index)
            }
        }
        let sleeve = retainSleeve {
            guard let box = popup.selectedItem?.representedObject as? Box<Value> else {
                return
            }
            action(box.value)
        }
        popup.target = sleeve
        popup.action = #selector(ClosureSleeve.invoke)
        row.addArrangedSubview(popup)
        return (row, popup)
    }

    // Налаштування основної команди: за замовчуванням Control, але можна записати явну комбінацію.
    private func makeMainHotKeyRow() -> NSView {
        let row = rowStack()
        row.addArrangedSubview(label(t(.mainHotkey)))

        let valueLabel = NSTextField(labelWithString: state.settings.mainHotKey.displayTitle)
        valueLabel.widthAnchor.constraint(equalToConstant: 140).isActive = true
        mainHotKeyLabel = valueLabel
        row.addArrangedSubview(valueLabel)

        let restore = NSButton(title: t(.restoreControl), target: nil, action: nil)
        restore.widthAnchor.constraint(equalToConstant: 150).isActive = true
        restore.isEnabled = state.settings.mainHotKey != .singleControl
        restoreControlButton = restore

        let record = NSButton(title: t(.record), target: nil, action: nil)
        record.widthAnchor.constraint(equalToConstant: 150).isActive = true
        let recordSleeve = retainSleeve { [weak self, weak record, weak valueLabel, weak restore] in
            guard let self, let record, let valueLabel else { return }
            self.startRecording(slot: .main, button: record) { hotKey in
                valueLabel.stringValue = hotKey.displayTitle
                self.applyLocalEdit { self.state.settings.mainHotKey = hotKey }
                restore?.isEnabled = (hotKey != .singleControl)
                self.singleControlSidePopup?.isEnabled = (hotKey == .singleControl)
            }
        }
        record.target = recordSleeve
        record.action = #selector(ClosureSleeve.invoke)
        row.addArrangedSubview(record)

        let restoreSleeve = retainSleeve { [weak self, weak valueLabel, weak restore] in
            guard let self else { return }
            self.applyLocalEdit { self.state.settings.mainHotKey = .singleControl }
            valueLabel?.stringValue = self.state.settings.mainHotKey.displayTitle
            restore?.isEnabled = false
            self.singleControlSidePopup?.isEnabled = true
        }
        restore.target = restoreSleeve
        restore.action = #selector(ClosureSleeve.invoke)
        row.addArrangedSubview(restore)

        return row
    }

    // Рядок запису гарячої клавіші.
    private func makeHotKeyRow(
        slot: HotKeySlot,
        title: String,
        hotKey: HotKey,
        update: @escaping (HotKey) -> Void
    ) -> (NSView, NSTextField) {
        let row = rowStack()
        row.addArrangedSubview(label(title))

        let valueLabel = NSTextField(labelWithString: hotKey.displayTitle)
        valueLabel.widthAnchor.constraint(equalToConstant: 140).isActive = true
        row.addArrangedSubview(valueLabel)

        let record = NSButton(title: t(.record), target: nil, action: nil)
        record.widthAnchor.constraint(equalToConstant: 150).isActive = true
        let sleeve = retainSleeve { [weak self, weak record, weak valueLabel] in
            guard let self, let record, let valueLabel else { return }
            self.startRecording(slot: slot, button: record) { hotKey in
                valueLabel.stringValue = hotKey.displayTitle
                update(hotKey)
            }
        }
        record.target = sleeve
        record.action = #selector(ClosureSleeve.invoke)
        row.addArrangedSubview(record)
        return (row, valueLabel)
    }

    // Локальний запис наступного keyDown для налаштування hotkey (із тимчасовою паузою глобального tap).
    private func startRecording(slot: HotKeySlot, button: NSButton, update: @escaping (HotKey) -> Void) {
        stopRecording()
        activeRecordingButton = button
        button.title = t(.pressKeys)
        onRecordingChanged(true)
        recordingMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak button] event in
            guard let self else { return nil }
            let modifiers = HotKeyModifiers(modifierFlags: event.modifierFlags)
            let keyCode = Int(event.keyCode)

            // Якщо натиснуто Esc без модифікаторів — скасовуємо запис
            if keyCode == 53 && modifiers.isEmpty {
                button?.title = self.t(.record)
                self.activeRecordingButton = nil
                self.stopRecording()
                return nil
            }

            // Валідація: гаряча клавіша повинна містити хоча б один модифікатор (Cmd/Opt/Ctrl/Shift)
            // або бути F-клавішею (F1–F12). Одиночні літери заборонені, щоб не блокувати звичайний ввід!
            let isFunctionKey = HotKey.isFunctionKey(keyCode)
            let hasModifiers = !modifiers.isEmpty

            if !hasModifiers && !isFunctionKey {
                NSSound.beep()
                rawLog("startRecording: відхилено клавішу без модифікаторів (keyCode=\(keyCode))")
                return nil
            }

            let hotKey = HotKey.combination(keyCode: keyCode, modifiers: modifiers)

            // Перевірка конфлікту тільки з іншими діями (поточний слот дозволено перезаписати тією ж комбінацією)
            if self.hasConflict(with: hotKey, excluding: slot) {
                NSSound.beep()
                rawLog("startRecording: виявлено конфлікт гарячих клавіш з \(hotKey.displayTitle)")
                Diagnostics.showError(self.t(.hotkeyConflict), language: self.state.settings.interfaceLanguage)
                button?.title = self.t(.record)
                self.activeRecordingButton = nil
                self.stopRecording()
                return nil
            }

            update(hotKey)
            button?.title = self.t(.record)
            self.activeRecordingButton = nil
            self.stopRecording()
            return nil
        }
    }

    private func hasConflict(with hotKey: HotKey, excluding slot: HotKeySlot) -> Bool {
        let entries: [(HotKeySlot, HotKey)] = [
            (.main, state.settings.mainHotKey),
            (.letterCase, state.settings.caseHotKey),
            (.transliteration, state.settings.transliterationHotKey),
            (.pause, state.settings.pauseHotKey),
        ]
        return entries.contains { entry in
            entry.0 != slot && entry.1 == hotKey
        }
    }

    private func stopRecording() {
        let wasRecording = recordingMonitor != nil || activeRecordingButton != nil
        if let recordingMonitor {
            NSEvent.removeMonitor(recordingMonitor)
        }
        recordingMonitor = nil
        activeRecordingButton?.title = t(.record)
        activeRecordingButton = nil
        if wasRecording {
            onRecordingChanged(false)
        }
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        stopRecording()
    }

    // Утримуємо target-об'єкти AppKit, щоб closure не звільнялися.
    private func retainSleeve(_ closure: @escaping () -> Void) -> ClosureSleeve {
        let sleeve = ClosureSleeve(closure)
        sleeves.append(sleeve)
        return sleeve
    }

    @objc private func openPermissions() {
        showPermissions()
    }

    private func rowStack() -> NSStackView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        return row
    }

    // Допоміжні методи для створення елементів інтерфейсу.
    private func label(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.widthAnchor.constraint(equalToConstant: 185).isActive = true
        return label
    }

    private func addSeparator(to stack: NSStackView) {
        let box = NSBox()
        box.boxType = .separator
        box.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(box)
        box.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -48).isActive = true
    }

    private func t(_ key: AppText.Key) -> String {
        AppText.get(key, state.settings.interfaceLanguage)
    }
}

// * -- Допоміжний клас-контейнер для передачі об'єктів у представлені значення NSPopUpButton --
private final class Box<Value> {
    let value: Value

    init(_ value: Value) {
        self.value = value
    }
}

// * -- Спеціальний sleeve-клас для утримання closure-обробників подій AppKit контролерів --
private final class ClosureSleeve: NSObject {
    private let closure: () -> Void

    init(_ closure: @escaping () -> Void) {
        self.closure = closure
    }

    @objc func invoke() {
        closure()
    }
}

// * -- Допоміжне розширення для перенесення модифікаторів із системного NSEvent --
private extension HotKeyModifiers {
    init(modifierFlags: NSEvent.ModifierFlags) {
        var modifiers: HotKeyModifiers = []
        if modifierFlags.contains(.control) { modifiers.insert(.control) }
        if modifierFlags.contains(.option) { modifiers.insert(.option) }
        if modifierFlags.contains(.shift) { modifiers.insert(.shift) }
        if modifierFlags.contains(.command) { modifiers.insert(.command) }
        self = modifiers
    }
}
