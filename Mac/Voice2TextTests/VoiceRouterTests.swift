import Foundation
import Testing
@testable import Voice2Text

struct VoiceRouterTests {
    let slack = VoiceRouter.App(bundleId: "com.tinyspeck.slackmacgap", name: "Slack", isRunning: true)
    let notes = VoiceRouter.App(bundleId: "com.apple.Notes", name: "Notes", isRunning: true)
    let mail = VoiceRouter.App(bundleId: "com.apple.mail", name: "Mail", isRunning: true)
    let messages = VoiceRouter.App(bundleId: "com.apple.MobileSMS", name: "Messages", isRunning: false)
    let vscode = VoiceRouter.App(bundleId: "com.microsoft.VSCode", name: "Visual Studio Code", isRunning: true)
    let appStore = VoiceRouter.App(bundleId: "x.y", name: "Things App", isRunning: true)

    var apps: [VoiceRouter.App] { [slack, notes, mail, messages, vscode, appStore] }
    var aliases: [VoiceRouter.Alias] { VoiceRouter.defaultAliases }

    private func route(_ text: String) -> VoiceRouter.Match? {
        VoiceRouter.route(text, apps: apps, aliases: aliases)
    }

    @Test func matchesNameThenPunctuation() {
        #expect(route("Slack, running late")?.app == slack)
        #expect(route("Slack, running late")?.text == "Running late")
        #expect(route("To Notes: buy milk")?.app == notes)
        #expect(route("To Notes: buy milk")?.text == "Buy milk")
        #expect(route("into notes. call Sam")?.text == "Call Sam")
        #expect(route("in Slack - hello there")?.text == "Hello there")
        #expect(route("Slack — hi")?.text == "Hi")
    }

    @Test func colonSpoken() {
        #expect(route("Mail colon hi Sam")?.app == mail)
        #expect(route("Mail colon hi Sam")?.text == "Hi Sam")
        #expect(route("mail Colon, hi")?.text == "Hi")
    }

    @Test func nearMissesDoNotMatch() {
        #expect(route("Notes from the meeting were good") == nil)
        #expect(route("Slacker, hello") == nil)
        #expect(route("Hello Slack, how are you") == nil)
        #expect(route("Slack") == nil)
        #expect(route("Slack, ") == nil)
        #expect(route("Notebook: hi") == nil)
        #expect(route("Mailing list, add me") == nil)
        #expect(route("") == nil)
    }

    @Test func aliasesAndInstalledButNotRunning() {
        #expect(route("Chat, on my way")?.app == slack)
        let m = route("messages: dinner at eight")
        #expect(m?.app == messages)
        #expect(m?.app.isRunning == false)
        #expect(route("Email, hello")?.app == mail)
        #expect(route("Code: fix the bug")?.app == vscode)
        // An alias whose app isn't a candidate does nothing.
        #expect(VoiceRouter.route("Chat, hi", apps: [notes], aliases: aliases) == nil)
    }

    @Test func multiWordAndAppSuffix() {
        #expect(route("Visual Studio Code, add a test")?.app == vscode)
        #expect(route("Things, buy milk")?.app == appStore) // "Things App" without "App"
        #expect(route("Things App: buy milk")?.app == appStore)
        // More than 3 words never match.
        let long = VoiceRouter.App(bundleId: "a", name: "One Two Three Four", isRunning: true)
        #expect(VoiceRouter.route("One Two Three Four, hi", apps: [long], aliases: []) == nil)
    }

    @Test func strippingAndCapitalisation() {
        #expect(route("Slack,   ...  running late")?.text == "Running late")
        #expect(route("slack, éclair please")?.text == "Éclair please")
        #expect(route("SLACK: 5 minutes")?.text == "5 minutes")
        #expect(route("Slack, Already Capital")?.text == "Already Capital")
        #expect(VoiceRouter.capitalizingFirst("") == "")
    }

    @Test func caseAndDiacriticsInsensitive() {
        let cafe = VoiceRouter.App(bundleId: "c", name: "Café", isRunning: true)
        #expect(VoiceRouter.route("cafe, hi", apps: [cafe], aliases: [])?.app == cafe)
    }

