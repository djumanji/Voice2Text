#if DEBUG
import AVFoundation

/// Debug-only: with launch argument `-V2TSmokeTest YES`, writes one second of silent
/// AAC (same settings as a real recording) and sends it through the normal path.
/// Lets the simulator exercise the full upload without a microphone or UI taps.
/// With `-V2TRecordTest YES` it instead records 3 s from the real mic, then stops and sends.
enum SmokeTest {
    @MainActor
    static func runIfRequested(dictation: DictationController) async {
        if UserDefaults.standard.bool(forKey: "V2TRecordTest") {
            await dictation.startRecording()
            try? await Task.sleep(for: .seconds(3))
            dictation.stopAndSend()
            return
        }
        guard UserDefaults.standard.bool(forKey: "V2TSmokeTest") else { return }
        do {
            dictation.send(try makeSilentRecording())
        } catch {
            print("SmokeTest: could not write audio: \(error)")
        }
    }

    static func makeSilentRecording(seconds: Double = 1) throws -> Recording {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("smoke-\(UUID().uuidString).m4a")
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        let frames = AVAudioFrameCount(16_000 * seconds)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames // zero-filled = silence
        do {
            let file = try AVAudioFile(forWriting: url, settings: AudioRecorder.settings)
            try file.write(from: buffer)
        } // file closes here
        return Recording(url: url, duration: seconds)
    }
}
#endif
