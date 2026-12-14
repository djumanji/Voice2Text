import FluidAudio
import Foundation
import OSLog

/// Cuts the parts of a recording that aren't speech (background noise, long pauses) before transcription,
/// using FluidAudio's Silero voice-activity detector (a ~2 MB model, downloaded on first use).
///
/// Models are less likely to "hear" words in noise when they only get the speech.
/// If the detector can't run, the original audio is used unchanged.
actor SpeechTrimmer {
    static let shared = SpeechTrimmer()

    enum Result: Equatable {
        case speech([Float])
        /// The detector ran and found no speech at all.
        case noSpeech
    }

    private var manager: VadManager?
    private var loading: Task<VadManager, any Error>?
    private let log = Logger(subsystem: "com.cemreuludag.Voice2Text", category: "SpeechTrimmer")

    /// Silence kept between speech segments so words don't run together.
    private static let gapSeconds = 0.15
    private static let segmentation = VadSegmentationConfig(
        minSpeechDuration: 0.25, // must be ≥ speechPadding
        minSilenceDuration: 0.5,
        maxSpeechDuration: 30,
        speechPadding: 0.25
    )

    /// Downloads / loads the detector ahead of the first dictation.
    func preload() async {
        _ = try? await loadedManager()
    }

    func trim(_ samples: [Float]) async -> Result {
        do {
            let vad = try await loadedManager()
            let segments = try await vad.segmentSpeech(samples, config: Self.segmentation)
            guard !segments.isEmpty else { return .noSpeech }
            return .speech(Self.join(samples, segments: segments))
        } catch {
            log.error("Speech detection failed, using the full recording: \(error.localizedDescription)")
            return .speech(samples)
        }
    }

    /// Concatenates the speech segments with a short silence between them.
    static func join(_ samples: [Float], segments: [VadSegment], sampleRate: Int = VadManager.sampleRate) -> [Float] {
        let gap = [Float](repeating: 0, count: Int(gapSeconds * Double(sampleRate)))
        var out: [Float] = []
        out.reserveCapacity(samples.count)
        for (index, segment) in segments.enumerated() {
            let start = max(0, min(segment.startSample(sampleRate: sampleRate), samples.count))
            let end = max(start, min(segment.endSample(sampleRate: sampleRate), samples.count))
            if index > 0 { out.append(contentsOf: gap) }
            out.append(contentsOf: samples[start..<end])
        }
        return out
    }

    private func loadedManager() async throws -> VadManager {
        if let manager { return manager }
        if let loading { return try await loading.value }
        let task = Task { try await VadManager(modelDirectory: ModelPaths.fluidAudio) }
        loading = task
        do {
            let loaded = try await task.value
            manager = loaded
            loading = nil
            return loaded
        } catch {
            loading = nil
            throw error
        }
    }
}
