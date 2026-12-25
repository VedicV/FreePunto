import AppKit
import ApplicationServices

// * -- Потокобезпечний помічник Accessibility IPC без зайвих стрибків на головний потік --
enum AXHelper {
    /// Таймаут IPC-запитів до цільового вікна, щоб завислий застосунок не блокував FreePunto на 6 с.
    static let messagingTimeoutSeconds: Float = 0.8

    static func configureTimeout(_ element: AXUIElement) {
        AXUIElementSetMessagingTimeout(element, messagingTimeoutSeconds)
    }

    static func enableManualAccessibility(for pid: pid_t) {
        let appElement = AXUIElementCreateApplication(pid)
        configureTimeout(appElement)
        AXUIElementSetAttributeValue(appElement, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(appElement, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
    }

    static func frontmostAppInfo() -> (pid: pid_t, bundle: String?)? {
        let lookup = { () -> (pid: pid_t, bundle: String?)? in
            guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
            return (app.processIdentifier, app.bundleIdentifier)
        }
        return Thread.isMainThread ? lookup() : DispatchQueue.main.sync(execute: lookup)
    }

    static func currentFocus() -> (pid: pid_t, bundle: String?, window: AXUIElement, element: AXUIElement)? {
        guard let appInfo = frontmostAppInfo() else { return nil }
        let axApp = AXUIElementCreateApplication(appInfo.pid)
        configureTimeout(axApp)
        guard let window = elementAttribute(kAXFocusedWindowAttribute, from: axApp) else { return nil }
        let systemWide = AXUIElementCreateSystemWide()
        configureTimeout(systemWide)
        guard let element = elementAttribute(kAXFocusedUIElementAttribute, from: axApp)
            ?? elementAttribute(kAXFocusedUIElementAttribute, from: window)
            ?? elementAttribute(kAXFocusedUIElementAttribute, from: systemWide) else {
            return nil
        }
        configureTimeout(element)
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success, pid == appInfo.pid else { return nil }
        return (pid, appInfo.bundle, window, element)
    }

    static func copyMultipleAttributes(_ names: [String], from element: AXUIElement) -> [String: Any] {
        guard !names.isEmpty else { return [:] }
        var valuesRef: CFArray?
        let error = AXUIElementCopyMultipleAttributeValues(
            element,
            names as CFArray,
            [],
            &valuesRef
        )
        if error != .success || valuesRef == nil {
            if error == .invalidUIElement || error == .cannotComplete {
                return [:]
            }
            var fallback: [String: Any] = [:]
            fallback.reserveCapacity(names.count)
            for name in names {
                var value: CFTypeRef?
                if AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success, let value {
                    fallback[name] = value
                }
            }
            return fallback
        }
        guard let values = valuesRef else { return [:] }
        let count = min(names.count, CFArrayGetCount(values))
        var result: [String: Any] = [:]
        result.reserveCapacity(count)
        for index in 0..<count {
            guard let rawPtr = CFArrayGetValueAtIndex(values, index) else { continue }
            let value = Unmanaged<CFTypeRef>.fromOpaque(rawPtr).takeUnretainedValue()
            if CFGetTypeID(value) == AXValueGetTypeID() {
                let axValue = value as! AXValue
                if AXValueGetType(axValue) == .axError {
                    continue
                }
            }
            result[names[index]] = value
        }
        return result
    }

    static func stringAttribute(_ name: String, from element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? String
    }

    static func elementAttribute(_ name: String, from element: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let result = value as! AXUIElement
        configureTimeout(result)
        return result
    }

    static func boolAttribute(_ name: String, from element: AXUIElement) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? Bool
    }

    static func selectedRange(_ element: AXUIElement) -> NSRange? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range), range.location >= 0, range.length >= 0 else { return nil }
        return NSRange(location: range.location, length: range.length)
    }

    static func isSettable(_ name: String, _ element: AXUIElement) -> Bool {
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(element, name as CFString, &settable) == .success && settable.boolValue
    }

    static func setSelectedTextRange(_ range: NSRange, on element: AXUIElement) -> Bool {
        var cfRange = CFRange(location: range.location, length: range.length)
        guard let value = AXValueCreate(.cfRange, &cfRange) else { return false }
        return AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, value) == .success
    }

    static func setSelectedText(_ text: String, on element: AXUIElement) -> AXError {
        AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFTypeRef)
    }
}
