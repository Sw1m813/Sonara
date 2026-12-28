import Observation
import WatchConnectivity
import WatchKit
#if DEBUG && targetEnvironment(simulator)
import SwiftUI
#endif

@MainActor @Observable
final class WatchRemote: NSObject, WCSessionDelegate {
    enum Status { case connecting, offline, live }
    private(set) var status = Status.connecting {
        didSet { updateAlbumTarget() }
    }
    private(set) var selection = WatchSelection()
    private(set) var artwork: UIImage?
    private(set) var busy = false
    private(set) var pendingVolume: Double?
    var problem: String?
    @ObservationIgnored private var visible = false
    @ObservationIgnored private var coverKey: String?
    private(set) var directIDs = Set<String>()
    @ObservationIgnored private var routes = WatchRoutes()
    @ObservationIgnored private var macs: [String: MacConnection] = [:]
    @ObservationIgnored private var desktopChecks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var revision: [String: Int] = [:]
    @ObservationIgnored private var refreshing = false
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var askedForMacs = false
    @ObservationIgnored private var endpointVersion = 0
    @ObservationIgnored private var triedKeychain = false
    var usingDirectMac: Bool { player.map { directIDs.contains($0.id) } ?? false }
    @ObservationIgnored private var adjustment: Task<Void, Never>?
    @ObservationIgnored private var check: Task<Void, Never>?
    @ObservationIgnored private var session: WCSession { .default }
    private let albumCovers = WatchAlbumCovers<Data>()
    private let coverStore = WatchCoverStore()
    private let emptyLibrary = WatchCoverLibrary()
    private var sources: [String: WatchCoverLibrary] = [:]
    @ObservationIgnored private var scans: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var catalogues: [String: ([WatchLibraryPage.Item], TimeInterval)] = [:]
    @ObservationIgnored private var receiving = 0

    var coverLibrary: WatchCoverLibrary { sources[player?.id ?? ""] ?? emptyLibrary }
    @ObservationIgnored private let decoded: NSCache<NSData, UIImage> = {
        let cache = NSCache<NSData, UIImage>()
        cache.countLimit = 32
        cache.totalCostLimit = 6 * 1024 * 1024
        return cache
    }()
    @ObservationIgnored private var inactiveSince: TimeInterval?

    private func updateAlbumTarget() {
        let target = status == .live ? player?.id : nil
        if albumCovers.target != target {
            decoded.removeAllObjects()
        }
        for (id, library) in sources { library.setResident(id == target) }
        #if DEBUG && targetEnvironment(simulator)
        if !fixture { updateSources() }
        #else
        updateSources()
        #endif
        albumCovers.select(target)
    }

    var player: WatchPlayer? { selection.player }
    var players: [WatchPlayer] { selection.snapshot?.players ?? [] }

    func setVisible(_ active: Bool) {
        #if DEBUG && targetEnvironment(simulator)
        if fixture {
            if selection.snapshot == nil { preview() }
            return
        }
        #endif
        guard visible != active else { return }
        visible = active
        generation &+= 1
        if !active {
            busy = false
            refreshing = false
            askedForMacs = false
            for task in desktopChecks.values { task.cancel() }
            desktopChecks.removeAll()
            for task in scans.values { task.cancel() }
            scans.removeAll()
            for source in sources.values { source.setActive(false) }
            inactiveSince = ProcessInfo.processInfo.systemUptime
            albumCovers.stop()
            adjustment?.cancel()
            pendingVolume = nil
            check?.cancel()
            return
        }
        if let inactiveSince, ProcessInfo.processInfo.systemUptime - inactiveSince > 60 {
            catalogues.removeAll()
            albumCovers.select(nil)
        }
        inactiveSince = nil
        if !triedKeychain {
            triedKeychain = true
            configure(MacConnection.load(), persist: false)
        }
        session.delegate = self
        refresh()
    }

