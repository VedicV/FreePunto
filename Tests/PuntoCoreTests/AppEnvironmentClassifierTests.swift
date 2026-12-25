import Testing

@testable import PuntoCore

@Suite struct AppEnvironmentClassifierTests {
    @Test func testRecognizesVSCodeFamilyBundleIdentifiers() {
        #expect(AppEnvironmentClassifier.isVSCodeFamily(bundleIdentifier: "com.microsoft.VSCode"))
        #expect(AppEnvironmentClassifier.isVSCodeFamily(bundleIdentifier: "com.microsoft.VSCodeInsiders"))
        #expect(AppEnvironmentClassifier.isVSCodeFamily(bundleIdentifier: "com.todesktop.230313mzl4w4u92"))
        #expect(AppEnvironmentClassifier.isVSCodeFamily(bundleIdentifier: "com.google.antigravity"))
        #expect(AppEnvironmentClassifier.isVSCodeFamily(bundleIdentifier: "com.google.antigravity-ide"))
        #expect(AppEnvironmentClassifier.isVSCodeFamily(bundleIdentifier: "com.openai.codex"))
        #expect(AppEnvironmentClassifier.appKind(bundleIdentifier: "com.openai.codex") == .codeEditor)
        #expect(!AppEnvironmentClassifier.isVSCodeFamily(bundleIdentifier: "com.apple.Terminal"))
    }

    @Test func testDetectsIntegratedTerminalContextInsideVSCodeFamily() {
        #expect(
            AppEnvironmentClassifier.isIntegratedTerminal(
                role: "AXTextArea",
                title: "Terminal",
                description: nil,
                identifier: nil,
                value: nil
            )
        )

        #expect(
            AppEnvironmentClassifier.isIntegratedTerminal(
                role: "AXTextArea",
                title: nil,
                description: "Terminal shell",
                identifier: "terminal",
                value: nil
            )
        )

        #expect(
            !AppEnvironmentClassifier.isIntegratedTerminal(
                role: "AXTextArea",
                title: "Untitled-1",
                description: nil,
                identifier: nil,
                value: nil
            )
        )

        #expect(
            !AppEnvironmentClassifier.isIntegratedTerminal(
                role: "AXTextArea",
                title: nil,
                description: nil,
                identifier: nil,
                value: nil
            )
        )

        #expect(
            !AppEnvironmentClassifier.isIntegratedTerminal(
                role: nil,
                title: nil,
                description: nil,
                identifier: nil,
                value: nil
            )
        )
    }

    @Test func testIntegratedTerminalShellNamesStayScopedToElementProperties() {
        // Назви оболонок у властивостях елемента мають розпізнаватися
        #expect(
            AppEnvironmentClassifier.isIntegratedTerminal(
                role: nil,
                title: "zsh",
                description: nil,
                identifier: nil,
                value: nil
            )
        )
        #expect(
            AppEnvironmentClassifier.isIntegratedTerminal(
                role: nil,
                title: nil,
                description: "active bash shell",
                identifier: nil,
                value: nil
            )
        )

        // Назви оболонок у назві файлу НЕ мають призводити до хибного детекту терміналу
        #expect(
            !AppEnvironmentClassifier.isIntegratedTerminal(
                role: "AXTextArea",
                title: ".zshrc",
                description: nil,
                identifier: nil,
                value: nil
            )
        )
        #expect(
            !AppEnvironmentClassifier.isIntegratedTerminal(
                role: "AXTextArea",
                title: "script.sh",
                description: nil,
                identifier: nil,
                value: nil
            )
        )
    }
}

