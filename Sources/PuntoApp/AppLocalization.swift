import Foundation
import PuntoCore

// * -- Локалізація меню і налаштувань --
enum AppText {
    enum Key: String {
        case pause
        case resume
        case convertLayout
        case changeCase
        case transliterate
        case switchingMode
        case fixedTarget
        case transliterationTarget
        case caseMode
        case interfaceLanguage
        case settings
        case launchAtLogin
        case disableLaunchAtLogin
        case permissions
        case quit
        case version
        case testVersion
        case enabled
        case mainHotkey
        case singleControlSide
        case singleControlAny
        case singleControlLeft
        case singleControlRight
        case restoreControl
        case useSingleControl
        case caseHotkey
        case transliterationHotkey
        case pauseHotkey
        case hotkeyConflict
        case openPermissions
        case record
        case pressKeys
        case settingsTitle
        case globalHotkeysUnavailable
        case globalHotkeysUnavailableDetail
        case commandBusy
        case noReliableTarget
        case replacementUnconfirmed
        case couldNotReplaceText
        case inputSourceUnavailable
        case addInputSourceDetail
        case launchAtLoginUnavailable
        case loginItemRequiresApproval
        case loginItemRequiresApprovalDetail
        case openLoginItems
        case permissionsTitle
        case accessibilityStatus
        case inputMonitoringStatus
        case hotKeysStatus
        case postingEventsStatus
        case pasteboardStatus
        case pasteboardAlwaysAllow
        case pasteboardAsk
        case pasteboardDenied
        case permissionAvailable
        case permissionUnavailable
        case permissionsDetail
        case accessibilityUnavailable
        case postingEventsUnavailable
        case clipboardUnavailable
        case terminalCaretUnverified
        case openAccessibility
        case openInputMonitoring
        case close
        case lowercase
        case sentenceCase
        case titleCase
        case normalizeCapsLock
        case sequentialMode
        case fixedTargetMode
    }

    // * -- Текст за ключем --
    static func get(_ key: Key, _ language: InterfaceLanguage) -> String {
        switch language {
        case .russian:
            return russian[key] ?? english[key]!
        case .ukrainian:
            return ukrainian[key] ?? english[key]!
        case .english:
            return english[key]!
        }
    }

    // * -- Отримання локалізованої назви для режиму перемикання --
    static func switchingModeTitle(_ mode: SwitchingMode, _ language: InterfaceLanguage) -> String {
        switch mode {
        case .sequential:
            return get(.sequentialMode, language)
        case .fixedTarget:
            return get(.fixedTargetMode, language)
        }
    }

    // * -- Отримання локалізованої назви для режиму зміни регістру --
    static func caseModeTitle(_ mode: CaseMode, _ language: InterfaceLanguage) -> String {
        switch mode {
        case .lower:
            return get(.lowercase, language)
        case .sentence:
            return get(.sentenceCase, language)
        case .title:
            return get(.titleCase, language)
        case .normalizeCapsLock:
            return get(.normalizeCapsLock, language)
        }
    }

