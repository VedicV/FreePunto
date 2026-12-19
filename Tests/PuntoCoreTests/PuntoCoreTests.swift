import XCTest

@testable import PuntoCore

final class PuntoCoreTests: XCTestCase {
    func testDefaultInterfaceLanguageDoesNotChangeKeyboardTargets() {
        let settings = PuntoSettings(interfaceLanguage: .ukrainian)

        XCTAssertEqual(settings.interfaceLanguage, .ukrainian)
        XCTAssertEqual(settings.switchingMode, .sequential)
        XCTAssertEqual(settings.fixedTargetLanguage, .russian)
        XCTAssertEqual(settings.transliterationTargetLanguage, .russian)
    }

    func testLayoutTransformsEnglishRussianAndUkrainianKeyboards() {
        XCTAssertEqual(
            LayoutTransformer.transform("ghbdtn vbh!", from: .english, to: .russian),
            "привет мир!"
        )
        XCTAssertEqual(
            LayoutTransformer.transform("s]'", from: .english, to: .ukrainian),
            "іїє"
        )
        XCTAssertEqual(
            LayoutTransformer.transform("її є ґ", from: .ukrainian, to: .english),
            "]] ' `"
        )
        XCTAssertEqual(
            LayoutTransformer.transform("ёъыэ", from: .russian, to: .english),
            "`]s'"
        )
    }

    func testLayoutRoundTripsBetweenSupportedLanguages() {
        let englishSample = "Qwerty, asdf; zxcv. []'"
        let russian = LayoutTransformer.transform(englishSample, from: .english, to: .russian)
        XCTAssertEqual(
            LayoutTransformer.transform(russian, from: .russian, to: .english), englishSample)

        let ukrainian = LayoutTransformer.transform(englishSample, from: .english, to: .ukrainian)
        XCTAssertEqual(
            LayoutTransformer.transform(ukrainian, from: .ukrainian, to: .english), englishSample)

        let russianSource = "Привет, ёж!"
        let ukrainianFromRussian = LayoutTransformer.transform(
            russianSource, from: .russian, to: .ukrainian)
        XCTAssertEqual(
            LayoutTransformer.transform(ukrainianFromRussian, from: .ukrainian, to: .russian),
            russianSource)
    }

    func testLayoutPreservesLetterCase() {
        XCTAssertEqual(
            LayoutTransformer.transform("GhBdTn", from: .english, to: .russian),
            "ПрИвЕт"
        )
        XCTAssertEqual(
            LayoutTransformer.transform("ІЇЄ Ґ", from: .ukrainian, to: .english),
            "S}\" ~"
        )
    }

    func testSequentialModeCyclesThroughEnglishRussianAndUkrainian() {
        let engine = PuntoEngine()
        let settings = PuntoSettings(switchingMode: .sequential)
        let russian = engine.convertLayout("csh", settings: settings)
        XCTAssertEqual(russian.replacementText, "сыр")
        XCTAssertEqual(russian.sourceLanguage, .english)
        XCTAssertEqual(russian.targetLanguage, .russian)
        XCTAssertEqual(engine.nextLayoutLanguageHint(settings: settings), .ukrainian)

        let ukrainian = engine.convertLayout(russian.replacementText, settings: settings)
        XCTAssertEqual(ukrainian.replacementText, "сір")
        XCTAssertEqual(ukrainian.sourceLanguage, .russian)
        XCTAssertEqual(ukrainian.targetLanguage, .ukrainian)
        XCTAssertEqual(engine.nextLayoutLanguageHint(settings: settings), .english)

        let english = engine.convertLayout(ukrainian.replacementText, settings: settings)
        XCTAssertEqual(english.replacementText, "csh")
        XCTAssertEqual(english.sourceLanguage, .ukrainian)
        XCTAssertEqual(english.targetLanguage, .english)
        XCTAssertEqual(engine.nextLayoutLanguageHint(settings: settings), .russian)
    }

