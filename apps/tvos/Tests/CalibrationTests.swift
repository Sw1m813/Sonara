// Offline only. No audio sessions, devices or sample files are used.
import Foundation

@main
struct CalibrationTests {
    static func main() throws {
        for rate in [44_100.0, 48_000.0, 96_000.0] {
            let sweep = try CalibrationSweep(sampleRate: rate)
            let signal = sweep.signal
            precondition(signal.allSatisfy { abs($0) < 0.0631 })
            let delay = Int(1.153 * rate)
            let received = [Float](repeating: 0, count: delay) + signal.map { -0.5 * $0 }
            let flat = try sweep.analyze(received)
            precondition(flat.curveDB.count == 64 && flat.curveDB.allSatisfy { abs($0) < 0.01 })
            precondition(flat.snrDB == 120)
            print("Flat response, inverted polarity, delayed microphone @ \(rate) Hz passed")
        }
        let sweep = try CalibrationSweep(sampleRate: 48_000)
        let signal = sweep.signal

        // Controlled bass resonance, with a second-order peaking filter at 120 Hz.
        var resonance = signal
        let frequency = 2 * Double.pi * 120 / 48_000
        let alpha = sin(frequency) / 4
        let a = pow(10.0, 6.0 / 40.0)
        var v1 = 0.0, v2 = 0.0
        for i in resonance.indices {
            let v0 = (Double(signal[i]) + 2 * cos(frequency) * v1 - (1 - alpha / a) * v2) / (1 + alpha / a)
            resonance[i] = Float((1 + alpha * a) * v0 - 2 * cos(frequency) * v1 + (1 - alpha * a) * v2)
            v2 = v1
            v1 = v0
        }
        let measured = try sweep.analyze(resonance)
        let peak = measured.curveDB.max()!
        let hz = RoomMeasurement.frequencies[measured.curveDB.firstIndex(of: peak)!]
        precondition((110...130).contains(hz) && (5...7).contains(peak))
        precondition(measured.bands.contains { (105...135).contains($0.hz) && $0.gainDB < 0 })
        print("120 Hz +6 dB resonance measured as \(hz) Hz \(peak) dB and attenuated")

        func reject(_ reason: CalibrationFailure, _ samples: [Float]) throws {
            do {
                _ = try sweep.analyze(samples)
                fatalError("Invalid input accepted: \(reason)")
            } catch let error as CalibrationFailure {
                precondition(error == reason, "Expected \(reason), got \(error)")
            }
        }
        var invalid = signal
        invalid[0] = .nan
        try reject(.dropped, invalid)
        invalid[0] = 0.99
        try reject(.clipped, invalid)
        try reject(.dropped, Array(signal.prefix(280_000)))
        try reject(.sync, [Float](repeating: 0, count: signal.count))
        invalid = signal
        for i in 12_000..<55_000 { invalid[i] = sin(Float(i)) * 0.02 }
        try reject(.noisy, invalid)
        invalid = signal
        for i in 96_000..<108_000 { invalid[i] *= 2 }
        try reject(.gain, invalid)
        invalid = signal
        invalid.removeSubrange(150_000..<153_000)
        try reject(.sync, invalid)
        invalid = signal
        for i in 132_000..<300_000 { invalid[i] = 0.05 * sin(Float(i) * 0.125) }
        try reject(.sync, invalid)
        invalid = signal
        for i in 218_000..<236_000 { invalid[i] = 0 }
        try reject(.sync, invalid)
        print("Invalid, clipped, truncated, silent, noisy, AGC and timing rejection passed")
    }
}
