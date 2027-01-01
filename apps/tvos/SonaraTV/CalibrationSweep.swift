// SPDX-License-Identifier: GPL-3.0-or-later
// Adapted from Sonara's room_calibration_dsp.dart (Copyright 2026 Sw1m813).
import Accelerate
import Foundation

enum CalibrationFailure: String, LocalizedError {
    case microphone = "互通麦克风不可用，请重新选择 iPhone 或 iPad。"
    case permission = "请在 Apple TV 的隐私设置中允许 Sonara 使用麦克风。"
    case route = "音频设备已切换或不支持校准，请检查扬声器和麦克风。"
    case format = "麦克风无法提供完整频段，请使用 44.1 kHz 或更高采样率。"
    case dropped = "麦克风音频不完整，请检查连接后重试。"
    case clipped = "测量电平过高，请调低扬声器音量后重试。"
    case sync = "无法稳定识别测试音，请保持设备静止，检查音频连接后重试。"
    case noisy = "测试音与背景声的音量差太小，请在安静的环境中重试。"
    case gain = "麦克风电平变化过大，请关闭语音隔离等处理后重试。"
    case interrupted = "测量被打断，请重新开始。"
    var errorDescription: String? { rawValue }
}

/// Output a low-level logarithmic sweep. Two markers bracket it to reject
/// truncated or time-shifted wireless captures before fitting any filters.
struct CalibrationSweep {
    let sampleRate: Double
    let signal: [Float]
    private let marker: [Float]

    private func frame(_ seconds: Double) -> Int { Int((seconds * sampleRate).rounded()) }

    init(sampleRate: Double) throws {
        guard (44_100...96_000).contains(sampleRate) else { throw CalibrationFailure.format }
        self.sampleRate = sampleRate
        func index(_ seconds: Double) -> Int { Int((seconds * sampleRate).rounded()) }
        var signal = [Float](repeating: 0, count: index(7))
        let peak = pow(10.0, -24.0 / 20.0)

        func write(_ start: Double, _ duration: Double, _ frequency: Double,
                   to end: Double, fade: Double, gain: Double = 1) {
            let count = index(duration)
            let offset = index(start)
            let k = log(end / frequency) / duration
            for i in 0..<count {
                let t = Double(i) / sampleRate
                let phase = 2 * Double.pi * frequency * (k == 0 ? t : expm1(k * t) / k)
                let edge = Double(min(i, count - i - 1)) / sampleRate
                let window = 0.5 - 0.5 * cos(.pi * min(1.0, edge / fade))
                signal[offset + i] = Float(peak * gain * sin(phase) * window)
            }
        }

        write(1.6, 0.2, 800, to: 4_000, fade: 0.1)
        write(2, 0.25, 1_000, to: 1_000, fade: 0.015, gain: pow(10, -12.0 / 20))
        write(2.25, 0.25, 1_000, to: 1_000, fade: 0.015)
        write(2.75, 3.5, 20, to: 20_000, fade: 0.05)
        write(6.7, 0.2, 800, to: 4_000, fade: 0.1)
        self.signal = signal
        self.marker = Array(signal[index(1.6)..<(index(1.6) + index(0.2))])
    }

    private func locateMarker(in capture: [Float], at seconds: Double) throws -> Int {
        let start = frame(seconds - 0.2)
        let end = min(capture.count, frame(seconds + 2.4))
        guard end - start >= marker.count else { throw CalibrationFailure.dropped }
        // The marker tops out at 4 kHz. Decimate to >= 14 kHz for a coarse
        // search then refine at full rate to account for sub-stride offsets.
        let step = Int(sampleRate / 14_000)
        let coarse = stride(from: start, to: end, by: step).map { capture[$0] }
        let template = stride(from: 0, to: marker.count, by: step).map { marker[$0] }
        guard coarse.count > template.count else { throw CalibrationFailure.dropped }
        let scores = vDSP.correlate(coarse, withKernel: template)
        let candidate = start + Int(vDSP.indexOfMaximumMagnitude(scores).0) * step
        let first = max(start, candidate - step)
        let last = min(end, candidate + step + marker.count)
        guard last - first > marker.count else { throw CalibrationFailure.sync }
        let refined = vDSP.correlate(Array(capture[first..<last]), withKernel: marker)
        let (index, peak) = vDSP.indexOfMaximumMagnitude(refined)
        let offset = first + Int(index)
        let segment = Array(capture[offset..<(offset + marker.count)])
        let norm = Float(marker.count) * vDSP.rootMeanSquare(segment) * vDSP.rootMeanSquare(marker)
        guard norm > 0, peak / norm >= 0.10 else { throw CalibrationFailure.sync }
        return offset - frame(seconds)
    }

