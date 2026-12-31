import AppKit
import ApplicationServices
import PuntoCore

struct TextTarget {
    let text: String
    let bundleIdentifier: String?
    fileprivate let original: String
    fileprivate let suffix: String
    fileprivate let element: AXUIElement
    fileprivate let value: String?
    fileprivate let selection: NSRange?
    fileprivate let replacementRange: NSRange?
    fileprivate let origin: ReadOrigin
    fileprivate let commandID: UUID
    fileprivate let identity: String
}

private enum ReadOrigin: Equatable {
    case selection
    case word
    case copiedSelection
    case grid
    case terminalWord(backspaceCount: Int)
}

/// Об'єднує читання, підготовку виділення, один запис і перевірку в одну
/// скасовувану команду, прив'язану до конкретного фокусного елемента.
final class TextIOController {
    private let pasteboard = NSPasteboard.general
    private let contextLock = NSLock()
    private var generation: UInt64 = 0
    private var context: CommandContext?
    private var previousIdentity: (pid: pid_t, window: AXUIElement, element: AXUIElement, id: String)?
    private var selectionRecovery: (element: AXUIElement, range: NSRange?, collapse: Bool)?
    private var unknownRead: (identity: String, original: String, value: String?, range: NSRange?, generation: UInt64)?
    private(set) var commandFailure: AppText.Key?

    private struct CommandContext {
        let id: UUID
        let generation: UInt64
        let pid: pid_t
        let window: AXUIElement
        var element: AXUIElement
        let identity: String
    }

    private func syncMain<T>(_ body: () -> T) -> T {
        Thread.isMainThread ? body() : DispatchQueue.main.sync(execute: body)
    }

    private func locked<T>(_ body: () -> T) -> T {
        contextLock.lock()
        defer { contextLock.unlock() }
        return body()
    }

    @discardableResult
    func beginCommand(
        bundleIdentifier: String?,
        focus: (pid: pid_t, bundle: String?, window: AXUIElement, element: AXUIElement)?,
        isRepeat: Bool = false
    ) -> Bool {
        let startGeneration = locked { generation }
        guard let focus,
              bundleIdentifier == nil || focus.bundle == bundleIdentifier else { return false }
        let element = focus.element
        let prev = locked { previousIdentity }
        let matchedIdentity: String?
        if let prev, prev.pid == focus.pid,
           CFEqual(prev.window, focus.window),
           CFEqual(prev.element, element) {
            matchedIdentity = prev.id
        } else {
            guard !isRepeat else { return false }
            matchedIdentity = nil
        }
        return locked {
            guard generation == startGeneration else { return false }
            let identity = matchedIdentity ?? UUID().uuidString
            previousIdentity = (focus.pid, focus.window, element, identity)
            context = CommandContext(id: UUID(), generation: generation, pid: focus.pid,
                                     window: focus.window, element: element, identity: identity)
            return true
        }
    }

    func resetCommandFailure() {
        commandFailure = nil
    }

    func endCommand() {
        restoreReadSelection()
        locked { context = nil }
    }

    func cancelCurrentCommand() {
        locked {
            generation &+= 1
            previousIdentity = nil
            unknownRead = nil
        }
    }

    var currentTargetIdentity: String? { locked { context?.identity } }

