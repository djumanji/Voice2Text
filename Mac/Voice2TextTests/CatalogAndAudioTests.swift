import AVFoundation
import Foundation
import Testing
@testable import Voice2Text

struct CatalogAndAudioTests {
    @Test func bundledCatalogIsValid() {
        let catalog = ModelCatalog.loadBundled()
        #expect(catalog.count >= 5)
        #expect(Set(catalog.map(\.id)).count == catalog.count)
        #expect(catalog.contains { $0.id == ModelCatalog.defaultModelId && $0.engine == .parakeet })
        #expect(catalog.contains { $0.engine == .apple })
        #expect(catalog.contains { $0.engine == .whisperkit })
    }

    @Test func pairingCodesAreSixDigits() {
        for _ in 0 ..< 100 {
            #expect(PairingStore.isValid(PairingStore.makeCode()))
        }
        #expect(!PairingStore.isValid("12345a"))
    }

    @Test func sniffsAudioContainers() {
        #expect(AudioFileDecoder.fileExtension(for: Data("RIFF\0\0\0\0WAVE".utf8), contentType: "audio/mp4") == "wav")
        #expect(AudioFileDecoder.fileExtension(for: Data("\0\0\0\u{18}ftypM4A ".utf8), contentType: nil) == "m4a")
        #expect(AudioFileDecoder.fileExtension(for: Data(), contentType: "audio/wav") == "wav")
        #expect(AudioFileDecoder.fileExtension(for: Data(), contentType: nil) == "m4a")
    }

    @Test func decodesAndResamplesWav() async throws {
        // 1 s of 44.1 kHz stereo sine → 16 kHz mono.
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100)!
        buffer.frameLength = 44_100
        for channel in 0 ..< 2 {
            for i in 0 ..< 44_100 { buffer.floatChannelData![channel][i] = sin(Float(i) * 0.05) * 0.5 }
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("v2t-test-\(UUID()).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let file = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            ])
            try file.write(from: buffer)
        }
        let decoded = try await AudioFileDecoder.decode(try Data(contentsOf: url), contentType: "audio/wav")
        #expect(abs(decoded.durationSec - 1) < 0.01)
        #expect(abs(decoded.samples.count - 16_000) < 200)
        #expect(decoded.samples.contains { abs($0) > 0.1 })
    }
}
