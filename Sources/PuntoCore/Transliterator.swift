import Foundation

// * -- Фонетична транслітерація --
public enum Transliterator {
    private static let russianToLatin: [String: String] = [
        "а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "е": "e", "ё": "yo",
        "ж": "zh", "з": "z", "и": "i", "й": "y", "к": "k", "л": "l", "м": "m",
        "н": "n", "о": "o", "п": "p", "р": "r", "с": "s", "т": "t", "у": "u",
        "ф": "f", "х": "kh", "ц": "ts", "ч": "ch", "ш": "sh", "щ": "sch",
        "ъ": "", "ы": "y", "ь": "", "э": "e", "ю": "yu", "я": "ya",
    ]

    private static let ukrainianToLatin: [String: String] = [
        "а": "a", "б": "b", "в": "v", "г": "h", "ґ": "g", "д": "d", "е": "e",
        "є": "ye", "ж": "zh", "з": "z", "и": "y", "і": "i", "ї": "yi", "й": "y",
        "к": "k", "л": "l", "м": "m", "н": "n", "о": "o", "п": "p", "р": "r",
        "с": "s", "т": "t", "у": "u", "ф": "f", "х": "kh", "ц": "ts",
        "ч": "ch", "ш": "sh", "щ": "sch", "ь": "", "ю": "yu", "я": "ya",
    ]

    private static let latinToRussian: [(String, String)] = [
        ("shch", "щ"), ("sch", "щ"), ("yo", "ё"), ("yu", "ю"), ("ya", "я"),
        ("ye", "е"), ("zh", "ж"), ("kh", "х"), ("ts", "ц"), ("ch", "ч"),
        ("sh", "ш"), ("a", "а"), ("b", "б"), ("v", "в"), ("g", "г"),
        ("d", "д"), ("e", "е"), ("z", "з"), ("i", "и"), ("j", "й"),
        ("y", "й"), ("k", "к"), ("l", "л"), ("m", "м"), ("n", "н"),
        ("o", "о"), ("p", "п"), ("r", "р"), ("s", "с"), ("t", "т"),
        ("u", "у"), ("f", "ф"), ("h", "х"), ("c", "к"),
    ]

    private static let latinToUkrainian: [(String, String)] = [
        ("shch", "щ"), ("sch", "щ"), ("yi", "ї"), ("ye", "є"), ("yu", "ю"),
        ("ya", "я"), ("zh", "ж"), ("kh", "х"), ("ts", "ц"), ("ch", "ч"),
        ("sh", "ш"), ("a", "а"), ("b", "б"), ("v", "в"), ("h", "г"),
        ("g", "ґ"), ("d", "д"), ("e", "е"), ("z", "з"), ("i", "і"),
        ("j", "й"), ("y", "й"), ("k", "к"), ("l", "л"), ("m", "м"),
        ("n", "н"), ("o", "о"), ("p", "п"), ("r", "р"), ("s", "с"),
        ("t", "т"), ("u", "у"), ("f", "ф"), ("c", "к"),
    ]

    // * -- Вибір напряму транслітерації --
    public static func transliterate(_ text: String, targetLanguage: PuntoLanguage)
        -> TransformationResult
    {
        if LanguageDetector.containsCyrillic(text) {
            let source = detectCyrillicSourceLanguage(text, fallback: targetLanguage)
            let replacement = cyrillicToLatin(text, sourceLanguage: source)
            guard !replacement.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return TransformationResult(command: .transliteration, originalText: text,
                                            replacementText: text, sourceLanguage: source, targetLanguage: nil)
            }
            return TransformationResult(
                command: .transliteration,
                originalText: text,
                replacementText: replacement,
                sourceLanguage: source,
                targetLanguage: .english
            )
        }

