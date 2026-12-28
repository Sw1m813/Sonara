import Foundation
import Observation

/// Owns the current device's compressed album art. The disk cache spans
/// sessions. The working set in memory is bounded independently of library size.
@MainActor @Observable
final class WatchCoverLibrary {
    typealias Fetch = @MainActor ([String]) async -> [String: Data]
    typealias Enqueue = @MainActor (WatchCoverManifest) async -> Bool
    @ObservationIgnored private var enqueue: Enqueue?
    @ObservationIgnored private var revisions: [String: String] = [:]
    @ObservationIgnored private var diskKeys: [String: String] = [:]
    @ObservationIgnored private var resident = true
    private(set) var saved = 0
    private(set) var total = 0
    private(set) var syncing = false
    private var bytes: [String: Data] = [:]
    @ObservationIgnored private var byteCount = 0
    @ObservationIgnored private var stored = Set<String>()
    @ObservationIgnored private var ids: [String] = []
    @ObservationIgnored private var target: String?
    @ObservationIgnored private var active = false
    @ObservationIgnored private var epoch = 0
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var transfers: [String: Task<[String: Data], Never>] = [:]
    @ObservationIgnored private var fetch: Fetch?
    @ObservationIgnored private var foreground = 0
    @ObservationIgnored private var writeFailed = false
    private let store: WatchCoverStore
    private let memoryLimit = 12 * 1024 * 1024

    init(store: WatchCoverStore = WatchCoverStore()) { self.store = store }

    func select(_ device: String?) {
        guard device != target else { return }
        pause()
        invalidateTransfers()
        target = device
        ids = []
        revisions = [:]
        diskKeys = [:]
        enqueue = nil
        stored.removeAll()
        bytes.removeAll()
        byteCount = 0
        saved = 0
        total = 0
        fetch = nil
    }

    private func invalidateTransfers() {
        epoch &+= 1
        for task in transfers.values { task.cancel() }
        transfers.removeAll()
        foreground = 0
    }

    func differs(from next: [String: String]) -> Bool { revisions != next }

    func setResident(_ value: Bool) {
        guard resident != value else { return }
        resident = value
        if !value {
            bytes.removeAll()
            byteCount = 0
        } else if active, !stored.isEmpty {
            let version = epoch
            Task { [weak self] in
                guard let self, let device = self.target else { return }
                await self.warm(device, version: version)
            }
        }
    }

    private func localImages(_ device: String, _ batch: [String]) async -> [String: Data] {
        let keys = batch.map { diskKeys[$0] ?? $0 }
        let local = await store.read(target: device, ids: keys)
        var images = [String: Data]()
        for (id, key) in zip(batch, keys) { images[id] = local[key] }
        return images
    }

    private func warm(_ device: String, version: Int) async {
        guard resident else { return }
        let hits = ids.filter { stored.contains($0) && bytes[$0] == nil }
        for start in stride(from: 0, to: hits.count, by: 64) {
            guard active, resident, version == epoch, byteCount < memoryLimit else { return }
            let data = await localImages(device, Array(hits[start...].prefix(64)))
            guard !Task.isCancelled, version == epoch else { return }
            keep(data)
        }
    }

    func setActive(_ value: Bool) {
        guard value != active else { return }
        active = value
        if active { resume() } else { pause() }
    }

    /// Only call with a complete library. Keep an existing pass when leaving
    /// and reopening the browser, even when the sort order has changed.
    func sync(_ ordered: [String], target device: String, revisions next: [String: String] = [:],
              enqueue: Enqueue? = nil, load: @escaping Fetch) {
        guard device == target else { return }
        let current = Set(ordered)
        let changed = Set(ids) != current || revisions != next
        if worker != nil && !changed { return }
        pause()
        if changed && !ids.isEmpty { invalidateTransfers() }
        let revised = current.filter { revisions[$0] != next[$0] }
        stored.subtract(revised)
        for id in revised { bytes[id] = nil }
        revisions = next
        diskKeys = [:]
        for id in next.keys { diskKeys[id] = WatchCoverManifest.key(id, next[id]) }
        self.enqueue = enqueue
        ids = ordered
        total = current.count
        stored.formIntersection(current)
        saved = stored.count
        bytes = bytes.filter { current.contains($0.key) }
        byteCount = bytes.values.reduce(0) { $0 + $1.count }
        fetch = load
        resume()
    }

    private func pause() {
        worker?.cancel()
        worker = nil
        syncing = false
    }