    // A background WatchConnectivity delivery can launch the app without a scene.
    func finishBackgroundTransfers() async {
        if session.activationState != .activated {
            session.delegate = self
            session.activate()
        }
        var idle = 0
        for _ in 0..<120 {
            if Task.isCancelled { return }
            if session.activationState == .activated && !session.hasContentPending && receiving == 0 {
                idle += 1
                if idle >= 3 { return }
            } else { idle = 0 }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        // The temporary URL expires when this delegate returns. Take ownership
        // of a bounded copy before handing the JPEG checks to the storage actor.
        guard (file.metadata?["sonaraCovers"] as? Int) == 1,
              let size = try? file.fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              (1...1024 * 1024).contains(size), let data = try? Data(contentsOf: file.fileURL) else { return }
        Task { @MainActor in
            receiving += 1
            defer { receiving -= 1 }
            if let (parcel, keys) = await coverStore.receive(data) {
                sources[parcel.target]?.received(parcel, written: keys)
            }
        }
    }

    // One scan per connection and per source. Playback snapshots never select
    // a different device just to look at its album list.
    private func updateSources() {
        guard visible else { return }
        let online = Set(status == .live ? players.filter { $0.supportsPlaylists != false }.map(\.id) : [])
        for id in Set(sources.keys).subtracting(online) {
            scans.removeValue(forKey: id)?.cancel()
            sources.removeValue(forKey: id)?.select(nil)
            catalogues[id] = nil
        }
        for id in online {
            if sources[id] == nil {
                let source = WatchCoverLibrary(store: coverStore)
                source.select(id)
                source.setResident(id == player?.id)
                sources[id] = source
            }
            guard scans[id] == nil else { continue }
            scans[id] = Task(priority: .utility) { [weak self] in
                for seconds in [0, 3, 10, 30] {
                    if seconds > 0 { try? await Task.sleep(for: .seconds(seconds)) }
                    guard !Task.isCancelled, let self else { return }
                    if await self.scan(id) { return }
                }
            }
        }
    }

    private func scan(_ id: String) async -> Bool {
        guard let source = sources[id] else { return false }
        var rows: [WatchLibraryPage.Item] = []
        var seen = Set<String>()
        var offset = 0
        repeat {
            let request = WatchRequest(action: .albums, target: id, offset: offset, compactAlbums: true)
            guard !Task.isCancelled, source === sources[id], let data = await send(request),
                  !Task.isCancelled, source === sources[id], let page = WatchAlbumPacket.decode(data, direct: directIDs.contains(id))
            else { return false }
            if let error = page.error { return error == "unsupported" }
            let fresh = page.items.filter { seen.insert($0.id).inserted }
            guard !page.more || !fresh.isEmpty else { return false }
            rows.append(contentsOf: fresh)
            offset += page.items.count
            if !page.more { break }
        } while true
        rememberAlbums(rows, target: id)
        cacheLibrary(AlbumIndex(rows), target: id)
        return true
    }

    private func queueOnPhone(_ manifest: WatchCoverManifest) async -> Bool {
        guard visible, !directIDs.contains(manifest.target), session.activationState == .activated, session.isReachable,
              sources[manifest.target] != nil, let data = try? manifest.encode() else { return false }
        return await withCheckedContinuation { reply in
            session.sendMessageData(data) { reply.resume(returning: $0 == Data([1])) }
                errorHandler: { _ in reply.resume(returning: false) }
        }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState,
                             error: Error?) {
        Task { @MainActor in
            if state == .activated {
                if let data = session.receivedApplicationContext["sonaraMacs"] as? Data {
                    acceptEndpoints(data)
                }
                refresh()
            } else {
                routes.dropPhone()
                publishPlayers()
            }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        guard let data = context["sonaraMacs"] as? Data else { return }
        Task { @MainActor in acceptEndpoints(data) }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in
            if !session.isReachable { askedForMacs = false }
            refresh()
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessageData data: Data) {
        Task { @MainActor in
            if visible { receivePhone(data) }
        }
    }

    private func acceptEndpoints(_ data: Data) {
        guard data.count <= 64 * 1024, let entries = try? JSONDecoder().decode([MacEndpoint].self, from: data),
              entries.count <= 32, entries.allSatisfy(\.valid), Set(entries.map(\.id)).count == entries.count
        else { return }
        endpointVersion &+= 1
        configure(entries, persist: true)
    }

    private func configure(_ entries: [MacEndpoint], persist: Bool) {
        if persist {
            // A background context can precede the first foreground scene.
            if !triedKeychain || entries.count != macs.count || entries.contains(where: { macs[$0.id]?.endpoint != $0 }) {
                try? MacConnection.save(entries)
            }
            triedKeychain = true
        }
        var changed = false
        for (id, connection) in macs where !entries.contains(connection.endpoint) {
            desktopChecks.removeValue(forKey: id)?.cancel()
            routes.dropDesktop(id)
            macs[id] = nil
            changed = true
        }
        for item in entries where macs[item.id] == nil {
            macs[item.id] = MacConnection(item)
            changed = true
        }
        if changed && visible { checkDesktops(); publishPlayers() }
    }

    private func requestEndpoints() {
        guard !askedForMacs, session.activationState == .activated, session.isReachable else { return }
        askedForMacs = true
        let version = endpointVersion
        session.sendMessageData(Data("sonaraMacs".utf8)) { [weak self] data in
            Task { @MainActor in
                guard let self, self.endpointVersion == version else { return }
                if data.isEmpty { self.askedForMacs = false }
                else { self.acceptEndpoints(data) }
            }
        } errorHandler: { [weak self] _ in
            Task { @MainActor in self?.askedForMacs = false }
        }
    }

    private func phoneData(_ request: WatchRequest) async -> Data? {
        guard visible, session.activationState == .activated, session.isReachable,
              request.valid, let data = try? JSONEncoder().encode(request) else { return nil }
        return await withCheckedContinuation { reply in
            session.sendMessageData(data) { reply.resume(returning: $0) }
                errorHandler: { _ in reply.resume(returning: nil) }
        }
    }

    // Route a request once. In particular a lost HTTPS reply must not send
    // "next" or "play album" a second time through the phone.
    private func send(_ request: WatchRequest) async -> Data? {
        guard visible, !Task.isCancelled else { return nil }
        let epoch = generation
        if directIDs.contains(request.target), let mac = macs[request.target] {
            let data = try? await mac.send(request)
            guard visible, generation == epoch, macs[request.target] === mac, !Task.isCancelled else { return nil }
            if request.action == .artwork {
                struct Cover: Decodable { let thumbnail: String? }
                guard let data, let cover = try? JSONDecoder().decode(Cover.self, from: data) else { return nil }
                return WatchLibraryPage(items: [], more: false, thumbnail: cover.thumbnail).thumbnailData
            }
            return data
        }
        let result = await phoneData(request)
        return generation == epoch && !Task.isCancelled ? result : nil
    }

    private func receivePhone(_ data: Data?) {
        guard visible, let data, let state = try? JSONDecoder().decode(WatchSnapshot.self, from: data),
              routes.receivePhone(state) else { return }
        if let error = state.error { problem = error }
        publishPlayers()
    }

    private func publishPlayers() {
        guard visible else { return }
        let ids = Set(routes.desktops.keys)
        if directIDs != ids { directIDs = ids }
        guard let state = routes.merged(at: Date()) else {
            status = refreshing || !desktopChecks.isEmpty ? .connecting : .offline
            return
        }
        guard selection.update(state) else { return }
        status = .live
        loadCover()
    }

    private func checkDesktops() {
        guard visible else { return }
        let epoch = generation
        for (id, mac) in macs where desktopChecks[id] == nil {
            let version = revision[id]
            desktopChecks[id] = Task { [weak self] in
                let data = try? await mac.send(WatchRequest(action: .state))
                guard let self, !Task.isCancelled, self.visible, self.generation == epoch,
                      self.macs[id] === mac else { return }
                self.desktopChecks[id] = nil
                guard version == self.revision[id] else { return }
                if let data, let state = try? JSONDecoder().decode(WatchSnapshot.self, from: data),
                   self.routes.receiveDesktop(state, id: id, at: Date()) {
                    self.publishPlayers()
                } else {
                    self.routes.dropDesktop(id)
                    if self.selection.target == id { self.refreshPhone() }
                    self.publishPlayers()
                }
            }
        }
    }

    private func refreshPhone() {
        guard visible, session.activationState == .activated, !refreshing else { return }
        guard session.isReachable else { routes.dropPhone(); return }
        let epoch = generation
        let stamp = routes.phone?.sampledAt
        refreshing = true
        Task {
            let data = await phoneData(WatchRequest(action: .state))
            guard visible, generation == epoch else { return }
            refreshing = false
            if let data, let state = try? JSONDecoder().decode(WatchSnapshot.self, from: data),
               !state.players.isEmpty { routes.receivePhone(state) }
            else if routes.phone?.sampledAt == stamp { routes.dropPhone() }
            publishPlayers()
        }
    }

    func refresh(includePhone: Bool = false) {
        guard visible else { return }
        #if DEBUG && targetEnvironment(simulator)
        guard !fixture else { return }
        #endif
        if !busy { checkDesktops() }
        if session.activationState != .activated {
            session.delegate = self
            session.activate()
            return
        }
        if !session.isReachable { routes.dropPhone() }
        if includePhone || macs.isEmpty { requestEndpoints() }
        if includePhone || !usingDirectMac { refreshPhone() }
        publishPlayers()
    }

    private func transport(_ request: WatchRequest) async -> Bool {
        let epoch = generation
        let id = request.target
        let direct = directIDs.contains(id)
        revision[id, default: 0] &+= 1
        let data = await send(request)
        guard epoch == generation, visible, !Task.isCancelled else { return false }
        guard let data, let state = try? JSONDecoder().decode(WatchSnapshot.self, from: data) else {
            problem = "unavailable"
            return false
        }
        if direct {
            guard macs[id] != nil, routes.receiveDesktop(state, id: id, at: Date()) else { return false }
            revision[id, default: 0] &+= 1
            if let error = state.error { problem = error }
            publishPlayers()
        } else { receivePhone(data) }
        return state.error == nil
    }

    func select(_ player: WatchPlayer) {
        adjustment?.cancel()
        pendingVolume = nil
        selection.target = player.id
        updateAlbumTarget()
        loadCover()
    }

    private func loadCover() {
        #if DEBUG && targetEnvironment(simulator)
        if fixture {
            artwork = previewCover(index: player?.local == true ? 0 : 1)
            return
        }
        #endif
        guard let player, player.hasArtwork == true, player.hasTrack else {
            artwork = nil
            coverKey = nil
            return
        }
        let key = player.artworkKey
        guard key != coverKey else { return }
        coverKey = key
        artwork = nil
        Task {
            let data = await send(player.request(.artwork))
            guard key == coverKey else { return }
            artwork = data.flatMap { UIImage(data: $0) }
            if artwork == nil { coverKey = nil }
        }
    }

    func library(_ request: WatchRequest) async -> WatchLibraryPage {
        guard request.action.library, status == .live, request.target == player?.id else {
            return .failure("disconnected")
        }
        guard request.valid else { return .failure("invalid") }
        #if DEBUG && targetEnvironment(simulator)
        if fixture { return previewLibrary(request) }
        #endif
        guard let data = await send(request) else { return .failure("unavailable") }
        let decoded = request.compactAlbums == true ? WatchAlbumPacket.decode(data, direct: directIDs.contains(request.target))
            : try? JSONDecoder().decode(WatchLibraryPage.self, from: data)
        guard let page = decoded else {
            return .failure("unavailable")
        }
        guard status == .live, request.target == player?.id else { return .failure("disconnected") }
        if request.action.startsPlayback && page.error == nil {
            WKInterfaceDevice.current().play(.click)
            refresh()
            scheduleRefresh()
        }
        return page
    }

    func cachedAlbums(target: String) -> [WatchLibraryPage.Item]? {
        guard target == albumCovers.target, let recent = catalogues[target],
              ProcessInfo.processInfo.systemUptime < recent.1 else { return nil }
        return recent.0
    }

    func rememberAlbums(_ rows: [WatchLibraryPage.Item], target: String) {
        guard sources[target] != nil else { return }
        catalogues[target] = rows.count <= 2500 && !rows.isEmpty
            ? (rows, ProcessInfo.processInfo.systemUptime + 60) : nil
    }

    func cacheLibrary(_ index: AlbumIndex, target: String) {
        guard let source = sources[target] else { return }
        var revisions: [String: String] = [:]
        for row in index.entries {
            if let revision = row.album.artRevision { revisions[row.album.id] = revision }
        }
        if albumCovers.target == target, let previous = sources[target], previous.differs(from: revisions) {
            albumCovers.select(nil)
            albumCovers.select(target)
        }
        let ids = index.preloadOrder.filter { revisions[$0] != "" }
        var enqueue: WatchCoverLibrary.Enqueue?
        #if !targetEnvironment(simulator)
        enqueue = { [weak self] in await self?.queueOnPhone($0) ?? false }
        #endif
        source.sync(ids, target: target, revisions: revisions, enqueue: enqueue) { [weak self] batch in
            await self?.fetchCovers(batch, target: target) ?? [:]
        }
        source.setActive(visible)
    }

    // Only the display window needs decoded images. During a fast jump, a
    // resident JPEG can be shown in the same frame without a new message.
    func cover(_ id: String, target: String) -> UIImage? {
        guard let data = coverLibrary.cached(id, target: target) ?? albumCovers.cached(id, target: target)
        else { return nil }
        let key = data as NSData
        if let hit = decoded.object(forKey: key) { return hit }
        guard let image = UIImage(data: data) else { return nil }
        decoded.setObject(image, forKey: key, cost: Int(image.size.width * image.size.height * 4))
        return image
    }

    func stopCovers() { albumCovers.stop() }

    func requestCovers(_ ids: [String], target: String) {
        albumCovers.request(ids, target: target) { [weak self] batch in
            guard let self, self.status == .live, self.player?.id == target else { return [:] }
            #if DEBUG && targetEnvironment(simulator)
            if self.fixture {
                return Dictionary(uniqueKeysWithValues: batch.compactMap { id -> (String, Data)? in
                    guard let n = Int(id), let data = self.previewCover(index: n)?.jpegData(compressionQuality: 0.78)
                    else { return nil }
                    return (id, data)
                })
            }
            #endif
            return await self.coverLibrary.window(batch, target: target) { [weak self] ids in
                await self?.fetchCovers(ids, target: target) ?? [:]
            }
        }
    }

    private func fetchCovers(_ batch: [String], target: String) async -> [String: Data] {
        guard let first = batch.first, status == .live, let source = sources[target] else { return [:] }
        if directIDs.contains(target), let mac = macs[target] {
            var images: [String: Data] = [:]
            for id in batch {
                guard !Task.isCancelled, visible, source === sources[target], macs[target] === mac else { break }
                let request = WatchRequest(action: .albumCover, target: target, playlistID: id)
                if let data = try? await mac.send(request), data.count < 48 * 1024,
                   let page = try? JSONDecoder().decode(WatchLibraryPage.self, from: data),
                   page.error == nil { images[id] = page.thumbnailData }
            }
            return images
        }
        let request = WatchRequest(action: .albumCover, target: target, playlistID: first,
                                   neighbors: batch.count > 1 ? Array(batch.dropFirst()) : nil)
        guard let data = await send(request), status == .live,
              sources[target] === source, data.count < 48 * 1024 else { return [:] }
        if let images = WatchCoverBatch.decode(data, requested: batch) { return images }
        // Older phones ignore the neighbours and reply with the primary JPEG only.
        guard let page = try? JSONDecoder().decode(WatchLibraryPage.self, from: data),
              page.error == nil, let bytes = page.thumbnailData else { return [:] }
        return [first: bytes]
    }

    private func scheduleRefresh() {
        check?.cancel()
        check = Task {
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled { refresh() }
        }
    }

    func command(_ request: WatchRequest) {
        #if DEBUG && targetEnvironment(simulator)
        if fixture {
            if request.action == .play || request.action == .pause,
               let player, player.id == request.target, player.trackID == request.trackID {
                preview(song: player.title, playing: request.action == .play)
            }
            return
        }
        #endif
        guard !busy, visible, status == .live, let player, request.target == player.id,
              player.trackID == request.trackID else { return }
        busy = true
        let epoch = generation
        Task {
            let success = await transport(request)
            guard generation == epoch else { return }
            busy = false
            if success { WKInterfaceDevice.current().play(.click) }
            // Connect acknowledges dispatch before the other player reports
            // the new state. Read it again even for an inactive output.
            scheduleRefresh()
        }
    }

    // Only the final detent in a burst is sent. Never queue transport actions
    // for later delivery when the watch or the selected player is offline.
    func setVolume(_ value: Double, for source: WatchPlayer) {
        #if DEBUG && targetEnvironment(simulator)
        if fixture {
            pendingVolume = min(max(0, value), source.volumeCeiling)
            return
        }
        #endif
        guard visible, status == .live, source.supportsVolume, player?.id == source.id else { return }
        let volume = min(max(0, value), source.volumeCeiling)
        pendingVolume = volume
        adjustment?.cancel()
        adjustment = Task {
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else { return }
            if status == .live, let current = player, current.id == source.id, current.trackID == source.trackID {
                if !(await transport(current.request(.volume, value: volume))), !Task.isCancelled { scheduleRefresh() }
            }
            if !Task.isCancelled { pendingVolume = nil }
        }
    }
}

#if DEBUG && targetEnvironment(simulator)
private extension WatchRemote {
    var fixture: Bool {
        Bundle.main.bundleIdentifier == "com.Fclosesource.sonara.qa.watchkitapp"
            && ProcessInfo.processInfo.environment["SONARA_LAYOUT_FIXTURE"] == "1"
    }

    func preview(song: String? = nil, playing: Bool = true) {
        let phoneSelected = selection.target == nil || player?.local == true
        let phoneSong = phoneSelected ? song : nil
        let macSong = phoneSelected ? nil : song
        let phone = WatchPlayer(id: "local", name: "iPhone", title: phoneSong ?? "琥珀色", artist: "声音实验室",
                                album: "", trackID: "one", playing: phoneSelected && playing, position: 72,
                                duration: 235, volume: 0.6, volumeCeiling: 1, supportsVolume: true,
                                muted: false, shuffle: false, loop: "off")
        let peer = WatchPlayer(id: "peer:qa", name: "MacBook Pro", title: macSong ?? "Moonrise", artist: "Sonara Lab",
                               album: "", trackID: "two", playing: macSong != nil && playing, position: macSong == nil ? 112 : 0,
                               duration: 231, volume: 0.75, volumeCeiling: 1, supportsVolume: true,
                               muted: false, shuffle: true, loop: "all")
        selection.update(WatchSnapshot(active: phone.id, players: [phone, peer], sampledAt: Date()))
        status = .live
        loadCover()
    }

    // Original, local-only artwork makes the blurred background and the
    // contrast of controls visible even on an offline layout-test simulator.
    func previewCover(index: Int) -> UIImage? {
        let hue = (0.075 + Double(index) * 0.53).truncatingRemainder(dividingBy: 1)
        let sky = Color(hue: hue, saturation: 0.84, brightness: 0.96)
        let ink = Color(hue: hue, saturation: 0.81, brightness: 0.18)
        let glow = Color(hue: hue, saturation: 0.29, brightness: 1)
        let canvas = Canvas { context, size in
            let frame = CGRect(origin: .zero, size: size)
            context.fill(Path(frame), with: .linearGradient(Gradient(colors: [ink, sky, glow]),
                                                            startPoint: .zero, endPoint: CGPoint(x: 80, y: 145)))
            let center = CGPoint(x: 64 + CGFloat(index * 47 % 80), y: 83)
            for radius: CGFloat in [66, 58, 50, 42] {
                let disc = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                                                  width: radius * 2, height: radius * 2))
                if radius == 42 { context.fill(disc, with: .color(.white.opacity(0.94))) }
                else { context.stroke(disc, with: .color(.white.opacity(0.36)), lineWidth: 0.9) }
            }
            for i in 0..<18 {
                let y = CGFloat(96 + i * 6)
                let bend = CGFloat(42 * cos(Double(index) + Double(i) * 0.21))
                var ridge = Path()
                ridge.move(to: CGPoint(x: 0, y: y))
                ridge.addCurve(to: CGPoint(x: 220, y: y - 10), control1: CGPoint(x: 82, y: y + bend),
                               control2: CGPoint(x: 138, y: y - bend))
                ridge.addLine(to: CGPoint(x: 220, y: 220))
                ridge.addLine(to: CGPoint(x: 0, y: 220))
                context.fill(ridge, with: .linearGradient(Gradient(colors: [sky, ink]),
                                                         startPoint: CGPoint(x: 0, y: 90),
                                                         endPoint: CGPoint(x: 170, y: 187)))
                context.stroke(ridge, with: .color(glow.opacity(0.54)), lineWidth: 1)
            }
        }.frame(width: 220, height: 220)
        return ImageRenderer(content: canvas).uiImage
    }

