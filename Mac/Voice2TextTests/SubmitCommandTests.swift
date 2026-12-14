import Testing
@testable import Voice2Text

struct SubmitCommandTests {
    @Test func trailingPhrasesAreStrippedAndPressEnter() {
        #expect(SubmitCommand.extract("Fix the failing test, press enter.") == ("Fix the failing test", true))
        #expect(SubmitCommand.extract("Running late. Hit enter") == ("Running late.", true))
        #expect(SubmitCommand.extract("Ship it and submit") == ("Ship it", true))
        #expect(SubmitCommand.extract("Looks good, press the return key.") == ("Looks good", true))
    }

    @Test func normalSentencesDontTrigger() {
        #expect(SubmitCommand.extract("I'll send it tonight.") == ("I'll send it tonight.", false))
        #expect(SubmitCommand.extract("Press enter to continue the installer and wait.") == ("Press enter to continue the installer and wait.", false))
        #expect(SubmitCommand.extract("Press enter.") == ("Press enter.", false)) // nothing left to send
    }
}