    func analyze(_ capture: [Float]) throws -> RoomMeasurement {
        guard capture.count >= frame(6.7), capture.allSatisfy(\.isFinite) else {
            throw CalibrationFailure.dropped
        }
        guard vDSP.maximumMagnitude(capture) < 0.944 else { throw CalibrationFailure.clipped }
        let lag = try locateMarker(in: capture, at: 1.6)
        let endLag = try locateMarker(in: capture, at: 6.7)
        guard abs(lag - endLag) <= frame(0.005), lag + frame(6.65) <= capture.count else {
            throw CalibrationFailure.sync
        }
        func portion(_ from: Double, _ to: Double) -> [Float] {
            Array(capture[(lag + frame(from))..<(lag + frame(to))])
        }
        func level(_ from: Double, _ to: Double) -> Double {
            20 * log10(max(1e-10, Double(vDSP.rootMeanSquare(portion(from, to)))))
        }

        let sweep = level(2.75, 6.25)
        let noise = level(0.25, 1.15)
        let snr = min(120, sweep - noise)
        guard sweep > -85, snr >= 25 else { throw CalibrationFailure.noisy }
        let step = level(2.29, 2.46) - level(2.04, 2.21)
        guard abs(step - 12) <= 1.5 else { throw CalibrationFailure.gain }

        // A wireless dropout or unrelated sound between valid markers could
        // otherwise be mistaken for an extreme room response. Check that the
        // energy migrates from low to high frequencies as the sweep proceeds.
        let probes = [250.0, 1_000.0, 4_000.0]
        for hz in probes {
            let t = 2.75 + 3.5 * log(hz / 20) / log(1_000)
            let pass = portion(t - 0.06, t + 0.06)
            let length = pass.count
            let filter = exp(-2 * Double.pi * hz / sampleRate)
            var low = 0.0, energy = 0.0
            for x in pass {
                low = filter * low + (1 - filter) * Double(x)
                energy += low * low
            }
            let rms = Double(vDSP.rootMeanSquare(pass))
            let fraction = energy / max(1e-18, Double(length) * rms * rms)
            guard (0.25...0.8).contains(fraction) else { throw CalibrationFailure.sync }
        }

        // Divide measured fractional-octave power by that of the emitted
        // sweep, including 400 ms for room decay. No absolute SPL is inferred.
        let recorded = portion(2.75, 6.65)
        let reference = Array(signal[frame(2.75)..<frame(6.65)])
        let count = 1 << Int(ceil(log2(Double(recorded.count))))
        let fft = try vDSP.DiscreteFourierTransform(count: count, direction: .forward,
                                                   transformType: .complexComplex, ofType: Float.self)
        func power(_ samples: [Float]) -> [Float] {
            let real = samples + [Float](repeating: 0, count: count - samples.count)
            let bins = fft.transform(real: real, imaginary: [Float](repeating: 0, count: count))
            return vDSP.add(vDSP.square(bins.real), vDSP.square(bins.imaginary))
        }
        let measured = power(recorded)
        let source = power(reference)
        let grid = RoomMeasurement.frequencies
        let curve = grid.map { hz -> Double in
            let octave = hz < 300 ? 12.0 : (hz < 2_000 ? 6.0 : 3.0)
            let factor = exp2(0.5 / octave)
            let center = hz * Double(count) / sampleRate
            let lower = max(1, Int(floor(center / factor)))
            let upper = min(count / 2, Int(ceil(center * factor)))
            let ratio = measured[lower...upper].reduce(0, +) / max(1e-12, source[lower...upper].reduce(0, +))
            return 10 * log10(max(1e-12, Double(ratio)))
        }
        let mid = grid.indices.filter { (250...1_500).contains(grid[$0]) }
        let mean = mid.reduce(0.0) { $0 + curve[$1] } / Double(mid.count)
        return try RoomMeasurement(curveDB: curve.map { $0 - mean }, snrDB: snr)
    }
}
