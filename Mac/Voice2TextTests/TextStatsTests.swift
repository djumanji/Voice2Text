import Testing
@testable import Voice2Text

struct TextStatsTests {
    @Test func countsWordsSplitOnWhitespace() {
        #expect(TextStats.wordCount("Hey, I'll be there in ten minutes.") == 7)
        #expect(TextStats.wordCount("  hello\tworld\nagain  ") == 3)
        #expect(TextStats.wordCount("") == 0)
        #expect(TextStats.wordCount("   ") == 0)
    }

    @Test func dropsTokensWithoutLettersOrDigits() {
        #expect(TextStats.wordCount("Wait — what ... ?") == 2)
        #expect(TextStats.wordCount("- - !") == 0)
        #expect(TextStats.wordCount("It costs $5 at 3pm") == 5)
        #expect(TextStats.wordCount("Güle güle, Cemre 👋") == 3)
    }

    @Test func computesWordsPerMinute() {
        #expect(TextStats.wpm(words: 8, durationSec: 2.9) == 8 / (2.9 / 60))
        #expect(TextStats.rounded(TextStats.wpm(words: 8, durationSec: 2.9)) == 165.5)
        #expect(TextStats.wpm(words: 60, durationSec: 60) == 60)
        #expect(TextStats.wpm(words: 10, durationSec: 0) == 0)
    }
}