    func resume() {
        guard active, worker == nil, let target, let fetch else { return }
        syncing = true
        writeFailed = false
        worker = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            await self.fill(target, load: fetch)
            guard !Task.isCancelled else { return }
            self.syncing = false
            self.worker = nil
        }
    }

    func cached(_ id: String, target device: String) -> Data? {
        target == device ? bytes[id] : nil
    }

    private func keep(_ images: [String: Data]) {
        guard resident else { return }
        for (id, data) in images {
            let cost = data.count - (bytes[id]?.count ?? 0)
            if byteCount + cost <= memoryLimit {
                bytes[id] = data
                byteCount += cost
            }
        }
    }

    /// The visible window can fetch immediately while a speculative batch is
    /// in flight. Disk hits never need a phone round trip.
    func window(_ batch: [String], target device: String, load: @escaping Fetch) async -> [String: Data] {
        guard target == device, active else { return [:] }
        let version = epoch
        foreground += 1
        defer { if version == epoch { foreground -= 1 } }
        var result: [String: Data] = [:]
        for id in batch { result[id] = bytes[id] }
        let missing = batch.filter { result[$0] == nil && revisions[$0] != "" }
        if missing.isEmpty { return result }
        let local = await localImages(device, missing)
        guard version == epoch, active else { return [:] }
        keep(local)
        result.merge(local) { _, new in new }
        let remote = missing.filter { local[$0] == nil }
        // Never block a disk hit behind a cold image. The visible scheduler
        // will ask for the remaining IDs after drawing this result.
        if let first = remote.first, first == batch.first {
            let fresh = await download(remote, device, load: load)
            result.merge(fresh) { _, new in new }
        }
        return version == epoch ? result : [:]
    }

    private func download(_ batch: [String], _ device: String, load: @escaping Fetch) async -> [String: Data] {
        guard !batch.isEmpty, active, target == device, !Task.isCancelled else { return [:] }
        let version = epoch
        let fresh = batch.filter { transfers[$0] == nil }
        if !fresh.isEmpty {
            let task = Task { @MainActor [weak self] () -> [String: Data] in
                guard let self, self.epoch == version else { return [:] }
                defer {
                    if self.epoch == version {
                        for id in fresh { self.transfers[id] = nil }
                    }
                }
                guard self.active, !Task.isCancelled else { return [:] }
                let images = await load(fresh).filter { fresh.contains($0.key) }
                guard version == self.epoch, !Task.isCancelled else { return [:] }
                self.keep(images)
                var payload = [String: Data]()
                for (id, image) in images { payload[self.diskKeys[id] ?? id] = image }
                let keys = await self.store.save(target: device, images: payload)
                let written = images.keys.filter { keys.contains(self.diskKeys[$0] ?? $0) }
                guard version == self.epoch else { return [:] }
                if !images.isEmpty && written.isEmpty { self.writeFailed = true }
                self.stored.formUnion(written)
                self.saved = min(self.total, self.stored.count)
                return images
            }
            for id in fresh { transfers[id] = task }
        }
        // Snapshot handles before awaiting. A sibling can finish at any time.
        let tasks = batch.compactMap { transfers[$0] }
        var result: [String: Data] = [:]
        for task in tasks {
            for (id, image) in await task.value where batch.contains(id) { result[id] = image }
        }
        return version == epoch ? result : [:]
    }

    /// Background files may outlive a session or even an app process.
    /// The receiving store validates each image and writes revision-specific files.
    func received(_ parcel: WatchCoverParcel, written: Set<String>) {
        guard target == parcel.target else { return }
        let accepted = parcel.images.filter { id, _ in
            (revisions[id] ?? "") == parcel.entries[id] && written.contains(diskKeys[id] ?? id)
        }
        let current = Set(ids)
        let relevant = accepted.filter { current.contains($0.key) }
        stored.formUnion(relevant.keys)
        keep(relevant)
        saved = stored.count
    }

    private func fill(_ device: String, load: @escaping Fetch) async {
        let local = await store.index(target: device, ids: ids.map { diskKeys[$0] ?? $0 })
        guard !Task.isCancelled else { return }
        stored = Set(ids.filter { local.contains(diskKeys[$0] ?? $0) })
        saved = stored.count
        await warm(device, version: epoch)
        guard !Task.isCancelled else { return }
        if let enqueue {
            var handedOff = false
            let missing = ids.filter { !stored.contains($0) }
            for start in stride(from: 0, to: missing.count, by: 200) {
                guard !Task.isCancelled, active else { return }
                var entries = [String: String]()
                for id in missing[start...].prefix(200) { entries[id] = revisions[id] ?? "" }
                guard await enqueue(.init(target: device, entries: entries)) else { break }
                handedOff = true
            }
            // Let the system deliver submitted parcels. A live watch can fill
            // gaps if delivery stalls. Visible covers always bypass this wait.
            var last = saved
            var idleSeconds = 0
            while handedOff && saved < total && idleSeconds < 15 {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, active else { return }
                idleSeconds = saved == last ? idleSeconds + 1 : 0
                last = saved
            }
        }
        // Give the initial on-screen window the first transfer. Preload
        // group starts next, then fill every remaining gap in the catalogue.
        try? await Task.sleep(for: .milliseconds(200))
        guard !Task.isCancelled else { return }
        var queue = ids.filter { !stored.contains($0) }[...]
        var retry: [String] = []
        while !queue.isEmpty || !retry.isEmpty {
            guard await idle() else { return }
            var batch = retry.filter { !stored.contains($0) }
            retry = []
            while batch.count < 4, let id = queue.popFirst() {
                if !stored.contains(id) { batch.append(id) }
            }
            guard !batch.isEmpty else { continue }
            _ = await download(batch, device, load: load)
            // The primary always fits. A neighbour omitted by the phone's
            // packet budget gets a turn at the front of the next batch.
            retry = batch.dropFirst().filter { !stored.contains($0) }
        }
        guard !Task.isCancelled else { return }
        // No-image and transient failures can look identical. Check each
        // remaining gap once individually; never persist negative responses.
        let stale = await store.stale(target: device, ids: stored.map { diskKeys[$0] ?? $0 })
        for id in ids where !stored.contains(id) || stale.contains(diskKeys[id] ?? id) {
            guard await idle() else { return }
            _ = await download([id], device, load: load)
        }
    }

    private func idle() async -> Bool {
        while foreground > 0 && !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(75))
        }
        return active && !Task.isCancelled && !writeFailed
    }
}
