// SPDX-License-Identifier: GPL-3.0-or-later
// From apps/tvos, use swiftc -swift-version 5 with these inputs:
//   SonaraTV/RoomAcoustics.swift SonaraTV/RoomMeasurement.swift Tests/RoomTests.swift
// Add -D ROOM_OFFLINE SonaraTV/RoomEQ.swift for macOS AVAudioEngine checks.

import Foundation
#if ROOM_OFFLINE
import AVFAudio
#endif

@main
struct RoomTests {
    static func main() throws {
        let defaults = RoomSettings()
        precondition(!defaults.enabled && !defaults.plan.isActive && defaults.plan.preampDB == 0)
        var room = RoomSettings(enabled: true, strength: 1)
        precondition(room.plan.bands.count == 5 && room.plan.bands[0].kind == .highPass)
        precondition(room.plan.responseDB(at: 30) < -12)
        precondition(room.plan.responseDB(at: 2_400) > 2)
        room.placement = .nearWall
        precondition(room.plan.bands.first == RoomBand(110, -2.8, 1))
        room.strength = 0.5
        precondition(room.plan.bands.first == RoomBand(110, -1.4, 1))
        room.tone = .night
        room.enhanceDialogue = true
        room.reduceBass = true
        room.strength = 0
        precondition(!room.plan.isActive && room.plan.outputDB(at: 2_400) == 0)

        for placement in RoomPlacement.allCases {
            for tone in RoomTone.allCases {
                let plan = RoomSettings(enabled: true, placement: placement, tone: tone, strength: 1,
                                        reduceBass: true, enhanceDialogue: true,
                                        bassTrimDB: 3, clarityDB: 4).plan
                precondition(plan.isActive && plan.bands.count <= RoomPlan.capacity)
                precondition(plan.preampDB < -4)
                for i in 0...500 {
                    let hz = 20 * pow(1_000.0, Double(i) / 500)
                    precondition(plan.outputDB(at: hz) < -0.4)
                }
            }
        }

        let grid = RoomMeasurement.frequencies
        let target = grid.map { max(-3.5, min(2.5, -0.7 * log2($0 / 1_000))) }
        let ideal = try RoomMeasurement(curveDB: target, snrDB: 50)
        precondition(ideal.bands.isEmpty)
        precondition(!RoomSettings(enabled: true, measurement: ideal).plan.isActive)
        var extreme = target
        extreme[27] -= 20
        extreme[42] += 25
        let guarded = try RoomMeasurement(curveDB: extreme, snrDB: 50)
        precondition(guarded.bands.allSatisfy { $0.gainDB <= 0 })
        let limited = RoomSettings(enabled: true, strength: 1, measurement: guarded).plan
        precondition(grid.allSatisfy { (-9.05...3.05).contains(limited.responseDB(at: $0)) })
        let peaks = [RoomBand(140, 6.5, 3), RoomBand(360, 5, 2.2)]
        var curve = target
        for i in grid.indices {
            curve[i] += peaks.reduce(0) { $0 + $1.responseDB(at: grid[i]) }
            if grid[i] < 100 { curve[i] = -15 }
        }
        precondition((try? RoomMeasurement(curveDB: [], snrDB: 45)) == nil)
        precondition((try? RoomMeasurement(curveDB: curve, snrDB: 24)) == nil)
        precondition((try? RoomMeasurement(curveDB: curve, snrDB: .infinity)) == nil)
        precondition((try? RoomMeasurement(curveDB: [.nan] + curve.dropFirst(), snrDB: 42)) == nil)
        let measured = try RoomMeasurement(curveDB: curve, snrDB: 45)
        precondition((90...100).contains(measured.rolloffHz))
        precondition((1...9).contains(measured.bands.count))
        for band in measured.bands {
            precondition((80...8_000).contains(band.hz) && (-4...3).contains(band.gainDB))
            if band.gainDB > 0 { precondition(band.hz >= measured.rolloffHz && band.q <= 2) }
        }
        var calibrated = RoomSettings(enabled: true, strength: 1, measurement: measured)
        let plan = calibrated.plan
        precondition(plan.bands == measured.bands)
        var before = 0.0, after = 0.0
        for i in grid.indices where (100...2_000).contains(grid[i]) {
            let error = curve[i] - target[i]
            before += error * error
            let corrected = error + plan.responseDB(at: grid[i])
            after += corrected * corrected
        }
        precondition(sqrt(after / before) < 0.4)
        let data = try JSONEncoder().encode(calibrated)
        let restored = try JSONDecoder().decode(RoomSettings.self, from: data)
        precondition(restored == calibrated)
        calibrated.placement = .corner
        precondition(calibrated.measurement == nil)
        print(String(format: "Room tests passed. Simulated response RMS error reduced by %.1f%%.",
                     100 * (1 - sqrt(after / before))))

        #if ROOM_OFFLINE
        try render(measured: measured)
        #endif
    }

