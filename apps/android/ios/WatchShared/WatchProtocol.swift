import Foundation
import Compression
import Observation
import ImageIO

// Only these actions can cross the WatchConnectivity boundary. Never relay
// arbitrary Flutter method names, filesystem paths or network URLs.
struct WatchRequest: Codable, Sendable {
    enum Action: String, Codable, Sendable {
        case state, artwork, play, pause, prev, next, seek, volume, mute, shuffle
        case repeatMode = "repeat"
        case playlists, tracks, playPlaylist, albums, albumCover, albumTracks, playAlbum

        var library: Bool {
            switch self {
            case .playlists, .tracks, .playPlaylist, .albums, .albumCover, .albumTracks, .playAlbum: true
            default: false
            }
        }

        var startsPlayback: Bool { self == .playPlaylist || self == .playAlbum }
    }

    var action: Action
    var target: String = ""
    var trackID: String = ""
    var value: Double?
    var playlistID: String?
    var offset: Int?
    // Only the iPhone expands these into separate, device-scoped Dart requests.
    var neighbors: [String]? = nil
    var compactAlbums: Bool? = nil

    var valid: Bool {
        if compactAlbums != nil && action != .albums { return false }
        if let neighbors {
            guard action == .albumCover, !neighbors.isEmpty, let playlistID,
                  WatchCoverBatch.validIDs([playlistID] + neighbors) else { return false }
        }
        if action == .state {
            return target.isEmpty && trackID.isEmpty && value == nil && playlistID == nil && offset == nil
        }
        guard target == "local" || (target.hasPrefix("peer:") && target.count > 5) else { return false }
        if action.library {
            guard value == nil, (0...1_000_000).contains(offset ?? 0),
                  (playlistID?.utf8.count ?? 0) <= 128, trackID.utf8.count <= 128 else { return false }
            if action == .playlists || action == .albums { return playlistID == nil && trackID.isEmpty }
            guard playlistID?.isEmpty == false else { return false }
            if action.startsPlayback { return offset == nil }
            return trackID.isEmpty && (action != .albumCover || offset == nil)
        }
        guard !trackID.isEmpty, playlistID == nil, offset == nil else { return false }
        switch action {
        case .volume: return value.map { (0...1).contains($0) } ?? false
        case .seek: return value.map { $0.isFinite && $0 >= 0 } ?? false
        default: return value == nil
        }
    }

    var arguments: [String: Any] {
        var result: [String: Any] = ["target": target, "action": action.rawValue]
        if !trackID.isEmpty { result["trackID"] = trackID }
        if let playlistID { result["playlistID"] = playlistID }
        if let offset { result["offset"] = offset }
        if let value { result["value"] = value }
        return result
    }
}

// Binary data avoids base64 overhead. Order determines admission, never
// identity, so missing artwork cannot shift another album's image into place.
struct WatchCoverBatch {
    private static let packetLimit = 48 * 1024

    fileprivate static func validIDs(_ ids: [String]) -> Bool {
        (1...4).contains(ids.count) && ids.allSatisfy { !$0.isEmpty && $0.utf8.count <= 128 }
            && Set(ids).count == ids.count
    }

    private static func validJPEG(_ data: Data) -> Bool {
        guard data.count <= 30 * 1024, data.starts(with: [0xff, 0xd8, 0xff]),
              data.suffix(2) == Data([0xff, 0xd9]),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == "public.jpeg" else { return false }
        return CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
    }

    static func encode(_ orderedIDs: [String], images: [String: Data]) throws -> Data {
        guard validIDs(orderedIDs) else {
            throw EncodingError.invalidValue(orderedIDs.count, .init(codingPath: [], debugDescription: "Invalid album IDs"))
        }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        var accepted: [String: Data] = [:]
        var packet = try encoder.encode(accepted)
        for id in orderedIDs {
            guard let image = images[id], validJPEG(image) else { continue }
            accepted[id] = image
            let candidate = try encoder.encode(accepted)
            if candidate.count < packetLimit { packet = candidate }
            else { accepted[id] = nil }
        }
        return packet
    }

    static func decode(_ data: Data, requested: [String]) -> [String: Data]? {
        guard validIDs(requested), data.count < packetLimit, data.starts(with: "bplist00".utf8),
              let images = try? PropertyListDecoder().decode([String: Data].self, from: data),
              images.count <= requested.count,
              images.allSatisfy({ requested.contains($0.key) && validJPEG($0.value) }) else { return nil }
        return images
    }
}

