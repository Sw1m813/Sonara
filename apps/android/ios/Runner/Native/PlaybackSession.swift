import AVFoundation
import AVKit
import MediaPlayer
import SwiftUI
import UserNotifications

@MainActor
final class PlaybackSession: NSObject {
    private weak var store: SonaraStore?
    private let session = AVAudioSession.sharedInstance()
    private let center = MPNowPlayingInfoCenter.default()
    private let commands = MPRemoteCommandCenter.shared()
    private var resumeAfterInterruption = false
    private var lastPosition = -1.0
    private var lastDuration = -1.0
    private var artwork: MPMediaItemArtwork?
    private var artworkTask: Task<Void, Never>?
    private var active = false
    // Audio hardware transitions can block. Serialize them away from SwiftUI,
    // including the iOS 26 fallback where setActive is synchronous.
    private let audioQueue = DispatchQueue(label: "com.Fclosesource.sonara.audio", qos: .userInitiated)
    private var generation = 0
    private var announcedID: String?

    init(store: SonaraStore) { self.store = store }

    func prepare() {
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(routeChanged), name: AVAudioSession.routeChangeNotification, object: session)
        nc.addObserver(self, selector: #selector(interrupted), name: AVAudioSession.interruptionNotification, object: session)
        nc.addObserver(self, selector: #selector(reset), name: AVAudioSession.mediaServicesWereResetNotification, object: session)
        bind(commands.playCommand, "play")
        bind(commands.pauseCommand, "pause")
        bind(commands.togglePlayPauseCommand, "toggle")
        bind(commands.nextTrackCommand, "next")
        bind(commands.previousTrackCommand, "prev")
        commands.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let seek = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let seconds = seek.positionTime
            Task { @MainActor in self?.store?.set("seek", seconds) }
            return .success
        }
        commands.likeCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let store = self?.store, let song = store.player.track else { return }
                store.choose("like", song.id)
            }
            return .success
        }
        setCommands(enabled: false)
    }

    private func bind(_ command: MPRemoteCommand, _ action: String) {
        command.addTarget { [weak self] _ in
            Task { @MainActor in self?.store?.command(action) }
            return .success
        }
    }

    private func setCommands(enabled: Bool) {
        for cmd in [commands.playCommand, commands.pauseCommand, commands.togglePlayPauseCommand,
                    commands.nextTrackCommand, commands.previousTrackCommand, commands.likeCommand,
                    commands.changePlaybackPositionCommand] {
            cmd.isEnabled = enabled
        }
    }

    // Called by the serialized engine sync before playback, never on a paused restore.
    func activateIfNeeded() async throws {
        guard !active else { return }
        let version = generation
        try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Void, Error>) in
            audioQueue.async {
                do {
                    let session = AVAudioSession.sharedInstance()
                    try session.setCategory(.playback, mode: .default, policy: .longFormAudio)
                    try session.setActive(true)
                    reply.resume()
                } catch {
                    reply.resume(throwing: error)
                }
            }
        }
        guard version == generation else { throw CancellationError() }
        active = true
        if store?.player.playing == true, store?.player.remote.isEmpty == true {
            update(prior: PlayerState())
        }
    }

    func update(prior: PlayerState) {
        guard let store else { return }
        guard let song = store.player.track, store.player.remote.isEmpty else {
            artworkTask?.cancel()
            artwork = nil
            announcedID = nil
            setCommands(enabled: false)
            center.nowPlayingInfo = nil
            if active {
                active = false
                audioQueue.async {
                    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                }
            }
            return
        }
        // Restoring a paused queue should not take the lock screen from another app.
        guard active else { return }
        if store.player.playing, announcedID != song.id {
            let announce = announcedID != nil && UserDefaults.standard.bool(forKey: "notifySong")
            announcedID = song.id
            if announce {
                if UIApplication.shared.applicationState == .active {
                    store.show([song.title, song.artist].filter { !$0.isEmpty }.joined(separator: " · "))
                } else {
                    let content = UNMutableNotificationContent()
                    content.title = song.title
                    content.body = song.subtitle
                    let request = UNNotificationRequest(identifier: "Sonara.TrackChange", content: content, trigger: nil)
                    UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
                }
            }
        }
        setCommands(enabled: true)
        if song.id != prior.track?.id || artwork == nil {
            artworkTask?.cancel()
            artwork = nil
            artworkTask = Task { [weak self, weak store] in
                guard let store, let image = await ArtworkCache.shared.load(song.cover, width: 720, store: store),
                      !Task.isCancelled, store.player.track?.id == song.id else { return }
                self?.artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                self?.publish()
            }
        }
        publish()
    }

    func updateClock() {
        guard let store, active else { return }
        let p = store.playhead.position
        if store.playhead.duration != lastDuration || p < lastPosition || abs(p - lastPosition) > 4 {
            publish()
        }
    }

    func updateLike() {
        guard let store, let id = store.player.track?.id else { return }
        commands.likeCommand.isActive = store.collection.liked.contains(id)
    }

    private func publish() {
        guard let store, let track = store.player.track, active, store.player.remote.isEmpty else { return }
        let duration = store.playhead.duration > 0 ? store.playhead.duration : track.duration
        lastPosition = store.playhead.position
        lastDuration = store.playhead.duration
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title, MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.album, MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: lastPosition,
            MPNowPlayingInfoPropertyPlaybackRate: store.player.playing ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyPlaybackQueueIndex: store.player.index,
            MPNowPlayingInfoPropertyPlaybackQueueCount: store.queue.count
        ]
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        center.nowPlayingInfo = info
        commands.changePlaybackPositionCommand.isEnabled = duration > 0
        updateLike()
    }

    @objc private func interrupted(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw), let store, store.player.remote.isEmpty else { return }
        if type == .began {
            generation &+= 1
            resumeAfterInterruption = store.player.playing
            if resumeAfterInterruption { store.command("pause") }
            active = false
        } else {
            let raw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: raw)
            if resumeAfterInterruption, options.contains(.shouldResume) { store.command("play") }
            resumeAfterInterruption = false
        }
    }

    @objc private func routeChanged(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable,
              let store, store.player.remote.isEmpty else { return }
        resumeAfterInterruption = false
        if store.player.playing { store.command("pause") }
    }

    @objc private func reset() {
        generation &+= 1
        active = false
        if store?.player.playing == true { store?.command("pause") }
    }
}

struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = false
        picker.activeTintColor = .systemBlue
        return picker
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = .label
    }
}