    #if ROOM_OFFLINE
    /// Send an isolated impulse through the actual node, then measure its
    /// transfer function without opening the microphone or playing a sound.
    static func render(measured: RoomMeasurement) throws {
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let eq = AVAudioUnitEQ(numberOfBands: RoomPlan.capacity)
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        engine.attach(player)
        engine.attach(eq)
        func connect(_ source: AVAudioNode, to target: AVAudioNode) throws {
            #if compiler(>=6.4)
            if #available(macOS 27, tvOS 27, *) {
                try engine.connectNode(source, to: target, format: format)
            } else {
                engine.connect(source, to: target, format: format)
            }
            #else
            engine.connect(source, to: target, format: format)
            #endif
        }
        try connect(player, to: eq)
        try connect(eq, to: engine.mainMixerNode)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4_000)
        let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000)!
        input.frameLength = 48_000
        for channel in 0..<2 {
            input.floatChannelData![channel].update(repeating: 0, count: 48_000)
            input.floatChannelData![channel][12_000] = 0.25
        }
        let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_000)!
        try engine.start()
        defer { engine.stop() }
        player.scheduleBuffer(input, at: nil, options: .loops)
        #if compiler(>=6.4)
        if #available(macOS 27, tvOS 27, *) {
            try player.playAudio()
        } else {
            player.play()
        }
        #else
        player.play()
        #endif
        let tv = RoomSettings(enabled: true, strength: 1).plan
        let corner = RoomSettings(enabled: true, placement: .corner, tone: .vocal, strength: 1,
                                  reduceBass: true, enhanceDialogue: true).plan
        let fitted = RoomSettings(enabled: true, strength: 1, measurement: measured).plan
        for (plan, bypass) in [(tv, false), (corner, false), (corner, true),
                               (fitted, false), (RoomSettings().plan, false)] {
            plan.apply(to: eq, bypass: bypass)
            let active = bypass ? 0 : plan.bands.count
            precondition(eq.bands.filter { !$0.bypass }.count == active)
            var samples: [Float] = []
            for _ in 0..<12 {
                let status = try engine.renderOffline(4_000, to: output)
                precondition(status == .success && output.frameLength == 4_000)
                samples += UnsafeBufferPointer(start: output.floatChannelData![0], count: 4_000)
            }
            var largestError = 0.0
            for hz in [30.0, 85, 140, 220, 360, 1_000, 2_400, 8_500, 14_000] {
                var real = 0.0, imaginary = 0.0
                for (i, sample) in samples.enumerated() {
                    let angle = Double.pi * hz * Double(i) / 24_000
                    real += Double(sample) * cos(angle)
                    imaginary -= Double(sample) * sin(angle)
                }
                let db = 20 * log10(hypot(real, imaginary) / 0.25)
                let predicted = bypass ? 0 : plan.outputDB(at: hz)
                precondition(db.isFinite && db < 0.05)
                largestError = max(largestError, abs(predicted - db))
            }
            print(String(format: "Offline EQ: %d bands, maximum deviation %.3f dB.", active, largestError))
            precondition(largestError < (active == 0 ? 0.01 : 0.8))
        }
    }
    #endif
}