    // * -- Отримання локалізованої назви для сторони одиночного Control --
    static func singleControlSideTitle(_ side: SingleControlSide, _ language: InterfaceLanguage) -> String {
        switch side {
        case .any:
            return get(.singleControlAny, language)
        case .left:
            return get(.singleControlLeft, language)
        case .right:
            return get(.singleControlRight, language)
        }
    }

// * -- Локалізовані словники для кожної мови --
    private static let russian: [Key: String] = [
        .pause: "Пауза",
        .resume: "Продолжить",
        .convertLayout: "Сменить раскладку",
        .changeCase: "Изменить регистр",
        .transliterate: "Транслитерация",
        .switchingMode: "Режим переключения",
        .fixedTarget: "Цель раскладки",
        .transliterationTarget: "Цель транслитерации",
        .caseMode: "Регистр",
        .interfaceLanguage: "Язык меню",
        .settings: "Горячие клавиши и настройки...",
        .launchAtLogin: "Запускать при входе",
        .disableLaunchAtLogin: "Не запускать при входе",
        .permissions: "Разрешения...",
        .quit: "Выйти из FreePunto",
        .version: "Версия",
        .testVersion: "тестовая версия",
        .enabled: "Включено",
        .mainHotkey: "Смена раскладки",
        .singleControlSide: "Клавиша Control",
        .singleControlAny: "Любой Control",
        .singleControlLeft: "Только левый",
        .singleControlRight: "Только правый",
        .restoreControl: "Вернуть Control",
        .useSingleControl: "Использовать Control для смены раскладки",
        .caseHotkey: "Клавиша регистра",
        .transliterationHotkey: "Клавиша транслитерации",
        .pauseHotkey: "Клавиша паузы",
        .hotkeyConflict: "Эта комбинация уже используется для другого действия.",
        .openPermissions: "Открыть запрос разрешений",
        .record: "Записать",
        .pressKeys: "Нажмите клавиши...",
        .settingsTitle: "Настройки FreePunto",
        .globalHotkeysUnavailable: "Горячие клавиши недоступны",
        .globalHotkeysUnavailableDetail:
            "Разрешите Accessibility и Input Monitoring для FreePunto, затем перезапустите приложение. Если разрешения уже включены, удалите FreePunto из списка (кнопкой «-»), добавьте заново, полностью выйдите из приложения и запустите его еще раз.",
        .commandBusy: "Команда ещё выполняется.",
        .noReliableTarget: "Не удалось подтвердить текстовую цель. Замена не выполнялась.",
        .replacementUnconfirmed: "Результат замены не подтверждён. Проверьте текст перед повтором.",
        .couldNotReplaceText: "Не удалось заменить текст",
        .inputSourceUnavailable: "Раскладка недоступна",
        .addInputSourceDetail: "Добавьте раскладку %@ в настройках клавиатуры macOS.",
        .launchAtLoginUnavailable: "Не удалось включить запуск при входе",
        .loginItemRequiresApproval: "Требуется подтверждение автозапуска",
        .loginItemRequiresApprovalDetail: "Откройте «Системные настройки → Основные → Объекты входа» и разрешите запуск FreePunto.",
        .openLoginItems: "Открыть «Объекты входа»",
        .permissionsTitle: "Разрешения FreePunto",
        .accessibilityStatus: "Универсальный доступ",
        .inputMonitoringStatus: "Мониторинг ввода",
        .hotKeysStatus: "Перехват горячих клавиш",
        .postingEventsStatus: "Отправка клавиатурных событий",
        .pasteboardStatus: "Доступ к буферу обмена",
        .pasteboardAlwaysAllow: "всегда разрешён",
        .pasteboardAsk: "по запросу (рекомендуется «Всегда разрешать»)",
        .pasteboardDenied: "запрещён",
        .permissionAvailable: "доступен",
        .permissionUnavailable: "недоступен",
        .permissionsDetail: "Разрешения FreePunto находятся в разделе «Конфиденциальность и безопасность» системных настроек.",
        .accessibilityUnavailable: "Разрешите FreePunto универсальный доступ в системных настройках.",
        .postingEventsUnavailable: "macOS не разрешает FreePunto отправлять клавиатурные события. Проверьте разрешения FreePunto.",
        .clipboardUnavailable: "Не удалось сохранить содержимое буфера обмена. Замена отменена.",
        .terminalCaretUnverified: "Не удалось подтвердить курсор в конце текущей команды. Для zsh можно использовать виджет FreePunto.",
        .openAccessibility: "Открыть «Универсальный доступ»",
        .openInputMonitoring: "Открыть «Мониторинг ввода»",
        .close: "Закрыть",
        .lowercase: "Нижний регистр",
        .sentenceCase: "Регистр предложения",
        .titleCase: "Первые буквы слов",
        .normalizeCapsLock: "Исправить Caps Lock",
        .sequentialMode: "По кругу",
        .fixedTargetMode: "Фиксированная цель",
    ]