extension AppEnvironmentClassifierTests {
    @Test func testFilenameDoesNotConfirmTerminal() {
        for title in ["terminal.swift", "shell.md", "script.sh", ".zshrc", "/tmp/terminal"] {
            #expect(!AppEnvironmentClassifier.isIntegratedTerminal(
                role: "AXTextArea", title: title, description: nil, identifier: nil, value: nil))
        }
    }

    @Test func testPromptTextNeverConfirmsTerminal() {
        for role in ["AXTextArea", "AXTextField"] {
            for text in ["user@host:~$ command", "❯ ghbdtn", "(venv) root@host:~# ls"] {
                #expect(!AppEnvironmentClassifier.isIntegratedTerminal(
                    role: role, title: nil, description: nil, identifier: nil, value: text))
            }
        }
    }

    @Test func testAncestorsRequireLocalIdentityAndRespectEditorBoundary() {
        typealias Identity = AppEnvironmentClassifier.ElementIdentity
        let terminal = Identity(role: "AXGroup", identifier: "xterm-wrapper")
        #expect(AppEnvironmentClassifier.classify(bundleIdentifier: "com.google.antigravity",
            focusedElement: Identity(role: "AXTextArea"), ancestors: [terminal]) == .integratedTerminal)
        #expect(AppEnvironmentClassifier.classify(bundleIdentifier: "com.microsoft.VSCode",
            focusedElement: Identity(role: "AXTextArea", description: "editor document"),
            ancestors: [terminal]) == .codeEditor)
        #expect(AppEnvironmentClassifier.classify(bundleIdentifier: "com.microsoft.VSCode",
            focusedElement: Identity(role: "AXTextArea"),
            ancestors: [Identity(role: "AXWindow", title: "zsh terminal")]) == .codeEditor)
        #expect(AppEnvironmentClassifier.classify(bundleIdentifier: "com.google.antigravity",
            focusedElement: Identity(role: "AXTextArea"),
            ancestors: [Identity(role: "AXGroup", title: "Agent"), terminal]) == .integratedTerminal)
    }

    @Test func testFirefoxRangePolicyAppliesToFamily() {
        for bundle in ["org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition",
                       "org.mozilla.nightly", "org.mozilla.firefoxnightly"] {
            #expect(AppEnvironmentClassifier.isFirefox(bundleIdentifier: bundle))
            #expect(AppEnvironmentClassifier.isBrowser(bundleIdentifier: bundle))
            #expect(!AppEnvironmentClassifier.supportsAXSelectedTextRange(bundleIdentifier: bundle))
        }
        #expect(AppEnvironmentClassifier.supportsAXSelectedTextRange(bundleIdentifier: "com.google.Chrome"))
    }

    @Test func testTerminalAndStaticBrowserRemainRoutable() {
        #expect(AppEnvironmentClassifier.determineReadStrategy(
            appKind: .standaloneTerminal, hasAccessibility: true,
            isEditable: false, isConfirmedGrid: false) == .terminalSelectionOrPrompt)
        #expect(AppEnvironmentClassifier.determineReadStrategy(
            appKind: .integratedTerminal, hasAccessibility: true,
            isEditable: true, isConfirmedGrid: false) == .terminalSelectionOrPrompt)
        #expect(AppEnvironmentClassifier.determineReadStrategy(
            appKind: .browser, hasAccessibility: true,
            isEditable: false, isConfirmedGrid: false) == .browserSelectionCmdC)
    }

    @Test func testChromiumFamilyUsesKeyboardSelectionFallback() {
        for bundle in ["com.google.Chrome", "com.google.Chrome.canary", "com.brave.Browser",
                       "com.microsoft.edgemac", "org.chromium.Chromium"] {
            #expect(AppEnvironmentClassifier.isChromium(bundleIdentifier: bundle))
        }
        #expect(!AppEnvironmentClassifier.isChromium(bundleIdentifier: "org.mozilla.firefox"))
    }

    @Test func testMailRouting() {
        #expect(AppEnvironmentClassifier.isMail(bundleIdentifier: "com.apple.mail"))
        #expect(!AppEnvironmentClassifier.isMail(bundleIdentifier: "com.apple.Safari"))
    }

    @Test func testTerminalReplacementRequiresAnUnselectedCaretAtTheEndOfThePrompt() {
        let value = "history ghbdtn\n❯ echo ghbdtn"
        #expect(AppEnvironmentClassifier.terminalEditableSuffix(
            in: value, selectionLocation: value.utf16.count, selectionLength: 0
        ) == .init(word: "ghbdtn", backspaceCount: 6))
        #expect(AppEnvironmentClassifier.terminalEditableSuffix(in: value, selectionLocation: 8, selectionLength: 6) == nil)
        #expect(AppEnvironmentClassifier.terminalEditableSuffix(
            in: value, selectionLocation: value.utf16.count - 1, selectionLength: 0
        ) == nil)
        for suffix in [" ", "\n", "\u{0301}", "😀"] {
            let ambiguous = value + suffix
            #expect(AppEnvironmentClassifier.terminalEditableSuffix(
                in: ambiguous, selectionLocation: ambiguous.utf16.count, selectionLength: 0
            ) == nil)
        }
    }

    @Test func testTerminalPromptTargetCarriesBackspaceCount() {
        #expect(AppEnvironmentClassifier.terminalPromptTarget(from: "user@mac:~$ ghbdtn")
            == .init(word: "ghbdtn", backspaceCount: 6))
        #expect(AppEnvironmentClassifier.terminalPromptTarget(from: "build output") == nil)
    }

    @Test func testModernBrowsersAndElectronAccessibility() {
        #expect(AppEnvironmentClassifier.isChromium(bundleIdentifier: "company.thebrowser.Browser"))
        #expect(AppEnvironmentClassifier.isChromium(bundleIdentifier: "company.thebrowser.dia"))
        #expect(AppEnvironmentClassifier.isChromium(bundleIdentifier: "ai.perplexity.comet"))
        #expect(AppEnvironmentClassifier.isChromium(bundleIdentifier: "com.openai.atlas"))
        #expect(AppEnvironmentClassifier.isFirefox(bundleIdentifier: "app.zen-browser.zen"))
        #expect(!AppEnvironmentClassifier.supportsAXSelectedTextRange(bundleIdentifier: "app.zen-browser.zen"))
        #expect(AppEnvironmentClassifier.isVSCodeFamily(bundleIdentifier: "com.exafunction.windsurf"))
        #expect(AppEnvironmentClassifier.isBrowser(bundleIdentifier: "com.kagi.kagimacOS"))

        for bundle in ["com.google.Chrome", "company.thebrowser.Browser", "com.microsoft.VSCode",
                       "com.anthropic.claudefordesktop", "com.tinyspeck.slackmacgap",
                       "com.hnc.Discord", "notion.id", "md.obsidian"] {
            #expect(AppEnvironmentClassifier.needsManualAccessibility(bundleIdentifier: bundle))
        }
        for bundle in ["com.apple.Safari", "com.apple.mail", "com.apple.Terminal", "org.mozilla.firefox"] {
            #expect(!AppEnvironmentClassifier.needsManualAccessibility(bundleIdentifier: bundle))
        }
    }

    @Test func testElectronAndUnstableWebAXClassification() {
        for bundle in ["com.anthropic.claudefordesktop", "com.tinyspeck.slackmacgap",
                       "com.hnc.Discord", "notion.id", "md.obsidian"] {
            #expect(AppEnvironmentClassifier.isElectronApp(bundleIdentifier: bundle))
            #expect(AppEnvironmentClassifier.usesUnstableWebAX(bundleIdentifier: bundle))
        }
        for bundle in ["com.openai.codex", "com.microsoft.VSCode", "com.google.Chrome",
                       "org.mozilla.firefox", "com.apple.mail"] {
            #expect(!AppEnvironmentClassifier.isElectronApp(bundleIdentifier: bundle))
            #expect(AppEnvironmentClassifier.usesUnstableWebAX(bundleIdentifier: bundle))
        }
        for bundle in ["com.apple.TextEdit", "com.apple.Terminal", "com.apple.Safari"] {
            #expect(!AppEnvironmentClassifier.isElectronApp(bundleIdentifier: bundle))
            #expect(!AppEnvironmentClassifier.usesUnstableWebAX(bundleIdentifier: bundle))
        }
    }
}
