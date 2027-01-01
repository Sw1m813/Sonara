// SPDX-License-Identifier: GPL-3.0-or-later
// Compile with SonaraTV/ConnectProtocol.swift. No network or Keychain access.
import Foundation

@main
struct ConnectTests {
    static func main() throws {
        checkDiscovery()
        for host in ["192.168.10.2", "10.0.0.15", "172.20.1.2", "studio.local", "fd00::12"] {
            let address = ConnectAddress(host: host, port: 37421)
            let request = try address.request("/ws", token: "test")
            precondition(request.url?.scheme == "wss" && request.url?.port == 37421)
            precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer test")
        }
        for host in ["172.32.0.1", "8.8.8.8", "example.com", "../mac.local", "localhost:8080", "127.0.0.1%00"] {
            precondition(!ConnectAddress(host: host, port: 37421).valid)
        }
        for port in [-1, 0, 65536] {
            precondition((try? ConnectAddress(host: "10.1.1.1", port: port).request("/ws")) == nil)
        }
        let fp = String(repeating: "a1", count: 32)
        let link = "ypmconnect://v1?hosts=10.1.2.3%2Cfd00%3A%3A9&port=37421&fp=\(fp)&code=000123&id=abc"
        let invite = try ConnectInvitation(link: link)
        precondition(invite.addresses.count == 2 && invite.code == "000123" && invite.pin == fp)
        precondition((try? ConnectInvitation(link: link + "&fp=\(fp)")) == nil)
        precondition(!ConnectInvitation.validCode("１２３４５６"))
        let session = UUID()
        let song: ConnectJSON = ["title": "声场", "artist": "Sonara", "durationMs": 45000]
        let snapshot: ConnectJSON = ["queue": [song, song, song], "queueIndex": 2, "positionMs": 3456, "playing": true]
        let selected: ConnectJSON = ["queueIndex": 2, "streamPath": "/stream/abc", "artworkPath": "/artwork/abc"]
        var payload: ConnectJSON = ["handoffId": "h1", "snapshot": snapshot,
            "l3Tracks": [selected, ["queueIndex": 0, "streamPath": "/stream/abc"]]]
        let queue = try ConnectQueue(payload: payload, sessionID: session)
        precondition(queue.index == 1 && queue.tracks.count == 2 && queue.playing && queue.position == 3.456)
        let start = try queue.startPosition(elapsed: 4, duration: 45)
        precondition(abs(start - 7.456) < 0.0001)
        precondition((try? queue.startPosition(elapsed: 25, duration: 45)) == nil)
        precondition((try? queue.startPosition(elapsed: 2, duration: 4)) == nil)
        var paused = payload
        paused["snapshot"] = snapshot.merging(["playing": false]) { _, value in value }
        let held = try ConnectQueue(payload: paused, sessionID: session).startPosition(elapsed: 7, duration: 45)
        precondition(held == 3.456)
        var selection = payload
        selection["snapshot"] = snapshot.merging(["positionMs": 0]) { _, value in value }
        let beginning = try ConnectQueue(payload: selection, sessionID: session).startPosition(elapsed: 9, duration: 45)
        precondition(beginning == 0)
        precondition(queue.tracks.first?.duration == 45 && queue.tracks.last?.hasArtwork == true)
        precondition(Set(queue.tracks.map(\.id)).count == 2)
        for path in ["/stream/../x", "/stream/%2f", "https://other.local/stream/abc", "/stream/a?token=x", ""] {
            payload["l3Tracks"] = [["queueIndex": 2, "streamPath": path], ["queueIndex": 0, "streamPath": "/stream/xyz"]]
            precondition((try? ConnectQueue(payload: payload, sessionID: session)) == nil)
        }
        payload.removeValue(forKey: "l3Tracks")
        payload["l3StreamPath"] = "/stream/old"
        payload["l3ArtworkPath"] = "/artwork/different"
        let legacy = try ConnectQueue(payload: payload, sessionID: session)
        precondition(legacy.index == 0 && legacy.tracks.first?.hasArtwork == false)
        precondition(legacy.tracks.first?.isLocal == true && legacy.tracks.first?.sourceID == "local")
        try checkPluginRelay(session)
        try checkDirectRoutes(session)
        precondition(ConnectCommand(["action": "playQueueAt", "index": 2]) == .select(2))
        precondition(ConnectCommand(["action": "seek", "value": 18.5]) == .seek(18.5))
        precondition(ConnectCommand(["action": "seek", "value": 8]) == .seek(8))
        precondition(ConnectCommand(["action": "seek", "value": -1.0]) == nil)
        precondition(ConnectCommand(["action": "pause"]) == .pause)
        precondition(ConnectCommand(["action": "prev"]) == .previous)
        print("Connect v1 discovery, pairing, plugin relays, media types, mixed queues, legacy handoff and commands passed.")
    }