    // * -- Локалізований словник для української мови -- 
    private static let ukrainian: [Key: String] = [
        .pause: "Пауза",
        .resume: "Продовжити",
        .convertLayout: "Змінити розкладку",
        .changeCase: "Змінити регістр",
        .transliterate: "Транслітерація",
        .switchingMode: "Режим перемикання",
        .fixedTarget: "Ціль розкладки",
        .transliterationTarget: "Ціль транслітерації",
        .caseMode: "Регістр",
        .interfaceLanguage: "Мова меню",
        .settings: "Гарячі клавіші й налаштування...",
        .launchAtLogin: "Запускати при вході",
        .disableLaunchAtLogin: "Не запускати при вході",
        .permissions: "Дозволи...",
        .quit: "Вийти з FreePunto",
        .version: "Версія",
        .testVersion: "тестова версія",
        .enabled: "Увімкнено",
        .mainHotkey: "Зміна розкладки",
        .singleControlSide: "Клавіша Control",
        .singleControlAny: "Будь-який Control",
        .singleControlLeft: "Тільки лівий",
        .singleControlRight: "Тільки правий",
        .restoreControl: "Повернути Control",
        .useSingleControl: "Використовувати Control для зміни розкладки",
        .caseHotkey: "Клавіша регістру",
        .transliterationHotkey: "Клавіша транслітерації",
        .pauseHotkey: "Клавіша паузи",
        .hotkeyConflict: "Ця комбінація вже використовується для іншої дії.",
        .openPermissions: "Відкрити запит дозволів",
        .record: "Записати",
        .pressKeys: "Натисніть клавіші...",
        .settingsTitle: "Налаштування FreePunto",
        .globalHotkeysUnavailable: "Гарячі клавіші недоступні",
        .globalHotkeysUnavailableDetail:
            "Дозвольте Accessibility та Input Monitoring для FreePunto, потім перезапустіть застосунок. Якщо дозволи вже надано, видаліть FreePunto зі списку (кнопкою «-»), додайте знову, повністю вийдіть із застосунку та запустіть його ще раз.",
        .commandBusy: "Команда ще виконується.",
        .noReliableTarget: "Не вдалося підтвердити текстову ціль. Заміну не виконано.",
        .replacementUnconfirmed: "Результат заміни не підтверджено. Перевірте текст перед повтором.",
        .couldNotReplaceText: "Не вдалося замінити текст",
        .inputSourceUnavailable: "Розкладка недоступна",
        .addInputSourceDetail: "Додайте розкладку %@ у налаштуваннях клавіатури macOS.",
        .launchAtLoginUnavailable: "Не вдалося ввімкнути запуск при вході",
        .loginItemRequiresApproval: "Потрібне підтвердження автозапуску",
        .loginItemRequiresApprovalDetail: "Відкрийте «Системні параметри → Загальні → Елементи входу» й дозвольте запуск FreePunto.",
        .openLoginItems: "Відкрити «Елементи входу»",
        .permissionsTitle: "Дозволи FreePunto",
        .accessibilityStatus: "Доступність",
        .inputMonitoringStatus: "Моніторинг вводу",
        .hotKeysStatus: "Перехоплення гарячих клавіш",
        .postingEventsStatus: "Надсилання клавіатурних подій",
        .pasteboardStatus: "Доступ до буфера обміну",
        .pasteboardAlwaysAllow: "завжди дозволено",
        .pasteboardAsk: "за запитом (рекомендовано «Завжди дозволяти»)",
        .pasteboardDenied: "заборонено",
        .permissionAvailable: "є доступ",
        .permissionUnavailable: "немає доступу",
        .permissionsDetail: "Дозволи FreePunto містяться в розділі «Приватність і безпека» системних параметрів.",
        .accessibilityUnavailable: "Надайте FreePunto доступність у системних параметрах.",
        .postingEventsUnavailable: "macOS не дозволяє FreePunto надсилати клавіатурні події. Перевірте дозволи FreePunto.",
        .clipboardUnavailable: "Не вдалося зберегти вміст буфера обміну. Заміну скасовано.",
        .terminalCaretUnverified: "Не вдалося підтвердити курсор у кінці поточної команди. У zsh можна скористатися віджетом FreePunto.",
        .openAccessibility: "Відкрити «Доступність»",
        .openInputMonitoring: "Відкрити «Моніторинг вводу»",
        .close: "Закрити",
        .lowercase: "Нижній регістр",
        .sentenceCase: "Регістр речення",
        .titleCase: "Перші літери слів",
        .normalizeCapsLock: "Виправити Caps Lock",
        .sequentialMode: "По колу",
        .fixedTargetMode: "Фіксована ціль",
    ]

