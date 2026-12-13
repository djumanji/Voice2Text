import Foundation
import Testing
@testable import Voice2Text

struct AppTrackerTests {
    @Test func ordersByRecencyAndExcludesSelf() {
        let apps = [
            AppInfo(bundleId: "com.apple.finder", name: "Finder"),
            AppInfo(bundleId: "com.apple.Notes", name: "Notes"),
            AppInfo(bundleId: "com.cemreuludag.Voice2Text", name: "Voice2Text"),
            AppInfo(bundleId: "com.tinyspeck.slackmacgap", name: "Slack"),
            AppInfo(bundleId: "com.apple.Safari", name: "Safari"),
            AppInfo(bundleId: "com.apple.Notes", name: "Notes"),
        ]
        let now = Date()
        let activations = [
            "com.apple.Notes": now.addingTimeInterval(-60),
            "com.tinyspeck.slackmacgap": now,
            "com.cemreuludag.Voice2Text": now.addingTimeInterval(10),
        ]
        let ordered = AppTracker.order(apps, lastActivated: activations, excluding: "com.cemreuludag.Voice2Text")
        #expect(ordered.map(\.bundleId) == [
            "com.tinyspeck.slackmacgap", "com.apple.Notes", "com.apple.finder", "com.apple.Safari",
        ])
    }

    @Test func appsResponseEncodesExactKeys() throws {
        let data = try JSONEncoder().encode(AppsResponse(apps: [AppInfo(bundleId: "a.b", name: "AB")], lastUsedBundleId: nil))
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("\"lastUsedBundleId\":null"))
        #expect(text.contains("\"apps\":[{"))
    }
}
