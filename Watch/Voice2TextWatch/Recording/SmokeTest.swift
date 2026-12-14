#if DEBUG
import Foundation

/// Debug-only launch hooks so the simulator can exercise the full path without taps:
/// `-V2TSmokeTest YES`  sends 1 s of generated silent wav through the normal (non-streaming) path.
/// `-V2TRecordTest YES` records ~`V2TRecordSeconds` (default 4) s, then stops and sends.
/// `-V2TToneInput YES`  replaces the microphone with a generated tone (see `AudioRecorder`).
enum SmokeTest {
    @MainActor
    static func runIfRequested(dictation: DictationController) async {
        if UserDefaults.standard.bool(forKey: "V2TRecordTest") {
            let seconds = UserDefaults.standard.double(forKey: "V2TRecordSeconds")
            await dictation.startRecording()
            try? await Task.sleep(for: .seconds(seconds > 0 ? seconds : 4))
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
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("smoke-\(UUID().uuidString).wav")
        let writer = try WavFileWriter(url: url)
        writer.append(Data(count: Int(seconds * Double(PCMFormat.bytesPerSecond))))
        writer.finalize()
        return Recording(url: url, duration: seconds)
    }
}
#endif