    static func checkDiscovery() {
        let sender = "192.168.1.49"
        let pin = String(repeating: "AB", count: 32)
        let beacon: ConnectJSON = ["svc": "_ypmconnect._tcp", "pv": 1, "id": "desktop-a1b2c3",
                                   "name": "  书房 Mac  ", "fp": pin, "port": 37423,
                                   "host": "8.8.8.8", "hosts": ["10.0.0.1", "localhost"]]
        func packet(_ changes: ConnectJSON = [:]) -> Data {
            let fields = beacon.merging(changes) { _, value in value }
            return Data("YPMC1:".utf8) + (try! JSONSerialization.data(withJSONObject: fields))
        }
        let source = NearbySource(id: "desktop-a1b2c3", name: "书房 Mac", host: sender,
                                  port: 37423, pin: pin.lowercased())
        precondition(NearbySource.parse(packet(), sender: sender) == source)
        precondition(NearbySource.parse(packet(["probe": true]), sender: sender) == source)
        for host in ["127.0.0.1", "169.254.1.2", "example.local", "172.32.0.1", "8.8.8.8", "::1", ""] {
            precondition(NearbySource.parse(packet(), sender: host) == nil)
        }
        for fields: ConnectJSON in [
            ["svc": "_other._tcp"], ["pv": 2], ["pv": true], ["port": 0], ["port": 65536],
            ["port": 3.14], ["port": true], ["port": "37421"], ["id": ""], ["id": "../path"],
            ["name": "  "], ["name": "a\nb"], ["name": "a\u{202e}b"], ["name": "https://x.invalid"],
            ["fp": NSNull()], ["fp": String(pin.dropLast())], ["fp": String(repeating: "Z", count: 64)],
            ["name": String(repeating: "a", count: 161)], ["host": String(repeating: "a", count: 2048)]
        ] {
            precondition(NearbySource.parse(packet(fields), sender: sender) == nil)
        }
        for data in [Data(), Data("YPMC1:{".utf8), Data("YPMC2:".utf8) + packet().dropFirst(6),
                     Data("YPMC1:".utf8) + Data([0xff])] {
            precondition(NearbySource.parse(data, sender: sender) == nil)
        }
    }