    // * -- Локалізований словник для англійської мови -- 
    private static let english: [Key: String] = [
        .pause: "Pause",
        .resume: "Resume",
        .convertLayout: "Convert layout",
        .changeCase: "Change case",
        .transliterate: "Transliterate",
        .switchingMode: "Switching mode",
        .fixedTarget: "Fixed target",
        .transliterationTarget: "Transliteration target",
        .caseMode: "Case mode",
        .interfaceLanguage: "Menu language",
        .settings: "Hotkeys and settings...",
        .launchAtLogin: "Launch at login",
        .disableLaunchAtLogin: "Disable launch at login",
        .permissions: "Permissions...",
        .quit: "Quit FreePunto",
        .version: "Version",
        .testVersion: "test version",
        .enabled: "Enabled",
        .mainHotkey: "Keyboard layout switch",
        .singleControlSide: "Control key side",
        .singleControlAny: "Any Control",
        .singleControlLeft: "Left only",
        .singleControlRight: "Right only",
        .restoreControl: "Restore Control",
        .useSingleControl: "Use Control for layout switching",
        .caseHotkey: "Case hotkey",
        .transliterationHotkey: "Transliteration hotkey",
        .pauseHotkey: "Pause hotkey",
        .hotkeyConflict: "This shortcut is already assigned to another action.",
        .openPermissions: "Open permissions prompt",
        .record: "Record",
        .pressKeys: "Press keys...",
        .settingsTitle: "FreePunto Settings",
        .globalHotkeysUnavailable: "Global hotkeys are unavailable",
        .globalHotkeysUnavailableDetail:
            "Enable Accessibility and Input Monitoring for FreePunto, then restart the app. If permissions are already enabled, remove FreePunto from the list (using the '-' button), add it again, fully quit the app, and launch it one more time.",
        .commandBusy: "A text command is already running.",
        .noReliableTarget: "The text target could not be verified. Nothing was replaced.",
        .replacementUnconfirmed: "The replacement could not be confirmed. Check the text before retrying.",
        .couldNotReplaceText: "Could not replace text",
        .inputSourceUnavailable: "Input source is not available",
        .addInputSourceDetail: "Add %@ keyboard layout in macOS System Settings.",
        .launchAtLoginUnavailable: "Launch at login is unavailable",
        .loginItemRequiresApproval: "Login item requires approval",
        .loginItemRequiresApprovalDetail: "Open System Settings → General → Login Items and allow FreePunto to launch at login.",
        .openLoginItems: "Open Login Items",
        .permissionsTitle: "FreePunto permissions",
        .accessibilityStatus: "Accessibility",
        .inputMonitoringStatus: "Input Monitoring",
        .hotKeysStatus: "Global hotkey listener",
        .postingEventsStatus: "Posting keyboard events",
        .pasteboardStatus: "Pasteboard access",
        .pasteboardAlwaysAllow: "always allowed",
        .pasteboardAsk: "asks permission (recommended: Always Allow)",
        .pasteboardDenied: "denied",
        .permissionAvailable: "available",
        .permissionUnavailable: "unavailable",
        .permissionsDetail: "FreePunto permissions are in Privacy & Security in System Settings.",
        .accessibilityUnavailable: "Allow FreePunto in Accessibility in System Settings.",
        .postingEventsUnavailable: "macOS is blocking FreePunto from posting keyboard events. Check FreePunto permissions.",
        .clipboardUnavailable: "Could not preserve the clipboard. The replacement was canceled.",
        .terminalCaretUnverified: "Could not verify the caret at the end of the current command. In zsh, you can use the FreePunto widget.",
        .openAccessibility: "Open Accessibility",
        .openInputMonitoring: "Open Input Monitoring",
        .close: "Close",
        .lowercase: "Lowercase",
        .sentenceCase: "Sentence case",
        .titleCase: "Title Case",
        .normalizeCapsLock: "Normalize Caps Lock",
        .sequentialMode: "Sequential",
        .fixedTargetMode: "Fixed target",
    ]
}