    func testSequentialModeSkipsIdenticalTextStep() {
        let engine = PuntoEngine()
        let settings = PuntoSettings(switchingMode: .sequential)
        let first = engine.convertLayout("ghbdtn", settings: settings)
        XCTAssertEqual(first.replacementText, "привет")
        XCTAssertEqual(first.targetLanguage, .russian)
        let second = engine.convertLayout(first.replacementText, settings: settings)
        XCTAssertEqual(second.sourceLanguage, .russian)
        XCTAssertEqual(second.targetLanguage, .english)
        XCTAssertEqual(second.replacementText, "ghbdtn")
        let third = engine.convertLayout(second.replacementText, settings: settings)
        XCTAssertEqual(third.targetLanguage, .russian)
        XCTAssertEqual(third.replacementText, "привет")
    }

    func testPreparedCycleCommitsFirstSecondAndThirdVerifiedWrites() throws {
        let engine = PuntoEngine()
        let settings = PuntoSettings(switchingMode: .sequential)
        var text = "csh"
        for (expectedText, expectedLanguage) in [("сыр", PuntoLanguage.russian), ("сір", .ukrainian), ("csh", .english)] {
            let prepared = try XCTUnwrap(engine.prepareLayoutConversion(text, settings: settings, targetIdentity: "field-A"))
            XCTAssertEqual(prepared.result.replacementText, expectedText)
            XCTAssertEqual(prepared.result.targetLanguage, expectedLanguage)
            XCTAssertTrue(engine.commitPendingConversion(prepared.token))
            XCTAssertFalse(engine.commitPendingConversion(prepared.token))
            text = prepared.result.replacementText
        }
    }

    func testIdenticalTextInDifferentTargetDoesNotInheritCycleLanguage() throws {
        let engine = PuntoEngine()
        let settings = PuntoSettings(switchingMode: .sequential)
        let first = try XCTUnwrap(engine.prepareLayoutConversion("ghbdtn", settings: settings, targetIdentity: "field-A"))
        XCTAssertTrue(engine.commitPendingConversion(first.token))
        let other = try XCTUnwrap(engine.prepareLayoutConversion("привет", settings: settings, currentLanguage: .ukrainian, targetIdentity: "field-B"))
        XCTAssertEqual(other.result.sourceLanguage, .ukrainian)
        XCTAssertEqual(other.result.replacementText, "ghbdtn")
    }

    func testResetAndSupersedingPreparationRejectStaleCompletions() throws {
        let engine = PuntoEngine()
        let settings = PuntoSettings(switchingMode: .sequential)
        let old = try XCTUnwrap(engine.prepareLayoutConversion("csh", settings: settings, targetIdentity: "field-A"))
        engine.resetContext()
        XCTAssertFalse(engine.commitPendingConversion(old.token))
        let next = try XCTUnwrap(engine.prepareLayoutConversion("ghbdtn", settings: settings, targetIdentity: "field-B"))
        XCTAssertFalse(engine.discardPendingConversion(old.token))
        XCTAssertFalse(engine.recordUnknownConversion(old.token))
        XCTAssertTrue(engine.commitPendingConversion(next.token))

        let pending = try XCTUnwrap(engine.prepareLayoutConversion("привет", settings: settings, targetIdentity: "field-B"))
        let newer = try XCTUnwrap(engine.prepareLayoutConversion("csh", settings: settings, targetIdentity: "field-C"))
        XCTAssertFalse(engine.commitPendingConversion(pending.token))
        XCTAssertFalse(engine.discardPendingConversion(pending.token))
        XCTAssertTrue(engine.commitPendingConversion(newer.token))
    }

    func testUnknownReceiptBlocksStaleReplayAndReconcilesFreshResult() throws {
        let engine = PuntoEngine()
        let settings = PuntoSettings(switchingMode: .sequential)
        let first = try XCTUnwrap(engine.prepareLayoutConversion("ghbdtn", settings: settings, targetIdentity: "field-A"))
        XCTAssertTrue(engine.recordUnknownConversion(first.token))
        XCTAssertFalse(engine.commitPendingConversion(first.token))
        XCTAssertEqual(engine.nextLayoutLanguageHint(settings: settings), .russian)
        for _ in 0..<3 {
            XCTAssertNil(engine.prepareLayoutConversion("ghbdtn", settings: settings, targetIdentity: "field-A"))
        }
        let fresh = try XCTUnwrap(engine.prepareLayoutConversion("привет", settings: settings, currentLanguage: .ukrainian, targetIdentity: "field-A"))
        XCTAssertEqual(fresh.result.sourceLanguage, .russian)
        XCTAssertEqual(fresh.result.replacementText, "ghbdtn")
        XCTAssertTrue(engine.commitPendingConversion(fresh.token))
    }

