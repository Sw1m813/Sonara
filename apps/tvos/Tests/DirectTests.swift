// SPDX-License-Identifier: GPL-3.0-or-later
// Compile with SonaraTV/RoomAcoustics.swift, RoomMeasurement.swift, RoomBiquad.swift.
// Pure DSP checks: no audio device, network or microphone.
import AudioToolbox
import CoreAudio
import Foundation

@main
struct DirectTests {
    static func main() {
        checkBiquad()
        checkFilter()
        print("Direct playback room EQ biquad and tap PCM processing passed.")
    }

    // Mirrors RoomBand.responseDB at an arbitrary sample rate. RoomBand's own
    // helper is fixed to Sonara's 48 kHz reference rate.
    static func referenceDB(_ band: RoomBand, at frequency: Double, sampleRate: Double) -> Double {
        let half = sampleRate / 2
        let w0 = Double.pi * band.hz / half
        let w = Double.pi * max(10, min(half - 10, frequency)) / half
        let c0 = cos(w0), c = cos(w)
        let real = c - c0
        let imag = sin(w0) * sin(w) / (2 * band.q)
        let a = pow(10, band.gainDB / 40)
        func square(_ x: Double) -> Double { x * x }
        let ratio: Double
        switch band.kind {
        case .peak:
            ratio = (square(real) + square(imag * a)) / (square(real) + square(imag / a))
        case .highPass:
            ratio = square((1 + c0) * (c - 1) / 2) / (square(real) + square(imag))
        case .highShelf, .lowShelf:
            let p = (a + 1) * real
            let r = (band.kind == .lowShelf ? 1.0 : -1.0) * (a - 1) * (1 - c * c0)
            let d = 4 * a * square(imag)
            ratio = square(a) * (square(p + r) + d) / (square(p - r) + d)
        }
        return 10 * log10(max(1e-12, ratio))
    }

    static func checkBiquad() {
        let kinds: [(RoomBand.Kind, Double)] = [(.peak, 6), (.peak, -7.5), (.highPass, 0),
                                                (.lowShelf, -5.2), (.highShelf, 3.1)]
        for (kind, gain) in kinds {
            for sampleRate in [44_100.0, 48_000.0, 96_000.0] {
                for hz in [55.0, 120.0, 1_000.0, 9_000.0] where hz < sampleRate / 2 {
                    let band = RoomBand(hz, gain, 1.1, kind)
                    let section = RoomBiquad(band, sampleRate: sampleRate)
                    for frequency in [20.0, 100.0, 500.0, 1_000.0, 4_000.0, 12_000.0, 18_000.0]
                        where frequency < sampleRate / 2 {
                        let want = referenceDB(band, at: frequency, sampleRate: sampleRate)
                        let got = section.magnitudeDB(at: frequency, sampleRate: sampleRate)
                        precondition(abs(want - got) < 1e-6, "\(kind) \(hz) \(frequency) \(want) \(got)")
                    }
                }
            }
        }
        // At Sonara's reference rate the biquad matches the published response.
        let plan = RoomSettings(enabled: true, placement: .corner, tone: .vocal, reduceBass: true).plan
        precondition(plan.isActive && !plan.bands.isEmpty)
        for band in plan.bands {
            let section = RoomBiquad(band, sampleRate: 48_000)
            for frequency in [30.0, 100.0, 1_000.0, 8_000.0, 16_000.0] {
                precondition(abs(section.magnitudeDB(at: frequency, sampleRate: 48_000)
                    - band.responseDB(at: frequency)) < 1e-6)
            }
        }
    }

    static func format(channels: Int, interleaved: Bool, sampleRate: Double) -> AudioStreamBasicDescription {
        let bytes = 4 * (interleaved ? channels : 1)
        var flags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked
        if !interleaved { flags |= kAudioFormatFlagIsNonInterleaved }
        return AudioStreamBasicDescription(
            mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: flags,
            mBytesPerPacket: UInt32(bytes), mFramesPerPacket: 1, mBytesPerFrame: UInt32(bytes),
            mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 32, mReserved: 0)
    }

    static func sine(frequency: Double, frames: Int, sampleRate: Double, phase: Double = 0) -> [Float] {
        (0..<frames).map { Float(sin(phase + 2 * Double.pi * frequency * Double($0) / sampleRate)) }
    }

    static func rms(_ samples: [Float], from: Int) -> Double {
        sqrt(samples[from...].reduce(0.0) { $0 + Double($1 * $1) } / Double(samples.count - from))
    }

