import Foundation
import Testing

@testable import PuntoCore

@Suite(.serialized) struct PuntoCoreTests {
    @Test func testDefaultInterfaceLanguageDoesNotChangeKeyboardTargets() {
        let settings = PuntoSettings(interfaceLanguage: .ukrainian)

        #expect(settings.interfaceLanguage == .ukrainian)
        #expect(settings.switchingMode == .sequential)
        #expect(settings.fixedTargetLanguage == .russian)
        #expect(settings.transliterationTargetLanguage == .russian)
    }

    @Test func testLayoutTransformsEnglishRussianAndUkrainianKeyboards() {
        #expect(
            LayoutTransformer.transform("ghbdtn vbh!", from: .english, to: .russian)
                == "привет мир!"
        )
        #expect(
            LayoutTransformer.transform("s]'", from: .english, to: .ukrainian)
                == "іїє"
        )
        #expect(
            LayoutTransformer.transform("її є ґ", from: .ukrainian, to: .english)
                == "]] ' `"
        )
        #expect(
            LayoutTransformer.transform("ъыэ", from: .russian, to: .english) == "]s'"
        )
        let expectedYo = DynamicLayoutMapper.shared.translateCharacter("ё", from: .russian, to: .english)
            .map(String.init) ?? "`"
        #expect(["`", "\\"].contains(expectedYo))
        #expect(
            LayoutTransformer.transform("ёъыэ", from: .russian, to: .english)
                == "\(expectedYo)]s'"
        )
        #expect(
            LayoutTransformer.transform(expectedYo, from: .english, to: .russian) == "ё"
        )
    }

    @Test func testLayoutRoundTripsBetweenSupportedLanguages() {
        let englishSample = "Qwerty, asdf; zxcv. []'"
        let russian = LayoutTransformer.transform(englishSample, from: .english, to: .russian)
        #expect(
            LayoutTransformer.transform(russian, from: .russian, to: .english) == englishSample)

        let ukrainian = LayoutTransformer.transform(englishSample, from: .english, to: .ukrainian)
        #expect(
            LayoutTransformer.transform(ukrainian, from: .ukrainian, to: .english) == englishSample)

        let russianSource = "Привет, ёж!"
        let ukrainianFromRussian = LayoutTransformer.transform(
            russianSource, from: .russian, to: .ukrainian)
        #expect(
            LayoutTransformer.transform(ukrainianFromRussian, from: .ukrainian, to: .russian)
                == russianSource)
    }

    @Test func testLayoutPreservesLetterCase() {
        #expect(
            LayoutTransformer.transform("GhBdTn", from: .english, to: .russian)
                == "ПрИвЕт"
        )
        #expect(
            LayoutTransformer.transform("ІЇЄ Ґ", from: .ukrainian, to: .english)
                == "S}\" ~"
        )
    }

    @Test func testSequentialModeCyclesThroughEnglishRussianAndUkrainian() {
        let engine = PuntoEngine()
        let settings = PuntoSettings(switchingMode: .sequential)
        let russian = engine.convertLayout("csh", settings: settings)
        #expect(russian.replacementText == "сыр")
        #expect(russian.sourceLanguage == .english)
        #expect(russian.targetLanguage == .russian)
        #expect(engine.nextLayoutLanguageHint(settings: settings) == .ukrainian)

        let ukrainian = engine.convertLayout(russian.replacementText, settings: settings)
        #expect(ukrainian.replacementText == "сір")
        #expect(ukrainian.sourceLanguage == .russian)
        #expect(ukrainian.targetLanguage == .ukrainian)
        #expect(engine.nextLayoutLanguageHint(settings: settings) == .english)

        let english = engine.convertLayout(ukrainian.replacementText, settings: settings)
        #expect(english.replacementText == "csh")
        #expect(english.sourceLanguage == .ukrainian)
        #expect(english.targetLanguage == .english)
        #expect(engine.nextLayoutLanguageHint(settings: settings) == .russian)
    }

    @Test func testSequentialModeSkipsIdenticalTextStep() {
        let engine = PuntoEngine()
        let settings = PuntoSettings(switchingMode: .sequential)
        let first = engine.convertLayout("ghbdtn", settings: settings)
        #expect(first.replacementText == "привет")
        #expect(first.targetLanguage == .russian)
        let second = engine.convertLayout(first.replacementText, settings: settings)
        #expect(second.sourceLanguage == .russian)
        #expect(second.targetLanguage == .english)
        #expect(second.replacementText == "ghbdtn")
        let third = engine.convertLayout(second.replacementText, settings: settings)
        #expect(third.targetLanguage == .russian)
        #expect(third.replacementText == "привет")
    }

    @Test func testPreparedCycleCommitsFirstSecondAndThirdVerifiedWrites() throws {
        let engine = PuntoEngine()
        let settings = PuntoSettings(switchingMode: .sequential)
        var text = "csh"
        for (expectedText, expectedLanguage) in [("сыр", PuntoLanguage.russian), ("сір", .ukrainian), ("csh", .english)] {
            let prepared = try #require(engine.prepareLayoutConversion(text, settings: settings, targetIdentity: "field-A"))
            #expect(prepared.result.replacementText == expectedText)
            #expect(prepared.result.targetLanguage == expectedLanguage)
            #expect(engine.commitPendingConversion(prepared.token))
            #expect(!engine.commitPendingConversion(prepared.token))
            text = prepared.result.replacementText
        }
    }

    @Test func testIdenticalTextInDifferentTargetDoesNotInheritCycleLanguage() throws {
        let engine = PuntoEngine()
        let settings = PuntoSettings(switchingMode: .sequential)
        let first = try #require(engine.prepareLayoutConversion("ghbdtn", settings: settings, targetIdentity: "field-A"))
        #expect(engine.commitPendingConversion(first.token))
        let other = try #require(engine.prepareLayoutConversion("привет", settings: settings, currentLanguage: .ukrainian, targetIdentity: "field-B"))
        #expect(other.result.sourceLanguage == .ukrainian)
        #expect(other.result.replacementText == "ghbdtn")
    }

    @Test func testResetAndSupersedingPreparationRejectStaleCompletions() throws {
        let engine = PuntoEngine()
        let settings = PuntoSettings(switchingMode: .sequential)
        let old = try #require(engine.prepareLayoutConversion("csh", settings: settings, targetIdentity: "field-A"))
        engine.resetContext()
        #expect(!engine.commitPendingConversion(old.token))
        let next = try #require(engine.prepareLayoutConversion("ghbdtn", settings: settings, targetIdentity: "field-B"))
        #expect(!engine.discardPendingConversion(old.token))
        #expect(!engine.recordUnknownConversion(old.token))
        #expect(engine.commitPendingConversion(next.token))

        let pending = try #require(engine.prepareLayoutConversion("привет", settings: settings, targetIdentity: "field-B"))
        let newer = try #require(engine.prepareLayoutConversion("csh", settings: settings, targetIdentity: "field-C"))
        #expect(!engine.commitPendingConversion(pending.token))
        #expect(!engine.discardPendingConversion(pending.token))
        #expect(engine.commitPendingConversion(newer.token))
    }

    @Test func testUnknownReceiptBlocksStaleReplayAndReconcilesFreshResult() throws {
        let engine = PuntoEngine()
        let settings = PuntoSettings(switchingMode: .sequential)
        let first = try #require(engine.prepareLayoutConversion("ghbdtn", settings: settings, targetIdentity: "field-A"))
        #expect(engine.recordUnknownConversion(first.token))
        #expect(!engine.commitPendingConversion(first.token))
        #expect(engine.nextLayoutLanguageHint(settings: settings) == .russian)
        for _ in 0..<3 {
            #expect(engine.prepareLayoutConversion("ghbdtn", settings: settings, targetIdentity: "field-A") == nil)
        }
        let fresh = try #require(engine.prepareLayoutConversion("привет", settings: settings, currentLanguage: .ukrainian, targetIdentity: "field-A"))
        #expect(fresh.result.sourceLanguage == .russian)
        #expect(fresh.result.replacementText == "ghbdtn")
        #expect(engine.commitPendingConversion(fresh.token))
    }

    @Test func testUnknownReceiptClearsOnDifferentTargetExternalTextAndReset() throws {
        let settings = PuntoSettings(switchingMode: .sequential)
        for resolution in ["other-target", "external-text", "reset"] {
            let engine = PuntoEngine()
            let first = try #require(engine.prepareLayoutConversion("ghbdtn", settings: settings, targetIdentity: "field-A"))
            #expect(engine.recordUnknownConversion(first.token))
            if resolution == "reset" { engine.resetContext() }
            let text = resolution == "external-text" ? "other" : "ghbdtn"
            let target = resolution == "other-target" ? "field-B" : "field-A"
            #expect(engine.prepareLayoutConversion(text, settings: settings, targetIdentity: target) != nil)
        }
    }

    @Test func testFailedWriteClearsPreviouslyCommittedContext() throws {
        let engine = PuntoEngine()
        let settings = PuntoSettings(switchingMode: .sequential)
        let first = try #require(engine.prepareLayoutConversion("ghbdtn", settings: settings, targetIdentity: "field-A"))
        #expect(engine.commitPendingConversion(first.token))
        let second = try #require(engine.prepareLayoutConversion("привет", settings: settings, targetIdentity: "field-A"))
        #expect(engine.discardPendingConversion(second.token))
        let retry = try #require(engine.prepareLayoutConversion("привет", settings: settings, currentLanguage: .ukrainian, targetIdentity: "field-A"))
        #expect(retry.result.sourceLanguage == .ukrainian)
    }

    @Test func testOtherTransformationInvalidatesPendingToken() throws {
        let engine = PuntoEngine()
        let settings = PuntoSettings(switchingMode: .sequential)
        let first = try #require(engine.prepareLayoutConversion("csh", settings: settings, targetIdentity: "field-A"))
        _ = engine.convertCase("test", mode: .title)
        #expect(!engine.commitPendingConversion(first.token))
        let second = try #require(engine.prepareLayoutConversion("csh", settings: settings, targetIdentity: "field-A"))
        _ = engine.transliterate("test", targetLanguage: .russian)
        #expect(!engine.commitPendingConversion(second.token))
    }

    @Test func testFixedTargetModeUsesConfiguredTargetForEnglishAndEnglishForCyrillic() {
        let engine = PuntoEngine()
        let settings = PuntoSettings(switchingMode: .fixedTarget, fixedTargetLanguage: .ukrainian)

        let ukrainian = engine.convertLayout("s]'", settings: settings)
        #expect(ukrainian.replacementText == "іїє")
        #expect(ukrainian.sourceLanguage == .english)
        #expect(ukrainian.targetLanguage == .ukrainian)
        #expect(engine.nextLayoutLanguageHint(settings: settings) == .ukrainian)

        let english = engine.convertLayout("іїє", settings: settings)
        #expect(english.replacementText == "s]'")
        #expect(english.sourceLanguage == .ukrainian)
        #expect(english.targetLanguage == .english)
    }

    @Test func testCaseTransformations() {
        #expect(CaseTransformer.transform("ПРИВЕТ, HELLO!", mode: .lower) == "привет, hello!")
        #expect(
            CaseTransformer.transform("пРИВЕТ. hELLO! як СПРАВИ?", mode: .sentence)
                == "Привет. Hello! Як справи?")
        #expect(
            CaseTransformer.transform("ivan's test іванів ТЕСТ", mode: .title)
                == "Ivan's Test Іванів Тест")
        #expect(
            CaseTransformer.transform("CAPS ЁЖ ЇЖАК", mode: .normalizeCapsLock) == "caps ёж їжак")
        #expect(
            CaseTransformer.transform("пРИВЕТ, hELLO!", mode: .normalizeCapsLock) == "Привет, Hello!")
    }

    @Test func testTransliterationFromRussianUkrainianAndLatin() {
        let russianToLatin = Transliterator.transliterate("Привет, ёж!", targetLanguage: .russian)
        #expect(russianToLatin.replacementText == "Privet, yozh!")
        #expect(russianToLatin.sourceLanguage == .russian)
        #expect(russianToLatin.targetLanguage == .english)

        let ukrainianToLatin = Transliterator.transliterate(
            "Привіт, їжак і ґава!", targetLanguage: .ukrainian)
        #expect(ukrainianToLatin.replacementText == "Pryvit, yizhak i gava!")
        #expect(ukrainianToLatin.sourceLanguage == .ukrainian)
        #expect(ukrainianToLatin.targetLanguage == .english)

        let latinToRussian = Transliterator.transliterate("Privet, mir!", targetLanguage: .russian)
        #expect(latinToRussian.replacementText == "Привет, мир!")
        #expect(latinToRussian.sourceLanguage == .english)
        #expect(latinToRussian.targetLanguage == .russian)

        let latinToUkrainian = Transliterator.transliterate(
            "Hlib i gava", targetLanguage: .ukrainian)
        #expect(latinToUkrainian.replacementText == "Гліб і ґава")
        #expect(latinToUkrainian.sourceLanguage == .english)
        #expect(latinToUkrainian.targetLanguage == .ukrainian)
    }

    @Test func testTransliterationMixedTextUsesLanguageSpecificCyrillicLetters() {
        let mixedUkrainian = Transliterator.transliterate("abc їж", targetLanguage: .russian)
        #expect(mixedUkrainian.replacementText == "abc yizh")
        #expect(mixedUkrainian.sourceLanguage == .ukrainian)
        #expect(mixedUkrainian.targetLanguage == .english)

        let mixedRussian = Transliterator.transliterate("abc ёж", targetLanguage: .ukrainian)
        #expect(mixedRussian.replacementText == "abc yozh")
        #expect(mixedRussian.sourceLanguage == .russian)
        #expect(mixedRussian.targetLanguage == .english)
    }

    @Test func testLayoutMapsSingleDotAndPreservesEllipsisWhitespaceAndUnmappedCharacters() {
        #expect(
            LayoutTransformer.transform("ghbdtn.", from: .english, to: .russian)
                == "приветю"
        )
        #expect(
            LayoutTransformer.transform("ghbdtn...", from: .english, to: .russian)
                == "привет..."
        )
        #expect(
            LayoutTransformer.transform("hi  123\t🙂\n[]", from: .english, to: .ukrainian)
                == "рш  123\t🙂\nхї"
        )
        #expect(
            Transliterator.transliterate("Privet,\t mir 123 🙂", targetLanguage: .russian)
                .replacementText
                == "Привет,\t мир 123 🙂"
        )
        #expect(
            CaseTransformer.transform("  hello,\tМИР!  ", mode: .sentence)
                == "  Hello,\tмир!  "
        )
    }

    @Test func testTransformationResultDidChangeIncludesLanguageChange() {
        let resultSameTextSameLang = TransformationResult(
            command: .layout,
            originalText: "привет",
            replacementText: "привет",
            sourceLanguage: .russian,
            targetLanguage: .russian
        )
        #expect(!resultSameTextSameLang.didChange)

        let resultSameTextDiffLang = TransformationResult(
            command: .layout,
            originalText: "привет",
            replacementText: "привет",
            sourceLanguage: .russian,
            targetLanguage: .ukrainian
        )
        #expect(resultSameTextDiffLang.didChange)
    }

    @Test func testSequentialModeFiltersCyclesByEnabledLanguages() {
        let engine = PuntoEngine()
        let settings = PuntoSettings(switchingMode: .sequential)
        let enabled = [PuntoLanguage.english, PuntoLanguage.ukrainian]

        // Англійська -> українська напряму, без російської.
        let step1 = engine.convertLayout("ghbdtn", settings: settings, enabledLanguages: enabled)
        #expect(step1.replacementText == "привет")
        #expect(step1.sourceLanguage == .english)
        #expect(step1.targetLanguage == .ukrainian)

        #expect(engine.nextLayoutLanguageHint(settings: settings, enabledLanguages: enabled) == .english)

        // Українська -> англійська.
        let step2 = engine.convertLayout("привет", settings: settings, enabledLanguages: enabled)
        #expect(step2.replacementText == "ghbdtn")
        #expect(step2.sourceLanguage == .ukrainian)
        #expect(step2.targetLanguage == .english)

        #expect(engine.nextLayoutLanguageHint(settings: settings, enabledLanguages: enabled) == .ukrainian)
    }

    @Test func testHotKeyNamesAndFunctionKeyDetection() {
        #expect(HotKey.combination(keyCode: 32, modifiers: [.command]).displayTitle == "Command+U")
        #expect(HotKey.combination(keyCode: 34, modifiers: [.command]).displayTitle == "Command+I")
        #expect(HotKey.combination(keyCode: 38, modifiers: [.command]).displayTitle == "Command+J")
        #expect(HotKey.combination(keyCode: 18, modifiers: [.option]).displayTitle == "Option+1")
        #expect(HotKey.combination(keyCode: 29, modifiers: [.option]).displayTitle == "Option+0")
        #expect(HotKey.combination(keyCode: 122, modifiers: []).displayTitle == "F1")
        #expect(HotKey.combination(keyCode: 111, modifiers: []).displayTitle == "F12")
        #expect(HotKey.combination(keyCode: 48, modifiers: [.control]).displayTitle == "Control+Tab")
        #expect(HotKey.combination(keyCode: 36, modifiers: [.command]).displayTitle == "Command+Return")
        #expect(HotKey.combination(keyCode: 53, modifiers: []).displayTitle == "Esc")
        #expect(HotKey.isFunctionKey(122))
        #expect(HotKey.isFunctionKey(111))
        #expect(!HotKey.isFunctionKey(0))
    }

    @Test func testLegacyPuntoSettingsDecodingDefaultsSingleControlSide() throws {
        let json = """
        {
          "schemaVersion": 1,
          "isEnabled": false,
          "launchAtLogin": true,
          "switchingMode": "fixedTarget",
          "fixedTargetLanguage": "ua"
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(PuntoSettings.self, from: json)
        #expect(!decoded.isEnabled)
        #expect(decoded.launchAtLogin)
        #expect(decoded.switchingMode == .fixedTarget)
        #expect(decoded.fixedTargetLanguage == .ukrainian)
        #expect(decoded.singleControlSide == .any)
    }

    @Test func testInputSourceIDPriorityOrdering() {
        #expect(PuntoLanguage.english.inputSourceIDPriority("com.apple.keylayout.abc") == 0)
        #expect(PuntoLanguage.russian.inputSourceIDPriority("com.apple.keylayout.RussianWin") == 0)
        #expect(PuntoLanguage.ukrainian.inputSourceIDPriority("com.apple.keylayout.Ukrainian-PC") == 0)
        #expect(PuntoLanguage.ukrainian.inputSourceIDPriority("com.apple.keylayout.ABC") == nil)
    }

    @Test func testTransliteratorMixedCaseDigraphsAndLongInput() {
        #expect(Transliterator.transliterate("Shch", targetLanguage: .russian).replacementText == "Щ")
        #expect(Transliterator.transliterate("SHCH", targetLanguage: .russian).replacementText == "Щ")
        #expect(Transliterator.transliterate("shch", targetLanguage: .russian).replacementText == "щ")
        #expect(Transliterator.transliterate("Yo", targetLanguage: .russian).replacementText == "Ё")
        #expect(Transliterator.transliterate("Yi", targetLanguage: .ukrainian).replacementText == "Ї")
        #expect(Transliterator.transliterate("Ye", targetLanguage: .ukrainian).replacementText == "Є")
        let longInput = String(repeating: "Shchastya, Privet, Yo, Yi, Ye! ", count: 65)
        let expected = String(repeating: "Щастя, Прівет, Йо, Ї, Є! ", count: 65)
        #expect(Transliterator.transliterate(longInput, targetLanguage: .ukrainian).replacementText == expected)
    }

    @Test func testSingleReplacementMatches() {
        #expect(ReplacementTextContract.singleReplacementMatches(
            before: "say ghbdtn now", after: "say привет now", original: "ghbdtn", replacement: "привет"))
        #expect(ReplacementTextContract.singleReplacementMatches(
            before: "ghbdtn now", after: "привет now", original: "ghbdtn", replacement: "привет"))
        #expect(ReplacementTextContract.singleReplacementMatches(
            before: "say ghbdtn", after: "say привет", original: "ghbdtn", replacement: "привет"))
        #expect(ReplacementTextContract.singleReplacementMatches(
            before: "foo ghbdtn ", after: "foo привет ", original: "ghbdtn ", replacement: "привет "))
        #expect(ReplacementTextContract.singleReplacementMatches(
            before: "aaab", after: "aaac", original: "ab", replacement: "ac"))
        #expect(ReplacementTextContract.singleReplacementMatches(
            before: "😀 ghbdtn мир", after: "😀 привет мир", original: "ghbdtn", replacement: "привет"))
        #expect(!ReplacementTextContract.singleReplacementMatches(
            before: "say ghbdtn now", after: "say ghbdtn now", original: "ghbdtn", replacement: "привет"))
        #expect(!ReplacementTextContract.singleReplacementMatches(
            before: "say ghbdtn now", after: "say привет BROKEN", original: "ghbdtn", replacement: "привет"))
        #expect(!ReplacementTextContract.singleReplacementMatches(
            before: "hello world", after: "unrelated text", original: "hello", replacement: "привет"))
        #expect(!ReplacementTextContract.singleReplacementMatches(
            before: nil, after: "привет", original: "ghbdtn", replacement: "привет"))
        #expect(!ReplacementTextContract.singleReplacementMatches(
            before: "ghbdtn", after: nil, original: "ghbdtn", replacement: "привет"))
        #expect(!ReplacementTextContract.singleReplacementMatches(
            before: "ghbdtn", after: "ghbdtn", original: "ghbdtn", replacement: "ghbdtn"))
    }
}