    func testUnknownReceiptClearsOnDifferentTargetExternalTextAndReset() throws {
        let settings = PuntoSettings(switchingMode: .sequential)
        for resolution in ["other-target", "external-text", "reset"] {
            let engine = PuntoEngine()
            let first = try XCTUnwrap(engine.prepareLayoutConversion("ghbdtn", settings: settings, targetIdentity: "field-A"))
            XCTAssertTrue(engine.recordUnknownConversion(first.token))
            if resolution == "reset" { engine.resetContext() }
            let text = resolution == "external-text" ? "other" : "ghbdtn"
            let target = resolution == "other-target" ? "field-B" : "field-A"
            XCTAssertNotNil(engine.prepareLayoutConversion(text, settings: settings, targetIdentity: target))
        }
    }

    func testFailedWriteClearsPreviouslyCommittedContext() throws {
        let engine = PuntoEngine()
        let settings = PuntoSettings(switchingMode: .sequential)
        let first = try XCTUnwrap(engine.prepareLayoutConversion("ghbdtn", settings: settings, targetIdentity: "field-A"))
        XCTAssertTrue(engine.commitPendingConversion(first.token))
        let second = try XCTUnwrap(engine.prepareLayoutConversion("привет", settings: settings, targetIdentity: "field-A"))
        XCTAssertTrue(engine.discardPendingConversion(second.token))
        let retry = try XCTUnwrap(engine.prepareLayoutConversion("привет", settings: settings, currentLanguage: .ukrainian, targetIdentity: "field-A"))
        XCTAssertEqual(retry.result.sourceLanguage, .ukrainian)
    }

    func testOtherTransformationInvalidatesPendingToken() throws {
        let engine = PuntoEngine()
        let settings = PuntoSettings(switchingMode: .sequential)
        let first = try XCTUnwrap(engine.prepareLayoutConversion("csh", settings: settings, targetIdentity: "field-A"))
        _ = engine.convertCase("test", mode: .title)
        XCTAssertFalse(engine.commitPendingConversion(first.token))
        let second = try XCTUnwrap(engine.prepareLayoutConversion("csh", settings: settings, targetIdentity: "field-A"))
        _ = engine.transliterate("test", targetLanguage: .russian)
        XCTAssertFalse(engine.commitPendingConversion(second.token))
    }

    func testFixedTargetModeUsesConfiguredTargetForEnglishAndEnglishForCyrillic() {
        let engine = PuntoEngine()
        let settings = PuntoSettings(switchingMode: .fixedTarget, fixedTargetLanguage: .ukrainian)

        let ukrainian = engine.convertLayout("s]'", settings: settings)
        XCTAssertEqual(ukrainian.replacementText, "іїє")
        XCTAssertEqual(ukrainian.sourceLanguage, .english)
        XCTAssertEqual(ukrainian.targetLanguage, .ukrainian)
        XCTAssertEqual(engine.nextLayoutLanguageHint(settings: settings), .ukrainian)

        let english = engine.convertLayout("іїє", settings: settings)
        XCTAssertEqual(english.replacementText, "s]'")
        XCTAssertEqual(english.sourceLanguage, .ukrainian)
        XCTAssertEqual(english.targetLanguage, .english)
    }

    func testCaseTransformations() {
        XCTAssertEqual(CaseTransformer.transform("ПРИВЕТ, HELLO!", mode: .lower), "привет, hello!")
        XCTAssertEqual(
            CaseTransformer.transform("пРИВЕТ. hELLO! як СПРАВИ?", mode: .sentence),
            "Привет. Hello! Як справи?")
        XCTAssertEqual(
            CaseTransformer.transform("ivan's test іванів ТЕСТ", mode: .title),
            "Ivan's Test Іванів Тест")
        XCTAssertEqual(
            CaseTransformer.transform("CAPS ЁЖ ЇЖАК", mode: .normalizeCapsLock), "caps ёж їжак")
        XCTAssertEqual(
            CaseTransformer.transform("пРИВЕТ, hELLO!", mode: .normalizeCapsLock), "Привет, Hello!")
    }

