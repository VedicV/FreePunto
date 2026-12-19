import AppKit
import ApplicationServices
import PuntoCore

// * -- Діагностика прав доступу та виведення системних вікон --
enum Diagnostics {
    // * -- Перевірка, чи має застосунок доступ до Accessibility (доступності) --
    static func accessibilityTrusted(prompt: Bool) -> Bool {
        // Параметр prompt визначає, чи показувати системний діалог macOS, якщо доступ відсутній.
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    // * -- Відкриття Системних параметрів на сторінці Доступності --
    static func openAccessibilitySettings() {
        openPrivacySettings("Privacy_Accessibility")
    }

    // * -- Відкриття Системних параметрів на сторінці Моніторингу вводу --
    static func openInputMonitoringSettings() {
        openPrivacySettings("Privacy_ListenEvent")
    }

    private static func openPrivacySettings(_ pane: String) {
        let base = "x-apple.systempreferences:com.apple.preference.security"
        if let url = URL(string: "\(base)?\(pane)"), NSWorkspace.shared.open(url) { return }
        if let url = URL(string: base) { NSWorkspace.shared.open(url) }
    }

    // * -- Відображення вікна з інформацією про стан дозволів доступності --
    static func showPermissionsWindow(hotKeysActive: Bool, language: InterfaceLanguage) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async {
                showPermissionsWindow(hotKeysActive: hotKeysActive, language: language)
            }
            return
        }

        let trusted = accessibilityTrusted(prompt: false)
        let canListen = CGPreflightListenEventAccess()
        let canPost = CGPreflightPostEventAccess()
        let checks: [(AppText.Key, Bool)] = [
            (.accessibilityStatus, trusted),
            (.inputMonitoringStatus, canListen),
            (.hotKeysStatus, hotKeysActive),
            (.postingEventsStatus, canPost),
        ]
        var lines = checks.map { key, available in
            "\(AppText.get(key, language)) — \(AppText.get(available ? .permissionAvailable : .permissionUnavailable, language))"
        }
        if #available(macOS 15.4, *) {
            let pasteboardStatusKey: AppText.Key
            switch NSPasteboard.general.accessBehavior {
            case .alwaysAllow:
                pasteboardStatusKey = .pasteboardAlwaysAllow
            case .alwaysDeny:
                pasteboardStatusKey = .pasteboardDenied
            case .default, .ask:
                pasteboardStatusKey = .pasteboardAsk
            @unknown default:
                pasteboardStatusKey = .pasteboardAsk
            }
            lines.append("\(AppText.get(.pasteboardStatus, language)) — \(AppText.get(pasteboardStatusKey, language))")
        }
        let alert = NSAlert()
        alert.messageText = AppText.get(.permissionsTitle, language)
        alert.informativeText = lines.joined(separator: "\n") + "\n\n" + AppText.get(.permissionsDetail, language)

        alert.addButton(withTitle: AppText.get(.openAccessibility, language))
        alert.addButton(withTitle: AppText.get(.openInputMonitoring, language))
        let closeButton = alert.addButton(withTitle: AppText.get(.close, language))
        closeButton.keyEquivalent = "\u{1b}"

        NSApp.activate()

        let response = alert.runModal()
        switch response {
        case .alertFirstButtonReturn:
            if !trusted {
                _ = accessibilityTrusted(prompt: true)
            } else if !canPost {
                _ = CGRequestPostEventAccess()
            }
            openAccessibilitySettings()
        case .alertSecondButtonReturn:
            if !canListen && !hotKeysActive {
                _ = CGRequestListenEventAccess()
            }
            openInputMonitoringSettings()
        default:
            break
        }
    }

    // * -- Підказка про потребу підтвердження автозапуску в Системних параметрах --
    static func showLoginItemApprovalAlert(language: InterfaceLanguage) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async {
                showLoginItemApprovalAlert(language: language)
            }
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = AppText.get(.loginItemRequiresApproval, language)
        alert.informativeText = AppText.get(.loginItemRequiresApprovalDetail, language)
        alert.addButton(withTitle: AppText.get(.openLoginItems, language))
        let closeButton = alert.addButton(withTitle: AppText.get(.close, language))
        closeButton.keyEquivalent = "\u{1b}"
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn {
            LaunchAtLoginController.openLoginItemsSettings()
        }
    }

    // * -- Відображення вікна помилки (модального попередження) --
    static func showError(_ message: String, detail: String? = nil, language: InterfaceLanguage = .systemDefault) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async {
                showError(message, detail: detail, language: language)
            }
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = detail ?? ""
        alert.addButton(withTitle: "OK")
        NSApp.activate()
        alert.runModal()
    }
}
