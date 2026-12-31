import Carbon
import Foundation

// * -- Динамічний маппер розкладок клавіатури через системний UCKeyTranslate --
public final class DynamicLayoutMapper: @unchecked Sendable {
    public static let shared = DynamicLayoutMapper()

    // Кешовані таблиці трансляції: [SourceLang: [TargetLang: [Character: Character]]]
    private var translationTables: [PuntoLanguage: [PuntoLanguage: [Character: Character]]] = [:]
    private let lock = NSLock()

    public init() {
        refreshTables()
    }

    // * -- Оновлення таблиць на основі поточних системних розкладок --
    public func refreshTables() {
        lock.lock()
        defer { lock.unlock() }

        var tables: [PuntoLanguage: [PuntoLanguage: [Character: Character]]] = [:]

        // Отримуємо TIS розкладки для підтримуваних мов
        let layoutSources = findLayoutSources()

        var keyLayouts: [PuntoLanguage: [UInt32: Character]] = [:]
        for (lang, source) in layoutSources {
            if let data = layoutData(from: source) {
                keyLayouts[lang] = buildKeyToCharTable(from: data)
            }
        }

        // Для кожної пари мов будуємо пряму таблицю заміни
        let allLangs = PuntoLanguage.allCases
        for sourceLang in allLangs {
            tables[sourceLang] = [:]
            guard let sourceTable = keyLayouts[sourceLang] else { continue }

            let charToKey = Self.preferredKeys(in: sourceTable)

            for targetLang in allLangs where targetLang != sourceLang {
                guard let targetTable = keyLayouts[targetLang] else { continue }

                var mapping: [Character: Character] = [:]
                for (ch, keyId) in charToKey {
                    if let targetCh = targetTable[keyId] {
                        mapping[ch] = targetCh
                    }
                }
                tables[sourceLang]?[targetLang] = mapping
            }
        }

        self.translationTables = tables
    }

    // * -- Отримання таблиці заміни для пари мов за одне захоплення lock --
    public func translationTable(from source: PuntoLanguage, to target: PuntoLanguage) -> [Character: Character]? {
        lock.lock()
        defer { lock.unlock() }
        return translationTables[source]?[target]
    }

    // * -- Отримання заміни для одного символу --
    public func translateCharacter(_ character: Character, from source: PuntoLanguage, to target: PuntoLanguage) -> Character? {
        translationTable(from: source, to: target)?[character]
    }

    // * -- Пошук активних TIS-розкладок для мов --
    private func findLayoutSources() -> [PuntoLanguage: TISInputSource] {
        guard let categoryKey = kTISPropertyInputSourceCategory,
              let keyboardCategory = kTISCategoryKeyboardInputSource else {
            return [:]
        }

        let conditions = NSDictionary(
            object: keyboardCategory as String as NSString,
            forKey: categoryKey as String as NSString
        )

        guard let unmanagedList = TISCreateInputSourceList(conditions, false) else {
            return [:]
        }

        let list = unmanagedList.takeRetainedValue() as NSArray
        var result: [PuntoLanguage: TISInputSource] = [:]

        // Збираємо selectable розкладки
        var candidates: [(source: TISInputSource, id: String, langCodes: [String])] = []
        for item in list {
            let cfItem = item as CFTypeRef
            guard CFGetTypeID(cfItem) == TISInputSourceGetTypeID() else { continue }
            let source = unsafeBitCast(cfItem, to: TISInputSource.self)

            guard isSelectCapable(source) else { continue }

            let id = sourcePropertyString(source, key: kTISPropertyInputSourceID) ?? ""
            let langs = sourcePropertyStringArray(source, key: kTISPropertyInputSourceLanguages) ?? []
            candidates.append((source, id, langs))
        }

        for lang in PuntoLanguage.allCases {
            // Шукаємо розкладку за пріоритетом
            if let best = findBestSource(for: lang, in: candidates) {
                result[lang] = best
            }
        }

        return result
    }

    private func findBestSource(for lang: PuntoLanguage, in candidates: [(source: TISInputSource, id: String, langCodes: [String])]) -> TISInputSource? {
        // 1. Точний збіг ID розкладки без урахування регістру (єдиний пріоритет із PuntoLanguage)
        let prioritizedMatches = candidates.compactMap { candidate -> (source: TISInputSource, priority: Int)? in
            guard let priority = lang.inputSourceIDPriority(candidate.id) else { return nil }
            return (candidate.source, priority)
        }
        if let best = prioritizedMatches.min(by: { $0.priority < $1.priority }) {
            return best.source
        }

        // 2. Збіг за підказками в ID розкладки (узгоджено з InputSourceController)
        if let match = candidates.first(where: { candidate in
            let lowered = candidate.id.lowercased()
            return lang.inputSourceNameHints.contains(where: { lowered.contains($0) })
        }) {
            return match.source
        }

        // 3. Збіг за мовним кодом
        let langCode = lang.inputSourceLanguageCode
        if let match = candidates.first(where: { candidate in
            candidate.langCodes.contains { $0 == langCode || $0.hasPrefix(langCode + "-") }
        }) {
            return match.source
        }

        return nil
    }

