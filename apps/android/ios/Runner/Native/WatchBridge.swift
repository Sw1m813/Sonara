import UIKit
import WatchConnectivity

/// The paired watch receives playback metadata, thumbnails and scoped Mac
/// access. The phone's original Connect credentials stay on the phone.
@MainActor
final class WatchBridge: NSObject, WCSessionDelegate {
    private weak var store: SonaraStore?
    private var pending: Task<Void, Never>?
    private var endpointUpdate: Task<Void, Never>?
    private var endpointsChanged = false
    private var interactionTimeout: Task<Void, Never>?
    private var interactionActive = false
    private var lastActivity: (active: Bool, background: Bool)?
    private var pendingReplies = 0
    private var replyTask = UIBackgroundTaskIdentifier.invalid
    private struct CoverKey: Hashable, Codable {
        let target, album: String
    }

    private final class CoverLoad {
        var image: Data?
        var disconnected = false
        var done = false
    }

    private var coverLoads: [CoverKey: CoverLoad] = [:]
    private var coverListeners: [UUID: AsyncStream<Void>.Continuation] = [:]
    #if !targetEnvironment(simulator)
    private var outbox: CoverOutbox?
    #endif

    init(store: SonaraStore) {
        self.store = store
        super.init()
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        NotificationCenter.default.addObserver(self, selector: #selector(phonePhaseChanged(_:)),
                                               name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(phonePhaseChanged(_:)),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
        #if !targetEnvironment(simulator)
        NotificationCenter.default.addObserver(self, selector: #selector(resumeAfterActivation(_:)),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
        #endif
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    // Interactive requests arrive even when iOS launches the phone app
    // without a scene. Only the remote service needs to be active.
    private func watchInteraction() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        store?.start()
        interactionActive = true
        syncActivity()
        interactionTimeout?.cancel()
        interactionTimeout = Task { [weak self] in
            // A visible watch requests a fresh player snapshot every 12s.
            // Release discovery even if no reachability callback arrived.
            try? await Task.sleep(for: .seconds(30))
            if !Task.isCancelled { self?.endInteraction() }
        }
    }

    private func endInteraction() {
        interactionTimeout?.cancel()
        interactionTimeout = nil
        interactionActive = false
        syncActivity()
    }

    private func syncActivity() {
        guard let store, store.ready else { return }
        let background = UIApplication.shared.applicationState == .background
        guard interactionActive != lastActivity?.active || background != lastActivity?.background else { return }
        lastActivity = (interactionActive, background)
        store.command("watchActive", ["value": interactionActive, "background": background])
    }

    @objc private func phonePhaseChanged(_ notification: Notification) {
        syncActivity()
        if notification.name == UIApplication.didBecomeActiveNotification { syncEndpoints() }
        if notification.name == UIApplication.didEnterBackgroundNotification { protectReplies() }
    }

    // Protect actual in-flight work, not the intervals between requests.
    private func protectReplies() {
        guard pendingReplies > 0, replyTask == .invalid, UIApplication.shared.applicationState != .active else { return }
        replyTask = UIApplication.shared.beginBackgroundTask(withName: "Sonara Watch response") { [weak self] in
            self?.finishReplyTask()
        }
    }

    private func finishReplyTask() {
        guard replyTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(replyTask)
        replyTask = .invalid
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState,
                             error: Error?) {
        if state == .activated {
            #if !targetEnvironment(simulator)
            logWatchStatus(session)
            #endif
            Task { @MainActor in
                if reachable { watchInteraction() }
                #if !targetEnvironment(simulator)
                restoreTransfers()
                #endif
                publish()
            }
        }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {
        Task { @MainActor in
            endpointUpdate?.cancel()
            endpointUpdate = nil
            endInteraction()
            #if !targetEnvironment(simulator)
            outbox?.stop()
            outbox = nil
            #endif
        }
    }
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        #if !targetEnvironment(simulator)
        logWatchStatus(session)
        #endif
        Task { @MainActor in
            if reachable { watchInteraction() } else { endInteraction() }
            publish()
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessageData data: Data,
                             replyHandler: @escaping (Data) -> Void) {
        Task { @MainActor in
            pendingReplies += 1
            protectReplies()
            defer {
                pendingReplies -= 1
                if pendingReplies == 0 { finishReplyTask() }
            }
            replyHandler(await response(to: data))
        }
    }

    func response(to data: Data) async -> Data {
        if data == Data("sonaraMacs".utf8) {
            guard pairedWatch, let store else { return Data() }
            store.start()
            for _ in 0..<50 where !store.connect.ready && store.failure == nil {
                try? await Task.sleep(for: .milliseconds(100))
            }
            return await endpointData() ?? Data()
        }
        if data.count < 45 * 1024, let manifest = WatchCoverManifest.decode(data) {
            #if targetEnvironment(simulator)
            return Data()
            #else
            if outbox == nil { restoreTransfers() }
            guard let store, store.ready, let outbox, outbox.active,
                  let state = try? await store.fetch(WatchSnapshot.self, "watchState"),
                  state.error == nil,
                  state.players.contains(where: { $0.id == manifest.target && $0.supportsPlaylists == true }),
                  self.outbox === outbox, outbox.active, outbox.enqueue(manifest) else { return Data() }
            resumeTransfers()
            return Data([1])
            #endif
        }
        guard data.count <= 4096,
              let request = try? JSONDecoder().decode(WatchRequest.self, from: data),
              request.valid, let store else { return Data() }

        // A watch message can cold-launch iOS without creating a window.
        watchInteraction()
        store.start()
        for _ in 0..<50 where !store.ready && store.failure == nil {
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard store.ready else { return Data() }
        syncActivity()
        do {
            if request.action == .albumCover, let primary = request.playlistID, let neighbors = request.neighbors {
                return try await coverBatch(primary, neighbors: neighbors, target: request.target, store: store)
            }
            if request.action.library {
                var page = try await store.fetch(WatchLibraryPage.self, "watchLibrary", request.arguments)
                if request.action == .albums, request.compactAlbums == true, page.more,
                   !page.items.isEmpty, page.error == nil {
                    return try await albumIndex(first: page, request: request, store: store)
                }
                if request.action == .albums, !page.items.isEmpty, page.error == nil {
                    // Bound prefetch time. A slow peer should still show its
                    // first page, and every new offset stays on this target.
                    let clock = ContinuousClock()
                    let deadline = clock.now + .milliseconds(500)
                    while page.more && page.items.count < WatchLibraryPage.albumBatchLimit &&
                            clock.now < deadline && !Task.isCancelled {
                        var next = request
                        next.offset = (request.offset ?? 0) + page.items.count
                        guard next.valid else { break }
                        let reply = try await store.fetch(WatchLibraryPage.self, "watchLibrary", next.arguments)
                        if let failure = reply.error { return try WatchLibraryPage.failure(failure).packet() }
                        guard let batch = try page.appendingAlbums(reply) else { break }
                        page = batch
                    }
                }
                if request.action.startsPlayback && page.error == nil { publish() }
                return try page.packet(for: request.action)
            }
            if request.action == .artwork {
                let state = try await store.fetch(WatchSnapshot.self, "watchState")
                guard let url = state.cover(for: request), !url.isEmpty,
                      let image = await ArtworkCache.shared.load(url, width: 200, store: store),
                      let jpeg = image.jpegData(compressionQuality: 0.65),
                      jpeg.count <= 32 * 1024 else { return Data() }
                return jpeg
            }
            return try await packet(request, store: store)
        } catch { return Data() }
    }

    // On a typical library one compressed index replaces multiple watch round
    // trips and avoids loading the wrong first sleeve from a partial sort.
    private func albumIndex(first: WatchLibraryPage, request: WatchRequest, store: SonaraStore) async throws -> Data {
        var items = first.items
        var more = first.more
        let clock = ContinuousClock()
        let deadline = clock.now + .milliseconds(420)
        while more && items.count < WatchAlbumPacket.maxItems && clock.now < deadline && !Task.isCancelled {
            var next = request
            next.offset = (request.offset ?? 0) + items.count
            guard next.valid, let reply = try? await store.fetch(WatchLibraryPage.self, "watchLibrary", next.arguments),
                  reply.error == nil, !reply.items.isEmpty, reply.items.count <= 20, reply.thumbnail == nil,
                  items.count + reply.items.count <= WatchAlbumPacket.maxItems else { break }
            items.append(contentsOf: reply.items)
            more = reply.more
        }
        // Unusually long titles may exceed the packet budget. The next watch
        // request resumes from precisely the number of items actually delivered.
        while items.count > first.items.count {
            if let bytes = try WatchAlbumPacket.encode(.init(items: items, more: more)) { return bytes }
            items.removeLast(min(60, items.count - first.items.count))
            more = true
        }
        return try first.packet(for: .albums)
    }

    private func startCover(_ album: String, target: String, primary: Bool, store: SonaraStore) -> CoverLoad? {
        let key = CoverKey(target: target, album: album)
        if let current = coverLoads[key] { return current }
        // Keep the last slot for a new selection while neighbors are loading.
        guard coverLoads.count < (primary ? 5 : 4) else { return nil }
        let load = CoverLoad()
        coverLoads[key] = load
        Task(priority: primary ? .userInitiated : .utility) {
            let single = WatchRequest(action: .albumCover, target: target, playlistID: album)
            if let page = try? await store.fetch(WatchLibraryPage.self, "watchLibrary", single.arguments) {
                load.disconnected = page.error == "disconnected"
                if page.error == nil, page.items.isEmpty, !page.more { load.image = page.thumbnailData }
            }
            // Only the actual Flutter reply releases the slot. A watch batch
            // can finish earlier, and another batch may still need this load.
            load.done = true
            coverLoads[key] = nil
            for listener in coverListeners.values { listener.yield() }
        }
        return load
    }

    private func coverBatch(_ primary: String, neighbors: [String], target: String, store: SonaraStore) async throws -> Data {
        let (events, signal) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let token = UUID()
        coverListeners[token] = signal
        var timeout = Task {
            try await Task.sleep(for: .seconds(10))
            signal.finish()
        }
        defer {
            timeout.cancel()
            coverListeners[token] = nil
            signal.finish()
        }

        var loads: [String: CoverLoad] = [:]
        var waitingForNeighbors = false
        signal.yield()
        for await _ in events {
            if loads.isEmpty {
                // A full pool wakes us as soon as any slot becomes available.
                guard let first = startCover(primary, target: target, primary: true, store: store) else { continue }
                loads[primary] = first
                for id in neighbors {
                    loads[id] = startCover(id, target: target, primary: false, store: store)
                }
            }
            if loads.values.allSatisfy(\.done) { break }
            if !waitingForNeighbors, loads[primary]?.done == true {
                waitingForNeighbors = true
                timeout.cancel()
                timeout = Task {
                    try await Task.sleep(for: .milliseconds(80))
                    signal.finish()
                }
            }
        }
        return try WatchCoverBatch.encode([primary] + neighbors, images: loads.compactMapValues(\.image))
    }

    private func packet(_ request: WatchRequest, store: SonaraStore) async throws -> Data {
        let method = request.action == .state ? "watchState" : "watchCommand"
        let snapshot = try await store.fetch(WatchSnapshot.self, method, request.arguments)
        return try snapshot.packet(at: Date(), accent: store.appearance.accent ?? store.appearance.darkAccent)
    }

    private var reachable: Bool {
        WCSession.isSupported() && WCSession.default.activationState == .activated
            && WCSession.default.isWatchAppInstalled && WCSession.default.isReachable
    }

    private var pairedWatch: Bool {
        WCSession.isSupported() && WCSession.default.activationState == .activated
            && WCSession.default.isPaired && WCSession.default.isWatchAppInstalled
    }

    // This configuration is independent of the current output and reachability.
    // A failed read must never replace a good context with an empty list.
    private func endpointData() async -> Data? {
        guard pairedWatch, let store, store.connect.ready,
              let json = try? await store.request("watchEndpoints"),
              pairedWatch, !Task.isCancelled, json.utf8.count < 45 * 1024 else { return nil }
        let data = Data(json.utf8)
        guard let value = try? JSONSerialization.jsonObject(with: data),
              value is [[String: Any]] else { return nil }
        return data
    }

    private func syncEndpoints() {
        guard pairedWatch, store?.connect.ready == true else { return }
        endpointsChanged = true
        guard endpointUpdate == nil else { return }
        endpointUpdate = Task {
            defer { if !Task.isCancelled { endpointUpdate = nil } }
            repeat {
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                endpointsChanged = false
                guard let data = await endpointData() else { continue }
                let session = WCSession.default
                if session.applicationContext["sonaraMacs"] as? Data != data {
                    try? session.updateApplicationContext(["sonaraMacs": data])
                }
            } while endpointsChanged && !Task.isCancelled
        }
    }

    // Only send while the watch is listening. Coalesce player/Connect changes
    // and leave normal playhead interpolation to the watch.
    func publish() {
        syncEndpoints()
        if interactionActive { syncActivity() }
        #if !targetEnvironment(simulator)
        resumeTransfers()
        #endif
        guard pending == nil, store?.ready == true, reachable else { return }
        pending = Task {
            defer { pending = nil }
            try? await Task.sleep(for: .milliseconds(180))
            guard let store, reachable,
                  let data = try? await packet(WatchRequest(action: .state), store: store), reachable else { return }
            WCSession.default.sendMessageData(data, replyHandler: nil, errorHandler: nil)
        }
    }
}

#if !targetEnvironment(simulator)
extension WatchBridge {
    // WCSession owns the transfer after submission. Keep each paired watch's
    // pending requests and temporary parcels in its own system-managed folder.
    @MainActor private final class CoverOutbox {
        typealias Entries = [CoverKey: String]
        let directory: URL
        var pending: Entries = [:]
        var submitted: [String: Entries] = [:]
        var worker: Task<Void, Never>?
        var background = UIBackgroundTaskIdentifier.invalid
        var expired = false

        static var location: URL? {
            let session = WCSession.default
            guard session.activationState == .activated, session.isWatchAppInstalled else { return nil }
            return session.watchDirectoryURL?.appendingPathComponent("SonaraCovers", isDirectory: true)
        }

        var active: Bool { directory == Self.location }
        private var ledger: URL { directory.appendingPathComponent("pending.plist") }

        init(directory: URL) throws {
            self.directory = directory
            let files = FileManager.default
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
            if let data = try? Data(contentsOf: ledger),
               let saved = try? PropertyListDecoder().decode(Entries.self, from: data), saved.count <= 4096 {
                pending = saved
            }
            let outstanding = Set(WCSession.default.outstandingFileTransfers.compactMap { transfer in
                transfer.file.metadata?["sonaraCovers"] as? Int == 1 ? transfer.file.fileURL.lastPathComponent : nil
            })
            for name in outstanding { submitted[name] = [:] }
            for file in try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                where file.pathExtension == "parcel" {
                guard outstanding.contains(file.lastPathComponent) else {
                    try? files.removeItem(at: file)
                    continue
                }
                guard let data = try? Data(contentsOf: file, options: .mappedIfSafe),
                      let parcel = WatchCoverParcel.decode(data) else { continue }
                var entries: Entries = [:]
                for (id, revision) in parcel.entries {
                    let key = CoverKey(target: parcel.target, album: id)
                    entries[key] = revision
                    if pending[key] == revision { pending[key] = nil }
                }
                submitted[file.lastPathComponent] = entries
            }
        }

        func enqueue(_ manifest: WatchCoverManifest) -> Bool {
            var next = pending
            for (id, revision) in manifest.entries {
                let key = CoverKey(target: manifest.target, album: id)
                if !submitted.values.contains(where: { $0[key] == revision }) {
                    next[key] = revision
                }
            }
            guard next.count <= 4096 else { return false }
            do {
                if next != pending { try save(next) }
                return true
            } catch { return false }
        }

        private func save(_ entries: Entries) throws {
            let bytes = try PropertyListEncoder().encode(entries)
            try bytes.write(to: ledger, options: .atomic)
            pending = entries
        }

        func submit(_ batch: Entries, target: String, images: [String: Data]) throws {
            var next = pending
            var revisions: [String: String] = [:]
            var sent: Entries = [:]
            for (key, revision) in batch where pending[key] == revision {
                next[key] = nil
                if images[key.album] != nil {
                    revisions[key.album] = revision
                    sent[key] = revision
                }
            }
            if !sent.isEmpty {
                let parcel = WatchCoverParcel(target: target, entries: revisions,
                                              images: images.filter { revisions[$0.key] != nil })
                let bytes = try parcel.encode()
                guard bytes.count < 1024 * 1024 else { throw CocoaError(.coderInvalidValue) }
                let file = directory.appendingPathComponent(UUID().uuidString + ".parcel")
                try bytes.write(to: file, options: .atomic)
                submitted[file.lastPathComponent] = sent
                _ = WCSession.default.transferFile(file, metadata: ["sonaraCovers": 1])
            }
            try save(next)
        }

        func stop(cancel: Bool = true) {
            if cancel { worker?.cancel() }
            worker = nil
            if background != .invalid {
                UIApplication.shared.endBackgroundTask(background)
                background = .invalid
            }
        }
    }

    nonisolated private func logWatchStatus(_ session: WCSession) {
        print("[Sonara Watch] paired=\(session.isPaired) installed=\(session.isWatchAppInstalled) reachable=\(session.isReachable)")
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        logWatchStatus(session)
        Task { @MainActor in
            restoreTransfers()
            syncEndpoints()
        }
    }

    nonisolated func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        guard fileTransfer.file.metadata?["sonaraCovers"] as? Int == 1 else { return }
        let file = fileTransfer.file.fileURL
        Task { @MainActor in
            let name = file.lastPathComponent
            if let outbox, outbox.submitted.removeValue(forKey: name) != nil {
                try? FileManager.default.removeItem(at: outbox.directory.appendingPathComponent(name))
            } else if file.pathExtension == "parcel", file.deletingLastPathComponent().lastPathComponent == "SonaraCovers" {
                try? FileManager.default.removeItem(at: file)
            }
            resumeTransfers()
        }
    }

    private func restoreTransfers() {
        let directory = CoverOutbox.location
        if outbox?.directory != directory {
            outbox?.stop()
            outbox = directory.flatMap { try? CoverOutbox(directory: $0) }
        }
        resumeTransfers()
    }

    @objc private func resumeAfterActivation(_ notification: Notification) {
        outbox?.expired = false
        restoreTransfers()
    }

    private func resumeTransfers() {
        guard let outbox, outbox.worker == nil, !outbox.expired, !outbox.pending.isEmpty,
              outbox.submitted.count < 24, outbox.active, let store, store.ready else { return }
        outbox.background = UIApplication.shared.beginBackgroundTask(withName: "Sonara album covers") { [weak outbox] in
            outbox?.expired = true
            outbox?.stop()
        }
        guard outbox.background != .invalid || UIApplication.shared.applicationState == .active else { return }
        outbox.worker = Task(priority: .utility) {
            defer { if !Task.isCancelled { outbox.stop(cancel: false) } }
            while !Task.isCancelled, outbox.active, outbox.submitted.count < 24, !outbox.pending.isEmpty {
                guard let state = try? await store.fetch(WatchSnapshot.self, "watchState"),
                      !Task.isCancelled, outbox.active else { break }
                let available = Set(state.players.filter { $0.supportsPlaylists == true }.map(\.id))
                guard let target = outbox.pending.keys.first(where: { available.contains($0.target) })?.target
                else { break }
                var batch: CoverOutbox.Entries = [:]
                for (key, revision) in outbox.pending where key.target == target {
                    batch[key] = revision
                    if batch.count == 24 { break }
                }
                guard let images = await backgroundCovers(Array(batch.keys), store: store),
                      !Task.isCancelled, outbox.active else { break }
                do { try outbox.submit(batch, target: target, images: images) }
                catch { break }
            }
        }
    }

    // Background work shares the foreground's deduplication and slot budget.
    // Leave three slots free for the crown, and stop scheduling on expiration.
    private func backgroundCovers(_ keys: [CoverKey], store: SonaraStore) async -> [String: Data]? {
        let (events, signal) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let token = UUID()
        coverListeners[token] = signal
        defer { coverListeners[token] = nil; signal.finish() }
        var todo = keys
        var active: [CoverKey: CoverLoad] = [:]
        var images: [String: Data] = [:]
        signal.yield()
        for await _ in events {
            if Task.isCancelled { break }
            for (key, load) in active where load.done {
                if load.disconnected { return nil }
                images[key.album] = load.image
                active[key] = nil
            }
            while active.count < 2, let key = todo.last, coverLoads.count < 2 || coverLoads[key] != nil,
                  let load = startCover(key.album, target: key.target, primary: false, store: store) {
                active[key] = load
                todo.removeLast()
            }
            if todo.isEmpty && active.isEmpty { break }
        }
        return images
    }
}
#endif
