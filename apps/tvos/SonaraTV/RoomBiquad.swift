// SPDX-License-Identifier: GPL-3.0-or-later
import AudioToolbox
import CoreAudio
import CoreAudioTypes
import Foundation

/// One Audio EQ Cookbook biquad section. Coefficients match
/// `RoomBand.responseDB` exactly, so the MTAudioProcessingTap path used for
/// direct playback applies the same room correction as AVAudioUnitEQ.
struct RoomBiquad: Equatable {
    let b0: Double
    let b1: Double
    let b2: Double
    let a1: Double
    let a2: Double

    init(_ band: RoomBand, sampleRate: Double) {
        let a = pow(10, band.gainDB / 40)
        let w0 = 2 * Double.pi * band.hz / sampleRate
        let cw = cos(w0), sw = sin(w0)
        let alpha = sw / (2 * band.q)
        let b0: Double, b1: Double, b2: Double
        let a0: Double, a1: Double, a2: Double
        switch band.kind {
        case .peak:
            b0 = 1 + alpha * a
            b1 = -2 * cw
            b2 = 1 - alpha * a
            a0 = 1 + alpha / a
            a1 = -2 * cw
            a2 = 1 - alpha / a
        case .highPass:
            b0 = (1 + cw) / 2
            b1 = -(1 + cw)
            b2 = (1 + cw) / 2
            a0 = 1 + alpha
            a1 = -2 * cw
            a2 = 1 - alpha
        case .lowShelf:
            let sA = sqrt(a)
            b0 = a * ((a + 1) - (a - 1) * cw + 2 * sA * alpha)
            b1 = 2 * a * ((a - 1) - (a + 1) * cw)
            b2 = a * ((a + 1) - (a - 1) * cw - 2 * sA * alpha)
            a0 = (a + 1) + (a - 1) * cw + 2 * sA * alpha
            a1 = -2 * ((a - 1) + (a + 1) * cw)
            a2 = (a + 1) + (a - 1) * cw - 2 * sA * alpha
        case .highShelf:
            let sA = sqrt(a)
            b0 = a * ((a + 1) + (a - 1) * cw + 2 * sA * alpha)
            b1 = -2 * a * ((a - 1) + (a + 1) * cw)
            b2 = a * ((a + 1) + (a - 1) * cw - 2 * sA * alpha)
            a0 = (a + 1) - (a - 1) * cw + 2 * sA * alpha
            a1 = 2 * ((a - 1) - (a + 1) * cw)
            a2 = (a + 1) - (a - 1) * cw - 2 * sA * alpha
        }
        self.b0 = b0 / a0
        self.b1 = b1 / a0
        self.b2 = b2 / a0
        self.a1 = a1 / a0
        self.a2 = a2 / a0
    }

    /// Magnitude response in dB at `frequency` for a given sample rate.
    func magnitudeDB(at frequency: Double, sampleRate: Double) -> Double {
        let w = 2 * Double.pi * frequency / sampleRate
        let c1 = cos(w), s1 = -sin(w)
        let c2 = cos(2 * w), s2 = -sin(2 * w)
        let nr = b0 + b1 * c1 + b2 * c2
        let ni = b1 * s1 + b2 * s2
        let dr = 1 + a1 * c1 + a2 * c2
        let di = a1 * s1 + a2 * s2
        return 10 * log10(max(1e-12, (nr * nr + ni * ni) / (dr * dr + di * di)))
    }
}

/// Room-EQ cascade shared between the main actor and the audio tap's render
/// thread. Parameter changes are prepared off the render thread; the tap only
/// copies the already-built sections and resets its own delay state.
final class RoomFilter: @unchecked Sendable {
    static let maxChannels = 8

    private struct Settings {
        var sections: [RoomBiquad] = []
        var gain: Float = 1
    }

    private let lock = NSLock()
    private var pendingPlan: RoomPlan
    private var pendingBypass: Bool
    private var settings = Settings()
    private var version = 0
    private var sampleRate = 48_000.0

    // Render-thread state. Only read or written from the audio tap callbacks.
    private var appliedVersion = -1
    private var sections: [RoomBiquad] = []
    private var gain: Float = 1
    private var supported = false
    private var delay: [Double] = []

    init(plan: RoomPlan, bypass: Bool) {
        pendingPlan = plan
        pendingBypass = bypass
        rebuild()
    }

