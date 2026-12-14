import Foundation
import Testing
@testable import Voice2Text

struct PostProcessorTests {
    @Test func tidyStripsPreambleQuotesAndFences() {
        #expect(PostProcessor.tidy("Here is the rewritten text:\nMove the meeting to Friday.") == "Move the meeting to Friday.")
        #expect(PostProcessor.tidy("\"Move the meeting to Friday.\"") == "Move the meeting to Friday.")
        #expect(PostProcessor.tidy("```\n• Milk\n• Eggs\n```") == "• Milk\n• Eggs")
        #expect(PostProcessor.tidy("  Fine as is.  ") == "Fine as is.")
        #expect(PostProcessor.tidy("• Milk  \n• Eggs  ") == "• Milk\n• Eggs")
    }

    @Test func acceptsReasonableRewrites() {
        let said = "um so I think we should move the meeting to Friday because Sam can't make it"
        #expect(PostProcessor.accept(original: said, rewritten: "I think we should move the meeting to Friday because Sam can't make it.", style: .clean))
        #expect(PostProcessor.accept(original: said, rewritten: "Let's move the meeting to Friday; Sam can't make it.", style: .concise))
    }

    @Test func rejectsRunawayEmptyOrChattyRewrites() {
        let said = "move the meeting to Friday because Sam can't make it"
        #expect(!PostProcessor.accept(original: said, rewritten: "", style: .formal))
        #expect(!PostProcessor.accept(original: said, rewritten: String(repeating: "Lorem ipsum dolor sit amet. ", count: 10), style: .formal))
        #expect(!PostProcessor.accept(original: said, rewritten: "I'm sorry, but I can't help with rescheduling meetings.", style: .formal))
        #expect(!PostProcessor.accept(original: said, rewritten: "Friday.", style: .clean))
    }

    @Test func styleResolution() {
        let defaults = UserDefaults(suiteName: "PostProcessorTests-\(UUID())")!
        let prefs = Preferences(defaults: defaults)
        #expect(prefs.style(for: "com.apple.mail") == .asIs)
        #expect(!prefs.anyStyleInUse)
        prefs.defaultStyle = .clean
        prefs.appStyles["com.apple.mail"] = .formal
        #expect(prefs.style(for: "com.apple.mail") == .formal)
        #expect(prefs.style(for: "com.tinyspeck.slackmacgap") == .clean)
        #expect(prefs.style(for: nil) == .clean)
        prefs.styleOverride = .bullets
        #expect(prefs.style(for: "com.apple.mail") == .bullets)
        #expect(prefs.anyStyleInUse)
        // Persisted
        let reloaded = Preferences(defaults: defaults)
        #expect(reloaded.appStyles["com.apple.mail"] == .formal)
        #expect(reloaded.styleOverride == .bullets)
    }
}
