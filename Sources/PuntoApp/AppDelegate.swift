import AppKit
import Carbon
import PuntoCore

// * -- Головний контролер menu bar застосунку --
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let state = AppState()
    private let textIO = TextIOController()
    private let inputSources = InputSourceController()
    private var statusItem: NSStatusItem?
    private var hotKeys: HotKeyController?
    private var settingsWindowController: SettingsWindowController?
    // * -- Послідовна черга для тяжкої частини команд (читання/заміна тексту) --
    private let commandQueue = DispatchQueue(label: "com.freepunto.command")
    private var isRunningCommand = false
    private var pendingLayoutRepeat: UInt64?
    private var isProgrammaticLayoutChange = false
    private var layoutChangeGeneration: UInt64 = 0
    private var statusGeneration: UInt64 = 0
    private var interactionGeneration: UInt64 = 0
    private var permissionTimer: Timer?
    private var permissionTimerFastMode: Bool?
    private var isShowingCommandStatus = false
    private var hasActiveContext = false
    private var enabledManualAXPids: Set<pid_t> = []

    private static let buildTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private func resetConversionContext() {
        interactionGeneration &+= 1
        // Швидкий шлях при звичайному наборі тексту: не чіпаємо NSLock без активного контексту.
        guard hasActiveContext || isRunningCommand || pendingLayoutRepeat != nil else { return }
        hasActiveContext = false
        pendingLayoutRepeat = nil
        textIO.cancelCurrentCommand()
        state.engine.resetContext()
    }

    private func reschedulePermissionTimer(trustedAndRunning: Bool) {
        let wantsFast = !trustedAndRunning
        if permissionTimerFastMode == wantsFast, permissionTimer != nil {
            return
        }
        permissionTimerFastMode = wantsFast
        permissionTimer?.invalidate()
        let interval: TimeInterval = wantsFast ? 1.0 : 15.0
        let tolerance: TimeInterval = wantsFast ? 0.2 : 3.0
        let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.checkAndStartHotKeysIfNeeded()
        }
        timer.tolerance = tolerance
        permissionTimer = timer
    }

    private func ensureManualAccessibilityIfNeeded(for app: NSRunningApplication?) {
        guard let app,
              Diagnostics.accessibilityTrusted(prompt: false),
              AppEnvironmentClassifier.needsManualAccessibility(bundleIdentifier: app.bundleIdentifier) else {
            return
        }
        let pid = app.processIdentifier
        guard !enabledManualAXPids.contains(pid) else { return }
        enabledManualAXPids.insert(pid)
        commandQueue.async {
            AXHelper.enableManualAccessibility(for: pid)
        }
    }

    private func resolveFocus(
        pid: pid_t?,
        bundleID: String?,
        hasAX: Bool,
        capturedInteraction: UInt64
    ) -> (pid: pid_t, bundle: String?, window: AXUIElement, element: AXUIElement)? {
        guard hasAX, let pid else { return nil }
        let needsAX = AppEnvironmentClassifier.needsManualAccessibility(bundleIdentifier: bundleID)
        let shouldPreEnable: Bool = DispatchQueue.main.sync {
            needsAX && self.enabledManualAXPids.insert(pid).inserted
        }
        if shouldPreEnable {
            AXHelper.enableManualAccessibility(for: pid)
        }

        let bareContainerRoles: Set<String> = [kAXWindowRole, "AXWebArea", kAXScrollAreaRole, kAXUnknownRole]
        func isBareContainer(_ focus: (pid: pid_t, bundle: String?, window: AXUIElement, element: AXUIElement)?) -> Bool {
            guard let focus, focus.pid == pid else { return true }
            let role = AXHelper.stringAttribute(kAXRoleAttribute, from: focus.element) ?? kAXUnknownRole
            guard bareContainerRoles.contains(role) else { return false }
            if AXHelper.boolAttribute("AXEditable", from: focus.element) == true { return false }
            if role == "AXWebArea" && AXHelper.isSettable("AXSelectedTextMarkerRange", focus.element) { return false }
            return true
        }

        var focus = AXHelper.currentFocus()
        if focus != nil && focus?.pid != pid {
            focus = nil
        }
        if !isBareContainer(focus) {
            return focus
        }

        if !shouldPreEnable {
            // Після перезавантаження вебвмісту Codex може втратити AX-дерево без зміни PID.
            // Якщо поле недоступне, один раз повторюємо запит навіть для відомого процесу.
            let shouldRetry: Bool = DispatchQueue.main.sync {
                guard self.interactionGeneration == capturedInteraction, self.state.settings.isEnabled else { return false }
                return needsAX || self.enabledManualAXPids.insert(pid).inserted
            }
            if shouldRetry {
                AXHelper.enableManualAccessibility(for: pid)
            }
        }

        let deadline = ProcessInfo.processInfo.systemUptime + 0.12
        var bestFocus = focus
        while ProcessInfo.processInfo.systemUptime < deadline {
            let stillCurrent: Bool = DispatchQueue.main.sync {
                self.interactionGeneration == capturedInteraction && self.state.settings.isEnabled
            }
            guard stillCurrent else { return nil }
            Thread.sleep(forTimeInterval: 0.02)
            let candidate = AXHelper.currentFocus()
            guard let candidate, candidate.pid == pid else { continue }
            if !isBareContainer(candidate) {
                return candidate
            }
            bestFocus = candidate
        }
        return bestFocus
    }

    // * -- Запуск застосунку і підключення системних обробників --
    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        // Синхронізуємо стан автозапуску з реальним SMAppService до побудови меню.
        let actualLaunchAtLogin = LaunchAtLoginController.isEnabled
        if state.settings.launchAtLogin != actualLaunchAtLogin {
            state.settings.launchAtLogin = actualLaunchAtLogin
        }

        state.onSettingsChanged = { [weak self] in
            self?.refreshAfterSettingsChange()
        }

        hotKeys = HotKeyController(
            settingsProvider: { [weak state] in state?.settings ?? .default },
            actions: HotKeyController.Actions(
                main: { [weak self] in self?.performLayoutConversion() },
                letterCase: { [weak self] in self?.performCaseConversion() },
                transliteration: { [weak self] in self?.performTransliteration() },
                pause: { [weak self] in self?.toggleEnabled() },
                interaction: { [weak self] in self?.resetConversionContext() }
            )
        )

        rebuildMenu()

        checkAndStartHotKeysIfNeeded()

        if !Diagnostics.accessibilityTrusted(prompt: true) {
            rawLog("accessibility NOT TRUSTED — очікуємо надання дозволу в Системних параметрах")
            Diagnostics.openAccessibilitySettings()
        }

        // Прогріваємо AX для активного Chromium/Electron застосунку.
        ensureManualAccessibilityIfNeeded(for: NSWorkspace.shared.frontmostApplication)

        // Спостереження за зміною активної системної розкладки в macOS
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(keyboardLayoutDidChange),
            name: NSTextInputContext.keyboardSelectionDidChangeNotification,
            object: nil
        )
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(enabledKeyboardSourcesDidChange(_:)),
            name: Notification.Name(kTISNotifyEnabledKeyboardInputSourcesChanged as String),
            object: nil
        )
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(screenDidLockOrSleep),
            name: Notification.Name("com.apple.screenIsLocked"),
            object: nil
        )

        // Спостереження за перемиканням активного застосунку, сном і завершенням процесів
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        workspaceCenter.addObserver(
            self,
            selector: #selector(activeApplicationDidChange(_:)),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
        workspaceCenter.addObserver(
            self,
            selector: #selector(applicationDidTerminate(_:)),
            name: NSWorkspace.didTerminateApplicationNotification,
            object: nil
        )
        workspaceCenter.addObserver(
            self,
            selector: #selector(screenDidLockOrSleep),
            name: NSWorkspace.willSleepNotification,
            object: nil
        )
        workspaceCenter.addObserver(
            self,
            selector: #selector(screenDidLockOrSleep),
            name: NSWorkspace.screensDidSleepNotification,
            object: nil
        )
    }

    // * -- Зупинка глобальних обробників --
    func applicationWillTerminate(_ notification: Notification) {
        NotificationCenter.default.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        permissionTimer?.invalidate()
        hotKeys?.stop()
    }

    @objc private func keyboardLayoutDidChange() {
        rawLog("[AppDelegate] keyboardLayoutDidChange (programmatic=\(isProgrammaticLayoutChange))")
        if !isProgrammaticLayoutChange {
            resetConversionContext()
        }
        refreshStatusItem()
    }

    @objc private func enabledKeyboardSourcesDidChange(_ notification: Notification) {
        inputSources.invalidateActiveLanguages()
        DynamicLayoutMapper.shared.refreshTables()
        resetConversionContext()
        refreshStatusItem()
    }

    @objc private func activeApplicationDidChange(_ notification: Notification) {
        rawLog("[AppDelegate] activeApplicationDidChange -> resetContext")
        resetConversionContext()
        checkAndStartHotKeysIfNeeded()
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            ?? NSWorkspace.shared.frontmostApplication
        ensureManualAccessibilityIfNeeded(for: app)
    }

    @objc private func applicationDidTerminate(_ notification: Notification) {
        if let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
            enabledManualAXPids.remove(app.processIdentifier)
        }
    }

    @objc private func screenDidLockOrSleep() {
        rawLog("[AppDelegate] screenDidLockOrSleep -> resetContext")
        resetConversionContext()
    }

    // * -- Перевірка та автоматичний запуск гарячих клавіш --
    private func checkAndStartHotKeysIfNeeded() {
        let isTrusted = Diagnostics.accessibilityTrusted(prompt: false)
        let isRunning = hotKeys?.isRunning == true

        if isTrusted && !isRunning {
            rawLog("accessibility TRUSTED — hotKeys starting")
            hotKeys?.start()
            rebuildMenu()
        } else if !isTrusted && isRunning {
            resetConversionContext()
            enabledManualAXPids.removeAll()
            rawLog("accessibility LOST — hotKeys stopping")
            hotKeys?.stop()
            rebuildMenu()
        }

        reschedulePermissionTimer(trustedAndRunning: isTrusted && (hotKeys?.isRunning == true))
    }

    // * -- Застосування змінених налаштувань --
    private func refreshAfterSettingsChange() {
        resetConversionContext()
        checkAndStartHotKeysIfNeeded()
        rebuildMenu()
        settingsWindowController?.syncControlsFromState()
    }

    // * -- Збирання меню status bar --
    private func rebuildMenu() {
        guard let statusItem else {
            return
        }
        refreshStatusItem()

        let menu = NSMenu()
        menu.addItem(makeItem(title: t(state.settings.isEnabled ? .pause : .resume), action: #selector(toggleEnabled)))
        menu.addItem(.separator())
        menu.addItem(makeItem(title: commandTitle(.convertLayout, hotKey: state.settings.mainHotKey), action: #selector(convertLayoutFromMenu)))
        menu.addItem(makeItem(title: commandTitle(.changeCase, hotKey: state.settings.caseHotKey), action: #selector(changeCaseFromMenu)))
        menu.addItem(makeItem(title: commandTitle(.transliterate, hotKey: state.settings.transliterationHotKey), action: #selector(transliterateFromMenu)))
        menu.addItem(.separator())
        menu.addItem(modeMenuItem())
        menu.addItem(fixedTargetMenuItem())
        menu.addItem(transliterationTargetMenuItem())
        menu.addItem(caseModeMenuItem())
        menu.addItem(interfaceLanguageMenuItem())
        menu.addItem(.separator())
        menu.addItem(makeItem(title: t(.settings), action: #selector(openSettings)))

        let launchTitle = state.settings.launchAtLogin ? t(.disableLaunchAtLogin) : t(.launchAtLogin)
        menu.addItem(makeItem(title: launchTitle, action: #selector(toggleLaunchAtLogin)))
        menu.addItem(makeItem(title: t(.permissions), action: #selector(openPermissions)))
        menu.addItem(.separator())
        menu.addItem(versionAndBuildMenuItem())
        menu.addItem(makeItem(title: t(.quit), action: #selector(quit)))

        statusItem.menu = menu
    }

    private func refreshStatusItem() {
        guard let button = statusItem?.button else { return }
        let prefix = isTestBuild() ? "FreePunto [TEST]: " : "FreePunto: "
        button.title = ""
        button.imagePosition = .imageOnly
        if state.settings.isEnabled {
            let hint = state.engine.nextLayoutLanguageHint(settings: state.settings,
                                                           enabledLanguages: inputSources.activeLanguages())
            let fixed = state.settings.switchingMode == .fixedTarget
            button.image = StatusIconFactory.make(.language(hint, fixedMode: fixed))
            if !isShowingCommandStatus { button.toolTip = prefix + hint.statusTitle + (fixed ? "*" : "") }
        } else {
            button.image = StatusIconFactory.make(.paused)
            if !isShowingCommandStatus { button.toolTip = prefix + "PAUSE" }
        }
    }

// * -- Допоміжні методи для створення меню і обробки команд --

// Метод для отримання локалізованого рядка з ключа.
    private func t(_ key: AppText.Key) -> String {
        AppText.get(key, state.settings.interfaceLanguage)
    }

// Формування заголовка команди з урахуванням гарячої клавіші.
    private func commandTitle(_ key: AppText.Key, hotKey: HotKey) -> String {
        "\(t(key)) (\(hotKey.displayTitle))"
    }

// Універсальний метод для створення пункту меню з заданою дією.
    private func makeItem(title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    // Меню режиму перемикання.
    private func modeMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: t(.switchingMode), action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        for mode in SwitchingMode.allCases {
            let child = NSMenuItem(title: AppText.switchingModeTitle(mode, state.settings.interfaceLanguage), action: #selector(setSwitchingMode(_:)), keyEquivalent: "")
            child.target = self
            child.representedObject = mode.rawValue
            child.state = state.settings.switchingMode == mode ? .on : .off
            submenu.addItem(child)
        }
        item.submenu = submenu
        return item
    }

    // Меню фіксованої цілі.
    private func fixedTargetMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: t(.fixedTarget), action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        for language in [PuntoLanguage.russian, .ukrainian] {
            let child = NSMenuItem(title: language.statusTitle, action: #selector(setFixedTarget(_:)), keyEquivalent: "")
            child.target = self
            child.representedObject = language.rawValue
            child.state = state.settings.fixedTargetLanguage == language ? .on : .off
            submenu.addItem(child)
        }
        item.submenu = submenu
        return item
    }

    // Меню цілі транслітерації.
    private func transliterationTargetMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: t(.transliterationTarget), action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        for language in [PuntoLanguage.russian, .ukrainian] {
            let child = NSMenuItem(title: language.statusTitle, action: #selector(setTransliterationTarget(_:)), keyEquivalent: "")
            child.target = self
            child.representedObject = language.rawValue
            child.state = state.settings.transliterationTargetLanguage == language ? .on : .off
            submenu.addItem(child)
        }
        item.submenu = submenu
        return item
    }

    // Меню режиму регістру.
    private func caseModeMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: t(.caseMode), action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        for mode in CaseMode.allCases {
            let child = NSMenuItem(title: AppText.caseModeTitle(mode, state.settings.interfaceLanguage), action: #selector(setCaseMode(_:)), keyEquivalent: "")
            child.target = self
            child.representedObject = mode.rawValue
            child.state = state.settings.caseMode == mode ? .on : .off
            submenu.addItem(child)
        }
        item.submenu = submenu
        return item
    }

    // Меню вибору мови інтерфейсу.
    private func interfaceLanguageMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: t(.interfaceLanguage), action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        for language in InterfaceLanguage.allCases {
            let child = NSMenuItem(title: language.title, action: #selector(setInterfaceLanguage(_:)), keyEquivalent: "")
            child.target = self
            child.representedObject = language.rawValue
            child.state = state.settings.interfaceLanguage == language ? .on : .off
            submenu.addItem(child)
        }
        item.submenu = submenu
        return item
    }

    // * -- Ознака тестової збірки --
    private func isTestBuild() -> Bool {
        if let explicit = Bundle.main.infoDictionary?["FreePuntoIsTestBuild"] as? Bool {
            return explicit
        }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let lower = version.lowercased()
        return lower.contains("-") || lower.contains("test") || lower.contains("beta") || lower.contains("dev") || lower.contains("alpha") || lower.contains("rc")
    }

    // * -- Пункт меню з версією і часом збірки --
    private func versionAndBuildMenuItem() -> NSMenuItem {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
        let isTest = isTestBuild()

        let buildTimeStr: String
        if let path = Bundle.main.executablePath,
           let attributes = try? FileManager.default.attributesOfItem(atPath: path),
           let modificationDate = attributes[.modificationDate] as? Date {
            buildTimeStr = Self.buildTimeFormatter.string(from: modificationDate)
        } else {
            buildTimeStr = "--:--"
        }
        let title: String
        if isTest {
            title = "\(t(.version)) \(version) (\(t(.testVersion)), \(buildTimeStr))"
        } else {
            title = "\(t(.version)) \(version) (\(buildTimeStr))"
        }
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    // * -- Загальний сценарій текстової команди --
    // * -- Тяжка частина (читання/заміна тексту) виконується на фоновій черзі commandQueue,
    // * -- щоб не блокувати головний RunLoop і не вимикати CGEventTap по таймауту. --
    private struct TextCommandResult {
        let result: TransformationResult
        let token: ConversionToken?
    }

    // Коротке повідомлення про стан не забирає фокус у цільового застосунку.
    private func reportCommandStatus(_ key: AppText.Key) {
        statusGeneration &+= 1
        let receipt = statusGeneration
        isShowingCommandStatus = true
        rawLog("[AppDelegate] command status=\(key)")
        statusItem?.button?.toolTip = t(key)
        NSSound.beep()
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self, self.statusGeneration == receipt else { return }
            self.isShowingCommandStatus = false
            self.refreshStatusItem()
        }
    }

    private func performTextCommand(
        repeatingText: String? = nil,
        _ command: @escaping (String, String) -> TextCommandResult?
    ) {
        // (a) Перевірки та захоплення контексту на головному потоці.
        guard state.settings.isEnabled else {
            return
        }
        guard !isRunningCommand else {
            reportCommandStatus(.commandBusy)
            return
        }
        isRunningCommand = true
        hasActiveContext = true
        let capturedInteraction = interactionGeneration
        let startedAt = ProcessInfo.processInfo.systemUptime

        rawLog("[AppDelegate] performTextCommand ENTRY, enabled=\(state.settings.isEnabled)")

        // Захоплюємо метадані активного застосунку без блокуючого AX IPC на головному потоці.
        let frontmostApp = NSWorkspace.shared.frontmostApplication
        let pid = frontmostApp?.processIdentifier
        let bundleID = frontmostApp?.bundleIdentifier
        let hasAX = Diagnostics.accessibilityTrusted(prompt: false)

        commandQueue.async { [weak self] in
            guard let self else { return }
            self.textIO.resetCommandFailure()
            var repeatText: String?
            defer {
                let expected = repeatText != nil && self.textIO.isCommandContextCurrent() ? repeatText : nil
                self.textIO.endCommand()
                let milliseconds = Int((ProcessInfo.processInfo.systemUptime - startedAt) * 1000)
                rawLog("[AppDelegate] command completed in \(milliseconds) ms")
                DispatchQueue.main.async {
                    self.isRunningCommand = false
                    self.refreshStatusItem()
                    let repeatRequested = self.pendingLayoutRepeat == capturedInteraction
                    self.pendingLayoutRepeat = nil
                    if let expected, repeatRequested, self.interactionGeneration == capturedInteraction {
                        self.performLayoutConversion(repeatingText: expected)
                    }
                }
            }
            let focus = self.resolveFocus(
                pid: pid,
                bundleID: bundleID,
                hasAX: hasAX,
                capturedInteraction: capturedInteraction
            )
            rawLog("performTextCommand: focusedEl=\(focus != nil ? "yes" : "no")")
            guard DispatchQueue.main.sync(execute: {
                self.interactionGeneration == capturedInteraction && self.state.settings.isEnabled
            }),
                  self.textIO.beginCommand(bundleIdentifier: bundleID, focus: focus, isRepeat: repeatingText != nil),
                  DispatchQueue.main.sync(execute: {
                      self.interactionGeneration == capturedInteraction && self.state.settings.isEnabled
                  }),
                  let target = self.textIO.readTarget(bundleIdentifier: bundleID, hasAccessibility: hasAX, focusedElement: focus?.element),
                  repeatingText.map({ $0.utf8.elementsEqual(target.text.utf8) }) ?? true,
                  let identity = self.textIO.currentTargetIdentity,
                  self.textIO.isTargetCurrent(target) else {
                let status = hasAX ? self.textIO.commandFailure ?? .noReliableTarget : .accessibilityUnavailable
                DispatchQueue.main.async { self.reportCommandStatus(status) }
                return
            }
            // Невдала підготовка навмисно зберігає невизначений receipt: його очищення
            // дозволило б застарілому AX-знімку повторити попередній запис.
            guard let prepared = command(target.text, identity) else {
                DispatchQueue.main.async { self.reportCommandStatus(.replacementUnconfirmed) }
                return
            }
            let result = prepared.result
            guard result.didChange, self.textIO.isTargetCurrent(target) else {
                if let token = prepared.token { self.state.engine.discardPendingConversion(token) }
                DispatchQueue.main.async { self.reportCommandStatus(.noReliableTarget) }
                return
            }
            let outcome = result.requiresTextReplacement
                ? self.textIO.replace(target, with: result.replacementText)
                : ReplaceOutcome.successVerified
            switch outcome {
            case .successVerified:
                // Commit і зміна джерела вводу мають бачити ту саму актуальну ціль.
                let targetIsCurrent = self.textIO.isTargetCurrent(target)
                DispatchQueue.main.sync {
                    guard targetIsCurrent, self.interactionGeneration == capturedInteraction,
                          NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                          self.state.settings.isEnabled else {
                        if let token = prepared.token { self.state.engine.discardPendingConversion(token) }
                        return
                    }
                    if let token = prepared.token,
                       !self.state.engine.commitPendingConversion(token) { return }
                    repeatText = result.replacementText
                    self.statusGeneration &+= 1
                    self.isShowingCommandStatus = false
                    if let language = result.targetLanguage {
                        self.layoutChangeGeneration &+= 1
                        let layoutReceipt = self.layoutChangeGeneration
                        self.isProgrammaticLayoutChange = true
                        if !self.inputSources.selectInputSource(for: language) {
                            self.isProgrammaticLayoutChange = false
                            self.reportCommandStatus(.inputSourceUnavailable)
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            guard self.layoutChangeGeneration == layoutReceipt else { return }
                            self.isProgrammaticLayoutChange = false
                        }
                    }
                }
            case .deliveredUnconfirmedAX:
                if let token = prepared.token { self.state.engine.recordUnknownConversion(token) }
                DispatchQueue.main.async { self.reportCommandStatus(.replacementUnconfirmed) }
            case .failed:
                if let token = prepared.token { self.state.engine.discardPendingConversion(token) }
                let status = self.textIO.commandFailure ?? .couldNotReplaceText
                DispatchQueue.main.async { self.reportCommandStatus(status) }
            }
        }
    }

    // * -- Команда зміни розкладки --
    @objc private func convertLayoutFromMenu() {
        performLayoutConversion()
    }

// * -- Загальний сценарій текстової команди --
    private func performLayoutConversion(repeatingText: String? = nil) {
        guard state.settings.isEnabled else { return }
        if isRunningCommand {
            pendingLayoutRepeat = interactionGeneration
            return
        }
        rawLog("[AppDelegate] performLayoutConversion")
        let activeLangs = inputSources.activeLanguages()
        let currentLang = inputSources.currentLanguage()
        let settingsSnapshot = state.settings
        performTextCommand(repeatingText: repeatingText) { [state] text, identity in
            guard let prepared = state.engine.prepareLayoutConversion(
                text,
                settings: settingsSnapshot,
                enabledLanguages: activeLangs,
                currentLanguage: currentLang,
                targetIdentity: identity
            ) else { return nil }
            return TextCommandResult(result: prepared.result, token: prepared.token)
        }
    }

    // * -- Команда зміни регістру --
    @objc private func changeCaseFromMenu() {
        performCaseConversion()
    }

    private func performCaseConversion() {
        let mode = state.settings.caseMode
        performTextCommand { [state] text, _ in
            TextCommandResult(result: state.engine.convertCase(text, mode: mode), token: nil)
        }
    }

    // * -- Команда транслітерації --
    @objc private func transliterateFromMenu() {
        performTransliteration()
    }

     // Використовуємо налаштування цілі транслітерації для визначення мови результату.
    private func performTransliteration() {
        let targetLanguage = state.settings.transliterationTargetLanguage
        performTextCommand { [state] text, _ in
            TextCommandResult(result: state.engine.transliterate(text, targetLanguage: targetLanguage), token: nil)
        }
    }

    // * -- Перемикання увімкнення --
    @objc private func toggleEnabled() {
        state.toggleEnabled()
    }

    // * -- Налаштування режиму перемикання --
    @objc private func setSwitchingMode(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let mode = SwitchingMode(rawValue: rawValue) else {
            return
        }
        state.settings.switchingMode = mode
        resetConversionContext()
    }

    // * -- Налаштування фіксованої цілі --
    @objc private func setFixedTarget(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let language = PuntoLanguage(rawValue: rawValue) else {
            return
        }
        state.settings.fixedTargetLanguage = language
        resetConversionContext()
    }

    // * -- Налаштування цілі транслітерації --
    @objc private func setTransliterationTarget(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let language = PuntoLanguage(rawValue: rawValue) else {
            return
        }
        state.settings.transliterationTargetLanguage = language
    }

    // * -- Налаштування режиму регістру --
    @objc private func setCaseMode(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let mode = CaseMode(rawValue: rawValue) else {
            return
        }
        state.settings.caseMode = mode
    }

// * -- Налаштування мови інтерфейсу --
    @objc private func setInterfaceLanguage(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let language = InterfaceLanguage(rawValue: rawValue) else {
            return
        }
        state.settings.interfaceLanguage = language
        settingsWindowController?.refreshContent()
    }

    // * -- Вікно налаштувань --
    @objc private func openSettings() {
        if settingsWindowController == nil {
            settingsWindowController = SettingsWindowController(
                state: state,
                showPermissions: { [weak self] in
                    self?.openPermissions()
                },
                onRecordingChanged: { [weak self] recording in
                    self?.hotKeys?.isSuspended = recording
                }
            )
        }
        settingsWindowController?.syncControlsFromState()
        settingsWindowController?.showWindow(nil)
        NSApp.activate()
    }

    // * -- Перемикання запуску при вході --
    @objc private func toggleLaunchAtLogin() {
        let requestedValue = !LaunchAtLoginController.isEnabled

        do {
            let status = try LaunchAtLoginController.setEnabled(requestedValue)
            state.settings.launchAtLogin = (status == .enabled)
            if status == .requiresApproval {
                Diagnostics.showLoginItemApprovalAlert(language: state.settings.interfaceLanguage)
            }
        } catch {
            state.settings.launchAtLogin = LaunchAtLoginController.isEnabled
            Diagnostics.showError(t(.launchAtLoginUnavailable), detail: error.localizedDescription, language: state.settings.interfaceLanguage)
        }
    }

// * -- Відкриття вікна дозволів --
    @objc private func openPermissions() {
        Diagnostics.showPermissionsWindow(hotKeysActive: hotKeys?.isRunning == true,
                                          language: state.settings.interfaceLanguage)
    }

// * -- Вихід із застосунку --
    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
