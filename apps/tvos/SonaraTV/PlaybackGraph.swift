import AVFAudio
import Foundation

extension AVAudioEngine {
    func link(_ source: AVAudioNode, to target: AVAudioNode, format: AVAudioFormat) throws {
        #if compiler(>=6.4)
        if #available(macOS 27, tvOS 27, *) {
            try connectNode(source, to: target, format: format)
        } else {
            connect(source, to: target, format: format)
        }
        #else
        connect(source, to: target, format: format)
        #endif
    }
}

extension AVAudioPlayerNode {
    func startPlayback() throws {
        #if compiler(>=6.4)
        if #available(macOS 27, tvOS 27, *) {
            try playAudio()
        } else {
            play()
        }
        #else
        play()
        #endif
    }
}

/// A single music path for the built-in sample and Connect files. Convert
/// before filtering so the EQ sees the reference sample rate at every input rate.
@MainActor
final class PlaybackGraph {
    private let file: AVAudioFile?
    private let stream: PCMStream?
    let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let converter = AVAudioMixerNode()
    private let equalizer = AVAudioUnitEQ(numberOfBands: RoomPlan.capacity)
    private var start: Double = 0
    private var generation = UUID()
    private var onEnd: (@Sendable () -> Void)?
    let duration: Double

    // At most eight 8192-frame buffers (1.37 seconds, 512 KiB of stereo floats).
    // The writer owns the file and announces only fully committed frames.
    private final class PCMStream {
        let reader: FileHandle
        let format: AVAudioFormat
        let total: Int
        let stride: Int
        var available = 0
        var complete = false
        var pending = 0
        var played = 0
        var queued = 0
        var failure: Error?

        init(url: URL, channels: Int, frames: Int) throws {
            guard url.isFileURL, (1...2).contains(channels), frames > 0,
                  frames <= ((256 << 20) - 44) / (channels * 2),
                  let input = AVAudioFormat(standardFormatWithSampleRate: 48_000,
                                            channels: AVAudioChannelCount(channels)) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            reader = try FileHandle(forReadingFrom: url)
            format = input
            stride = channels * 2
            total = frames
        }

        func readBuffer() throws -> AVAudioPCMBuffer {
            let count = min(8192, available - queued)
            try reader.seek(toOffset: UInt64(44 + queued * stride))
            guard let data = try reader.read(upToCount: count * stride), data.count == count * stride,
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
                  let planes = buffer.floatChannelData else { throw CocoaError(.fileReadCorruptFile) }
            buffer.frameLength = AVAudioFrameCount(count)
            data.withUnsafeBytes { bytes in
                for channel in 0..<Int(format.channelCount) {
                    let output = planes[channel]
                    for frame in 0..<count {
                        let sample = bytes.loadUnaligned(fromByteOffset: frame * stride + channel * 2, as: Int16.self)
                        output[frame] = Float(Int16(littleEndian: sample)) / 32768
                    }
                }
            }
            return buffer
        }
    }

    var position: Double {
        var seconds = start
        if let time = player.lastRenderTime, let offset = player.playerTime(forNodeTime: time),
           offset.sampleRate > 0 {
            seconds += max(0, Double(offset.sampleTime) / offset.sampleRate)
        }
        guard let stream, onEnd != nil else { return min(duration, seconds) }
        return min(Double(stream.queued) / 48_000, max(Double(stream.played) / 48_000, seconds))
    }

    var isStreaming: Bool { stream != nil }
    var streamFailure: Error? { stream?.failure }

    var buffering: Bool {
        guard let stream, onEnd != nil, !stream.complete else { return false }
        return stream.queued >= stream.available && position >= Double(stream.queued) / 48_000
    }

