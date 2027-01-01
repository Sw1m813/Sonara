// Renders the app's actual sample and graph silently on a Mac.
import AVFAudio
import Foundation

@main
struct PlaybackTests {
    @MainActor
    static func main() async throws {
        let demo = URL(fileURLWithPath: "SonaraTV/AfterTheTide.mp3")
        let graph = try PlaybackGraph(url: demo)
        precondition(abs(graph.duration - 48) < 0.1)
        precondition(!graph.isStreaming && graph.streamFailure == nil && !graph.buffering)
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        try graph.engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096)!
        let plan = RoomSettings(enabled: true, placement: .corner, tone: .vocal, reduceBass: true).plan
        func segment(_ offset: Double, bypass: Bool) throws -> [Float] {
            graph.apply(plan, bypass: bypass)
            try graph.play(from: offset) {}
            defer { graph.stop() }
            var samples = [Float]()
            for _ in 0..<18 {
                let status = try graph.engine.renderOffline(4096, to: buffer)
                precondition(status == .success && buffer.frameLength == 4096)
                samples += UnsafeBufferPointer(start: buffer.floatChannelData![0], count: 4096)
            }
            precondition(samples.allSatisfy { $0.isFinite && abs($0) < 1 })
            precondition(samples.contains { abs($0) > 0.01 })
            precondition(abs(graph.position - (offset + 1.536)) < 0.12)
            return samples
        }
        let raw = try segment(14, bypass: true)
        let processed = try segment(14, bypass: false)
        let rawAgain = try segment(14, bypass: true)
        let seeked = try segment(32, bypass: false)
        func delta(_ lhs: [Float], _ rhs: [Float]) -> Double {
            let items = zip(lhs.dropFirst(8192), rhs.dropFirst(8192))
            return sqrt(items.reduce(0.0) { $0 + pow(Double($1.0 - $1.1), 2) } / Double(lhs.count - 8192))
        }
        let change = delta(raw, processed)
        let restore = delta(raw, rawAgain)
        print(String(format: "48 s MP3, seek, stop/restart. EQ RMS delta %.6f and bypass repeat delta %.6f.", change, restore))
        precondition(change > 0.002 && restore < 0.0001 && delta(seeked, processed) > 0.01)
        for channels in [1, 2] { try await streaming(channels: channels, format: format, plan: plan) }
    }

    @MainActor
    final class Completions {
        var names: [String] = []
        func mark(_ name: String) -> @Sendable () -> Void {
            { Task { @MainActor in self.names.append(name) } }
        }
    }

    @MainActor
    static func streaming(channels: Int, format: AVAudioFormat, plan: RoomPlan) async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let block = 1024, blocks = 96
        let total = block * blocks
        // The transfer layer validates and owns the header. Fill its slot with
        // nonzero bytes to catch any accidental read before the first frame.
        try Data(repeating: 0x7f, count: 44).write(to: url)
        let writer = try FileHandle(forWritingTo: url)
        defer { try? writer.close() }
        try writer.seekToEnd()
        var written = 0
        func append(through end: Int) throws {
            for index in written..<end {
                var samples = [Int16](repeating: 0, count: block * channels)
                samples[64 * channels] = Int16(4096 + 64 * index).littleEndian
                if channels == 2 { samples[129] = (-2048 as Int16).littleEndian }
                try samples.withUnsafeBytes { try writer.write(contentsOf: Data($0)) }
            }
            written = end
        }
        let stream = try PlaybackGraph(pcmURL: url, channels: channels, totalFrames: total)
        try stream.engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: AVAudioFrameCount(block))
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(block))!
        let completed = Completions()
        stream.apply(plan, bypass: true)
        func time(_ index: Int) -> Double { Double(index * block) / 48_000 }
        func announce(_ index: Int, final: Bool = false) throws {
            try stream.updateStream(availableFrames: index * block, complete: final)
        }
        func render(_ expected: Int?) throws {
            let result = try stream.engine.renderOffline(AVAudioFrameCount(block), to: buffer)
            precondition(result == .success && buffer.frameLength == AVAudioFrameCount(block))
            let left = UnsafeBufferPointer(start: buffer.floatChannelData![0], count: block)
            let right = UnsafeBufferPointer(start: buffer.floatChannelData![1], count: block)
            if let expected {
                let amplitude = Float(4096 + 64 * expected) / 32768
                precondition(abs(left[64] - amplitude) < 0.0001, "Block \(expected) has sample \(left[64])")
                precondition(abs(right[64] - (channels == 1 ? amplitude : -0.0625)) < 0.0001)
                precondition(left.enumerated().allSatisfy { $0.offset == 64 || abs($0.element) < 0.0001 })
            } else {
                precondition(left.allSatisfy { abs($0) < 0.0001 } && right.allSatisfy { abs($0) < 0.0001 })
            }
        }
        func settle() async throws { try await Task.sleep(nanoseconds: 5_000_000) }

        precondition(stream.isStreaming && stream.streamFailure == nil && stream.duration == time(blocks))
        precondition((try? announce(1)) == nil)
        try append(through: 3)
        try announce(2)
        precondition((try? announce(1)) == nil && (try? announce(2, final: true)) == nil)
        try stream.play(from: 0, completion: completed.mark("stale"))
        try render(0)
        try render(1)
        // Block two already exists on disk, but the writer has not committed it.
        for _ in 0..<4 { try render(nil) }
        // In the stereo pass publish more data before the queued render
        // callbacks can run. Neither ordering may advance the media clock.
        if channels == 1 { try await settle() }
        precondition(stream.buffering && stream.position == time(2) && stream.engine.isRunning)
        try announce(3)
        try await settle()
        precondition(!stream.buffering && abs(stream.position - time(2)) < 1 / 48_000)
        try render(2)
        try render(nil)
        try await settle()
        let saved = stream.position
        precondition(stream.buffering && saved == time(3) && completed.names.isEmpty)
        stream.stop()
        try append(through: 8)
        try announce(8)
        precondition(!stream.buffering && !stream.engine.isRunning && stream.position == saved)
        try stream.play(from: saved, completion: completed.mark("paused"))
        try render(3)
        // Seek ahead while buffers from the previous request are still pending.
        try stream.play(from: time(12), completion: completed.mark("seek"))
        for _ in 0..<4 { try render(nil) }
        try await settle()
        precondition(stream.buffering && stream.position == time(12) && completed.names.isEmpty)
        try append(through: blocks)
        try announce(blocks)
        try render(12)
        try stream.play(from: time(blocks - 1), completion: completed.mark("first"))
        try render(blocks - 1)
        try render(nil)
        try await settle()
        precondition(stream.buffering && stream.position == stream.duration && completed.names.isEmpty)
        try announce(blocks, final: true)
        try await settle()
        precondition(completed.names == ["first"] && !stream.buffering)
        // A stop after the final render but before its callback wins.
        try stream.play(from: time(blocks - 1), completion: completed.mark("cancelled"))
        try render(blocks - 1)
        try render(nil)
        stream.stop()
        try await settle()
        precondition(completed.names == ["first"] && !stream.engine.isRunning)
        // Completion state persists across pause/restart. More than one full
        // prefetch window must play without another network update.
        stream.stop()
        try stream.play(from: 0, completion: completed.mark("second"))
        for index in 0..<blocks {
            try render(index)
            if index % 8 == 7 { try await settle() }
        }
        try render(nil)
        try await settle()
        precondition(completed.names == ["first", "second"])
        stream.stop()
        // The entire file must not have been copied to memory up front.
        // Truncate only our private fixture after the first prefetch window.
        try stream.play(from: 0, completion: completed.mark("truncated"))
        try writer.truncate(atOffset: 44)
        for index in 0..<9 { try render(index) }
        try await settle()
        precondition(stream.streamFailure != nil && !stream.engine.isRunning)
        precondition(completed.names == ["first", "second"])
        print("Streaming \(channels)ch PCM: bounded reads, starvation, resume, seek and verified end passed.")
    }
}