    func previewLibrary(_ request: WatchRequest) -> WatchLibraryPage {
        typealias Item = WatchLibraryPage.Item
        switch request.action {
        case .albums:
            let titles = ["琥珀色", "Moonrise", "晴空来信", "潮汐", "Northern Lights", "回声",
                          "Saffron", "雨后小径", "漫长而安静的夏天", "Drift", "飞鸟集", "山海之间",
                          "Glasshouse", "夜航", "浮光", "Lumen", "晨雾", "蓝色时刻",
                          "After Hours", "有风的地方", "留白", "April", "拾光", "薄暮"]
            let artists = ["声音实验室", "Sonara Lab", "North Shore", "林间"]
            let offset = request.offset ?? 0
            let items = titles.indices.dropFirst(offset).prefix(20).map { i in
                Item(id: String(i), title: titles[i], subtitle: artists[i % artists.count], count: 3,
                     year: i == 7 ? 0 : 2026 - (i * 3 % 17), added: 1_755_000_000_000 - Int64(i) * 86_400_000)
            }
            return WatchLibraryPage(items: items, more: offset + items.count < titles.count)
        case .albumCover:
            guard let index = Int(request.playlistID ?? ""), (0..<24).contains(index) else { return .failure("stale") }
            let jpeg = previewCover(index: index)?.jpegData(compressionQuality: 0.78)
            return WatchLibraryPage(items: [], more: false, thumbnail: jpeg?.base64EncodedString())
        case .playlists:
            let names = ["晚风", "星河漫游", "微光 · 适合在傍晚回家路上听的歌"]
            return WatchLibraryPage(items: names.map {
                Item(id: $0, title: $0, subtitle: "", count: 3)
            }, more: false)
        case .tracks, .albumTracks:
            let songs = ["Nightfall", "星云里的回声与海浪的交响诗", "Afterglow"]
            return WatchLibraryPage(items: songs.map {
                Item(id: $0, title: $0, subtitle: "Sonara Lab", count: 0)
            }, more: false)
        case .playPlaylist, .playAlbum:
            preview(song: request.trackID.isEmpty ? "Nightfall" : request.trackID)
            return WatchLibraryPage(items: [], more: false)
        default: return .failure("invalid")
        }
    }
}
#endif
