import Foundation
import Testing
@testable import Voice2Text

struct SilenceDetectorTests {
    @Test func digitalSilenceIsSilent() {
        #expect(SilenceDetector.isSilent([Float](repeating: 0, count: 16_000)))
        #expect(SilenceDetector.isSilent([]))
    }

    @Test func roomNoiseIsSilent() {
        let noise = (0..<16_000).map { _ in Float.random(in: -0.002...0.002) }
        #expect(SilenceDetector.isSilent(noise))
    }

    @Test func shortBurstOfSpeechLevelAudioIsNotSilent() {
        var samples = [Float](repeating: 0, count: 16_000)
        for i in 8_000..<8_960 { samples[i] = 0.1 * sinf(Float(i) * 2 * .pi * 220 / 16_000) }
        #expect(!SilenceDetector.isSilent(samples))
    }
}