struct WatchPlayer: Identifiable, Codable, Sendable {
    let id: String
    var name, title, artist, album: String
    let trackID: String
    let playing: Bool
    var position: Double
    let duration, volume, volumeCeiling: Double
    let supportsVolume, muted, shuffle: Bool
    let loop: String
    var cover: String?
    var hasArtwork: Bool?
    var supportsPlaylists: Bool?

    var local: Bool { id == "local" }
    var hasTrack: Bool { !trackID.isEmpty }
    var artworkKey: String { id + "/" + trackID }

    func elapsed(since anchor: Date, at date: Date) -> Double {
        let age = playing ? max(0, date.timeIntervalSince(anchor)) : 0
        return min(max(0, position + age), max(0, duration))
    }

    func request(_ action: WatchRequest.Action, value: Double? = nil) -> WatchRequest {
        WatchRequest(action: action, target: id, trackID: trackID, value: value)
    }
}

struct WatchSnapshot: Codable, Sendable {
    var active: String
    var players: [WatchPlayer]
    var error: String?
    var sampledAt: Date?
    var accent: UInt32?

    // Keep requests for covers separate so transports don't wait on network I/O.
    func cover(for request: WatchRequest) -> String? {
        players.first { $0.id == request.target && $0.trackID == request.trackID }?.cover
    }

    func packet(at date: Date, accent: UInt32?) throws -> Data {
        var copy = self
        copy.sampledAt = date
        copy.accent = accent
        for index in copy.players.indices {
            var player = copy.players[index]
            player.hasArtwork = player.cover?.isEmpty == false
            player.cover = nil
            player.name = String(player.name.prefix(64))
            player.title = String(player.title.prefix(160))
            player.artist = String(player.artist.prefix(120))
            player.album = String(player.album.prefix(120))
            copy.players[index] = player
        }
        return try JSONEncoder().encode(copy)
    }
}

// The same Mac may be advertised by the phone and reachable over HTTPS.
// Prefer its direct player and track ID, but keep the phone snapshot separate
// for failover. Each transport has its own sample clock.
struct WatchRoutes {
    private(set) var phone: WatchSnapshot?
    private(set) var desktops: [String: WatchSnapshot] = [:]

    @discardableResult
    mutating func receivePhone(_ state: WatchSnapshot) -> Bool {
        guard let stamp = state.sampledAt, stamp >= (phone?.sampledAt ?? .distantPast),
              state.players.contains(where: \.local) else { return false }
        phone = state
        return true
    }

    mutating func receiveDesktop(_ state: WatchSnapshot, id: String, at now: Date) -> Bool {
        guard id.hasPrefix("peer:"), state.players.count == 1, state.players[0].id == id,
              state.active == id else { return false }
        var copy = state
        copy.sampledAt = now
        desktops[id] = copy
        return true
    }

    mutating func dropPhone() { phone = nil }
    mutating func dropDesktop(_ id: String) { desktops[id] = nil }

    func merged(at now: Date) -> WatchSnapshot? {
        var players: [WatchPlayer] = []
        func append(_ state: WatchSnapshot, _ player: WatchPlayer) {
            var updated = player
            updated.position = player.elapsed(since: state.sampledAt ?? now, at: now)
            players.append(updated)
        }
        if let phone {
            for player in phone.players where desktops[player.id] == nil { append(phone, player) }
        }
        for id in desktops.keys.sorted() {
            if let state = desktops[id], let player = state.players.first { append(state, player) }
        }
        guard let first = players.first else { return nil }
        return WatchSnapshot(active: phone?.active ?? first.id, players: players,
                             sampledAt: now, accent: phone?.accent)
    }
}

// Pin the initial source until explicitly changed. A lost peer must never
// turn a tap on its pause button into a command for the phone.
struct WatchSelection {
    private(set) var snapshot: WatchSnapshot?
    var target: String?
    var player: WatchPlayer? { snapshot?.players.first { $0.id == target } }
    var timestamp: Date { snapshot?.sampledAt ?? .distantPast }

    @discardableResult
    mutating func update(_ next: WatchSnapshot) -> Bool {
        guard let date = next.sampledAt, date >= timestamp else { return false }
        if target == nil {
            target = next.players.first(where: { $0.playing })?.id
                ?? next.players.first(where: { $0.id == next.active && $0.hasTrack })?.id
                ?? next.players.first(where: { $0.hasTrack })?.id
                ?? next.active
        }
        snapshot = next
        return true
    }
}

struct WatchLibraryPage: Codable, Sendable {
    struct Item: Identifiable, Hashable, Codable, Sendable {
        let id, title, subtitle: String
        let count: Int
        var year: Int?
        var added: Int64?
        var artRevision: String?
    }
    let items: [Item]
    let more: Bool
    var error: String?
    var thumbnail: String?

