/// Speech models can "hear" words in pure silence (e.g. Parakeet/Whisper produce "Thank you.").
/// We skip transcription entirely when no 30 ms window is louder than a quiet-room floor.
nonisolated enum SilenceDetector {
    /// RMS of a quiet room through a phone/watch mic is ~0.001; normal speech is 0.02–0.3.
    static let threshold: Float = 0.005
    static let windowSize = 480 // 30 ms at 16 kHz

    static func isSilent(_ samples: [Float]) -> Bool {
        var start = 0
        while start < samples.count {
            let end = min(start + windowSize, samples.count)
            var sum: Float = 0
            for i in start..<end { sum += samples[i] * samples[i] }
            if (sum / Float(end - start)).squareRoot() >= threshold { return false }
            start = end
        }
        return true
    }
}
