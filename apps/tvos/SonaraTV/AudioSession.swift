import AVFAudio
import Foundation

/// Session changes can block on HDMI, AirPlay or a Continuity device. Serialize
/// them away from the focus and playback UI, including teardown on cancellation.
enum AudioSession {
    private static let queue = DispatchQueue(label: "SonaraTV.AudioSession", qos: .userInitiated)

    static func activate(measuring: Bool = false, airPlay: Bool = false) async throws {
        try Task.checkCancellation()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    let session = AVAudioSession.sharedInstance()
                    if measuring {
                        try session.setCategory(.playAndRecord, mode: .measurement, options: airPlay ? .allowAirPlay : [])
                    } else if session.category != .playback || session.mode != .default {
                        try session.setCategory(.playback, mode: .default)
                    }
                    try session.setActive(true)
                    continuation.resume()
                } catch { continuation.resume(throwing: error) }
            }
        }
        try Task.checkCancellation()
    }

    static func deactivate(afterMeasurement: Bool = false) {
        queue.async {
            let session = AVAudioSession.sharedInstance()
            if afterMeasurement { try? session.setPreferredInput(nil) }
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            if afterMeasurement { try? session.setCategory(.playback, mode: .default) }
        }
    }
}