    static func failure(_ key: String) -> Self { .init(items: [], more: false, error: key) }

    // Cover replies carry a single bounded JPEG. Never interpret a path, data
    // URL or arbitrary string from a remote player as an image source.
    var thumbnailData: Data? {
        guard let thumbnail, thumbnail.utf8.count <= 40 * 1024,
              let data = Data(base64Encoded: thumbnail), data.count <= 30 * 1024,
              data.starts(with: [0xff, 0xd8, 0xff]), data.suffix(2) == Data([0xff, 0xd9]) else { return nil }
        return data
    }

    // The phone combines consecutive, validated 20-item Connect replies.
    // Cap the encoded packet as well as the item count, since titles vary.
    static let albumBatchLimit = 200
    func appendingAlbums(_ next: Self) throws -> Self? {
        guard more, error == nil, next.error == nil, thumbnail == nil, next.thumbnail == nil,
              !next.items.isEmpty, next.items.count <= 20,
              items.count + next.items.count <= Self.albumBatchLimit else { return nil }
        let combined = Self(items: items + next.items, more: next.more)
        guard try JSONEncoder().encode(combined).count < 45 * 1024 else { return nil }
        return combined
    }

    func packet(for action: WatchRequest.Action? = nil) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        guard items.count <= (action == .albums ? Self.albumBatchLimit : 20),
              items.allSatisfy({ !$0.id.isEmpty && $0.id.utf8.count <= 128 }),
              action != .albumCover || (items.isEmpty && !more),
              thumbnail == nil || ((action == nil || action == .albumCover) && items.isEmpty
                  && !more && error == nil && thumbnailData != nil) else {
            return try encoder.encode(Self.failure("invalid"))
        }
        let data = try encoder.encode(self)
        return data.count < 48 * 1024 ? data : try encoder.encode(Self.failure("invalid"))
    }
}

/// Optional album-metadata transport. Only peers that explicitly opt in
/// receive LZFSE. Small pages retain their original JSON representation.
enum WatchAlbumPacket {
    static let maxItems = 600
    private static let rawLimit = 160 * 1024
    private static let wireLimit = 45 * 1024
    private static let marker = Data([0x53, 0x41, 0x4c, 0x01]) // SAL, version 1

    static func encode(_ page: WatchLibraryPage) throws -> Data? {
        guard valid(page) else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let json = try encoder.encode(page)
        guard json.count <= rawLimit else { return nil }
        if json.count < wireLimit { return json }

        var packet = Data(count: wireLimit - 1)
        let size = packet.withUnsafeMutableBytes { destination in
            json.withUnsafeBytes { source in
                compression_encode_buffer(
                    destination.bindMemory(to: UInt8.self).baseAddress!.advanced(by: marker.count),
                    destination.count - marker.count,
                    source.bindMemory(to: UInt8.self).baseAddress!, source.count, nil, COMPRESSION_LZFSE
                )
            }
        }
        guard size > 0 else { return nil }
        packet.replaceSubrange(0..<marker.count, with: marker)
        packet.count = marker.count + size
        return packet
    }

    static func decode(_ data: Data, direct: Bool = false) -> WatchLibraryPage? {
        guard !data.isEmpty else { return nil }
        let json: Data
        if data.starts(with: marker) {
            guard data.count > marker.count, data.count < wireLimit else { return nil }
            // The decoder reports the buffer size on truncation. One extra
            // byte distinguishes a full legal page from an oversized one.
            var expanded = Data(count: rawLimit + 1)
            let size = expanded.withUnsafeMutableBytes { destination in
                data.withUnsafeBytes { source in
                    compression_decode_buffer(
                        destination.bindMemory(to: UInt8.self).baseAddress!, destination.count,
                        source.bindMemory(to: UInt8.self).baseAddress!.advanced(by: marker.count),
                        source.count - marker.count, nil, COMPRESSION_LZFSE
                    )
                }
            }
            guard size > 0, size <= rawLimit else { return nil }
            expanded.count = size
            json = expanded
        } else {
            // Previous senders used a 48 KiB ceiling on a plain JSON packet.
            guard data.count < (direct ? 300 : 48) * 1024 else { return nil }
            json = data
        }
        guard let page = try? JSONDecoder().decode(WatchLibraryPage.self, from: json),
              valid(page), hasOnlyMetadata(json) else { return nil }
        return page
    }