    static func checkPluginRelay(_ session: UUID) throws {
        precondition(Set(ConnectHello.capabilities) == ["l3Stream", "artworkProxy", "pluginRelay", "pluginDirect", "rawPush", "tvPlugin"])
        precondition(ConnectHello.canRelayPlugins(["capabilities": ConnectHello.capabilities]))
        for capabilities in [["pluginDirect", "l3Stream"], ["pluginRelay"], []] {
            precondition(!ConnectHello.canRelayPlugins(["capabilities": capabilities]))
        }

        let local: ConnectJSON = ["sourceId": "local", "trackId": "/Users/me/private.flac",
                                  "isLocal": true, "title": "Local", "durationMs": 90000]
        let song: ConnectJSON = ["sourceId": "org.test-song", "trackId": "song_007", "isLocal": false,
                                 "title": "Evening", "album": "Waves", "artist": "AC/DC",
                                 "coverUrl": "https://example.invalid/cover?secret", "durationMs": 0]
        let localRoute: ConnectJSON = ["queueIndex": 0, "streamPath": "/stream/abc", "mimeType": "audio/flac"]
        let pluginRoute: ConnectJSON = ["queueIndex": 1, "streamPath": "/stream/a_23-seq",
                                        "artworkPath": "https://example.invalid/cover", "durationMs": 61000,
                                        "streamToken": "sensitive"]
        var snapshot: ConnectJSON = ["queue": [local, song], "queueIndex": 1, "currentTrack": song]
        var handoff: ConnectJSON = ["handoffId": "h2", "snapshot": snapshot, "l3Tracks": [pluginRoute, localRoute]]
        var raw = handoff
        raw["rawPush"] = true
        let enabled = try ConnectQueue(payload: raw, sessionID: session, supportsPluginRelay: true, supportsRawPush: true)
        let disabled = try ConnectQueue(payload: raw, sessionID: session, supportsPluginRelay: true)
        precondition(enabled.handoffTier == "RAW" && disabled.handoffTier == "L3")
        let mixed = try ConnectQueue(payload: handoff, sessionID: session, supportsPluginRelay: true)
        precondition(mixed.index == 1 && mixed.pluginCount == 1 && mixed.omittedPlugins == 0)
        let track = mixed.tracks[1]
        precondition(track.duration == 61 && !track.hasArtwork && !track.isLocal && track.streamID == "a_23-seq")
        precondition(mixed.tracks[0].isLocal && mixed.tracks[0].trackID != local["trackId"] as? String)
        precondition(track.metadata["sourceId"] as? String == "org.test-song")
        precondition(track.metadata["trackId"] as? String == "song_007")
        precondition(track.metadata["isLocal"] as? Bool == false)
        precondition(track.metadata["artist"] as? String == "AC/DC")
        let serial = try JSONSerialization.data(withJSONObject: mixed.tracks.map(\.metadata))
        let output = String(decoding: serial, as: UTF8.self)
        for forbidden in ["private.flac", "example.invalid", "sensitive", "a_23-seq", "coverUrl", "streamPath"] {
            precondition(!output.contains(forbidden))
        }
        for (mime, ext) in ["audio/mpeg": "mp3", "audio/mp4": "m4a", "audio/aac": "aac", "audio/wav": "wav",
                            "audio/flac": "flac", "AUDIO/AIFF; charset=UTF-8": "aiff"] {
            let actual = try mixed.tracks[0].audioExtension(contentType: mime)
            precondition(actual == ext)
            if ext != "wav" { precondition((try? track.audioExtension(contentType: mime)) == nil) }
        }
        let pcmExtension = try track.audioExtension(contentType: "audio/wav")
        precondition(pcmExtension == "wav" && (try? track.audioExtension(contentType: nil)) == nil)
        try checkPCM()
        for mime in ["application/vnd.apple.mpegurl", "application/json", "text/html", "application/octet-stream"] {
            precondition((try? track.audioExtension(contentType: mime)) == nil)
        }
        for (status, hint) in [401: "配对", 403: "辅助程序", 410: "过期", 413: "256 MB", 415: "音源", 422: "48 kHz",
                               502: "插件", 504: "超时"] {
            precondition(track.failure(status: status).localizedDescription.contains(hint))
        }
        precondition(!track.failure(status: 403).localizedDescription.contains("PCM"))
        precondition(!track.failure(status: 415).localizedDescription.contains("PCM"))
        let sensitive: ConnectJSON = ["sourceId": "https://example.invalid", "isLocal": false,
                                      "trackId": "file:///Users/me/private", "title": "/private/file.mp3",
                                      "artist": "https://example.invalid/user", "album": "C:\\private"]
        let safe = ConnectTrack(info: sensitive, route: pluginRoute, sessionID: session)
        precondition(safe?.sourceID == "plugin" && safe?.trackID == safe?.id && safe?.title == "插件歌曲")
        precondition(safe?.artist.isEmpty == true && safe?.album.isEmpty == true)
        for url in ["https://example.invalid/stream/a", "/stream/id?token=leak", "/stream/../file", "/stream/foo%2F"] {
            precondition(ConnectTrack(info: song, route: ["streamPath": url], sessionID: session) == nil)
        }

        // A previous desktop version only offers the local route. Selecting
        // the missing plugin entry must never silently start a different song.
        handoff["l3Tracks"] = [localRoute]
        for support in [false, true] {
            do {
                _ = try ConnectQueue(payload: handoff, sessionID: session, supportsPluginRelay: support)
                preconditionFailure("Accepted unavailable plugin stream")
            } catch let error as ConnectFailure {
                precondition(error.localizedDescription.contains(support ? "播放权限" : "更新来源设备"))
            }
        }
        snapshot["queueIndex"] = 0
        handoff["snapshot"] = snapshot
        let older = try ConnectQueue(payload: handoff, sessionID: session)
        precondition(older.tracks.count == 1 && older.omittedPlugins == 1 && older.index == 0)
        // The companion desktop may intentionally omit the provider track ID.
        let anonymous: ConnectJSON = ["sourceId": "test.sonara", "isLocal": false, "title": "Anonymous"]
        handoff["snapshot"] = ["queueIndex": 0, "currentTrack": anonymous] as ConnectJSON
        handoff["l3Tracks"] = []
        handoff["l3StreamPath"] = "/stream/xyz"
        handoff["l3ArtworkPath"] = "/artwork/xyz"
        let single = try ConnectQueue(payload: handoff, sessionID: session, supportsPluginRelay: true)
        precondition(single.pluginCount == 1 && single.tracks[0].sourceID == "test.sonara")
        precondition(single.tracks[0].trackID == single.tracks[0].id && single.tracks[0].hasArtwork)
    }