    /// Called from the main actor when the room plan or bypass changes.
    func update(plan: RoomPlan, bypass: Bool) {
        lock.lock()
        pendingPlan = plan
        pendingBypass = bypass
        rebuild()
        lock.unlock()
    }

    /// Called from the tap's prepare callback with the decoded PCM format.
    func prepare(format: AudioStreamBasicDescription) {
        let linear = format.mFormatID == kAudioFormatLinearPCM
        let float = (format.mFormatFlags & kAudioFormatFlagIsFloat) != 0 && format.mBitsPerChannel == 32
        lock.lock()
        sampleRate = max(8_000, min(384_000, format.mSampleRate))
        rebuild()
        lock.unlock()
        supported = linear && float
        delay = [Double](repeating: 0, count: Self.maxChannels * RoomPlan.capacity * 2)
        appliedVersion = -1
    }

    func unprepare() {
        supported = false
        appliedVersion = -1
        sections = []
        for index in delay.indices { delay[index] = 0 }
    }

    private func rebuild() {
        let active = pendingPlan.isActive && !pendingBypass
        settings.sections = active
            ? pendingPlan.bands.prefix(RoomPlan.capacity).map { RoomBiquad($0, sampleRate: sampleRate) }
            : []
        settings.gain = active ? Float(pow(10, pendingPlan.preampDB / 20)) : 1
        version &+= 1
    }

    private func sync() {
        lock.lock()
        if appliedVersion != version {
            appliedVersion = version
            sections = settings.sections
            gain = settings.gain
            for index in delay.indices { delay[index] = 0 }
        }
        lock.unlock()
    }

    /// Processes decoded Float32 PCM in place. The buffer list comes directly
    /// from `MTAudioProcessingTapGetSourceAudio`; non-float formats pass through.
    func process(frames: Int, bufferList: UnsafeMutablePointer<AudioBufferList>) {
        guard frames > 0, supported else { return }
        sync()
        let list = UnsafeMutableAudioBufferListPointer(bufferList)
        if list.count == 1 {
            let channels = Int(list[0].mNumberChannels)
            guard let data = list[0].mData?.assumingMemoryBound(to: Float.self), channels > 0 else { return }
            runInterleaved(data, channels: channels, frames: frames)
        } else {
            for channel in 0..<min(list.count, Self.maxChannels) {
                guard let data = list[channel].mData?.assumingMemoryBound(to: Float.self) else { continue }
                run(data, channel: channel, frames: frames)
            }
        }
    }

    private func run(_ samples: UnsafeMutablePointer<Float>, channel: Int, frames: Int) {
        let count = sections.count
        let base = channel * RoomPlan.capacity * 2
        let outputGain = gain
        if count == 0 {
            if outputGain != 1 {
                for frame in 0..<frames { samples[frame] *= outputGain }
            }
            return
        }
        for frame in 0..<frames {
            var sample = Double(samples[frame] * outputGain)
            for index in 0..<count {
                let section = sections[index]
                let offset = base + index * 2
                let output = section.b0 * sample + delay[offset]
                delay[offset] = section.b1 * sample - section.a1 * output + delay[offset + 1]
                delay[offset + 1] = section.b2 * sample - section.a2 * output
                sample = output
            }
            samples[frame] = Float(sample)
        }
    }

    private func runInterleaved(_ data: UnsafeMutablePointer<Float>, channels: Int, frames: Int) {
        let count = sections.count
        if count == 0 {
            if gain != 1 {
                for index in 0..<(frames * channels) { data[index] *= gain }
            }
            return
        }
        let outputGain = gain
        for channel in 0..<min(channels, Self.maxChannels) {
            let base = channel * RoomPlan.capacity * 2
            for frame in 0..<frames {
                let pointer = data + frame * channels + channel
                var sample = Double(pointer.pointee * outputGain)
                for index in 0..<count {
                    let section = sections[index]
                    let offset = base + index * 2
                    let output = section.b0 * sample + delay[offset]
                    delay[offset] = section.b1 * sample - section.a1 * output + delay[offset + 1]
                    delay[offset + 1] = section.b2 * sample - section.a2 * output
                    sample = output
                }
                pointer.pointee = Float(sample)
            }
        }
    }
}