    private func layoutData(from source: TISInputSource) -> CFData? {
        guard let layoutDataPtr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        return unsafeBitCast(layoutDataPtr, to: CFData.self)
    }

    // Стандартні коди клавіш основного буквено-цифрового блоку macOS (ANSI + ISO)
    // Виключаємо цифровий блок (Keypad 65...92), функціональні та навігаційні клавіші,
    // які дублюють символи (наприклад, KeypadDecimal '.' у російській розкладці дає ',')
    // і перетирають основні літерні клавіші, такі як '.' (код 47 -> 'ю').
    private static let primaryTypingKeyCodes: [UInt16] = [
        // Цифровий ряд (~, 1..0, -, =)
        50, 18, 19, 20, 21, 23, 22, 26, 28, 25, 29, 27, 24,
        // Верхній буквений ряд (Q..P, [, ], \)
        12, 13, 14, 15, 17, 16, 32, 34, 31, 35, 33, 30, 42,
        // Середній буквений ряд (A..L, ;, ')
        0, 1, 2, 3, 5, 4, 38, 40, 37, 41, 39,
        // Нижній буквений ряд (§, Z..M, ,, ., /)
        10, 6, 7, 8, 9, 11, 45, 46, 43, 47, 44,
        // Пробіл
        49
    ]

    // RussianWin має «ё» і на основній клавіші, і на додатковій ISO (§).
    // Для однакових символів вибираємо першу клавішу за розташуванням на клавіатурі.
    static func preferredKeys(in table: [UInt32: Character]) -> [Character: UInt32] {
        var result: [Character: UInt32] = [:]
        for shift in UInt32(0)...1 {
            for code in primaryTypingKeyCodes {
                let key = UInt32(code) << 1 | shift
                if let character = table[key], result[character] == nil {
                    result[character] = key
                }
            }
        }
        return result
    }

    // * -- Побудова таблиці (keyCode + shift) -> Character через UCKeyTranslate --
    private func buildKeyToCharTable(from layoutData: CFData) -> [UInt32: Character] {
        var table: [UInt32: Character] = [:]
        defer { withExtendedLifetime(layoutData) {} }
        let rawLayout = CFDataGetBytePtr(layoutData)
        guard let rawLayout else { return table }

        let keyboardLayout = UnsafeRawPointer(rawLayout).assumingMemoryBound(to: UCKeyboardLayout.self)
        let keyboardType = UInt32(LMGetKbdType())
        let maxLen = 4
        var chars = [UniChar](repeating: 0, count: maxLen)

        // Скануємо тільки клавіші основного буквено-цифрового блоку
        for keyCode in Self.primaryTypingKeyCodes {
            for shift in [false, true] {

                var deadKeyState: UInt32 = 0
                var actualLen = 0
                let modifierKeyState = shift ? UInt32(shiftKey >> 8) : 0

                let status = UCKeyTranslate(
                    keyboardLayout,
                    keyCode,
                    UInt16(kUCKeyActionDisplay),
                    modifierKeyState,
                    keyboardType,
                    UInt32(kUCKeyTranslateNoDeadKeysMask),
                    &deadKeyState,
                    maxLen,
                    &actualLen,
                    &chars
                )

                if status == noErr && actualLen == 1 {
                    if let scalar = UnicodeScalar(chars[0]) {
                        let val = scalar.value
                        // Пропускаємо невидимі керуючі символи (0...31, 127...159)
                        if val >= 32 && !(val >= 127 && val <= 159) {
                            let ch = Character(scalar)
                            let keyId = (UInt32(keyCode) << 1) | (shift ? 1 : 0)
                            table[keyId] = ch
                        }
                    }
                }
            }
        }

        return table
    }

    private func isSelectCapable(_ source: TISInputSource) -> Bool {
        guard let value = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsSelectCapable) else {
            return false
        }
        return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(value).takeUnretainedValue())
    }

    private func sourcePropertyString(_ source: TISInputSource, key: CFString?) -> String? {
        guard let key, let value = TISGetInputSourceProperty(source, key) else {
            return nil
        }
        return Unmanaged<CFString>.fromOpaque(value).takeUnretainedValue() as String
    }

    private func sourcePropertyStringArray(_ source: TISInputSource, key: CFString?) -> [String]? {
        guard let key, let value = TISGetInputSourceProperty(source, key) else {
            return nil
        }
        return Unmanaged<CFArray>.fromOpaque(value).takeUnretainedValue() as? [String]
    }
}