    /// Перевірка еквівалентності фокусного елемента для Chromium та Electron (VS Code, Antigravity).
    /// Після синтетичних клавіатурних подій внутрішній AX-обгортковий об'єкт у Blink може перестворюватися,
    /// через що пряме `CFEqual` повертає `false`, хоча вікно, процес та роль елемента не змінилися.
    private func isEquivalentFocusElement(_ a: AXUIElement, _ b: AXUIElement) -> Bool {
        if CFEqual(a, b) { return true }
        if isSecureField(a) || isSecureField(b) { return false }
        let attrNames = [
            kAXRoleAttribute,
            kAXSubroleAttribute,
            kAXIdentifierAttribute,
            "AXDOMIdentifier",
            "AXDOMClassList",
            kAXDescriptionAttribute,
            kAXTitleAttribute,
        ]
        let attrsA = AXHelper.copyMultipleAttributes(attrNames, from: a)
        let attrsB = AXHelper.copyMultipleAttributes(attrNames, from: b)
        guard let roleA = attrsA[kAXRoleAttribute] as? String,
              roleA == (attrsB[kAXRoleAttribute] as? String),
              (attrsA[kAXSubroleAttribute] as? String) == (attrsB[kAXSubroleAttribute] as? String) else {
            return false
        }
        for key in [kAXIdentifierAttribute, "AXDOMIdentifier"] {
            let valA = (attrsA[key] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let valB = (attrsB[key] as? String).flatMap { $0.isEmpty ? nil : $0 }
            if valA != nil || valB != nil {
                return valA == valB
            }
        }
        let classesA = (attrsA["AXDOMClassList"] as? [String])?.joined(separator: " ") ?? ""
        let classesB = (attrsB["AXDOMClassList"] as? [String])?.joined(separator: " ") ?? ""
        let descA = attrsA[kAXDescriptionAttribute] as? String
        let descB = attrsB[kAXDescriptionAttribute] as? String
        let titleA = attrsA[kAXTitleAttribute] as? String
        let titleB = attrsB[kAXTitleAttribute] as? String
        // Сусідні поля в одному вікні часто мають однакові порожні описи.
        guard !classesA.isEmpty, classesA == classesB, descA == descB, titleA == titleB,
              let parentA = elementAttribute(kAXParentAttribute, from: a),
              let parentB = elementAttribute(kAXParentAttribute, from: b) else { return false }
        return CFEqual(parentA, parentB)
    }

    func isCommandContextCurrent() -> Bool {
        currentCommandElement() != nil
    }

    private func currentCommandElement() -> AXUIElement? {
        guard let saved = locked({ context }), locked({ generation }) == saved.generation,
              let focus = currentFocus(), focus.pid == saved.pid,
              CFEqual(focus.window, saved.window),
              isEquivalentFocusElement(focus.element, saved.element) else { return nil }
        return locked { generation == saved.generation && context?.id == saved.id ? focus.element : nil }
    }

    func isTargetCurrent(_ target: TextTarget) -> Bool {
        locked { context?.id == target.commandID } && isCommandContextCurrent()
    }

    func readTarget(bundleIdentifier: String?, hasAccessibility: Bool, focusedElement: AXUIElement?) -> TextTarget? {
        guard hasAccessibility, isCommandContextCurrent(),
              let element = focusedElement ?? currentCommandElement(),
              !isSecureField(element) else { return nil }
        let kind = classify(bundleIdentifier: bundleIdentifier, element: element)
        let editable = isEditable(element)
        let role = stringAttribute(kAXRoleAttribute, from: element) ?? "nil"
        rawLog("[TextIO] readTarget bundle=\(bundleIdentifier ?? "nil") kind=\(kind.rawValue) role=\(role) editable=\(editable)")
        let confirmedGrid = kind == .browser && !editable && isConfirmedGrid(element)
        let strategy = AppEnvironmentClassifier.determineReadStrategy(
            appKind: kind, hasAccessibility: hasAccessibility,
            isEditable: editable, isConfirmedGrid: confirmedGrid)
        guard strategy != .none else { return nil }
        if kind == .codeEditor && !editable && !isConfirmedEditorSurface(element) {
            rawLog("[TextIO] ambiguous IDE surface; refusing keyboard/AX replacement")
            return nil
        }
        var target: TextTarget?
        if kind == .standaloneTerminal || kind == .integratedTerminal {
            if let value = stringAttribute(kAXValueAttribute, from: element),
               let selection = selectedRange(element),
               stringAttribute(kAXSelectedTextAttribute, from: element)?.isEmpty != false,
               let prompt = AppEnvironmentClassifier.terminalEditableSuffix(
                   in: value, selectionLocation: selection.location, selectionLength: selection.length
               ) {
                let wordLength = prompt.word.utf16.count
                target = makeTarget(text: prompt.word, original: prompt.word, element: element,
                                    bundle: bundleIdentifier,
                                    origin: .terminalWord(backspaceCount: prompt.backspaceCount),
                                    range: NSRange(location: selection.location - wordLength, length: wordLength),
                                    readSnapshot: (value, selection))
            }
            if target == nil { commandFailure = .terminalCaretUnverified }
        } else if strategy == .browserConfirmedGrid {
            // Клітинка поза режимом редагування завжди використовує окремий шлях запису.
            if let copied = copySelection(bundle: bundleIdentifier, grid: true) {
                target = makeTarget(text: copied, original: copied, element: currentCommandElement() ?? element,
                                    bundle: bundleIdentifier, origin: .grid)
            }
        } else if kind == .browser {
            let isFirefox = AppEnvironmentClassifier.isFirefox(bundleIdentifier: bundleIdentifier)
            let hasExplicitSelection = (!isFirefox && (selectedRange(element)?.length ?? 0) > 0)
                || !(stringAttribute(kAXSelectedTextAttribute, from: element)?.isEmpty ?? true)
            if hasExplicitSelection {
                if let copied = copySelection(bundle: bundleIdentifier) {
                    target = makeTarget(text: copied, original: copied, element: currentCommandElement() ?? element,
                                        bundle: bundleIdentifier, origin: .copiedSelection)
                }
            } else if editable || AppEnvironmentClassifier.isChromium(bundleIdentifier: bundleIdentifier) {
                target = selectAndCopyWord(element: element, bundle: bundleIdentifier)
            } else if let copied = copySelection(bundle: bundleIdentifier) {
                target = makeTarget(text: copied, original: copied, element: currentCommandElement() ?? element,
                                    bundle: bundleIdentifier, origin: .copiedSelection)
            }
        } else if kind == .codeEditor {
            // У VS Code / Monaco / Codex редакторі або чаті:
            let hasExplicitSelection = (selectedRange(element)?.length ?? 0) > 0
                || !(stringAttribute(kAXSelectedTextAttribute, from: element)?.isEmpty ?? true)
            if hasExplicitSelection {
                if let copied = copySelection(bundle: bundleIdentifier) {
                    target = makeTarget(text: copied, original: copied, element: currentCommandElement() ?? element,
                                        bundle: bundleIdentifier, origin: .copiedSelection)
                } else {
                    rawLog("[TextIO] codeEditor explicit selection copy failed")
                }
            } else if commandFailure == nil {
                target = selectAndCopyWord(element: element, bundle: bundleIdentifier)
            }
        } else if editable
                    || AppEnvironmentClassifier.isMail(bundleIdentifier: bundleIdentifier)
                    || AppEnvironmentClassifier.isElectronApp(bundleIdentifier: bundleIdentifier) {
            let usesWebAX = AppEnvironmentClassifier.usesUnstableWebAX(bundleIdentifier: bundleIdentifier)
            let isFirefox = AppEnvironmentClassifier.isFirefox(bundleIdentifier: bundleIdentifier)
            let hasExplicitSelection = (!isFirefox && (selectedRange(element)?.length ?? 0) > 0)
                || !(stringAttribute(kAXSelectedTextAttribute, from: element)?.isEmpty ?? true)
            if usesWebAX && hasExplicitSelection {
                if let copied = copySelection(bundle: bundleIdentifier), !copied.isEmpty {
                    target = makeTarget(text: copied, original: copied, element: currentCommandElement() ?? element,
                                        bundle: bundleIdentifier, origin: .copiedSelection)
                }
            } else {
                target = readDirectAX(element: element, editable: editable, bundle: bundleIdentifier)
                if target == nil && commandFailure == nil {
                    if hasExplicitSelection {
                        if let copied = copySelection(bundle: bundleIdentifier), !copied.isEmpty {
                            target = makeTarget(text: copied, original: copied, element: currentCommandElement() ?? element,
                                                bundle: bundleIdentifier, origin: .copiedSelection)
                        }
                    } else {
                        target = selectAndCopyWord(element: element, bundle: bundleIdentifier)
                    }
                }
            }
        }
        guard let target, isTargetCurrent(target) else {
            rawLog("[TextIO] readTarget failed: hasTarget=\(target != nil) failure=\(String(describing: commandFailure))")
            restoreReadSelection()
            return nil
        }
        if let unknown = locked({ unknownRead }), unknown.identity == target.identity,
           unknown.generation == locked({ generation }),
           unknown.original == target.original, unknown.value == target.value,
           unknown.range == target.selection {
            rawLog("[TextIO] unchanged snapshot after unconfirmed write; refusing repeat")
            restoreReadSelection()
            return nil
        }
        locked { unknownRead = nil }
        rawLog("[TextIO] target read: characters=\(target.text.count) origin=\(target.origin)")
        return target
    }

    private func makeTarget(text: String, original: String, suffix: String = "", element: AXUIElement,
                            bundle: String?, origin: ReadOrigin, range: NSRange? = nil,
                            readSnapshot: (String?, NSRange?)? = nil) -> TextTarget? {
        guard let saved = locked({ context }), isCommandContextCurrent() else { return nil }
        let firefox = AppEnvironmentClassifier.isFirefox(bundleIdentifier: bundle)
        let value = stringAttribute(kAXValueAttribute, from: element)
        let selection = firefox ? nil : selectedRange(element)
        if let readSnapshot, readSnapshot.0 != value || readSnapshot.1 != selection { return nil }
        var exactRange = range
        if exactRange == nil, let value, let selection, selection.length > 0,
           ReplacementTextContract.substring(value, location: selection.location, length: selection.length) == original {
            exactRange = selection
        }
        return TextTarget(text: text,
                          bundleIdentifier: bundle, original: original, suffix: suffix, element: element,
                          value: value, selection: selection, replacementRange: exactRange,
                          origin: origin, commandID: saved.id, identity: saved.identity)
    }

    private func readDirectAX(element: AXUIElement, editable: Bool, bundle: String?) -> TextTarget? {
        guard editable, AppEnvironmentClassifier.supportsAXSelectedTextRange(bundleIdentifier: bundle) else { return nil }
        let value = stringAttribute(kAXValueAttribute, from: element)
        let selection = selectedRange(element)
        if let selected = stringAttribute(kAXSelectedTextAttribute, from: element), !selected.isEmpty {
            // Неузгоджені діапазон, значення та виділений текст не утворюють надійний знімок.
            if let value, let selection,
               ReplacementTextContract.substring(value, location: selection.location, length: selection.length) != selected {
                return nil
            }
            return makeTarget(text: selected, original: selected, element: element, bundle: bundle,
                              origin: .selection, range: selection, readSnapshot: (value, selection))
        }
        guard editable, let value, let selection,
              let text = ReplacementTextContract.substring(value, location: selection.location, length: selection.length) else { return nil }
        if selection.length > 0, !text.isEmpty {
            return makeTarget(text: text, original: text, element: element, bundle: bundle,
                              origin: .selection, range: selection, readSnapshot: (value, selection))
        }
        guard let prefix = ReplacementTextContract.substring(value, location: 0, length: selection.location),
              let scanned = TextScanner.scanLastWord(in: prefix), scanned.fullRange.upperBound == prefix.endIndex else { return nil }
        let range = NSRange(scanned.fullRange, in: prefix)
        let original = String(prefix[scanned.fullRange])
        let suffix = String(prefix[scanned.trailingSpacesRange])
        return makeTarget(text: scanned.word, original: original, suffix: suffix, element: element,
                          bundle: bundle, origin: .word, range: range, readSnapshot: (value, selection))
    }

    private func selectAndCopyWord(element: AXUIElement, bundle: String?) -> TextTarget? {
        guard isEditable(element)
            || AppEnvironmentClassifier.isChromium(bundleIdentifier: bundle)
            || AppEnvironmentClassifier.isVSCodeFamily(bundleIdentifier: bundle)
            || AppEnvironmentClassifier.isMail(bundleIdentifier: bundle)
            || AppEnvironmentClassifier.isElectronApp(bundleIdentifier: bundle),
            isCommandContextCurrent() else { return nil }
        let firefox = AppEnvironmentClassifier.isFirefox(bundleIdentifier: bundle)
        let usesWebAX = AppEnvironmentClassifier.usesUnstableWebAX(bundleIdentifier: bundle)
        let allowsUnknownSelection = firefox
            || AppEnvironmentClassifier.isChromium(bundleIdentifier: bundle)
            || AppEnvironmentClassifier.isVSCodeFamily(bundleIdentifier: bundle)
            || AppEnvironmentClassifier.isMail(bundleIdentifier: bundle)
            || AppEnvironmentClassifier.isElectronApp(bundleIdentifier: bundle)
        let initialRange = firefox ? nil : selectedRange(element)
        let initialSelected = stringAttribute(kAXSelectedTextAttribute, from: element)
        // Chromium, Firefox, Monaco, Electron та WebKit/Mail можуть повертати nil для обох AX-атрибутів біля каретки.
        guard initialSelected?.isEmpty != false, (initialRange?.length ?? 0) == 0,
              initialSelected != nil || initialRange != nil || allowsUnknownSelection else { return nil }
        // Перевіряємо доступність подій та clipboard ДО виділення, щоб не лишати виділене слово при помилці.
        guard canPostKeyboardEvents(), let preflightSession = captureClipboard() else { return nil }
        // Системне виділення слова задає точну одиницю заміни разом із пунктуацією.
        guard sendKeyboardShortcut(keyCode: KeyCode.leftArrow, flags: [.maskAlternate, .maskShift]) else { return nil }
        selectionRecovery = (element, initialRange, true)
        Thread.sleep(forTimeInterval: 0.06)
        if usesWebAX, let active = currentCommandElement() {
            let selText = stringAttribute(kAXSelectedTextAttribute, from: active)
            let selRangeLen = firefox ? 0 : (selectedRange(active)?.length ?? 0)
            if (selText?.isEmpty ?? true) && selRangeLen == 0 {
                Thread.sleep(forTimeInterval: 0.03)
            }
        }
        guard let copied = copySelection(bundle: bundle, using: preflightSession), !copied.isEmpty,
              !copied.contains(where: { $0.isNewline }) else { return nil }
        let targetElement = currentCommandElement() ?? element
        // Горизонтальні пробіли зберігаються точно, якщо все виділення — одне слово з хвостом.
        // В інших випадках перетворюється повне виділення.
        if let scanned = TextScanner.scanLastWord(in: copied), scanned.fullRange.lowerBound == copied.startIndex,
           scanned.fullRange.upperBound == copied.endIndex {
            return makeTarget(text: scanned.word, original: copied,
                              suffix: String(copied[scanned.trailingSpacesRange]), element: targetElement,
                              bundle: bundle, origin: .copiedSelection)
        }
        return makeTarget(text: copied, original: copied, element: targetElement, bundle: bundle, origin: .copiedSelection)
    }

    func replace(_ target: TextTarget, with replacement: String) -> ReplaceOutcome {
        guard isTargetCurrent(target), !isSecureField(target.element) else { return .failed }
        if target.origin == .grid { return replaceGrid(target, with: replacement) }
        if case .terminalWord(let backspaceCount) = target.origin {
            return replaceTerminalWord(target, with: replacement, backspaceCount: backspaceCount)
        }
        let browserCopiedSelection = target.origin == .copiedSelection
            && AppEnvironmentClassifier.isBrowser(bundleIdentifier: target.bundleIdentifier)

        // Для IDE та Electron-редакторів (VS Code, Codex) дозволяємо заміну виділеного слова,
        // якщо поверхня підтверджена як редакторська, навіть коли AX-властивість isEditable не виставлена.
        let ideCopiedSelection = target.origin == .copiedSelection
            && AppEnvironmentClassifier.isVSCodeFamily(bundleIdentifier: target.bundleIdentifier)
            && isConfirmedEditorSurface(target.element)

        let electronCopiedSelection = target.origin == .copiedSelection
            && AppEnvironmentClassifier.isElectronApp(bundleIdentifier: target.bundleIdentifier)

        let isMail = AppEnvironmentClassifier.isMail(bundleIdentifier: target.bundleIdentifier)

        guard isEditable(target.element)
                || browserCopiedSelection
                || ideCopiedSelection
                || electronCopiedSelection
                || isMail else { return .failed }
        let inserted = replacement + target.suffix
        let expected = target.value.flatMap { value -> String? in
            if let range = target.replacementRange {
                return ReplacementTextContract.replacing(value, location: range.location, length: range.length,
                                                          original: target.original, replacement: inserted)
            }
            // Для полів без надійного AX range звіряємо повне значення, якщо воно збігається з ціллю.
            return ReplacementTextContract.verified(expectedValue: target.original, actualValue: value) ? inserted : nil
        }
        let usesWebAX = AppEnvironmentClassifier.usesUnstableWebAX(bundleIdentifier: target.bundleIdentifier)
        let hasTextBearingInitialValue = target.value.map { !$0.isEmpty } ?? false
        let element = target.element
        let direct = !usesWebAX && target.origin != .copiedSelection && isSettable(kAXSelectedTextAttribute, element)
        var preparedSelection: NSRange?
        var clipboardSession: ClipboardSession?
        var pasteSubmittedAt: TimeInterval?
        var usedPaste = false
        var verifiedByTextValue = false
        var sawSelectedText = false
        let selectionAndValueMatch = {
            guard let currentEl = self.currentCommandElement() else { return false }
            if let selected = self.stringAttribute(kAXSelectedTextAttribute, from: currentEl), !selected.isEmpty {
                guard Self.selectionMatches(target.original, selected, web: usesWebAX) else { return false }
                sawSelectedText = true
            } else if preparedSelection == nil || !hasTextBearingInitialValue {
                // Запасний спосіб дозволено, лише якщо виділення весь час було недоступне.
                guard target.origin == .copiedSelection, !sawSelectedText else { return false }
            }
            return (preparedSelection == nil || self.selectedRange(currentEl) == preparedSelection)
                && (!hasTextBearingInitialValue || ReplacementTextContract.verified(
                    expectedValue: target.value, actualValue: self.stringAttribute(kAXValueAttribute, from: currentEl)
                ))
        }
        let pasteClipboard: () -> ReplacementTransaction.Submission = {
            guard self.canPostKeyboardEvents(), let session = self.captureClipboard(),
                  self.isTargetCurrent(target) else { return .notStarted }
            clipboardSession = session
            guard self.syncMain({ session.write(inserted) }) else {
                self.commandFailure = .clipboardUnavailable
                return .notStarted
            }
            let sent = self.sendKeyboardShortcut(
                keyCode: KeyCode.v,
                flags: .maskCommand,
                preMainGuard: selectionAndValueMatch,
                mainGuard: { session.isOwned }
            )
            if sent {
                usedPaste = true
                pasteSubmittedAt = ProcessInfo.processInfo.systemUptime
                return .attempted
            }
            return .notStarted
        }
        let outcome = ReplacementTransaction.execute(
            isCurrent: { self.isTargetCurrent(target) },
            prepare: {
                guard self.snapshotIsFresh(target) else {
                    rawLog("[TextIO] prepare failed: snapshot stale")
                    return false
                }
                if target.origin == .word {
                    self.selectionRecovery = (element, target.selection, false)
                    guard let range = target.replacementRange,
                          self.isSettable(kAXSelectedTextRangeAttribute, element),
                          self.setSelection(range, element: element), self.isTargetCurrent(target),
                          self.selectedRange(element) == range else { return false }
                    preparedSelection = range
                } else {
                    preparedSelection = usesWebAX ? nil : target.selection
                }
                return selectionAndValueMatch()
            },
            submit: {
                guard self.isTargetCurrent(target), selectionAndValueMatch() else {
                    rawLog("[TextIO] submit aborted: context or snapshot changed")
                    return .notStarted
                }
                if direct {
                    let currentEl = self.currentCommandElement() ?? element
                    // Після можливої часткової зміни тексту повторно вставляти його не можна.
                    guard self.isTargetCurrent(target), selectionAndValueMatch() else { return .notStarted }
                    guard ReplacementTextContract.verified(expectedValue: target.original,
                        actualValue: self.stringAttribute(kAXSelectedTextAttribute, from: currentEl)) else {
                        return pasteClipboard()
                    }
                    let axError = AXHelper.setSelectedText(inserted, on: currentEl)
                    if axError == .attributeUnsupported || axError == .actionUnsupported || axError == .illegalArgument {
                        rawLog("[TextIO] direct AX write unsupported (error=\(axError.rawValue)); falling back to paste")
                        return pasteClipboard()
                    }
                    return .attempted
                }
                return pasteClipboard()
            },
            verify: {
                let result = self.verify(
                    expectedValue: expected,
                    original: target.original,
                    inserted: inserted,
                    initialValue: target.value,
                    hasTextBearingInitialValue: hasTextBearingInitialValue,
                    allowsFocusedPasteFallback: usedPaste && usesWebAX
                )
                verifiedByTextValue = result.byTextValue
                return result.verified
            }
        )
        // Тримаємо транзитний буфер мінімум 150 мс після Cmd+V, якщо запис не підтверджено текстом.
        if let pasteSubmittedAt, !verifiedByTextValue {
            let elapsed = ProcessInfo.processInfo.systemUptime - pasteSubmittedAt
            if elapsed < 0.15 {
                Thread.sleep(forTimeInterval: 0.15 - elapsed)
            }
        }
        // Відновлюємо буфер одразу після підтвердженого запису або завершення його перевірки.
        syncMain { clipboardSession?.restoreIfOwned() }
        if outcome == .failed {
            restoreReadSelection()
        } else {
            selectionRecovery = nil
            if outcome == .successVerified, target.origin == .word, let range = target.replacementRange {
                _ = setSelection(NSRange(location: range.location + inserted.utf16.count, length: 0), element: element)
            }
        }
        record(outcome, target: target)
        return outcome
    }

    private func restoreReadSelection() {
        guard let recovery = selectionRecovery else { return }
        selectionRecovery = nil
        guard let currentElement = currentCommandElement() else { return }
        if let range = recovery.range, setSelection(range, element: currentElement) {
            return
        }
        if recovery.collapse,
           stringAttribute(kAXSelectedTextAttribute, from: currentElement)?.isEmpty != true ||
           (recovery.range != nil && (selectedRange(currentElement)?.length ?? 0) > 0) {
            _ = sendKeyboardShortcut(keyCode: KeyCode.rightArrow, flags: [])
        }
    }

    private func snapshotIsFresh(_ target: TextTarget) -> Bool {
        guard isTargetCurrent(target) else { return false }
        let usesWebAX = AppEnvironmentClassifier.usesUnstableWebAX(bundleIdentifier: target.bundleIdentifier)
        let currentEl = currentCommandElement() ?? target.element
        if let value = target.value, !value.isEmpty,
           !ReplacementTextContract.verified(expectedValue: value, actualValue: stringAttribute(kAXValueAttribute, from: currentEl)) { return false }
        if !usesWebAX, let selection = target.selection, selectedRange(currentEl) != selection { return false }
        if let value = target.value, let range = target.replacementRange,
           !ReplacementTextContract.verified(expectedValue: target.original, actualValue:
               ReplacementTextContract.substring(value, location: range.location, length: range.length)) { return false }
        return true
    }

    private func record(_ outcome: ReplaceOutcome, target: TextTarget) {
        locked {
            guard let saved = context, saved.id == target.commandID, saved.generation == generation else { return }
            if outcome == .deliveredUnconfirmedAX {
                unknownRead = (target.identity, target.original, target.value, target.selection, saved.generation)
            } else if outcome == .successVerified {
                unknownRead = nil
            }
        }
        rawLog("[TextIO] replacement outcome=\(outcome)")
    }

    private func verify(expectedValue: String?, original: String,
                        inserted: String, initialValue: String?,
                        hasTextBearingInitialValue: Bool,
                        allowsFocusedPasteFallback: Bool) -> (verified: Bool, byTextValue: Bool) {
        let start = ProcessInfo.processInfo.systemUptime
        let deadline = start + 0.45
        let pasteSettleDeadline = start + 0.15
        repeat {
            guard let element = currentCommandElement() else { return (false, false) }
            let value = stringAttribute(kAXValueAttribute, from: element)
            if ReplacementTextContract.verified(expectedValue: expectedValue, actualValue: value) {
                return (true, true)
            }
            if expectedValue == nil, inserted != original {
                if hasTextBearingInitialValue,
                   ReplacementTextContract.singleReplacementMatches(
                       before: initialValue, after: value, original: original, replacement: inserted
                   ) {
                    return (true, true)
                }
                // Без повного очікуваного документа точний результат має лишитися виділеним
                // у тому самому полі. Сама наявність підрядка нічого не доводить.
                let selectedText = stringAttribute(kAXSelectedTextAttribute, from: element)
                if ReplacementTextContract.verified(expectedValue: inserted, actualValue: selectedText),
                   (!hasTextBearingInitialValue || value != initialValue) {
                    return (true, true)
                }
                if allowsFocusedPasteFallback,
                   !hasTextBearingInitialValue,
                   (value == nil || value?.isEmpty == true),
                   ProcessInfo.processInfo.systemUptime >= pasteSettleDeadline,
                   selectedText != original {
                    rawLog("[TextIO] focused paste fallback accepted after settle")
                    return (true, false)
                }
            }
            Thread.sleep(forTimeInterval: 0.01)
        } while ProcessInfo.processInfo.systemUptime < deadline
        return (false, false)
    }

    private func replaceTerminalWord(_ target: TextTarget, with replacement: String,
                                     backspaceCount: Int) -> ReplaceOutcome {
        guard canPostKeyboardEvents(), let value = target.value, let selection = target.selection, let range = target.replacementRange,
              let expected = ReplacementTextContract.replacing(value, location: range.location, length: range.length,
                                                               original: target.original, replacement: replacement),
              let session = captureClipboard() else { return .failed }
        defer { syncMain { session.restoreIfOwned() } }
        let outcome = ReplacementTransaction.execute(
            isCurrent: { self.isTargetCurrent(target) },
            prepare: {
                guard self.snapshotIsFresh(target), self.selectedRange(target.element) == selection,
                      self.stringAttribute(kAXSelectedTextAttribute, from: target.element)?.isEmpty != false,
                      CGPreflightPostEventAccess() else { return false }
                return self.syncMain { session.write(replacement) }
            },
            submit: { self.submitTerminalWord(backspaceCount: backspaceCount, session: session, target: target) },
            verify: {
                self.verify(
                    expectedValue: expected,
                    original: target.original,
                    inserted: replacement,
                    initialValue: value,
                    hasTextBearingInitialValue: !value.isEmpty,
                    allowsFocusedPasteFallback: false
                ).verified
            }
        )
        record(outcome, target: target)
        return outcome
    }

    private func submitTerminalWord(backspaceCount: Int, session: ClipboardSession,
                                    target: TextTarget) -> ReplacementTransaction.Submission {
        guard snapshotIsFresh(target), selectedRange(target.element) == target.selection else {
            return .notStarted
        }
        var didSubmit = false
        for _ in 0..<backspaceCount {
            guard sendKeyboardShortcut(keyCode: KeyCode.delete, flags: [],
                                       mainGuard: { session.isOwned }) else {
                return didSubmit ? .attempted : .notStarted
            }
            didSubmit = true
        }
        guard sendKeyboardShortcut(keyCode: KeyCode.v, flags: .maskCommand,
                                   mainGuard: { session.isOwned }) else {
            return didSubmit ? .attempted : .notStarted
        }
        return .attempted
    }

    private func replaceGrid(_ target: TextTarget, with replacement: String) -> ReplaceOutcome {
        guard snapshotIsFresh(target), isConfirmedGrid(target.element),
              sendKeyboardShortcut(keyCode: KeyCode.f2, flags: []) else { return .failed }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.6
        var editor: AXUIElement?
        while ProcessInfo.processInfo.systemUptime < deadline {
            guard let saved = locked({ context }), locked({ generation }) == saved.generation,
                  let focus = currentFocus(), focus.pid == saved.pid, CFEqual(focus.window, saved.window) else { return .failed }
            // Фокус може перейти лише в редактор-нащадок саме цієї комірки.
            if isEditable(focus.element), isDescendant(focus.element, of: target.element),
               ReplacementTextContract.verified(
                   expectedValue: target.original, actualValue: stringAttribute(kAXValueAttribute, from: focus.element)
               ) {
                editor = focus.element
                locked {
                    guard generation == saved.generation, context?.id == saved.id else { return }
                    context?.element = focus.element
                    previousIdentity = (saved.pid, saved.window, focus.element, saved.identity)
                }
                break
            }
            Thread.sleep(forTimeInterval: 0.01)
        }
        guard let editor, isCommandContextCurrent(),
              sendKeyboardShortcut(keyCode: KeyCode.a, flags: .maskCommand) else { return .failed }
        Thread.sleep(forTimeInterval: 0.05)
        guard isCommandContextCurrent(), stringAttribute(kAXSelectedTextAttribute, from: editor) == target.original,
              let selected = makeTarget(text: target.text, original: target.original, element: editor,
                                        bundle: target.bundleIdentifier, origin: .copiedSelection,
                                        range: NSRange(location: 0, length: target.original.utf16.count)) else { return .failed }
        let outcome = replace(selected, with: replacement)
        if outcome == .successVerified, isTargetCurrent(selected),
           ReplacementTextContract.verified(expectedValue: replacement, actualValue: stringAttribute(kAXValueAttribute, from: editor)) {
            // Залишаємо весь результат виділеним для наступного кроку циклу.
            _ = sendKeyboardShortcut(keyCode: KeyCode.a, flags: .maskCommand)
        }
        return outcome
    }

    // MARK: Володіння clipboard

    private func captureClipboard() -> ClipboardSession? {
        if let session = syncMain({ ClipboardSession(pasteboard: pasteboard) }) {
            return session
        }
        commandFailure = .clipboardUnavailable
        return nil
    }

    static func selectionMatches(_ copied: String, _ selected: String, web: Bool) -> Bool {
        if copied.utf8.elementsEqual(selected.utf8) { return true }
        guard web else { return false }
        func normalized(_ text: String) -> String {
            text.replacingOccurrences(of: "\u{00A0}", with: " ")
                .replacingOccurrences(of: "\r\n", with: "\n")
        }
        return normalized(copied).utf8.elementsEqual(normalized(selected).utf8)
    }

    private func copySelection(bundle: String?, grid: Bool = false, using existingSession: ClipboardSession? = nil) -> String? {
        guard isCommandContextCurrent(), canPostKeyboardEvents(),
              let session = existingSession ?? captureClipboard() else { return nil }
        defer { syncMain { session.restoreIfOwned() } }
        guard let copy = readCopy(after: session.snapshotChangeCount),
              let element = currentCommandElement() else { return nil }
        let web = AppEnvironmentClassifier.usesUnstableWebAX(bundleIdentifier: bundle)
        var selected = stringAttribute(kAXSelectedTextAttribute, from: element)
        if selected?.isEmpty != false, !grid, !AppEnvironmentClassifier.isFirefox(bundleIdentifier: bundle),
           let range = selectedRange(element), range.length > 0,
           let value = stringAttribute(kAXValueAttribute, from: element) {
            selected = ReplacementTextContract.substring(value, location: range.location, length: range.length)
        }
        if let selected, !selected.isEmpty {
            guard Self.selectionMatches(copy.text, selected, web: web) else { return nil }
            return syncMain {
                guard pasteboard.changeCount == copy.revision else { return nil }
                session.adoptVerifiedCopy(changeCount: copy.revision)
                return selected
            }
        }
        // Редактор комірки окремо звіряє повне значення після F2.
        if grid { return copy.text }
        // У вебполі без AX-тексту одинична зміна буфера може бути сторонньою.
        // Вимагаємо повторного збігу, але не привласнюємо непідтверджений буфер.
        guard web, let second = readCopy(after: copy.revision),
              copy.text.utf8.elementsEqual(second.text.utf8), isCommandContextCurrent(),
              syncMain({ pasteboard.changeCount == second.revision }) else { return nil }
        return second.text
    }

    private func readCopy(after baseline: Int) -> (revision: Int, text: String)? {
        guard sendKeyboardShortcut(keyCode: KeyCode.c, flags: .maskCommand,
                                   mainGuard: { self.pasteboard.changeCount == baseline }) else { return nil }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.4
        repeat {
            guard isCommandContextCurrent() else { return nil }
            let result: (Int, String?) = syncMain {
                let revision = pasteboard.changeCount
                guard revision != baseline else { return (revision, nil) }
                let copied = pasteboard.string(forType: .string)
                return (revision, pasteboard.changeCount == revision ? copied : nil)
            }
            if result.0 != baseline, let copied = result.1, !copied.isEmpty {
                return (result.0, copied)
            }
            Thread.sleep(forTimeInterval: 0.01)
        } while ProcessInfo.processInfo.systemUptime < deadline
        return nil
    }

    // MARK: Системні знімки (делеговано у потокобезпечний AXHelper)

    private func currentFocus() -> (pid: pid_t, bundle: String?, window: AXUIElement, element: AXUIElement)? {
        AXHelper.currentFocus()
    }

    private func stringAttribute(_ name: String, from element: AXUIElement) -> String? {
        AXHelper.stringAttribute(name, from: element)
    }

    private func elementAttribute(_ name: String, from element: AXUIElement) -> AXUIElement? {
        AXHelper.elementAttribute(name, from: element)
    }

    private func selectedRange(_ element: AXUIElement) -> NSRange? {
        AXHelper.selectedRange(element)
    }

    private func isSettable(_ name: String, _ element: AXUIElement) -> Bool {
        AXHelper.isSettable(name, element)
    }

    private func setSelection(_ range: NSRange, element: AXUIElement) -> Bool {
        guard isCommandContextCurrent() else { return false }
        return AXHelper.setSelectedTextRange(range, on: element)
    }

    private func isSecureField(_ element: AXUIElement) -> Bool {
        let attrs = AXHelper.copyMultipleAttributes([kAXRoleAttribute, kAXSubroleAttribute], from: element)
        let subrole = attrs[kAXSubroleAttribute] as? String
        let role = attrs[kAXRoleAttribute] as? String
        return subrole == kAXSecureTextFieldSubrole || role == kAXSecureTextFieldSubrole
    }

    private func isEditable(_ element: AXUIElement) -> Bool {
        if isSecureField(element) { return false }
        let attrs = AXHelper.copyMultipleAttributes([
            "AXEditable",
            "AXEditableAncestor",
            kAXRoleAttribute,
            kAXFocusedAttribute,
        ], from: element)
        if (attrs["AXEditable"] as? Bool) == true { return true }
        if let ancestor = attrs["AXEditableAncestor"],
           CFGetTypeID(ancestor as CFTypeRef) == AXUIElementGetTypeID() {
            return true
        }
        let role = (attrs[kAXRoleAttribute] as? String) ?? ""
        if [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole, "AXSearchField"].contains(role) { return true }
        guard (attrs[kAXFocusedAttribute] as? Bool) == true else { return false }
        if role == "AXWebArea" && isSettable("AXSelectedTextMarkerRange", element) { return true }
        if isSettable(kAXValueAttribute, element) || isSettable(kAXSelectedTextAttribute, element)
            || isSettable(kAXSelectedTextRangeAttribute, element) { return true }
        let webAttrs = AXHelper.copyMultipleAttributes([
            kAXRoleDescriptionAttribute,
            kAXIdentifierAttribute,
            "AXDOMIdentifier",
            "AXDOMClassList",
        ], from: element)
        let domClassList = (webAttrs["AXDOMClassList"] as? [String])?.joined(separator: " ")
        let webIdentity = [
            webAttrs[kAXRoleDescriptionAttribute] as? String,
            webAttrs[kAXIdentifierAttribute] as? String,
            webAttrs["AXDOMIdentifier"] as? String,
            domClassList,
        ].compactMap { $0?.lowercased() }.joined(separator: " ")
        let webEditorRoles: Set<String> = ["AXGroup", "AXGenericElement", "AXWebArea", "AXStaticText"]
        let webEditorTokens = [
            "contenteditable", "textarea", "textbox", "inputarea", "monaco",
            "prosemirror", "codemirror", "cm-content", "tiptap", "lexical",
            "slate", "quill", "ql-editor", "drafteditor",
        ]
        if webEditorRoles.contains(role), webEditorTokens.contains(where: webIdentity.contains) {
            return true
        }
        if role == "AXStaticText" || role == "AXGroup" {
            var current = element
            for _ in 0..<4 {
                guard let parent = elementAttribute(kAXParentAttribute, from: current) else { break }
                let parentAttrs = AXHelper.copyMultipleAttributes(["AXEditable", kAXRoleAttribute], from: parent)
                let parentRole = (parentAttrs[kAXRoleAttribute] as? String) ?? ""
                if parentRole == kAXWindowRole || parentRole == kAXApplicationRole { break }
                if (parentAttrs["AXEditable"] as? Bool) == true
                    || [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole, "AXSearchField"].contains(parentRole) {
                    return true
                }
                current = parent
            }
        }
        return false
    }

    private func identity(_ element: AXUIElement) -> AppEnvironmentClassifier.ElementIdentity {
        let attrs = AXHelper.copyMultipleAttributes([
            kAXRoleAttribute,
            kAXTitleAttribute,
            kAXDescriptionAttribute,
            kAXIdentifierAttribute,
            "AXDOMIdentifier",
            "AXDOMClassList",
        ], from: element)
        let domClassList = (attrs["AXDOMClassList"] as? [String])?.joined(separator: " ")
        return AppEnvironmentClassifier.ElementIdentity(
            role: attrs[kAXRoleAttribute] as? String,
            title: attrs[kAXTitleAttribute] as? String,
            description: attrs[kAXDescriptionAttribute] as? String,
            identifier: [
                attrs[kAXIdentifierAttribute] as? String,
                attrs["AXDOMIdentifier"] as? String,
                domClassList,
            ].compactMap { $0 }.joined(separator: " ")
        )
    }

    /// Визначає, чи є елемент у середовищі IDE дійсною поверхнею редагування.
    /// Будь-яке сфокусоване текстове поле (AXTextArea, AXTextField, AXComboBox, AXSearchField) або елемент
    /// із властивістю isEditable автоматично вважається валідним. Це гарантує надійну роботу в чаті,
    /// рядку пошуку та полях повідомлень без залежності від конкретної локалізації інтерфейсу IDE.
    private func isConfirmedEditorSurface(_ element: AXUIElement) -> Bool {
        let role = stringAttribute(kAXRoleAttribute, from: element) ?? ""
        if [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole, "AXSearchField"].contains(role) {
            return true
        }
        if isEditable(element) {
            return true
        }
        let knownControls: Set<String> = ["editor", "monaco", "inputarea", "chat", "search", "find", "replace", "comment", "message", "notebook", "text", "input"]
        for item in [identity(element)] + ancestors(element) {
            let tokens = Set([item.title, item.description, item.identifier].compactMap { $0?.lowercased() }
                .flatMap { $0.components(separatedBy: CharacterSet.alphanumerics.inverted) })
            if !tokens.isDisjoint(with: knownControls) { return true }
        }
        return false
    }

    private func ancestors(_ element: AXUIElement) -> [AppEnvironmentClassifier.ElementIdentity] {
        var result: [AppEnvironmentClassifier.ElementIdentity] = []
        var current = element
        for _ in 0..<12 {
            guard let parent = elementAttribute(kAXParentAttribute, from: current) else { break }
            let attrs = AXHelper.copyMultipleAttributes([
                kAXRoleAttribute,
                kAXTitleAttribute,
                kAXDescriptionAttribute,
                kAXIdentifierAttribute,
                "AXDOMIdentifier",
                "AXDOMClassList",
            ], from: parent)
            let role = attrs[kAXRoleAttribute] as? String
            if role == kAXWindowRole || role == kAXApplicationRole { break }
            let domClassList = (attrs["AXDOMClassList"] as? [String])?.joined(separator: " ")
            result.append(AppEnvironmentClassifier.ElementIdentity(
                role: role,
                title: attrs[kAXTitleAttribute] as? String,
                description: attrs[kAXDescriptionAttribute] as? String,
                identifier: [
                    attrs[kAXIdentifierAttribute] as? String,
                    attrs["AXDOMIdentifier"] as? String,
                    domClassList,
                ].compactMap { $0 }.joined(separator: " ")
            ))
            current = parent
        }
        return result
    }

    private func classify(bundleIdentifier: String?, element: AXUIElement) -> AppEnvironmentClassifier.AppKind {
        let kind = AppEnvironmentClassifier.appKind(bundleIdentifier: bundleIdentifier)
        guard kind == .codeEditor else { return kind }
        return isIntegratedTerminal(element) ? .integratedTerminal : .codeEditor
    }

    func isIntegratedTerminal(_ focusedElement: AXUIElement?) -> Bool {
        guard let element = focusedElement else { return false }
        let own = identity(element)
        return AppEnvironmentClassifier.isIntegratedTerminal(role: own.role, title: own.title,
            description: own.description, identifier: own.identifier, value: nil, ancestors: ancestors(element))
    }

    private func isConfirmedGrid(_ element: AXUIElement) -> Bool {
        let attrs = AXHelper.copyMultipleAttributes([
            kAXRoleAttribute,
            kAXSubroleAttribute,
            kAXRoleDescriptionAttribute,
            kAXIdentifierAttribute,
            kAXParentAttribute,
        ], from: element)
        let parentAttrs: [String: Any]
        if let parentRef = attrs[kAXParentAttribute],
           CFGetTypeID(parentRef as CFTypeRef) == AXUIElementGetTypeID() {
            let parent = parentRef as! AXUIElement
            AXHelper.configureTimeout(parent)
            parentAttrs = AXHelper.copyMultipleAttributes([kAXRoleAttribute, kAXRoleDescriptionAttribute], from: parent)
        } else {
            parentAttrs = [:]
        }
        return AppEnvironmentClassifier.isConfirmedGridContext(
            role: attrs[kAXRoleAttribute] as? String,
            subrole: attrs[kAXSubroleAttribute] as? String,
            roleDescription: attrs[kAXRoleDescriptionAttribute] as? String,
            identifier: attrs[kAXIdentifierAttribute] as? String,
            parentRole: parentAttrs[kAXRoleAttribute] as? String,
            parentDescription: parentAttrs[kAXRoleDescriptionAttribute] as? String
        )
    }

    private func isDescendant(_ element: AXUIElement, of ancestor: AXUIElement) -> Bool {
        var current = element
        for _ in 0..<12 {
            if CFEqual(current, ancestor) { return true }
            guard let parent = elementAttribute(kAXParentAttribute, from: current) else { return false }
            current = parent
        }
        return false
    }

    /// Надсилання синтетичної комбінації клавіш із обов'язковою апаратною паузою 20 мс між keyDown та keyUp.
    /// Без паузи черга подій Chromium та Electron (VS Code, Antigravity, Chrome) зливає події
    /// з однаковими timestamp або взагалі їх ігнорує.
    private func canPostKeyboardEvents() -> Bool {
        guard CGPreflightPostEventAccess() else {
            commandFailure = .postingEventsUnavailable
            return false
        }
        return true
    }

    private func sendKeyboardShortcut(keyCode: CGKeyCode, flags: CGEventFlags,
                                      preMainGuard: () -> Bool = { true },
                                      mainGuard: () -> Bool = { true }) -> Bool {
        guard canPostKeyboardEvents(),
              isCommandContextCurrent(),
              preMainGuard(),
              let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else { return false }
        for event in [down, up] {
            event.flags = flags
            event.setIntegerValueField(.eventSourceUserData, value: freePuntoSyntheticEventMarker)
        }
        let posted = syncMain {
            // Ввід міг скасувати команду під час AX-запиту або очікування головної черги.
            guard let saved = locked({ context }), locked({ generation }) == saved.generation,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == saved.pid,
                  mainGuard() else { return false }
            down.post(tap: .cghidEventTap)
            return true
        }
        guard posted else { return false }
        Thread.sleep(forTimeInterval: 0.02)
        up.post(tap: .cghidEventTap)
        return true
    }
}

let freePuntoSyntheticEventMarker: Int64 = 0x4652_5045

private enum KeyCode {
    static let a: CGKeyCode = 0
    static let c: CGKeyCode = 8
    static let v: CGKeyCode = 9
    static let f2: CGKeyCode = 120
    static let leftArrow: CGKeyCode = 123
    static let rightArrow: CGKeyCode = 124
    static let delete: CGKeyCode = 51
}