    init(url: URL) throws {
        let file = try AVAudioFile(forReading: url)
        self.file = file
        stream = nil
        let input = file.processingFormat
        guard (1...2).contains(input.channelCount), (8000...384000).contains(input.sampleRate),
              file.length > 0, file.length <= Int64(UInt32.max) else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [
                NSLocalizedDescriptionKey: "请选择可解码的单声道或立体声音频。"
            ])
        }
        duration = Double(file.length) / input.sampleRate
        try prepare(input)
    }

    init(pcmURL: URL, channels: Int, totalFrames: Int) throws {
        let stream = try PCMStream(url: pcmURL, channels: channels, frames: totalFrames)
        self.stream = stream
        file = nil
        duration = Double(totalFrames) / 48_000
        try prepare(stream.format)
    }

    private func prepare(_ input: AVAudioFormat) throws {
        guard let stereo = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        engine.attach(player)
        engine.attach(converter)
        engine.attach(equalizer)
        try engine.link(player, to: converter, format: input)
        try engine.link(converter, to: equalizer, format: stereo)
        try engine.link(equalizer, to: engine.mainMixerNode, format: stereo)
        #if DEBUG && targetEnvironment(simulator)
        let process = ProcessInfo.processInfo
        if process.arguments.contains("-silentUITest") || process.environment["XCTestConfigurationFilePath"] != nil {
            engine.mainMixerNode.outputVolume = 0
        }
        #endif
    }

    func apply(_ plan: RoomPlan, bypass: Bool) { plan.apply(to: equalizer, bypass: bypass) }

    func updateStream(availableFrames: Int, complete: Bool) throws {
        guard let stream, (stream.available...stream.total).contains(availableFrames),
              !complete || availableFrames == stream.total, !stream.complete || complete else {
            throw CocoaError(.fileReadCorruptFile)
        }
        if let failure = stream.failure { throw failure }
        if availableFrames > stream.available {
            let end = try stream.reader.seekToEnd()
            guard end >= UInt64(44 + availableFrames * stream.stride) else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
        stream.available = availableFrames
        stream.complete = complete
        if onEnd != nil { try fill(stream) }
    }

    func play(from seconds: Double, completion: @escaping @Sendable () -> Void) throws {
        guard seconds.isFinite else { throw CocoaError(.fileReadCorruptFile) }
        generation = UUID()
        player.stop()
        onEnd = completion
        do {
            if !engine.isRunning { try engine.start() }
            if let stream {
                if let failure = stream.failure { throw failure }
                let first = min(stream.total - 1, Int((max(0, min(seconds, duration)) * 48_000).rounded()))
                stream.pending = 0
                stream.played = first
                stream.queued = first
                start = Double(first) / 48_000
                try fill(stream)
            } else if let file {
                let rate = file.processingFormat.sampleRate
                let first = min(file.length - 1, AVAudioFramePosition(max(0, min(seconds, duration)) * rate))
                start = Double(first) / rate
                let token = generation
                player.scheduleSegment(file, startingFrame: first, frameCount: AVAudioFrameCount(file.length - first),
                                       at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                    Task { @MainActor in
                        guard let self, self.generation == token else { return }
                        self.finish()
                    }
                }
                try player.startPlayback()
            }
        } catch { stop(); throw error }
    }

    private func finish() {
        let callback = onEnd
        onEnd = nil
        callback?()
    }

    private func fill(_ stream: PCMStream) throws {
        if stream.played == stream.total && stream.pending == 0 {
            if stream.complete { finish() }
            return
        }
        // An update can beat the last render callback onto the main actor.
        // Drain that callback before appending, or the player's clock would
        // count the time spent playing silence against the new data.
        if stream.pending > 0 && position >= Double(stream.queued) / 48_000 { return }
        let token = generation
        let needsStart = stream.pending == 0
        while stream.pending < 8 && stream.queued < stream.available {
            let buffer = try stream.readBuffer()
            stream.queued += Int(buffer.frameLength)
            stream.pending += 1
            let end = stream.queued
            let finalOutput = end == stream.total && !engine.isInManualRenderingMode
            player.scheduleBuffer(buffer, completionCallbackType: finalOutput ? .dataPlayedBack : .dataRendered) {
                [weak self] _ in
                Task { @MainActor in self?.rendered(end: end, token: token) }
            }
        }
        if needsStart && stream.pending > 0 { try player.startPlayback() }
    }

    private func rendered(end: Int, token: UUID) {
        guard generation == token, let stream, onEnd != nil else { return }
        stream.pending -= 1
        stream.played = max(stream.played, end)
        if stream.pending == 0 {
            // The player clock otherwise counts silence during a stalled transfer.
            // Stop only this node, leaving the room EQ and running engine intact.
            player.stop()
            start = Double(stream.played) / 48_000
        }
        do { try fill(stream) }
        catch {
            stream.failure = error
            stop()
        }
    }

    func stop() {
        start = position
        generation = UUID()
        onEnd = nil
        player.stop()
        engine.stop()
    }
}