        let target = targetLanguage == .ukrainian ? PuntoLanguage.ukrainian : .russian
        let replacement = latinToCyrillic(text, targetLanguage: target)
        return TransformationResult(
            command: .transliteration,
            originalText: text,
            replacementText: replacement,
            sourceLanguage: .english,
            targetLanguage: target
        )
    }

    // Кирилицю можна обробляти посимвольно: кожна літера має самостійну латинську заміну.
    private static func cyrillicToLatin(_ text: String, sourceLanguage: PuntoLanguage) -> String {
        let table = sourceLanguage == .ukrainian ? ukrainianToLatin : russianToLatin
        return text.map { character in
            let original = String(character)
            let lower = original.lowercased()
            guard let mapped = table[lower] ?? russianToLatin[lower] ?? ukrainianToLatin[lower] else {
                return original
            }
            return preserveCase(from: original, replacement: mapped)
        }.joined()
    }

    private static let ukrainianSpecificScalars: Set<UnicodeScalar> = Set("іїєґІЇЄҐ".unicodeScalars)
    private static let russianSpecificScalars: Set<UnicodeScalar> = Set("ёъыэЁЪЫЭ".unicodeScalars)

    // Латиницю читаємо найдовшим збігом за O(N) без алокації хвоста на кожній ітерації.
    private static func latinToCyrillic(_ text: String, targetLanguage: PuntoLanguage) -> String {
        let table = targetLanguage == .ukrainian ? latinToUkrainian : latinToRussian
        var result = ""
        result.reserveCapacity(text.count)
        var index = text.startIndex

        while index < text.endIndex {
            var matchedReplacement: String?
            var matchedEnd: String.Index?

            for pair in table {
                if let endIndex = matchASCIIPrefix(text, at: index, prefix: pair.0) {
                    matchedReplacement = pair.1
                    matchedEnd = endIndex
                    break
                }
            }

            guard let matchedReplacement, let matchedEnd else {
                result.append(text[index])
                index = text.index(after: index)
                continue
            }

            let originalChunk = String(text[index..<matchedEnd])
            result += preserveCase(from: originalChunk, replacement: matchedReplacement)
            index = matchedEnd
        }

        return result
    }

    // Порівняння ASCII-префікса без урахування регістру без створення проміжних рядків.
    private static func matchASCIIPrefix(
        _ text: String,
        at start: String.Index,
        prefix: String
    ) -> String.Index? {
        var textIndex = start
        var prefixIndex = prefix.startIndex
        let textUTF8 = text.utf8
        let prefixUTF8 = prefix.utf8

        while prefixIndex < prefixUTF8.endIndex {
            guard textIndex < textUTF8.endIndex else { return nil }
            let lhs = textUTF8[textIndex]
            if lhs >= 128 {
                guard text[textIndex].lowercased() == String(prefix[prefixIndex]) else { return nil }
                textIndex = text.index(after: textIndex)
                prefixIndex = prefix.index(after: prefixIndex)
                continue
            }
            let loweredLHS = (lhs >= 65 && lhs <= 90) ? (lhs + 32) : lhs
            if loweredLHS != prefixUTF8[prefixIndex] {
                return nil
            }
            textIndex = textUTF8.index(after: textIndex)
            prefixIndex = prefixUTF8.index(after: prefixIndex)
        }

        return String.Index(textIndex, within: text)
    }

    // Для змішаного тексту надаємо пріоритет літерам, характерним для конкретної мови.
    private static func detectCyrillicSourceLanguage(_ text: String, fallback: PuntoLanguage)
        -> PuntoLanguage
    {
        if text.unicodeScalars.contains(where: { ukrainianSpecificScalars.contains($0) }) {
            return .ukrainian
        }

        if text.unicodeScalars.contains(where: { russianSpecificScalars.contains($0) }) {
            return .russian
        }

        let normalizedFallback: PuntoLanguage = fallback == .ukrainian ? .ukrainian : .russian
        let detected = LanguageDetector.detect(text, fallback: normalizedFallback)
        return detected == .english ? normalizedFallback : detected
    }

    // Регістр переноситься з початкового фрагмента на заміну, включно з багатолітерними сполученнями.
    private static func preserveCase(from original: String, replacement: String) -> String {
        guard original != original.lowercased() else {
            return replacement
        }

        if original == original.uppercased() {
            return replacement.uppercased()
        }

        let first = replacement.prefix(1).uppercased()
        let rest = replacement.dropFirst().lowercased()
        return first + rest
    }
}