    static func checkDirectRoutes(_ session: UUID) throws {
        let song: ConnectJSON = ["sourceId": "org.test-song", "trackId": "song_007", "isLocal": false,
                                 "title": "Direct", "artist": "Sonara", "durationMs": 0]
        let other: ConnectJSON = ["sourceId": "org.test-song", "trackId": "song_008", "isLocal": false,
                                  "title": "Second", "durationMs": 90000]
        func handoff(_ routes: [ConnectJSON], index: Int = 0) -> ConnectJSON {
            ["handoffId": "h3",
             "snapshot": ["queue": [song, other], "queueIndex": index, "currentTrack": song] as ConnectJSON,
             "l1Tracks": routes]
        }
        let parsed = DirectRoute.parse(["url": "https://cdn.example.com/audio/song.mp3?token=abc&expires=1",
                                        "mimeType": "audio/mpeg; charset=x", "durationMs": 120000])
        precondition(parsed?.url.scheme == "https" && parsed?.url.host == "cdn.example.com")
        precondition(parsed?.mimeType == "audio/mpeg" && parsed?.duration == 120)
        // Private and local-network HTTPS endpoints are part of the feature.
        for host in ["192.168.1.20", "10.0.0.7", "172.16.4.2", "studio.local", "[fd00::12]:8443"] {
            precondition(DirectRoute.parse(["url": "https://\(host)/audio"]) != nil, host)
        }
        for url in ["http://cdn.example.com/a.mp3", "file:///etc/passwd", "ftp://example.com/a.mp3",
                    "https://127.0.0.1/a.mp3", "https://127.1/a.mp3", "https://2130706433/a.mp3",
                    "https://0.0.0.0/a.mp3", "https://169.254.169.254/latest/meta-data/",
                    "https://localhost/a.mp3", "https://player.localhost/a.mp3",
                    "https://user:pass@example.com/a.mp3", "https://example.com:0/a.mp3",
                    "https://[::1]/a.mp3", "https://[fe80::1]/a.mp3", "https://[::ffff:127.0.0.1]/a.mp3",
                    "https://", "https:///a.mp3", "https://example.invalid/" + String(repeating: "a", count: 4096)] {
            precondition(DirectRoute.parse(["url": url]) == nil, url)
        }
        precondition(DirectRoute.parse(["url": 42]) == nil)
        // A signed URL is accepted but never copied into published metadata.
        let queue = try ConnectQueue(payload: handoff([["queueIndex": 0,
            "url": "https://cdn.example.com/a.mp3?signature=secret", "mimeType": "audio/mpeg", "durationMs": 61000]],
            index: 0), sessionID: session)
        precondition(queue.tracks.count == 1 && queue.index == 0 && queue.directCount == 1)
        let track = queue.tracks[0]
        precondition(track.direct?.url.host == "cdn.example.com" && track.streamID == nil)
        precondition(track.duration == 61 && !track.hasArtwork && !track.isLocal)
        let serial = try JSONSerialization.data(withJSONObject: track.metadata)
        let output = String(decoding: serial, as: UTF8.self)
        for forbidden in ["cdn.example.com", "signature", "secret", "l1Tracks"] {
            precondition(!output.contains(forbidden))
        }
        // Direct and relay routes can coexist on one track. The player prefers
        // the direct route, and a bad direct entry never hides a valid relay.
        var both = handoff([["queueIndex": 0, "url": "https://cdn.example.com/a.mp3"]])
        both["l3Tracks"] = [["queueIndex": 0, "streamPath": "/stream/abc", "artworkPath": "/artwork/abc"]]
        let mixed = try ConnectQueue(payload: both, sessionID: session)
        precondition(mixed.handoffTier == "L1")
        precondition(mixed.tracks[0].streamID == "abc" && mixed.tracks[0].hasArtwork && mixed.tracks[0].direct != nil)
        both["l1Tracks"] = [["queueIndex": 0, "url": "http://127.0.0.1/x"]]
        let fallback = try ConnectQueue(payload: both, sessionID: session)
        precondition(fallback.handoffTier == "L3")
        precondition(fallback.tracks[0].direct == nil && fallback.tracks[0].streamID == "abc")
        // A direct-only selected track with an unsafe URL is rejected.
        precondition((try? ConnectQueue(payload: handoff([["queueIndex": 0, "url": "http://x/y"]]),
                                        sessionID: session)) == nil)
        precondition((try? ConnectQueue(payload: handoff([["queueIndex": 0, "streamPath": "/stream/x"]]),
                                        sessionID: session)) == nil)
        // Unselected entries may carry direct routes of their own.
        var second = handoff([["queueIndex": 0, "url": "https://cdn.example.com/first.mp3"]], index: 0)
        second["l3Tracks"] = [["queueIndex": 0, "streamPath": "/stream/abc"]]
        second["l1Tracks"] = [["queueIndex": 0, "url": "https://cdn.example.com/first.mp3"],
                              ["queueIndex": 1, "url": "https://cdn.example.com/second.mp3"]]
        let pair = try ConnectQueue(payload: second, sessionID: session)
        second["l1Tracks"] = [["queueIndex": 1, "url": "https://cdn.example.com/second.mp3"]]
        let relayFirst = try ConnectQueue(payload: second, sessionID: session)
        precondition(relayFirst.handoffTier == "L3" && relayFirst.directCount == 1)
        precondition(pair.tracks.count == 2 && pair.directCount == 2 && pair.tracks[1].direct?.url.lastPathComponent == "second.mp3")
    }

