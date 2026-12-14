import FluidAudio
import Testing
@testable import Voice2Text

struct SpeechTrimmerTests {
    @Test func joinsSpeechSegmentsWithShortGaps() {
        let samples = (0..<48_000).map { Float($0) }
        let segments = [VadSegment(startTime: 0.5, endTime: 1.0), VadSegment(startTime: 2.0, endTime: 2.25)]
        let joined = SpeechTrimmer.join(samples, segments: segments, sampleRate: 16_000)
        // 0.5 s + 0.15 s gap + 0.25 s
        #expect(joined.count == 8_000 + 2_400 + 4_000)
        #expect(joined.first == 8_000)
        #expect(joined[8_000 ..< 10_400].allSatisfy { $0 == 0 })
        #expect(joined.last == 35_999)
    }

    @Test func clampsSegmentsPastTheEnd() {
        let samples = [Float](repeating: 1, count: 16_000)
        let joined = SpeechTrimmer.join(samples, segments: [VadSegment(startTime: 0.5, endTime: 5)], sampleRate: 16_000)
        #expect(joined.count == 8_000)
    }
}
