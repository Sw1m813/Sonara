import AVFoundation
import Combine
import UIKit

/// Common surface of the built-in relay graph and the L1 direct player.
@MainActor
protocol PlaybackEngine: AnyObject {
    var duration: Double { get }
    var position: Double { get }
    var isRunning: Bool { get }
    var isStreaming: Bool { get }
    var buffering: Bool { get }
    var streamFailure: Error? { get }
    func apply(_ plan: RoomPlan, bypass: Bool)
    func play(from seconds: Double, completion: @escaping @Sendable () -> Void) throws
    func stop()
}

extension PlaybackGraph: PlaybackEngine {
    var isRunning: Bool { engine.isRunning }
}

extension DirectPlayer: PlaybackEngine {}

@MainActor
final class TVPlayer: ObservableObject {
    enum Tab { case player, queue, connect, settings }
    @Published private(set) var tab: Tab = .player
    @Published private(set) var playbackOrigin: Tab?
    private var openedFromQueue = false

    func selectTab(_ next: Tab) {
        guard next != tab else { return }
        playbackOrigin = nil
        openedFromQueue = false
        tab = next
    }

    func showConnection() {
        openedFromQueue = tab == .queue
        tab = .connect
    }

    func showPlayback() {
        guard tab != .player else { return }
        playbackOrigin = tab
        tab = .player
    }