    static func checkPCM() throws {
        // Two stereo frames, then the equivalent mono layout. Every header
        // byte is significant in the normalized output of the sender.
        var header = Data("RIFF".utf8) + Data([44, 0, 0, 0]) + Data("WAVEfmt ".utf8)
        header += Data([16, 0, 0, 0, 1, 0, 2, 0, 128, 187, 0, 0, 0, 238, 2, 0, 4, 0, 16, 0])
        header += Data("data".utf8) + Data([8, 0, 0, 0])
        try ConnectTrack.validatePluginPCM(header, size: 52)
        for i in header.indices {
            var invalid = header
            invalid[i] ^= 1
            precondition((try? ConnectTrack.validatePluginPCM(invalid, size: 52)) == nil)
        }
        for size in [0, 44, 48, 51, 53, Int.max] {
            precondition((try? ConnectTrack.validatePluginPCM(header, size: size)) == nil)
        }
        header[22] = 1
        header.replaceSubrange(28..<33, with: [0, 119, 1, 0, 2])
        try ConnectTrack.validatePluginPCM(header, size: 52)
        header[4] = 43
        header[40] = 7
        precondition((try? ConnectTrack.validatePluginPCM(header, size: 51)) == nil)
        precondition((try? ConnectTrack.validatePluginPCM(header.prefix(43), size: 52)) == nil)
    }
}