    func testTransliterationFromRussianUkrainianAndLatin() {
        let russianToLatin = Transliterator.transliterate("Привет, ёж!", targetLanguage: .russian)
        XCTAssertEqual(russianToLatin.replacementText, "Privet, yozh!")
        XCTAssertEqual(russianToLatin.sourceLanguage, .russian)
        XCTAssertEqual(russianToLatin.targetLanguage, .english)

        let ukrainianToLatin = Transliterator.transliterate(
            "Привіт, їжак і ґава!", targetLanguage: .ukrainian)
        XCTAssertEqual(ukrainianToLatin.replacementText, "Pryvit, yizhak i gava!")
        XCTAssertEqual(ukrainianToLatin.sourceLanguage, .ukrainian)
        XCTAssertEqual(ukrainianToLatin.targetLanguage, .english)

        let latinToRussian = Transliterator.transliterate("Privet, mir!", targetLanguage: .russian)
        XCTAssertEqual(latinToRussian.replacementText, "Привет, мир!")
        XCTAssertEqual(latinToRussian.sourceLanguage, .english)
        XCTAssertEqual(latinToRussian.targetLanguage, .russian)

        let latinToUkrainian = Transliterator.transliterate(
            "Hlib i gava", targetLanguage: .ukrainian)
        XCTAssertEqual(latinToUkrainian.replacementText, "Гліб і ґава")
        XCTAssertEqual(latinToUkrainian.sourceLanguage, .english)
        XCTAssertEqual(latinToUkrainian.targetLanguage, .ukrainian)
    }

    func testTransliterationMixedTextUsesLanguageSpecificCyrillicLetters() {
        let mixedUkrainian = Transliterator.transliterate("abc їж", targetLanguage: .russian)
        XCTAssertEqual(mixedUkrainian.replacementText, "abc yizh")
        XCTAssertEqual(mixedUkrainian.sourceLanguage, .ukrainian)
        XCTAssertEqual(mixedUkrainian.targetLanguage, .english)

        let mixedRussian = Transliterator.transliterate("abc ёж", targetLanguage: .ukrainian)
        XCTAssertEqual(mixedRussian.replacementText, "abc yozh")
        XCTAssertEqual(mixedRussian.sourceLanguage, .russian)
        XCTAssertEqual(mixedRussian.targetLanguage, .english)
    }

    func testLayoutMapsSingleDotAndPreservesEllipsisWhitespaceAndUnmappedCharacters() {
        XCTAssertEqual(
            LayoutTransformer.transform("ghbdtn.", from: .english, to: .russian),
            "приветю"
        )
        XCTAssertEqual(
            LayoutTransformer.transform("ghbdtn...", from: .english, to: .russian),
            "привет..."
        )
        XCTAssertEqual(
            LayoutTransformer.transform("hi  123\t🙂\n[]", from: .english, to: .ukrainian),
            "рш  123\t🙂\nхї"
        )
        XCTAssertEqual(
            Transliterator.transliterate("Privet,\t mir 123 🙂", targetLanguage: .russian)
                .replacementText,
            "Привет,\t мир 123 🙂"
        )
        XCTAssertEqual(
            CaseTransformer.transform("  hello,\tМИР!  ", mode: .sentence),
            "  Hello,\tмир!  "
        )
    }

    func testTransformationResultDidChangeIncludesLanguageChange() {
        let resultSameTextSameLang = TransformationResult(
            command: .layout,
            originalText: "привет",
            replacementText: "привет",
            sourceLanguage: .russian,
            targetLanguage: .russian
        )
        XCTAssertFalse(resultSameTextSameLang.didChange)

        let resultSameTextDiffLang = TransformationResult(
            command: .layout,
            originalText: "привет",
            replacementText: "привет",
            sourceLanguage: .russian,
            targetLanguage: .ukrainian
        )
        XCTAssertTrue(resultSameTextDiffLang.didChange)
    }

    func testSequentialModeFiltersCyclesByEnabledLanguages() {
        let engine = PuntoEngine()
        let settings = PuntoSettings(switchingMode: .sequential)
        let enabled = [PuntoLanguage.english, PuntoLanguage.ukrainian]

        // Англійська -> українська напряму, без російської.
        let step1 = engine.convertLayout("ghbdtn", settings: settings, enabledLanguages: enabled)
        XCTAssertEqual(step1.replacementText, "привет")
        XCTAssertEqual(step1.sourceLanguage, .english)
        XCTAssertEqual(step1.targetLanguage, .ukrainian)

        XCTAssertEqual(engine.nextLayoutLanguageHint(settings: settings, enabledLanguages: enabled), .english)

        // Українська -> англійська.
        let step2 = engine.convertLayout("привет", settings: settings, enabledLanguages: enabled)
        XCTAssertEqual(step2.replacementText, "ghbdtn")
        XCTAssertEqual(step2.sourceLanguage, .ukrainian)
        XCTAssertEqual(step2.targetLanguage, .english)

        XCTAssertEqual(engine.nextLayoutLanguageHint(settings: settings, enabledLanguages: enabled), .ukrainian)
    }