    func backFromRoot() {
        if tab == .player, let origin = playbackOrigin {
            playbackOrigin = nil
            tab = origin
        } else if tab == .connect && openedFromQueue {
            selectTab(.queue)
        } else {
            selectTab(.player)
        }
    }
    @Published var alert: String?
    @Published private(set) var queue: ConnectQueue?
    @Published private(set) var index = 0
    var lyricPosition: Double { playing && !buffering ? engine?.position ?? position : position }
    @Published private(set) var position = 0.0
    @Published private(set) var duration = 48.0
    @Published private(set) var playing = false
    @Published private(set) var loading: String?
    @Published private(set) var buffering = false
    @Published private(set) var bufferedFraction = 0.0
    @Published private(set) var preloadingIndex: Int?
    @Published private(set) var preloadedIndex: Int?
    @Published private(set) var artwork: UIImage?
    @Published var repeatOne = false {
        didSet { refreshPreload() }
    }
    @Published var preloadNext = UserDefaults.standard.object(forKey: "preloadNext") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(preloadNext, forKey: "preloadNext")
            refreshPreload()
        }
    }
    @Published var playNext = UserDefaults.standard.object(forKey: "autoNext") as? Bool ?? true {
        didSet { UserDefaults.standard.set(playNext, forKey: "autoNext") }
    }

    let room = ListeningRoom()
    let calibration = CalibrationSession()
    let connect = ConnectClient()
    private var starting: Task<Void, Never>?
    private var graph: PlaybackGraph?
    private var direct: DirectPlayer?
    private var clock: Task<Void, Never>?
    private var transfer: Task<Void, Never>?
    private var cover: Task<Void, Never>?
    private var coverFetch: Task<UIImage?, Never>?
    private var subscriptions = Set<AnyCancellable>()
    private var generation = UUID()
    private var asset: RelayAsset?
    private var pending: RelayAsset?
    private var pendingDirect: DirectPlayer?
    private var pendingTrackID: String?
    private var monitor: Task<Void, Never>?
    private var standby: (trackID: String, audio: RelayAsset)?
    private var standbyDirect: (trackID: String, player: DirectPlayer)?
    private var preload: Task<Void, Never>?
    private var directPreload: Task<Void, Never>?
    private var attemptedPreload: String?
    private var nextCover: Task<UIImage?, Never>?
    private var offer: ConnectQueue?
    private var measurementRoute: String?
    private var foreground = true
    private var stallSince: Date?

    private var engine: (any PlaybackEngine)? { direct ?? graph }

    var current: ConnectTrack? {
        guard let queue, queue.tracks.indices.contains(index) else { return nil }
        return queue.tracks[index]
    }
    var title: String { current?.title ?? "潮汐之后" }
    var subtitle: String {
        guard let current else { return "Sonara · 试听曲" }
        let details = [current.artist, current.album].filter { !$0.isEmpty }.joined(separator: " · ")
        return details.isEmpty ? "Sonara Connect" : details
    }
    var queueAvailable: Bool { queue.map { $0.localPlugin || connect.canFetch($0) } ?? false }

    func playPlugin(_ queue: ConnectQueue) {
        guard queue.localPlugin else { return }
        load(queue, index: queue.index, handoff: false)
    }
    var nextAvailable: Bool { queueAvailable && index + 1 < (queue?.tracks.count ?? 1) }
    var loadingStatus: String {
        (pendingDirect != nil ? "正在连接" : "正在接收") + "《\(loading ?? "")》"
    }
    var currentIsDirect: Bool { current?.direct != nil }

    init() {
        artwork = UIImage(named: "AfterTheTide")
        room.apply = { [weak self] plan, bypass in self?.applyRoom(plan, bypass: bypass) }
        connect.onPluginEnd = { [weak self] in
            guard let self else { return }
            if self.queue?.localPlugin == true { self.clearQueue() }
            else if self.offer?.localPlugin == true { self.cancelLoad() }
        }
        connect.onHandoff = { [weak self] incoming in
            self?.load(incoming, index: incoming.index, handoff: true)
        }
        connect.onSourceChange = { [weak self] in
            guard let self else { return }
            if self.queue?.localPlugin == true { return }
            if self.queue != nil { self.clearQueue() }
            else { self.cancelLoad() }
        }
        connect.onCommand = { [weak self] command in
            guard let self, self.queue?.localPlugin == false, self.loading == nil, !self.calibration.running,
                  self.calibration.result == nil else { return }
            switch command {
            case .pause: self.pause()
            case .play: self.play()
            case .toggle: self.toggle()
            case .next: self.next()
            case .previous: self.previous()
            case .seek(let t): self.seek(t)
            case .select(let i): self.select(i)
            }
        }
        let center = NotificationCenter.default
        center.publisher(for: AVAudioSession.routeChangeNotification)
            .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.updateRoute() }
            .store(in: &subscriptions)
        center.publisher(for: AVAudioSession.interruptionNotification)
            .receive(on: DispatchQueue.main).sink { [weak self] note in
                if note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue {
                    self?.suspend()
                }
            }.store(in: &subscriptions)
        center.publisher(for: AVAudioSession.mediaServicesWereResetNotification)
            .receive(on: DispatchQueue.main).sink { [weak self] _ in
                self?.suspend()
                self?.graph = nil
                self?.direct?.cancel()
                self?.direct = nil
                self?.updateRoute()
            }.store(in: &subscriptions)
        center.publisher(for: .AVAudioEngineConfigurationChange)
            .receive(on: DispatchQueue.main).sink { [weak self] notification in
                guard let self, let engine = notification.object as? AVAudioEngine,
                      self.graph?.engine === engine, !engine.isRunning else { return }
                self.pause()
                self.graph = nil
            }.store(in: &subscriptions)
        connect.$isConnected.dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] connected in
                guard let self else { return }
                if !connected && !self.connect.isConnected { self.disconnected() }
                self.objectWillChange.send()
            }.store(in: &subscriptions)
        calibration.$running.dropFirst().filter { !$0 }.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateRoute() }.store(in: &subscriptions)
    }

    private func applyRoom(_ plan: RoomPlan, bypass: Bool) {
        graph?.apply(plan, bypass: bypass)
        direct?.apply(plan, bypass: bypass)
    }

    private func updateRoute() {
        let old = room.routeID
        room.refresh()
        if old != room.routeID {
            cancelLoad()
            pause()
            graph = nil
            direct?.cancel()
            direct = nil
            calibration.cancel()
            calibration.clearResult()
        }
    }

    func setForeground(_ active: Bool) {
        foreground = active
        if active { updateRoute(); connect.startConnections() }
        else {
            suspend()
            connect.stopConnections()
        }
    }

    private func suspend() {
        cancelLoad()
        discardPreload()
        pause()
        calibration.cancel()
        if !calibration.running { AudioSession.deactivate() }
    }

    func measure() {
        updateRoute()
        guard !calibration.running, !room.bypass, foreground else { return }
        cancelLoad()
        discardPreload()
        pause()
        graph = nil
        direct?.cancel()
        direct = nil
        measurementRoute = room.routeID
        calibration.start()
    }

    func saveMeasurement() {
        updateRoute()
        guard !calibration.running, let result = calibration.result, !room.bypass,
              measurementRoute == room.routeID else {
            alert = "扬声器已更换，请重新测量。"
            return
        }
        var settings = room.settings
        settings.measurement = result
        settings.enabled = true
        if settings.strength == 0 { settings.strength = 0.85 }
        room.settings = settings
        calibration.clearResult()
        calibration.disconnect()
    }

    func toggle() {
        if playing || starting != nil { pause() } else { play() }
    }

    func play() {
        guard !playing, starting == nil, foreground, loading == nil, !calibration.running else { return }
        if let queue, engine == nil {
            guard queueAvailable else { alert = "连接已断开，请重新接力队列。"; return }
            load(queue, index: index, handoff: false, resumeAt: position)
            return
        }
        let destination = room.routeID
        starting = Task {
            defer { if !Task.isCancelled { starting = nil } }
            do {
                try await AudioSession.activate()
                updateRoute()
                guard !Task.isCancelled, room.routeID == destination else { return }
                try playLoadedFile()
            } catch {
                if !Task.isCancelled { alert = "无法播放这首歌曲。\(error.localizedDescription)" }
            }
        }
    }

    private func playLoadedFile() throws {
        if engine == nil {
            guard queue == nil, let url = Bundle.main.url(forResource: "AfterTheTide", withExtension: "mp3") else {
                throw CocoaError(.fileNoSuchFile)
            }
            graph = try PlaybackGraph(url: url)
        }
        guard let engine else { return }
        duration = engine.duration
        if position >= duration { position = 0 }
        try start(engine)
    }

    private func start(_ engine: any PlaybackEngine) throws {
        engine.apply(room.plan, bypass: room.bypass)
        let token = UUID()
        generation = token
        try engine.play(from: position) { [weak self] in
            Task { @MainActor in
                guard let self, self.generation == token, self.playing else { return }
                guard self.engine?.isRunning == true else { self.pause(); return }
                self.pause()
                self.position = 0
                // A new handoff already owns the next selection.
                if self.loading != nil { self.publish(); return }
                if self.repeatOne { self.play() }
                else if self.playNext && self.nextAvailable { self.next() }
                else { self.publish() }
            }
        }
        playing = true
        buffering = engine.buffering
        stallSince = nil
        refreshPreload()
        publish()
        clock?.cancel()
        clock = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled, let self, self.playing, let engine = self.engine else { return }
                if let failure = engine.streamFailure { self.failStream(failure); return }
                guard engine.isRunning else { self.pause(); return }
                self.position = engine.position
                if self.buffering != engine.buffering { self.buffering = engine.buffering }
                if let direct = self.direct {
                    let fraction = direct.bufferedFraction
                    if self.bufferedFraction != fraction { self.bufferedFraction = fraction }
                    if direct.buffering {
                        // A direct URL that never starts (expired link, blocked
                        // host, offline network) must not wait forever.
                        let since = self.stallSince ?? Date()
                        if self.stallSince == nil { self.stallSince = since }
                        if Date().timeIntervalSince(since) > 30 {
                            self.failStream(ConnectFailure("直连音频长时间无法缓冲，请检查网络或链接是否有效。"))
                            return
                        }
                    } else {
                        self.stallSince = nil
                    }
                    self.refreshPreload()
                }
                self.publish()
            }
        }
    }

    func pause() {
        starting?.cancel()
        starting = nil
        guard playing else { return }
        generation = UUID()
        clock?.cancel()
        if let engine { position = max(position, engine.position) }
        playing = false
        buffering = false
        stallSince = nil
        graph?.stop()
        direct?.stop()
        publish()
    }

    func seek(_ seconds: Double) {
        guard seconds.isFinite, loading == nil, !calibration.running else { return }
        let resume = playing || starting != nil
        pause()
        position = min(max(0, duration - 0.1), max(0, seconds))
        if resume { play() } else { publish() }
    }

    func previous() {
        if position > 3 || index == 0 || !queueAvailable { seek(0) } else { select(index - 1) }
    }

    func next() {
        if nextAvailable { select(index + 1) }
    }

    func select(_ i: Int) {
        guard let queue, queue.tracks.indices.contains(i), !calibration.running else { return }
        if pendingTrackID == queue.tracks[i].id { return }
        if index == i {
            if loading != nil { cancelLoad() }
            play()
            showPlayback()
        } else if queueAvailable { load(queue, index: i, handoff: false) }
    }

    func useDemo(autoplay: Bool) {
        guard !calibration.running else { return }
        clearQueue()
        showPlayback()
        if autoplay { play() }
    }

    private func clearQueue() {
        cancelLoad()
        pause()
        cover?.cancel()
        coverFetch?.cancel()
        coverFetch = nil
        graph = nil
        direct?.cancel()
        direct = nil
        discardPreload()
        monitor?.cancel()
        asset?.cancel()
        asset = nil
        bufferedFraction = 0
        queue = nil
        index = 0
        duration = 48
        position = 0
        artwork = UIImage(named: "AfterTheTide")
    }

    private func publish() {
        if let queue {
            connect.publish(queue, index: index, position: position, playing: playing && !buffering,
                            duration: engine?.duration ?? duration)
        }
    }

    func cancelLoad() {
        transfer?.cancel()
        transfer = nil
        pending?.cancel()
        pending = nil
        pendingDirect?.cancel()
        pendingDirect = nil
        pendingTrackID = nil
        if let offer { connect.acknowledge(offer, accepted: false, error: "已取消") }
        offer = nil
        loading = nil
    }

    // A transfer is owned by exactly one slot. Promoting a queued asset moves
    // ownership, including a request still in flight, without a second GET.
    private func discardPreload() {
        preload?.cancel()
        preload = nil
        standby?.audio.cancel()
        standby = nil
        directPreload?.cancel()
        directPreload = nil
        standbyDirect?.player.cancel()
        standbyDirect = nil
        nextCover?.cancel()
        nextCover = nil
        attemptedPreload = nil
        if preloadingIndex != nil { preloadingIndex = nil }
        if preloadedIndex != nil { preloadedIndex = nil }
    }

    private func refreshPreload() {
        guard loading == nil else { return }
        guard preloadNext, !repeatOne, foreground, !calibration.running,
              let queue, nextAvailable else {
            if standby != nil || standbyDirect != nil || attemptedPreload != nil { discardPreload() }
            return
        }
        let target = index + 1
        let track = queue.tracks[target]
        // Foreground audio takes precedence over the next item. Hold a
        // completed preload, but stop competing for bandwidth during a stall.
        let ahead: Double
        if direct == nil, let asset {
            let progress = asset.progress
            ahead = Double(progress.availableFrames) / 48_000 - position
            if !progress.complete && ahead < 8 {
                if ahead < 2 {
                    if let standby, !standby.audio.complete { discardPreload() }
                    else if standbyDirect != nil, preloadingIndex != nil { discardPreload() }
                }
                return
            }
        } else if let direct {
            ahead = direct.secondsAhead
            if ahead < 8 {
                if ahead < 2, standbyDirect != nil, preloadingIndex != nil { discardPreload() }
                return
            }
        } else {
            if standby != nil || standbyDirect != nil || attemptedPreload != nil { discardPreload() }
            return
        }
        guard attemptedPreload != track.id else { return }
        discardPreload()
        attemptedPreload = track.id
        if let route = track.direct {
            let player = DirectPlayer(url: route.url, durationHint: track.duration,
                                      plan: room.plan, bypass: room.bypass)
            standbyDirect = (track.id, player)
            preloadingIndex = target
            directPreload = Task { [weak self, weak player] in
                do {
                    try await player?.prepare()
                } catch {
                    guard let self, self.standbyDirect?.player === player else { return }
                    self.standbyDirect = nil
                    self.preloadingIndex = nil
                    player?.cancel()
                    return
                }
                guard !Task.isCancelled, let self, self.standbyDirect?.player === player else { return }
                self.preloadingIndex = nil
                self.preloadedIndex = target
                self.nextCover = self.fetchCover(track)
            }
            return
        }
        guard let audio = try? connect.openAudio(track, prefetch: true) else { return }
        standby = (track.id, audio)
        preloadingIndex = target
        preload = Task { [weak self, weak audio] in
            while let audio, !Task.isCancelled {
                guard self?.standby?.audio === audio else { return }
                if audio.failure != nil {
                    // A miss must not interrupt playback or spin on an expired URL.
                    self?.standby = nil
                    self?.preloadingIndex = nil
                    audio.cancel()
                    return
                }
                if audio.complete {
                    self?.preloadingIndex = nil
                    self?.preloadedIndex = target
                    self?.nextCover = self?.fetchCover(track)
                    return
                }
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
    }

    private func disconnected() {
        if queue?.localPlugin == true && offer == nil && pending == nil { return }
        cancelLoad()
        discardPreload()
        if let asset, !asset.complete {
            failStream(ConnectFailure("连接中断，请重新接力队列。"))
        }
    }

    private func failStream(_ error: Error) {
        let wasDirect = direct != nil
        pause()
        graph = nil
        direct?.cancel()
        direct = nil
        monitor?.cancel()
        asset?.cancel()
        asset = nil
        bufferedFraction = 0
        discardPreload()
        if foreground && loading == nil {
            alert = "《\(title)》\(wasDirect ? "播放中断。" : "接收中断。")\(error.localizedDescription)"
        }
    }

    private func watch(_ audio: RelayAsset, initial: RelayWriter.Progress) {
        monitor?.cancel()
        bufferedFraction = initial.fraction
        guard !initial.complete else { return }
        monitor = Task { [weak self, weak audio] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled, let self, let audio, self.asset === audio else { return }
                do {
                    let state = audio.progress
                    if let failure = state.failure { throw failure }
                    if let graph = self.graph, graph.isStreaming {
                        // Avoid repeated short bursts when a slow connection
                        // resumes. Always release the last partial second at EOF.
                        let ahead = Double(state.availableFrames) / 48_000 - graph.position
                        if !graph.buffering || state.complete || ahead >= 0.75 {
                            try graph.updateStream(availableFrames: state.availableFrames, complete: state.complete)
                        }
                    }
                    if state.fraction != self.bufferedFraction { self.bufferedFraction = state.fraction }
                    self.refreshPreload()
                    if state.complete { return }
                } catch {
                    self.failStream(error)
                    return
                }
            }
        }
    }

    private func makeGraph(_ audio: RelayWriter.Progress) throws -> PlaybackGraph {
        if let failure = audio.failure { throw failure }
        if audio.complete { return try PlaybackGraph(url: audio.url) }
        guard let channels = audio.pcmChannels else { throw ConnectFailure("音频尚未准备好。") }
        let graph = try PlaybackGraph(pcmURL: audio.url, channels: channels, totalFrames: audio.totalFrames)
        try graph.updateStream(availableFrames: audio.availableFrames, complete: false)
        return graph
    }

    private func waitForAudio(_ audio: RelayAsset, handoff: ConnectQueue?, resumeAt: Double) async throws {
        while true {
            try Task.checkCancellation()
            let state = audio.progress
            if let failure = state.failure { throw failure }
            if state.complete { return }
            if state.pcmChannels != nil {
                let duration = Double(state.totalFrames) / 48_000
                let seconds = try handoff.map { try $0.startPosition(elapsed: $0.age, duration: duration) } ?? resumeAt
                // Read from the actual handoff/seek offset. A long playback
                // history must never be mistaken for usable audio ahead.
                if Double(state.availableFrames) / 48_000 >= seconds + 1.5 { return }
            }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    private func load(_ incoming: ConnectQueue, index i: Int, handoff: Bool, resumeAt: Double = 0) {
        guard !calibration.running, calibration.result == nil, foreground else {
            if handoff { connect.acknowledge(incoming, accepted: false, error: "播放器忙") }
            return
        }
        cancelLoad()
        // A plugin can return an unusable source after the queue arrives.
        // Keep the current track running until the replacement is playable.
        if !handoff || !playing || !incoming.playing { pause() }
        offer = handoff ? incoming : nil
        let track = incoming.tracks[i]
        let destination = room.routeID
        if let route = track.direct {
            loadDirect(route, track: track, incoming: incoming, at: i, handoff: handoff,
                       resumeAt: resumeAt, destination: destination)
        } else {
            loadRelay(track, incoming: incoming, at: i, handoff: handoff,
                      resumeAt: resumeAt, destination: destination)
        }
    }

    private func loadRelay(_ track: ConnectTrack, incoming: ConnectQueue, at i: Int, handoff: Bool,
                           resumeAt: Double, destination: String) {
        let reuse = !handoff && standby?.trackID == track.id && standby?.audio.failure == nil
        let prepared = reuse ? standby?.audio : nil
        let preparedCover = reuse ? nextCover : nil
        if reuse {
            standby = nil
            nextCover = nil
        }
        discardPreload()
        // The previous track can still be receiving data. Don't let its
        // progress callback re-request a cancelled or failed selection.
        attemptedPreload = track.id
        prepared?.promote()
        pending = prepared
        pendingTrackID = track.id
        loading = track.title
        transfer = Task { [self] in
            var promotedCover = preparedCover
            defer { promotedCover?.cancel() }
            guard !Task.isCancelled else { return }
            let deadline = Task { [weak self] in
                guard handoff else { return }
                try await Task.sleep(for: .seconds(max(0, 25 - incoming.age)))
                guard let self, self.offer?.id == incoming.id else { return }
                self.cancelLoad()
                self.alert = "接力超时，请检查网络和两台设备的时间后重试。"
            }
            defer { deadline.cancel() }
            do {
                var audio = try prepared ?? connect.openAudio(track, prefetch: false)
                pending = audio
                do {
                    try await waitForAudio(audio, handoff: handoff ? incoming : nil, resumeAt: resumeAt)
                } catch {
                    try Task.checkCancellation()
                    guard connect.supportsPluginRelay, let pcm = track.pcmFallback(for: error) else { throw error }
                    audio.cancel()
                    audio = try connect.openAudio(pcm, prefetch: false)
                    pending = audio
                    try await waitForAudio(audio, handoff: handoff ? incoming : nil, resumeAt: resumeAt)
                }
                if !handoff || incoming.playing { try await AudioSession.activate() }
                try Task.checkCancellation()
                updateRoute()
                guard !Task.isCancelled, room.routeID == destination, foreground, !calibration.running else { return }
                let initial = audio.progress
                let newGraph = try makeGraph(initial)
                let offset = handoff ? try incoming.startPosition(elapsed: incoming.age, duration: newGraph.duration)
                                     : min(resumeAt, max(0, newGraph.duration - 0.1))
                pause()
                let oldPosition = position
                let oldQueue = queue
                let oldIndex = index
                let oldGraph = graph
                let oldDirect = direct
                graph = newGraph
                direct = nil
                index = i
                queue = incoming
                position = offset
                do {
                    if !handoff || incoming.playing { try start(newGraph) }
                } catch {
                    graph = oldGraph
                    direct = oldDirect
                    queue = oldQueue
                    index = oldIndex
                    position = oldPosition
                    throw error
                }
                duration = newGraph.duration
                asset?.cancel()
                asset = audio
                oldDirect?.cancel()
                attemptedPreload = nil
                pending = nil
                watch(audio, initial: initial)
                if handoff { connect.acknowledge(incoming, accepted: true) }
                publish()
                showPlayback()
                artwork = nil
                cover?.cancel()
                coverFetch?.cancel()
                coverFetch = promotedCover ?? fetchCover(track)
                promotedCover = nil
                if let coverFetch {
                    cover = Task { [weak self] in
                        let image = await coverFetch.value
                        guard !Task.isCancelled, self?.current?.id == track.id else { return }
                        self?.artwork = image
                        self?.coverFetch = nil
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                pending?.cancel()
                pending = nil
                if handoff {
                    // Send only local, fixed Connect messages back to the phone.
                    let message = (error as? ConnectFailure)?.errorDescription ?? "无法接收音频"
                    connect.acknowledge(incoming, accepted: false, error: message)
                }
                alert = "无法接收《\(track.title)》。\(error.localizedDescription)"
            }
            offer = nil
            loading = nil
            pendingTrackID = nil
            transfer = nil
            if asset?.failure == nil, current?.id == track.id { refreshPreload() }
        }
    }

    /// Awaits `player.prepare()` with a deadline so a stalled direct URL cannot
    /// leave the television in the loading state indefinitely.
    private static func prepare(_ player: DirectPlayer, timeout: Double) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { try await player.prepare() }
            group.addTask {
                try await Task.sleep(for: .seconds(max(1, timeout)))
                throw ConnectFailure("直连音频加载超时，请稍后重试。")
            }
            defer { group.cancelAll() }
            try await group.next()
        }
    }

    private func loadDirect(_ route: DirectRoute, track: ConnectTrack, incoming: ConnectQueue, at i: Int,
                            handoff: Bool, resumeAt: Double, destination: String) {
        let reuse = !handoff && standbyDirect?.trackID == track.id && standbyDirect?.player.streamFailure == nil
        let prepared = reuse ? standbyDirect?.player : nil
        let preparedCover = reuse ? nextCover : nil
        if reuse {
            standbyDirect = nil
            nextCover = nil
        }
        discardPreload()
        attemptedPreload = track.id
        let player = prepared ?? DirectPlayer(url: route.url, durationHint: track.duration,
                                              plan: room.plan, bypass: room.bypass)
        pendingDirect = player
        pendingTrackID = track.id
        loading = track.title
        transfer = Task { [self] in
            var promotedCover = preparedCover
            defer { promotedCover?.cancel() }
            guard !Task.isCancelled else { return }
            let deadline = Task { [weak self] in
                guard handoff else { return }
                try await Task.sleep(for: .seconds(max(0, 25 - incoming.age)))
                guard let self, self.offer?.id == incoming.id else { return }
                self.cancelLoad()
                self.alert = "接力超时，请检查网络和两台设备的时间后重试。"
            }
            defer { deadline.cancel() }
            do {
                try await Self.prepare(player, timeout: handoff ? max(1, 25 - incoming.age) : 20)
                try Task.checkCancellation()
                if !handoff || incoming.playing { try await AudioSession.activate() }
                try Task.checkCancellation()
                updateRoute()
                guard !Task.isCancelled, room.routeID == destination, foreground, !calibration.running else { return }
                let length = player.duration
                guard length > 0 else { throw ConnectFailure("直连音频没有可用的时长信息，请稍后重试。") }
                let offset = handoff ? try incoming.startPosition(elapsed: incoming.age, duration: length)
                                     : min(resumeAt, max(0, length - 0.1))
                pause()
                let oldPosition = position
                let oldQueue = queue
                let oldIndex = index
                let oldGraph = graph
                let oldDirect = direct
                direct = player
                graph = nil
                index = i
                queue = incoming
                position = offset
                do {
                    if !handoff || incoming.playing { try start(player) }
                } catch {
                    graph = oldGraph
                    direct = oldDirect
                    queue = oldQueue
                    index = oldIndex
                    position = oldPosition
                    throw error
                }
                duration = length
                bufferedFraction = player.bufferedFraction
                asset?.cancel()
                asset = nil
                oldGraph?.stop()
                oldDirect?.stop()
                attemptedPreload = nil
                pendingDirect = nil
                if handoff { connect.acknowledge(incoming, accepted: true) }
                publish()
                showPlayback()
                artwork = nil
                cover?.cancel()
                coverFetch?.cancel()
                coverFetch = promotedCover ?? fetchCover(track)
                promotedCover = nil
                if let coverFetch {
                    cover = Task { [weak self] in
                        let image = await coverFetch.value
                        guard !Task.isCancelled, self?.current?.id == track.id else { return }
                        self?.artwork = image
                        self?.coverFetch = nil
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                pendingDirect?.cancel()
                pendingDirect = nil
                if handoff {
                    let message = (error as? ConnectFailure)?.errorDescription ?? "无法播放直连音频"
                    connect.acknowledge(incoming, accepted: false, error: message)
                }
                alert = "无法播放《\(track.title)》。\(error.localizedDescription)"
            }
            offer = nil
            loading = nil
            pendingTrackID = nil
            transfer = nil
            if direct?.streamFailure == nil, current?.id == track.id { refreshPreload() }
        }
    }

    private func fetchCover(_ track: ConnectTrack) -> Task<UIImage?, Never>? {
        guard track.hasArtwork else { return nil }
        return Task { [connect] in
            guard let data = try? await connect.artwork(track), !Task.isCancelled else { return nil }
            return Self.coverImage(data)
        }
    }

    private static func coverImage(_ data: Data) -> UIImage? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1280]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}
