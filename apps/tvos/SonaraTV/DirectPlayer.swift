// SPDX-License-Identifier: GPL-3.0-or-later
import AudioToolbox
import AVFoundation
import Foundation
import MediaToolbox

/// L1 direct playback. AVPlayer loads and buffers the HTTPS URL itself, while
/// an MTAudioProcessingTap applies the current room plan to the decoded PCM.
/// The source device never decodes or transfers audio for this route.
@MainActor
final class DirectPlayer {
    let url: URL
    private let asset: AVURLAsset
    private let item: AVPlayerItem
    private let player: AVPlayer
    private let filter: RoomFilter
    private let durationHint: Double
    private var loadedDuration: Double = 0
    private var tap: MTAudioProcessingTap?
    private var observers: [NSObjectProtocol] = []
    private var completion: (@Sendable () -> Void)?
    private var started = false
    private var prepared = false
    private var preparation: Task<Void, Error>?
    private var cancelled = false
    private var ended = false
    private var failure: Error?

    init(url: URL, durationHint: Double, plan: RoomPlan, bypass: Bool) {
        self.url = url
        self.durationHint = max(0, durationHint)
        filter = RoomFilter(plan: plan, bypass: bypass)
        asset = AVURLAsset(url: url)
        item = AVPlayerItem(asset: asset)
        // Keep at least the 8 s preload lead plus some slack ahead of the
        // playhead, matching the relay path's preload threshold.
        item.preferredForwardBufferDuration = 12
        player = AVPlayer(playerItem: item)
        player.actionAtItemEnd = .pause

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: Self.didEndNotification, object: item,
                                            queue: .main) { [weak self] _ in
            Task { @MainActor in self?.handleEnd() }
        })
        observers.append(center.addObserver(forName: Self.failedNotification, object: item,
                                            queue: .main) { [weak self] _ in
            Task { @MainActor in self?.fail() }
        })
    }

    private static var didEndNotification: Notification.Name {
        if #available(macOS 27.0, tvOS 27.0, iOS 27.0, *) {
            return AVPlayerItem.didPlayToEndTimeNotification
        }
        return .AVPlayerItemDidPlayToEndTime
    }

    private static var failedNotification: Notification.Name {
        if #available(macOS 27.0, tvOS 27.0, iOS 27.0, *) {
            return AVPlayerItem.failedToPlayToEndTimeNotification
        }
        return .AVPlayerItemFailedToPlayToEndTime
    }

    deinit {
        let center = NotificationCenter.default
        for observer in observers { center.removeObserver(observer) }
    }

    var duration: Double { loadedDuration > 0 ? loadedDuration : durationHint }

    var position: Double {
        let seconds = player.currentTime().seconds
        guard seconds.isFinite else { return 0 }
        let upper = duration > 0 ? duration : seconds
        return min(max(0, seconds), upper)
    }

    /// True while a request is active and has not stopped or failed.
    var isRunning: Bool { started && failure == nil }

    var isStreaming: Bool { false }

    var buffering: Bool {
        guard started, !ended, failure == nil else { return false }
        return player.timeControlStatus == .waitingToPlayAtSpecifiedRate
    }

    var streamFailure: Error? {
        if let failure { return failure }
        if item.status == .failed { return Self.failure() }
        return nil
    }

    /// Seconds buffered ahead of the current position, for preload gating.
    var secondsAhead: Double {
        guard duration > 0 else { return 0 }
        let loaded = player.currentItem?.loadedTimeRanges
            .map { CMTimeGetSeconds(CMTimeRangeGetEnd($0.timeRangeValue)) }
            .filter { $0.isFinite }
            .max() ?? 0
        return max(0, min(duration, loaded) - position)
    }

    var bufferedFraction: Double {
        guard duration > 0 else { return 0 }
        let loaded = player.currentItem?.loadedTimeRanges
            .map { CMTimeGetSeconds(CMTimeRangeGetEnd($0.timeRangeValue)) }
            .filter { $0.isFinite }
            .max() ?? 0
        return min(1, max(0, loaded / duration))
    }

    func apply(_ plan: RoomPlan, bypass: Bool) {
        filter.update(plan: plan, bypass: bypass)
    }

    /// Resolves the asset and installs the room-EQ audio tap. All failures are
    /// reported with fixed text; URLs never appear in displayed messages.
    /// Concurrent callers share one in-flight preparation.
    func prepare() async throws {
        guard !prepared else { return }
        if let preparation {
            try await preparation.value
            return
        }
        let task = Task { [weak self] in
            guard let self else { throw CancellationError() }
            try await self.runPrepare()
        }
        preparation = task
        try await task.value
    }

    private func runPrepare() async throws {
        guard !prepared else { return }
        guard !cancelled else { throw CancellationError() }
        do {
            let playable = try await asset.load(.isPlayable)
            try Task.checkCancellation()
            let duration = try await asset.load(.duration)
            let tracks = try await asset.loadTracks(withMediaType: .audio)
            try Task.checkCancellation()
            guard !cancelled else { throw CancellationError() }
            guard playable, let track = tracks.first else {
                throw ConnectFailure("此直连音频地址无法在 Apple TV 上播放。")
            }
            let seconds = duration.seconds
            if seconds.isFinite, seconds > 0 { loadedDuration = seconds }
            let audioTap = try Self.makeTap(filter: filter)
            let parameters = AVMutableAudioMixInputParameters(track: track)
            parameters.audioTapProcessor = audioTap
            let mix = AVMutableAudioMix()
            mix.inputParameters = [parameters]
            item.audioMix = mix
            tap = audioTap
            prepared = true
        } catch let error as ConnectFailure {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if cancelled { throw CancellationError() }
            throw ConnectFailure("无法连接直连音频地址，请检查链接是否有效或稍后重试。")
        }
    }

    func play(from seconds: Double, completion: @escaping @Sendable () -> Void) throws {
        guard prepared, !cancelled else { throw ConnectFailure("直连音频尚未准备好。") }
        if let failure { throw failure }
        self.completion = completion
        ended = false
        started = true
        let target = duration > 0 ? max(0, min(seconds, duration - 0.05)) : max(0, seconds)
        let current = player.currentTime().seconds
        if !current.isFinite || abs(current - target) > 0.05 {
            player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                        toleranceBefore: .zero, toleranceAfter: .zero)
        }
        player.play()
    }

    /// Pauses without discarding the buffered item, so resuming is immediate.
    func stop() {
        started = false
        completion = nil
        player.pause()
    }

    /// Stops and releases network activity. Pending `prepare()` calls fail.
    func cancel() {
        cancelled = true
        started = false
        completion = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        asset.cancelLoading()
        tap = nil
        let center = NotificationCenter.default
        for observer in observers { center.removeObserver(observer) }
        observers = []
    }

    // Keep `started` true until the owner handles the end callback, matching
    // PlaybackGraph whose engine is still running when its completion fires.
    private func handleEnd() {
        guard started, !ended else { return }
        ended = true
        let callback = completion
        completion = nil
        callback?()
    }

    private func fail() {
        guard failure == nil else { return }
        failure = Self.failure()
        started = false
        completion = nil
        player.pause()
    }

    private static func failure() -> ConnectFailure {
        ConnectFailure("直连音频加载或播放失败，请检查链接是否失效，或稍后重试。")
    }

    // CoreMedia can finalize an audio tap after the AVPlayerItem and its owner
    // are released (the render pipeline tears down asynchronously). The tap
    // therefore keeps its own strong reference to the filter via this box.
    private final class TapStorage: @unchecked Sendable {
        let filter: RoomFilter
        var initialized = false
        init(_ filter: RoomFilter) { self.filter = filter }
    }

    private static func makeTap(filter: RoomFilter) throws -> MTAudioProcessingTap {
        let client = Unmanaged.passRetained(TapStorage(filter)).toOpaque()
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: client,
            init: { _, clientInfo, storage in
                if let clientInfo {
                    Unmanaged<TapStorage>.fromOpaque(clientInfo).takeUnretainedValue().initialized = true
                }
                storage.pointee = clientInfo
            },
            finalize: { tap in
                let storage = MTAudioProcessingTapGetStorage(tap)
                Unmanaged<TapStorage>.fromOpaque(storage).release()
            },
            prepare: { tap, _, format in
                let storage = MTAudioProcessingTapGetStorage(tap)
                let box = Unmanaged<TapStorage>.fromOpaque(storage).takeUnretainedValue()
                box.filter.prepare(format: format.pointee)
            },
            unprepare: { tap in
                let storage = MTAudioProcessingTapGetStorage(tap)
                let box = Unmanaged<TapStorage>.fromOpaque(storage).takeUnretainedValue()
                box.filter.unprepare()
            },
            process: { tap, frames, _, bufferList, framesOut, flagsOut in
                let status = MTAudioProcessingTapGetSourceAudio(tap, frames, bufferList, flagsOut, nil, framesOut)
                guard status == noErr, framesOut.pointee > 0 else { return }
                let storage = MTAudioProcessingTapGetStorage(tap)
                let box = Unmanaged<TapStorage>.fromOpaque(storage).takeUnretainedValue()
                box.filter.process(frames: Int(framesOut.pointee), bufferList: bufferList)
            }
        )
        var created: MTAudioProcessingTap?
        let status = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks,
                                                kMTAudioProcessingTapCreationFlag_PreEffects, &created)
        guard status == noErr, let created else {
            // Only reclaim the box when the init callback never ran; otherwise
            // the tap owns it and finalize releases it (or it stays with the
            // failed creation, which is far safer than a double release).
            let box = Unmanaged<TapStorage>.fromOpaque(client).takeUnretainedValue()
            if !box.initialized { Unmanaged<TapStorage>.fromOpaque(client).release() }
            throw ConnectFailure("无法准备房间校正，请重试。")
        }
        return created
    }
}
