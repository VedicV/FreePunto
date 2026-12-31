import Foundation
import Testing
@testable import PuntoCore

@Suite(.serialized) struct RegressionTests {
    @Test func overlappingPrefixAndSuffixDoNotHideAReplacement() {
        #expect(ReplacementTextContract.singleReplacementMatches(
            before: "ab", after: "abb", original: "a", replacement: "ab"))
        #expect(ReplacementTextContract.singleReplacementMatches(
            before: "abb", after: "ab", original: "ab", replacement: "a"))
        #expect(!ReplacementTextContract.singleReplacementMatches(
            before: "ab", after: "abc", original: "a", replacement: "ab"))
    }

    @Test func hintSkipsIdenticalAndDisabledLayouts() {
        let engine = PuntoEngine()
        let first = engine.convertLayout("ghbdtn", settings: .default)
        #expect(engine.nextLayoutLanguageHint(settings: .default) == .english)
        #expect(engine.convertLayout(first.replacementText, settings: .default).targetLanguage == .english)

        let enabled: [PuntoLanguage] = [.russian, .ukrainian]
        _ = engine.convertLayout("csh", settings: .default, enabledLanguages: enabled)
        let ukrainian = engine.convertLayout("сыр", settings: .default, enabledLanguages: enabled)
        #expect(ukrainian.targetLanguage == .ukrainian)
        #expect(engine.nextLayoutLanguageHint(settings: .default, enabledLanguages: enabled) == .russian)
        #expect(engine.convertLayout("сір", settings: .default, enabledLanguages: enabled).targetLanguage == .russian)
    }

    @Test func duplicateKeyMappingsRemainStable() {
        let keys = DynamicLayoutMapper.preferredKeys(in: [20: "ё", 100: "ё", 21: "Ё", 101: "Ё"])
        #expect(keys["ё"] == 100)
        #expect(keys["Ё"] == 101)
        #expect(DynamicLayoutMapper.preferredKeys(in: [20: "ё"])["ё"] == 20)
    }

    @Test func transliterationHandlesMixedAlphabetsAndUnicodeCase() {
        #expect(Transliterator.transliterate("K", targetLanguage: .ukrainian).replacementText == "К")
        #expect(Transliterator.transliterate("ё і", targetLanguage: .russian).replacementText == "yo i")
        #expect(Transliterator.transliterate("е́", targetLanguage: .russian).replacementText == "е́")
    }

    @Test func bareFunctionKeysAreOnlyF1ThroughF12() {
        let actual = Set((0...127).filter(HotKey.isFunctionKey))
        #expect(actual == [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111])
    }

    @Test func returningToOriginalLayoutRestoresExactText() {
        for original in ["ghbdtn...", "csh...", "abcЖ", "abc§"] {
            let engine = PuntoEngine()
            var text = original
            for _ in 0..<3 {
                let result = engine.convertLayout(text, settings: .default)
                text = result.replacementText
                if result.targetLanguage == .english { break }
            }
            #expect(text.utf8.elementsEqual(original.utf8), "Original \(original), result \(text)")
        }
    }

    @Test func titleCasePreservesOpeningQuoteAndContractions() {
        #expect(CaseTransformer.transform("'HELLO' I'M ‘HERE’ ’WORLD’", mode: .title) == "'Hello' I'm ‘Here’ ’World’")
        #expect(CaseTransformer.transform("ПʼЯТЬ СЛІВ", mode: .title) == "Пʼять Слів")
    }

    @Test func terminalRejectsPromptFragmentsInsideOutput() {
        for line in ["error ⚡️limit exceeded", "calculation λ=42 done", "a@b.com costs $ money", "x:~$output result"] {
            #expect(AppEnvironmentClassifier.terminalEditableSuffix(in: line, selectionLocation: line.utf16.count, selectionLength: 0) == nil)
        }
        #expect(AppEnvironmentClassifier.terminalPromptLastWord(from: "➜ repo git:(main) ghbdtn") == "ghbdtn")
    }

    @Test func emptyTransliterationCannotEraseSelection() {
        for text in ["ь", "ЪЬ", "Ьь"] {
            let result = Transliterator.transliterate(text, targetLanguage: .russian)
            #expect(!result.didChange)
            #expect(result.replacementText == text)
        }
    }
}
