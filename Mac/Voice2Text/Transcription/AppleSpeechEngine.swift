@preconcurrency import AVFoundation
import Foundation
import Speech

/// Apple's on-device SpeechAnalyzer + SpeechTranscriber (macOS 26+). Assets are managed by macOS.
nonisolated final class AppleSpeechEngine: TranscriptionEngine {
    private let locale: Locale

    init(locale: Locale) {
        self.locale = locale
    }

    func transcribe(samples: [Float], sampleRate: Double) async throws -> String {
        // The file-based analyzer handles format conversion for us.
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("voice2text-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        try Self.writeSamples(samples, sampleRate: sampleRate, to: url)
        let file = try AVAudioFile(forReading: url)

        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        let collector = Task {
            var text = ""
            for try await result in transcriber.results {
                text += String(result.text.characters)
            }
            return text
        }
        do {
            _ = try await SpeechAnalyzer(inputAudioFile: file, modules: [transcriber], finishAfterFile: true)
        } catch {
            collector.cancel()
            throw error
        }
        return try await collector.value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func writeSamples(_ samples: [Float], sampleRate: Double, to url: URL) throws {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(samples.count, 1))) else {
            throw AudioError.unsupportedFormat
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            buffer.floatChannelData![0].update(from: source.baseAddress!, count: samples.count)
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: buffer)
    }
}

nonisolated struct AppleSpeechBackend: ModelBackend {
    var canDelete: Bool { false }

    /// The user's language if SpeechTranscriber supports it, else US English.
    static func locale() async -> Locale {
        await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) ?? Locale(identifier: "en_US")
    }

    private func transcriber() async -> SpeechTranscriber {
        SpeechTranscriber(locale: await Self.locale(), preset: .transcription)
    }

    func isInstalled() async -> Bool {
        guard SpeechTranscriber.isAvailable else { return false }
        return await AssetInventory.status(forModules: [await transcriber()]) == .installed
    }

    func install(progress: @escaping @Sendable (Double) -> Void) async throws {
        guard SpeechTranscriber.isAvailable else {
            throw TranscriptionError.unsupported("Apple Speech isn't available on this Mac.")
        }
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: [await transcriber()]) else {
            return // Already installed.
        }
        let observation = request.progress.observe(\.fractionCompleted) { item, _ in
            progress(item.fractionCompleted)
        }
        defer { observation.invalidate() }
        try await request.downloadAndInstall()
    }

    func delete() async throws {
        throw TranscriptionError.unsupported("Apple Speech assets are managed by macOS.")
    }

    func loadEngine() async throws -> any TranscriptionEngine {
        guard await isInstalled() else { throw TranscriptionError.modelMissing("Apple Speech") }
        return AppleSpeechEngine(locale: await Self.locale())
    }
}