    @Test func longestPhraseWins() {
        let a = VoiceRouter.App(bundleId: "a", name: "Visual", isRunning: true)
        let b = VoiceRouter.App(bundleId: "b", name: "Visual Studio", isRunning: true)
        #expect(VoiceRouter.route("Visual Studio, hi", apps: [a, b], aliases: [])?.app == b)
        #expect(VoiceRouter.route("Visual, hi", apps: [a, b], aliases: [])?.app == a)
    }
}

struct VoiceCommandTests {
    let slack = VoiceRouter.App(bundleId: "com.tinyspeck.slackmacgap", name: "Slack", isRunning: false)
    let notes = VoiceRouter.App(bundleId: "com.apple.Notes", name: "Notes", isRunning: true)
    let music = VoiceRouter.App(bundleId: "com.apple.Music", name: "Music", isRunning: false)

    func route(_ text: String) -> VoiceRouter.Match? {
        VoiceRouter.route(text, apps: [notes], aliases: [], installed: [slack, music])
    }

    @Test func trailingCommand() {
        let m = route("Hey, this is a test if my app is working properly. Paste into Slack.")
        #expect(m?.app == slack)
        #expect(m?.text == "Hey, this is a test if my app is working properly.")
    }

    @Test func trailingCommandVariants() {
        #expect(route("Running ten minutes late, send it to Slack")?.text == "Running ten minutes late")
        #expect(route("Buy milk and eggs. Put this in Notes please.")?.app == notes)
        #expect(route("Looks good to me. Post in Slack as a comment.")?.text == "Looks good to me.")
    }

    @Test func leadingCommand() {
        let m = route("Paste into Slack: running ten minutes late")
        #expect(m?.app == slack)
        #expect(m?.text == "Running ten minutes late")
        #expect(route("Send to Notes, buy milk")?.text == "Buy milk")
    }

    @Test func noVerbAtTheEndDoesNotRoute() {
        #expect(route("I'll see you in Slack.") == nil)
        #expect(route("We talked about it in Notes") == nil)
    }

    @Test func installedAppsNeedAVerb() {
        // "Music, …" at the start must not launch Music (not running).
        #expect(route("Music, it was great last night") == nil)
        #expect(route("Paste into Music: hello")?.app == music)
        // Running apps keep the short form.
        #expect(route("Notes, buy milk")?.text == "Buy milk")
    }
}

struct PickedAppAliasTests {
    @Test func aliasRoutesToThePickedAppByBundleId() {
        let slack = VoiceRouter.App(bundleId: "com.tinyspeck.slackmacgap", name: "Slack", isRunning: true)
        // The word points at the app itself, whatever its display name is.
        let alias = VoiceRouter.Alias(phrase: "team", appName: "whatever", bundleId: "com.tinyspeck.slackmacgap")
        let m = VoiceRouter.route("Team, standup moved to 10", apps: [slack], aliases: [alias])
        #expect(m?.app == slack)
        #expect(m?.text == "Standup moved to 10")
        #expect(VoiceRouter.route("Send it to team: hello", apps: [slack], aliases: [alias])?.app == slack)
    }

    @Test func defaultsPointAtRealApps() {
        #expect(VoiceRouter.defaultAliases.allSatisfy { $0.bundleId != nil })
    }
}

struct NoCommaRoutingTests {
    let slack = VoiceRouter.App(bundleId: "com.tinyspeck.slackmacgap", name: "Slack", isRunning: true)
    let notes = VoiceRouter.App(bundleId: "com.apple.Notes", name: "Notes", isRunning: true)
    func route(_ t: String) -> VoiceRouter.Match? { VoiceRouter.route(t, apps: [slack, notes], aliases: []) }

    @Test func appNameWithoutCommaRoutes() {
        let m = route("Slack running ten minutes late.")
        #expect(m?.app == slack)
        #expect(m?.text == "Running ten minutes late.")
        #expect(route("Notes buy milk and eggs")?.text == "Buy milk and eggs")
    }

    @Test func sentencesAboutTheAppDont() {
        #expect(route("Slack is down again") == nil)
        #expect(route("Notes from the meeting were good") == nil)
        #expect(route("Slack keeps crashing on me") == nil)
        #expect(route("Slack hi") == nil) // one word isn't enough without a comma
    }
}
