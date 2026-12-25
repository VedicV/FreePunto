import Foundation
import PuntoCore

func runOptimizationChecks() {
    print("\n--- HotKey names, settings migration, layout priority, transliterator & app classifier ---")

    // 1. HotKey.keyName(for:) covers U, I, J, digits, punctuation, F1-F12, Tab, Return, Esc
    assertEqual(HotKey.combination(keyCode: 32, modifiers: [.command]).displayTitle, "Command+U", "Key U name")
    assertEqual(HotKey.combination(keyCode: 34, modifiers: [.command]).displayTitle, "Command+I", "Key I name")
    assertEqual(HotKey.combination(keyCode: 38, modifiers: [.command]).displayTitle, "Command+J", "Key J name")
    let digitPairs: [(Int, String)] = [
        (18, "1"), (19, "2"), (20, "3"), (21, "4"), (23, "5"),
        (22, "6"), (26, "7"), (28, "8"), (25, "9"), (29, "0"),
    ]
    for (code, expected) in digitPairs {
        assertEqual(HotKey.combination(keyCode: code, modifiers: [.option]).displayTitle, "Option+\(expected)", "Digit \(expected)")
    }
    let functionPairs: [(Int, String)] = [
        (122, "F1"), (120, "F2"), (99, "F3"), (118, "F4"), (96, "F5"), (97, "F6"),
        (98, "F7"), (100, "F8"), (101, "F9"), (109, "F10"), (103, "F11"), (111, "F12"),
    ]
    for (code, expected) in functionPairs {
        assertEqual(HotKey.combination(keyCode: code, modifiers: []).displayTitle, expected, "Function key \(expected)")
        assertEqual(HotKey.isFunctionKey(code), true, "\(expected) recognized as function key")
    }
    assertEqual(HotKey.combination(keyCode: 48, modifiers: [.control]).displayTitle, "Control+Tab", "Tab name")
    assertEqual(HotKey.combination(keyCode: 36, modifiers: [.command]).displayTitle, "Command+Return", "Return name")
    assertEqual(HotKey.combination(keyCode: 53, modifiers: []).displayTitle, "Esc", "Esc name")
    assertEqual(HotKey.isFunctionKey(0), false, "Letter A is not a function key")
    assertEqual(HotKey.isFunctionKey(49), false, "Space is not a function key")

    // 2. Backward-compatible PuntoSettings decoding from legacy JSON missing singleControlSide
    let legacyJSON = """
    {
      "schemaVersion": 1,
      "isEnabled": false,
      "launchAtLogin": true,
      "mainHotKey": { "kind": "singleControl", "modifiers": 0 },
      "caseHotKey": { "kind": "keyCombination", "keyCode": 8, "modifiers": 3 },
      "transliterationHotKey": { "kind": "keyCombination", "keyCode": 17, "modifiers": 3 },
      "pauseHotKey": { "kind": "keyCombination", "keyCode": 35, "modifiers": 3 },
      "switchingMode": "fixedTarget",
      "fixedTargetLanguage": "ua",
      "transliterationTargetLanguage": "ua",
      "caseMode": "title",
      "interfaceLanguage": "english"
    }
    """.data(using: .utf8)!
    let decoded = try! JSONDecoder().decode(PuntoSettings.self, from: legacyJSON)
    assertEqual(decoded.isEnabled, false, "Legacy isEnabled preserved")
    assertEqual(decoded.launchAtLogin, true, "Legacy launchAtLogin preserved")
    assertEqual(decoded.switchingMode, .fixedTarget, "Legacy switchingMode preserved")
    assertEqual(decoded.fixedTargetLanguage, .ukrainian, "Legacy fixedTargetLanguage preserved")
    assertEqual(decoded.caseMode, .title, "Legacy caseMode preserved")
    assertEqual(decoded.interfaceLanguage, .english, "Legacy interfaceLanguage preserved")
    assertEqual(decoded.singleControlSide, .any, "Missing singleControlSide defaults to .any")

    // 3. PuntoLanguage input source priority ordering and case-insensitivity
    assertEqual(PuntoLanguage.english.inputSourceIDPriority("com.apple.keylayout.abc"), 0, "EN ABC lowercase priority 0")
    assertEqual(PuntoLanguage.english.inputSourceIDPriority("com.apple.keylayout.US"), 1, "EN US priority 1")
    assertEqual(PuntoLanguage.russian.inputSourceIDPriority("com.apple.keylayout.RussianWin"), 0, "RU Win priority 0")
    assertEqual(PuntoLanguage.russian.inputSourceIDPriority("com.apple.keylayout.russian"), 2, "RU standard priority 2")
    assertEqual(PuntoLanguage.ukrainian.inputSourceIDPriority("com.apple.keylayout.Ukrainian-PC"), 0, "UA PC priority 0")
    assertEqual(PuntoLanguage.ukrainian.inputSourceIDPriority("com.apple.keylayout.Ukrainian"), 1, "UA standard priority 1")
    assertEqual(PuntoLanguage.ukrainian.inputSourceIDPriority("com.apple.keylayout.ABC"), nil, "ABC does not match UA")

    // 4. Transliterator mixed-case digraphs and large input
    assertEqual(Transliterator.transliterate("Shch", targetLanguage: .russian).replacementText, "Щ", "Shch -> Щ")
    assertEqual(Transliterator.transliterate("SHCH", targetLanguage: .russian).replacementText, "Щ", "SHCH -> Щ")
    assertEqual(Transliterator.transliterate("shch", targetLanguage: .russian).replacementText, "щ", "shch -> щ")
    assertEqual(Transliterator.transliterate("Yo", targetLanguage: .russian).replacementText, "Ё", "Yo -> Ё")
    assertEqual(Transliterator.transliterate("Yi", targetLanguage: .ukrainian).replacementText, "Ї", "Yi -> Ї")
    assertEqual(Transliterator.transliterate("Ye", targetLanguage: .ukrainian).replacementText, "Є", "Ye -> Є")
    let unit = "Shchastya, Privet, Yo, Yi, Ye! "
    let expectedUnit = "Щастя, Прівет, Йо, Ї, Є! "
    let longInput = String(repeating: unit, count: 65) // ~2015 chars
    let expectedLong = String(repeating: expectedUnit, count: 65)
    assertEqual(Transliterator.transliterate(longInput, targetLanguage: .ukrainian).replacementText, expectedLong, "Long mixed-case transliteration")

    // 5. LayoutTransformer batch table lookup round-trip
    let sample = "Qwerty asdf zxcv, ghbdtn. []';"
    let ruSample = LayoutTransformer.transform(sample, from: .english, to: .russian)
    let backSample = LayoutTransformer.transform(ruSample, from: .russian, to: .english)
    assertEqual(backSample, sample, "Batch layout transform round-trip EN->RU->EN")

    // 6. Modern browser / IDE / Electron classification
    assertEqual(AppEnvironmentClassifier.isChromium(bundleIdentifier: "company.thebrowser.Browser"), true, "Arc is Chromium")
    assertEqual(AppEnvironmentClassifier.isChromium(bundleIdentifier: "company.thebrowser.dia"), true, "Dia is Chromium")
    assertEqual(AppEnvironmentClassifier.isChromium(bundleIdentifier: "ai.perplexity.comet"), true, "Comet is Chromium")
    assertEqual(AppEnvironmentClassifier.isChromium(bundleIdentifier: "com.openai.atlas"), true, "Atlas is Chromium")
    assertEqual(AppEnvironmentClassifier.isFirefox(bundleIdentifier: "app.zen-browser.zen"), true, "Zen is Firefox family")
    assertEqual(AppEnvironmentClassifier.supportsAXSelectedTextRange(bundleIdentifier: "app.zen-browser.zen"), false, "Zen skips AXSelectedTextRange")
    assertEqual(AppEnvironmentClassifier.isVSCodeFamily(bundleIdentifier: "com.exafunction.windsurf"), true, "Windsurf is VS Code family")
    assertEqual(AppEnvironmentClassifier.isBrowser(bundleIdentifier: "com.kagi.kagimacOS"), true, "Orion is browser")

    for bundle in ["com.google.Chrome", "company.thebrowser.Browser", "com.microsoft.VSCode",
                   "com.anthropic.claudefordesktop", "com.tinyspeck.slackmacgap",
                   "com.hnc.Discord", "notion.id", "md.obsidian"] {
        assertEqual(AppEnvironmentClassifier.needsManualAccessibility(bundleIdentifier: bundle), true,
                    "needsManualAccessibility true for \(bundle)")
    }
    for bundle in ["com.apple.Safari", "com.apple.mail", "com.apple.Terminal", "org.mozilla.firefox"] {
        assertEqual(AppEnvironmentClassifier.needsManualAccessibility(bundleIdentifier: bundle), false,
                    "needsManualAccessibility false for \(bundle)")
    }

    for bundle in ["com.anthropic.claudefordesktop", "com.tinyspeck.slackmacgap",
                   "com.hnc.Discord", "notion.id", "md.obsidian"] {
        assertEqual(AppEnvironmentClassifier.isElectronApp(bundleIdentifier: bundle), true,
                    "isElectronApp true for \(bundle)")
        assertEqual(AppEnvironmentClassifier.usesUnstableWebAX(bundleIdentifier: bundle), true,
                    "usesUnstableWebAX true for \(bundle)")
    }
    for bundle in ["com.openai.codex", "com.microsoft.VSCode", "com.google.Chrome",
                   "org.mozilla.firefox", "com.apple.mail"] {
        assertEqual(AppEnvironmentClassifier.isElectronApp(bundleIdentifier: bundle), false,
                    "isElectronApp false for \(bundle)")
        assertEqual(AppEnvironmentClassifier.usesUnstableWebAX(bundleIdentifier: bundle), true,
                    "usesUnstableWebAX true for \(bundle)")
    }
    for bundle in ["com.apple.TextEdit", "com.apple.Terminal", "com.apple.Safari"] {
        assertEqual(AppEnvironmentClassifier.isElectronApp(bundleIdentifier: bundle), false,
                    "isElectronApp false for \(bundle)")
        assertEqual(AppEnvironmentClassifier.usesUnstableWebAX(bundleIdentifier: bundle), false,
                    "usesUnstableWebAX false for \(bundle)")
    }
}