    /// Runs the filter over separate channel arrays and returns the output.
    static func run(_ filter: RoomFilter, channels: [[Float]]) -> [[Float]] {
        let frames = channels[0].count
        let raw = UnsafeMutablePointer<Float>.allocate(capacity: frames * channels.count)
        defer { raw.deallocate() }
        let list = AudioBufferList.allocate(maximumBuffers: channels.count)
        list.count = channels.count
        for (index, channel) in channels.enumerated() {
            precondition(channel.count == frames)
            let pointer = UnsafeMutableBufferPointer(start: raw + index * frames, count: frames)
            pointer.baseAddress!.update(from: channel, count: frames)
            list[index] = AudioBuffer(pointer, numberOfChannels: 1)
        }
        filter.process(frames: frames, bufferList: list.unsafeMutablePointer)
        return (0..<channels.count).map { index in
            Array(UnsafeBufferPointer(start: raw + index * frames, count: frames))
        }
    }

    static func checkFilter() {
        let sampleRate = 48_000.0
        let frames = 48_000
        let plan = RoomSettings(enabled: true, placement: .corner, tone: .vocal, reduceBass: true).plan
        precondition(plan.isActive)

        // Bypass and an inactive plan pass the PCM through bit-for-bit.
        let original = sine(frequency: 1_000, frames: frames, sampleRate: sampleRate)
        let bypassed = RoomFilter(plan: plan, bypass: true)
        bypassed.prepare(format: format(channels: 1, interleaved: false, sampleRate: sampleRate))
        precondition(run(bypassed, channels: [original])[0] == original)
        let silent = RoomFilter(plan: RoomSettings().plan, bypass: false)
        silent.prepare(format: format(channels: 1, interleaved: false, sampleRate: sampleRate))
        precondition(run(silent, channels: [original])[0] == original)

        // The active cascade matches RoomPlan.outputDB at a test frequency,
        // including the preamp gain.
        let frequency = 1_000.0
        let tone = sine(frequency: frequency, frames: frames, sampleRate: sampleRate)
        let filter = RoomFilter(plan: plan, bypass: false)
        filter.prepare(format: format(channels: 1, interleaved: false, sampleRate: sampleRate))
        let processed = run(filter, channels: [tone])[0]
        let measured = 20 * log10(rms(processed, from: 24_000) / rms(tone, from: 24_000))
        let expected = plan.outputDB(at: frequency)
        precondition(abs(measured - expected) < 0.03, "EQ gain \(measured) dB, expected \(expected) dB")

        // Stereo channels are independent, and the interleaved layout yields
        // the same result as the non-interleaved one used by the tap.
        let left = sine(frequency: 220, frames: frames, sampleRate: sampleRate)
        let right = sine(frequency: 3_300, frames: frames, sampleRate: sampleRate, phase: 0.4)
        let stereoFormat = format(channels: 2, interleaved: false, sampleRate: sampleRate)
        let planarFilter = RoomFilter(plan: plan, bypass: false)
        planarFilter.prepare(format: stereoFormat)
        let planar = run(planarFilter, channels: [left, right])

        let interleavedFilter = RoomFilter(plan: plan, bypass: false)
        interleavedFilter.prepare(format: format(channels: 2, interleaved: true, sampleRate: sampleRate))
        var interleaved = [Float](repeating: 0, count: frames * 2)
        for frame in 0..<frames {
            interleaved[frame * 2] = left[frame]
            interleaved[frame * 2 + 1] = right[frame]
        }
        let list = AudioBufferList.allocate(maximumBuffers: 1)
        list.count = 1
        interleaved.withUnsafeMutableBufferPointer { pointer in
            list[0] = AudioBuffer(pointer, numberOfChannels: 2)
            interleavedFilter.process(frames: frames, bufferList: list.unsafeMutablePointer)
        }
        for frame in stride(from: 0, to: frames, by: 37) {
            precondition(abs(interleaved[frame * 2] - planar[0][frame]) < 1e-5)
            precondition(abs(interleaved[frame * 2 + 1] - planar[1][frame]) < 1e-5)
        }
        precondition(planar[0] != planar[1])

        // Switching the room plan during playback takes effect on the next
        // buffer and resets the filter state cleanly.
        let other = RoomSettings(enabled: true, placement: .freeStanding).plan
        planarFilter.update(plan: other, bypass: false)
        let switched = run(planarFilter, channels: [left])[0]
        let freshFilter = RoomFilter(plan: other, bypass: false)
        freshFilter.prepare(format: stereoFormat)
        let fresh = run(freshFilter, channels: [left])[0]
        for frame in stride(from: 0, to: frames, by: 53) {
            precondition(abs(switched[frame] - fresh[frame]) < 1e-4)
        }
        planarFilter.update(plan: plan, bypass: true)
        precondition(run(planarFilter, channels: [left])[0] == left)

        // A 44.1 kHz stream uses the same coefficients at its own sample rate.
        let rate = 44_100.0
        let band = RoomBand(1_000, 4, 1.1, .peak)
        let section = RoomBiquad(band, sampleRate: rate)
        precondition(abs(section.magnitudeDB(at: 1_000, sampleRate: rate)
            - referenceDB(band, at: 1_000, sampleRate: rate)) < 1e-6)
        print("48 kHz and 44.1 kHz biquad fixtures passed.")
    }
}
