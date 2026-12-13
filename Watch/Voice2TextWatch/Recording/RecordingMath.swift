import Foundation

enum RecordingMath {
    /// "0:07", "1:23"
    static func elapsedString(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    /// Maps AVAudioRecorder average power (dBFS, about -160...0) to 0...1 for a meter.
    static func normalizedLevel(decibels: Float, floor: Float = -50) -> Float {
        guard decibels.isFinite else { return 0 }
        if decibels <= floor { return 0 }
        if decibels >= 0 { return 1 }
        return (decibels - floor) / -floor
    }
}
