import XCTest
@testable import Voice2TextCore

final class AppStripTests: XCTestCase {
    let slack = MacApp(bundleId: "com.tinyspeck.slackmacgap", name: "Slack")
    let notes = MacApp(bundleId: "com.apple.Notes", name: "Notes")

    func testItemsStartWithFrontApp() {
        let items = AppStrip.items(apps: [slack, notes], saved: nil)
        XCTAssertEqual(items, [.frontmost, .app(slack), .app(notes)])
    }

    func testSavedClosedAppStaysSelectable() {
        let gone = MacApp(bundleId: "com.gone", name: "Gone")
        let items = AppStrip.items(apps: [slack], saved: .app(gone))
        XCTAssertEqual(items.last, .app(gone))
        XCTAssertEqual(AppStrip.index(of: .app(gone), in: items), 2)
    }

    func testIndexFallsBackToFront() {
        let items = AppStrip.items(apps: [slack], saved: nil)
        XCTAssertEqual(AppStrip.index(of: nil, in: items), 0)
        XCTAssertEqual(AppStrip.index(of: .app(notes), in: items), 0)
        XCTAssertEqual(AppStrip.index(of: .app(slack), in: items), 1)
    }

    func testWrapping() {
        XCTAssertEqual(AppStrip.wrapped(0, by: -1, count: 3), 2)
        XCTAssertEqual(AppStrip.wrapped(2, by: 1, count: 3), 0)
        XCTAssertEqual(AppStrip.wrapped(1, by: 7, count: 3), 2)
        XCTAssertEqual(AppStrip.wrapped(0, by: 1, count: 0), 0)
    }

    func testMonogramAndTitle() {
        XCTAssertEqual(AppStrip.monogram(.app(slack)), "S")
        XCTAssertEqual(AppStrip.monogram(.frontmost), "")
        XCTAssertEqual(AppStrip.monogram(name: " zoom"), "Z")
        XCTAssertEqual(AppStrip.monogram(name: ""), "?")
        XCTAssertEqual(AppStrip.title(.frontmost), "Front app")
        XCTAssertEqual(AppStrip.title(.app(notes)), "Notes")
    }

    func testHueIsStableAndInRange() {
        let h = AppStrip.hue(forBundleId: slack.bundleId)
        XCTAssertEqual(h, AppStrip.hue(forBundleId: slack.bundleId))
        XCTAssertTrue((0..<1).contains(h))
        XCTAssertNotEqual(h, AppStrip.hue(forBundleId: notes.bundleId))
        // FNV-1a of the empty string is the offset basis 2166136261; 2166136261 % 360 = 61.
        XCTAssertEqual(AppStrip.hue(forBundleId: ""), 61.0 / 360)
    }

    func testPairingHint() {
        XCTAssertEqual(AppStrip.pairingHint(host: "", code: ""), "Enter the address and 6-digit code")
        XCTAssertEqual(AppStrip.pairingHint(host: "192.168.1.35", code: "12"), "Enter the 6-digit code")
        XCTAssertEqual(AppStrip.pairingHint(host: "", code: "123456"), "Enter the Mac address")
        XCTAssertNil(AppStrip.pairingHint(host: "192.168.1.35", code: "123456"))
    }

    func testSentLine() {
        func result(pasted: Bool, routedBy: String?) -> DictationResult {
            DictationResult(id: "1", text: "x", words: 1, durationSec: 1, wpm: 1, pasted: pasted, targetApp: "Slack", routedBy: routedBy)
        }
        XCTAssertEqual(result(pasted: true, routedBy: "target").sentLine, "Sent to Slack")
        XCTAssertEqual(result(pasted: true, routedBy: "voice").sentLine, "Sent to Slack by voice")
        XCTAssertEqual(result(pasted: false, routedBy: "target").sentLine, "Copied on Mac")
        XCTAssertEqual(result(pasted: true, routedBy: "none").sentLine, "Saved to history")
    }
}
