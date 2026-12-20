import Testing

@testable import PuntoCore

@Suite struct TextScannerTests {

    // MARK: - lastWord

    // * -- Звичайне речення → останнє слово, trailingSpacesCount == 0 --
    @Test func testLastWordOrdinarySentence() {
        let result = TextScanner.lastWord(in: "hello world")
        #expect(result != nil)
        #expect(result?.word == "world")
        #expect(result?.trailingSpacesCount == 0)
    }

    // * -- Рядок з кінцевими пробілами → word == "world", trailingSpacesCount == 3 --
    @Test func testLastWordTrailingSpaces() {
        let result = TextScanner.lastWord(in: "hello world   ")
        #expect(result != nil)
        #expect(result?.word == "world")
        #expect(result?.trailingSpacesCount == 3)
    }

    // * -- Одиночне слово без пробілів → само слово, trailingSpacesCount == 0 --
    @Test func testLastWordSingleWord() {
        let result = TextScanner.lastWord(in: "word")
        #expect(result != nil)
        #expect(result?.word == "word")
        #expect(result?.trailingSpacesCount == 0)
    }

    // * -- Порожній рядок → nil --
    @Test func testLastWordEmptyString() {
        #expect(TextScanner.lastWord(in: "") == nil)
    }

    // * -- Тільки пробіли → nil --
    @Test func testLastWordOnlySpaces() {
        #expect(TextScanner.lastWord(in: "   ") == nil)
    }

    // * -- Слово довше 300 символів → nil --
    @Test func testLastWordTooLong() {
        let longWord = String(repeating: "a", count: 301)
        #expect(TextScanner.lastWord(in: longWord) == nil)
    }

    // * -- Слово рівно 300 символів → повертається --
    @Test func testLastWordExactly300() {
        let word300 = String(repeating: "a", count: 300)
        let result = TextScanner.lastWord(in: word300)
        #expect(result != nil)
        #expect(result?.word == word300)
        #expect(result?.trailingSpacesCount == 0)
    }

    // * -- Багаторядковий текст → останнє слово останньої непустої частини --
    // * -- lastWord шукає з кінця рядка, тому \n є whitespace/newline і пропускається --
    @Test func testLastWordMultiline() {
        // "first line\nsecond line" — функція шукає з кінця: "line" є останнім словом
        let result = TextScanner.lastWord(in: "first line\nsecond line")
        #expect(result != nil)
        #expect(result?.word == "line")
        #expect(result?.trailingSpacesCount == 0)
    }

    @Test func testLastWordDoesNotCrossTrailingLineBoundary() {
        for text in ["hello world\n", "hello world\r\n", "word\n \t"] {
            #expect(TextScanner.lastWord(in: text) == nil)
        }
    }

    @Test func testExactWhitespaceAndSubstringRangesPreserveCaretSuffix() throws {
        let text = "😀 cafe\u{0301} ghbdtn \t\u{00A0} suffix"
        let caret = text.index(text.endIndex, offsetBy: -7)
        let scanned = try #require(TextScanner.scanLastWord(in: text[..<caret]))
        #expect(scanned.trailingWhitespace == " \t\u{00A0}")
        #expect(String(text[scanned.wordRange]) == "ghbdtn")
        var result = text
        result.replaceSubrange(scanned.wordRange, with: "привет")
        #expect(result == "😀 cafe\u{0301} привет \t\u{00A0} suffix")
    }

    // MARK: - looksLikeAutomaticLineCopy

    // * -- "line\n" → true --
    @Test func testLooksLikeLineCopyWithNewline() {
        #expect(TextScanner.looksLikeAutomaticLineCopy("line\n"))
    }

    // * -- "line\r\n" → true (нормалізація \r\n → \n) --
    @Test func testLooksLikeLineCopyWithCRLF() {
        #expect(TextScanner.looksLikeAutomaticLineCopy("line\r\n"))
    }

    // * -- "word" без переносу → false --
    @Test func testLooksLikeLineCopyNoNewline() {
        #expect(!TextScanner.looksLikeAutomaticLineCopy("word"))
    }

    // * -- "two words no newline" → false --
    @Test func testLooksLikeLineCopyTwoWordsNoNewline() {
        #expect(!TextScanner.looksLikeAutomaticLineCopy("two words no newline"))
    }
}