    func testHotKeyNamesAndFunctionKeyDetection() {
        XCTAssertEqual(HotKey.combination(keyCode: 32, modifiers: [.command]).displayTitle, "Command+U")
        XCTAssertEqual(HotKey.combination(keyCode: 34, modifiers: [.command]).displayTitle, "Command+I")
        XCTAssertEqual(HotKey.combination(keyCode: 38, modifiers: [.command]).displayTitle, "Command+J")
        XCTAssertEqual(HotKey.combination(keyCode: 18, modifiers: [.option]).displayTitle, "Option+1")
        XCTAssertEqual(HotKey.combination(keyCode: 29, modifiers: [.option]).displayTitle, "Option+0")
        XCTAssertEqual(HotKey.combination(keyCode: 122, modifiers: []).displayTitle, "F1")
        XCTAssertEqual(HotKey.combination(keyCode: 111, modifiers: []).displayTitle, "F12")
        XCTAssertEqual(HotKey.combination(keyCode: 48, modifiers: [.control]).displayTitle, "Control+Tab")
        XCTAssertEqual(HotKey.combination(keyCode: 36, modifiers: [.command]).displayTitle, "Command+Return")
        XCTAssertEqual(HotKey.combination(keyCode: 53, modifiers: []).displayTitle, "Esc")
        XCTAssertTrue(HotKey.isFunctionKey(122))
        XCTAssertTrue(HotKey.isFunctionKey(111))
        XCTAssertFalse(HotKey.isFunctionKey(0))
    }

    func testLegacyPuntoSettingsDecodingDefaultsSingleControlSide() throws {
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
        XCTAssertFalse(decoded.isEnabled)
        XCTAssertTrue(decoded.launchAtLogin)
        XCTAssertEqual(decoded.switchingMode, .fixedTarget)
        XCTAssertEqual(decoded.fixedTargetLanguage, .ukrainian)
        XCTAssertEqual(decoded.singleControlSide, .any)
    }

    func testInputSourceIDPriorityOrdering() {
        XCTAssertEqual(PuntoLanguage.english.inputSourceIDPriority("com.apple.keylayout.abc"), 0)
        XCTAssertEqual(PuntoLanguage.russian.inputSourceIDPriority("com.apple.keylayout.RussianWin"), 0)
        XCTAssertEqual(PuntoLanguage.ukrainian.inputSourceIDPriority("com.apple.keylayout.Ukrainian-PC"), 0)
        XCTAssertNil(PuntoLanguage.ukrainian.inputSourceIDPriority("com.apple.keylayout.ABC"))
    }

    func testTransliteratorMixedCaseDigraphsAndLongInput() {
        XCTAssertEqual(Transliterator.transliterate("Shch", targetLanguage: .russian).replacementText, "Щ")
        XCTAssertEqual(Transliterator.transliterate("SHCH", targetLanguage: .russian).replacementText, "Щ")
        XCTAssertEqual(Transliterator.transliterate("shch", targetLanguage: .russian).replacementText, "щ")
        XCTAssertEqual(Transliterator.transliterate("Yo", targetLanguage: .russian).replacementText, "Ё")
        XCTAssertEqual(Transliterator.transliterate("Yi", targetLanguage: .ukrainian).replacementText, "Ї")
        XCTAssertEqual(Transliterator.transliterate("Ye", targetLanguage: .ukrainian).replacementText, "Є")
        let longInput = String(repeating: "Shchastya, Privet, Yo, Yi, Ye! ", count: 65)
        let expected = String(repeating: "Щастя, Прівет, Йо, Ї, Є! ", count: 65)
        XCTAssertEqual(Transliterator.transliterate(longInput, targetLanguage: .ukrainian).replacementText, expected)
    }
}