    private static func valid(_ page: WatchLibraryPage) -> Bool {
        guard page.thumbnail == nil, page.items.count <= maxItems,
              !page.more || !page.items.isEmpty else { return false }
        if let error = page.error {
            return page.items.isEmpty && !page.more &&
                ["invalid", "stale", "unavailable", "unsupported", "empty", "disconnected"].contains(error)
        }
        var seen = Set<String>(minimumCapacity: page.items.count)
        for row in page.items {
            guard (1...128).contains(row.id.utf8.count),
                  !row.id.contains("/"), !row.id.contains("\\"), !row.id.contains(":"),
                  seen.insert(row.id).inserted, !row.title.isEmpty,
                  row.artRevision.map(WatchCoverManifest.validRevision) ?? true,
                  label(row.title), label(row.subtitle), (0...Int(Int32.max)).contains(row.count),
                  (0...9999).contains(row.year ?? 0),
                  (0...253_402_300_799_999).contains(row.added ?? 0) else { return false }
        }
        return true
    }

    private static func label(_ text: String) -> Bool {
        guard text.utf8.count <= 400 else { return false }
        return !text.contains("://") && !text.hasPrefix("/") && !text.hasPrefix("~/")
            && !text.hasPrefix("\\\\") && !text.lowercased().hasPrefix("file:")
    }

    // Codable normally ignores unknown fields. Do not accept a cover, URL
    // or other payload tucked into an otherwise well-formed metadata page.
    private static func hasOnlyMetadata(_ data: Data) -> Bool {
        let pageKeys: Set<String> = ["items", "more", "error"]
        let itemKeys: Set<String> = ["id", "title", "subtitle", "count", "year", "added", "artRevision"]
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object.keys.allSatisfy(pageKeys.contains),
              let items = object["items"] as? [[String: Any]] else { return false }
        return items.allSatisfy { $0.keys.allSatisfy(itemKeys.contains) }
    }
}

// Keep one moving window, not a backlog of every album crossed by the crown.
// A second transfer is reserved for a new selection outside the in-flight window.
@MainActor @Observable
final class WatchAlbumCovers<Cover> {
    typealias Load = @MainActor ([String]) async -> [String: Cover]
    private(set) var target: String?
    private var images: [String: Cover] = [:]
    @ObservationIgnored private var recent = [String]()
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var pending = Set<String>()
    @ObservationIgnored private var transfers = 0
    @ObservationIgnored private var wanted = [String]()
    @ObservationIgnored private var loader: Load?
    @ObservationIgnored private var unavailable: [String: TimeInterval] = [:]
    @ObservationIgnored private var retry = Set<String>()

    func select(_ device: String?) {
        guard target != device else { return }
        stop()
        target = device
        generation &+= 1
        images.removeAll()
        recent.removeAll()
        pending.removeAll()
        unavailable.removeAll()
        transfers = 0
    }

    func cached(_ id: String, target device: String) -> Cover? {
        target == device ? images[id] : nil
    }

    func stop() {
        wanted.removeAll()
        retry.removeAll()
        loader = nil
    }

    func request(_ ids: [String], target device: String, load: @escaping Load) {
        guard device == target else { return }
        var unique = Set<String>()
        wanted = Array(ids.filter { unique.insert($0).inserted }.prefix(8))
        loader = load
        retry = retry.intersection(unique)
        for id in wanted.reversed() where images[id] != nil {
            recent.removeAll { $0 == id }
            recent.append(id)
        }
        let now = ProcessInfo.processInfo.systemUptime
        unavailable = unavailable.filter { now < $0.value }
        pump()
    }

    private func pump() {
        guard let loader, let selection = wanted.first, transfers < 2 else { return }
        let missing = wanted.filter { images[$0] == nil && !pending.contains($0) && unavailable[$0] == nil }
        guard let primary = missing.first else { return }
        if transfers > 0 && primary != selection { return }
        // A neighbour omitted by the byte/time budget becomes a primary later.
        // Don't keep resending it as a speculative extra.
        let batch = [primary] + missing.dropFirst().filter { !retry.contains($0) }.prefix(3)
        let version = generation
        pending.formUnion(batch)
        transfers += 1
        Task { @MainActor [weak self] in
            guard let self, version == self.generation else { return }
            let result = await loader(batch)
            guard version == self.generation else { return }
            self.pending.subtract(batch)
            self.transfers -= 1
            for id in batch {
                guard let image = result[id] else {
                    if id == primary {
                        self.unavailable[id] = ProcessInfo.processInfo.systemUptime + 3
                    } else if self.wanted.contains(id) {
                        self.retry.insert(id)
                    }
                    continue
                }
                self.retry.remove(id)
                self.recent.append(id)
                if self.recent.count > 48 { self.images[self.recent.removeFirst()] = nil }
                self.images[id] = image
            }
            self.pump()
        }
    }
}
