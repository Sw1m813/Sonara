import AVFAudio
import XCTest
@testable import SonaraTV

final class PlayerTests: XCTestCase {
    @MainActor
    func testRouteProfilesAndBypass() throws {
        let suite = "tv.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let room = ListeningRoom(defaults: defaults)
        let tv = AudioOutput(uid: "tv", port: .HDMI, name: "TV")
        let pair = AudioOutput(uid: "pair", port: .airPlay, name: "Stereo")
        let headphones = AudioOutput(uid: "headset", port: .bluetoothA2DP, name: "Headphones")
        room.refresh([tv])
        XCTAssertFalse(room.active)
        room.toggle()
        room.settings.tone = .night
        room.settings.measurement = try RoomMeasurement(curveDB: Array(repeating: 0, count: 64), snrDB: 50)
        let measured = room.settings
        XCTAssertTrue(room.active)
        room.refresh([pair])
        XCTAssertFalse(room.active)
        XCTAssertNil(room.settings.measurement)
        room.toggle()
        room.settings.tone = .cinema
        for outputs in [[headphones], [tv, pair], []] {
            room.refresh(outputs)
            room.toggle()
            XCTAssertTrue(room.bypass)
            XCTAssertFalse(room.active)
        }
        let restored = ListeningRoom(defaults: defaults)
        restored.refresh([tv])
        XCTAssertEqual(restored.settings, measured)
        restored.refresh([pair])
        XCTAssertEqual(restored.settings.tone, .cinema)
        XCTAssertTrue(restored.active)
    }

    #if targetEnvironment(simulator)
    @MainActor
    func testBundledMusic() async throws {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil else {
            throw XCTSkip("Run inside the simulator test host to mute audio.")
        }
        let player = TVPlayer()
        XCTAssertNotNil(player.artwork)
        XCTAssertFalse(player.calibration.running)
        player.play()
        defer { player.setForeground(false) }
        try await Task.sleep(for: .seconds(1.7))
        XCTAssertTrue(player.playing, player.alert ?? "")
        XCTAssertGreaterThan(player.position, 0)
        player.seek(20)
        try await Task.sleep(for: .seconds(1))
        XCTAssertTrue(player.playing)
        player.pause()
        XCTAssertGreaterThan(player.position, 20)
        XCTAssertLessThan(player.position, 23)
        player.seek(-8)
        XCTAssertEqual(player.position, 0)
        player.toggle()
        player.setForeground(false)
        XCTAssertFalse(player.playing)
        player.toggle()
        XCTAssertFalse(player.playing)
    }

    // Real HTTPS direct playback (L1). Supply a reachable audio URL through
    // SONARA_TEST_DIRECT_URL when running the simulator test host.
    @MainActor
    func testDirectPlayback() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["XCTestConfigurationFilePath"] != nil,
              let raw = environment["SONARA_TEST_DIRECT_URL"],
              let url = URL(string: raw), url.scheme == "https" else {
            throw XCTSkip("Set SONARA_TEST_DIRECT_URL to a reachable HTTPS audio URL.")
        }
        let player = TVPlayer()
        defer {
            player.useDemo(autoplay: false)
            player.setForeground(false)
        }
        // Warm up the audio session and route exactly like a handoff that
        // arrives while music is already playing.
        player.play()
        for _ in 0..<60 where !player.playing { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(player.playing, player.alert ?? "")
        player.pause()

        let song: ConnectJSON = ["sourceId": "fixture", "trackId": "direct-1", "isLocal": false,
                                 "title": "Direct Fixture", "artist": "Sonara", "durationMs": 0]
        let snapshot: ConnectJSON = ["queue": [song], "queueIndex": 0, "currentTrack": song,
                                     "playing": true, "positionMs": 0]
        let payload: ConnectJSON = ["handoffId": "direct-fixture", "snapshot": snapshot,
                                    "l1Tracks": [["queueIndex": 0, "url": raw, "mimeType": "audio/mpeg"]]]
        let queue = try ConnectQueue(payload: payload, sessionID: UUID(), supportsPluginRelay: true)
        XCTAssertEqual(queue.directCount, 1)
        XCTAssertNil(queue.tracks[0].streamID)
        player.connect.onHandoff?(queue)
        for _ in 0..<300 where !player.playing || player.position <= 0.5 {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertNil(player.alert, player.alert ?? "")
        XCTAssertTrue(player.playing, player.alert ?? "")
        XCTAssertTrue(player.currentIsDirect)
        XCTAssertEqual(player.title, "Direct Fixture")
        XCTAssertGreaterThan(player.position, 0.5)
        XCTAssertGreaterThan(player.duration, 10)
        XCTAssertNil(player.loading)

        // Jump far ahead and confirm remote playback resumes at that position.
        player.seek(20)
        for _ in 0..<120 where !player.playing || player.position < 19 {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertNil(player.alert, player.alert ?? "")
        XCTAssertTrue(player.playing)
        XCTAssertGreaterThan(player.position, 19)
        XCTAssertLessThan(player.position, 27)

        // Pause keeps the position; resume continues from it.
        player.pause()
        let paused = player.position
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(player.position, paused, accuracy: 0.08)
        player.play()
        for _ in 0..<60 where !player.playing { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(player.playing, player.alert ?? "")
        try await Task.sleep(for: .milliseconds(900))
        XCTAssertGreaterThan(player.position, paused)

        // Switching the room configuration must reach the direct audio tap
        // without interrupting playback.
        let settings = player.room.settings
        defer { player.room.settings = settings }
        let before = player.position
        player.room.settings.enabled.toggle()
        player.room.settings.tone = .vocal
        try await Task.sleep(for: .milliseconds(800))
        XCTAssertNil(player.alert, player.alert ?? "")
        XCTAssertTrue(player.playing)
        XCTAssertGreaterThan(player.position, before)
        player.pause()
    }

    @MainActor
    func testInvalidHandoffKeepsCurrentPlayback() async throws {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil else {
            throw XCTSkip("Requires the muted simulator test host")
        }
        let player = TVPlayer()
        defer { player.setForeground(false) }
        player.play()
        for _ in 0..<50 where !player.playing { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(player.playing)
        let song: ConnectJSON = ["sourceId": "fixture", "title": "Rejected", "isLocal": false]
        let payload: ConnectJSON = ["handoffId": "test", "l3StreamPath": "/stream/invalid",
                                    "snapshot": ["queueIndex": 0, "queue": [song], "playing": true] as ConnectJSON]
        let invalid = try ConnectQueue(payload: payload, sessionID: UUID(), supportsPluginRelay: true)
        let before = player.position
        player.connect.onHandoff?(invalid)
        for _ in 0..<20 where player.loading != nil { try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertTrue(player.alert?.contains("Rejected") == true)
        XCTAssertNil(player.queue)
        XCTAssertTrue(player.playing)
        XCTAssertGreaterThan(player.position, before)
        player.pause()
        player.connect.onHandoff?(invalid)
        for _ in 0..<20 where player.loading != nil { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertFalse(player.playing)
    }

    @MainActor
    private func listSource(_ client: ConnectClient, title: String) async throws -> PluginRow {
        XCTAssertTrue(client.isConnected, client.status)
        for _ in 0..<50 where !client.supportsPluginRelay {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(client.supportsPluginRelay, client.status)
        client.listPlugins()
        for _ in 0..<100 where client.catalogBusy || client.pluginSources.isEmpty {
            try await Task.sleep(for: .milliseconds(100))
        }
        let source = try XCTUnwrap(client.pluginSources.first, client.catalogStatus)
        XCTAssertEqual(source.title, title)
        XCTAssertTrue(source.searchable)
        return source
    }

    @MainActor
    private func findTide(_ client: ConnectClient, source: PluginRow) async throws -> PluginRow {
        client.search(source: source.id, query: "Tide")
        for _ in 0..<100 where client.catalogBusy || client.pluginSongs.isEmpty {
            try await Task.sleep(for: .milliseconds(100))
        }
        return try XCTUnwrap(client.pluginSongs.first, client.catalogStatus)
    }

    @MainActor
    func testLocalConnect() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["XCTestConfigurationFilePath"] != nil, let link = env["SONARA_TEST_LOOPBACK"] else {
            throw XCTSkip("The optional local Dart Connect fixture is not running.")
        }
        let desktop = try ConnectInvitation(link: link)
        let phoneLink = env["SONARA_TEST_LOOPBACK_PHONE"]
        let phone = try phoneLink.map { try ConnectInvitation(link: $0) }
        let invitations: [ConnectInvitation] = [desktop, phone].compactMap { $0 }
        guard desktop.id == "sonara-tv-loopback", phone == nil || phone?.id == "sonara-tv-loopback-phone",
              invitations.allSatisfy({ $0.addresses.count == 1 && $0.addresses.first?.host == "127.0.0.1" }),
              Set(invitations.compactMap { $0.addresses.first?.port }).count == invitations.count,
              try ConnectPeer.loadAll().isEmpty else {
            throw XCTSkip("Use local fixtures and an unpaired test simulator.")
        }
        // Even a failed assertion must leave this disposable test host unpaired.
        defer {
            if let remaining = try? ConnectPeer.loadAll(), !remaining.isEmpty,
               remaining.allSatisfy({ peer in
                   peer.address.host == "127.0.0.1" && invitations.contains { $0.id == peer.id }
               }) {
                XCTAssertTrue(ConnectPeer.remove())
            }
        }

        let initial = ConnectClient()
        try await initial.pair(link: link)
        XCTAssertEqual(initial.activeDeviceID, desktop.id)
        XCTAssertEqual(ConnectPeer.load()?.name, "Sonara Loopback")
        initial.disconnect()
        // A single saved peer has the same shape as the original Keychain entry.
        let original = try XCTUnwrap(ConnectPeer.load())
        try original.save()
        if let phone, let phoneLink {
            let migrated = ConnectClient()
            defer { migrated.disconnect() }
            XCTAssertEqual(migrated.devices.map(\.id), [desktop.id])
            XCTAssertEqual(migrated.activeDeviceID, desktop.id)
            try await migrated.connect()
            let address = try XCTUnwrap(phone.addresses.first)
            let nearby = NearbySource(id: phone.id, name: "Phone", host: address.host,
                                      port: address.port, pin: phone.pin)
            try await migrated.requestCode(nearby: nearby)
            XCTAssertTrue(migrated.awaitingCode && !migrated.fingerprint.isEmpty)
            XCTAssertEqual(migrated.pairingDeviceName, "Sonara iPhone Loopback")
            migrated.cancelPairing()
            XCTAssertFalse(migrated.awaitingCode)
            XCTAssertNil(migrated.pairingDeviceName)
            XCTAssertTrue(migrated.isConnected)
            XCTAssertEqual(migrated.devices.map(\.id), [desktop.id])
            try await migrated.pair(link: phoneLink)
            XCTAssertEqual(migrated.activeDeviceID, phone.id)
            XCTAssertEqual(migrated.deviceName, "Sonara iPhone Loopback")
            XCTAssertEqual(Set(migrated.devices.map(\.id)), Set([desktop.id, phone.id]))
            _ = try await listSource(migrated, title: "Phone Music")
        }

        let player = TVPlayer()
        let client = player.connect
        defer {
            player.useDemo(autoplay: false)
            player.setForeground(false)
        }
        XCTAssertFalse(client.isConnected)
        XCTAssertEqual(client.activeDeviceID, phone?.id ?? desktop.id)
        XCTAssertEqual(Set(client.devices.map(\.id)), Set(invitations.map(\.id)))
        XCTAssertEqual(Set(client.devices.map(\.address)).count, invitations.count)
        client.startConnections()
        for _ in 0..<100 where client.online.count != invitations.count {
            try await Task.sleep(for:.milliseconds(100))
        }
        XCTAssertEqual(client.online, Set(invitations.map(\.id)))
        if phone != nil {
            let phoneSource = try await listSource(client, title: "Phone Music")
            for _ in 0..<20 where client.sleeping.isEmpty { try await Task.sleep(for:.milliseconds(100)) }
            XCTAssertEqual(client.sleeping.first, phone?.id)
            try await Task.sleep(for:.seconds(21))
            XCTAssertEqual(client.online.count, 2)
            for _ in 0..<60 where !client.sleeping.isEmpty { try await Task.sleep(for:.milliseconds(100)) }
            XCTAssertTrue(client.sleeping.isEmpty)
            let oldSong = try await findTide(client, source: phoneSource)
            XCTAssertEqual(oldSong.title, "Phone Tide")
            try await client.selectDevice(desktop.id)
            XCTAssertEqual(client.online.count, 2)
            XCTAssertEqual(client.activeDeviceID, desktop.id)
            XCTAssertEqual(ConnectClient().activeDeviceID, desktop.id)
            XCTAssertTrue(client.pluginSongs.isEmpty && client.pluginSources.isEmpty)
            client.playSharedSong(oldSong.id)
            XCTAssertFalse(client.catalogBusy, "A stale phone selection must not reach the desktop.")
        }
        let source = try await listSource(client, title: "Loopback Music")
        XCTAssertNotEqual(source.id, "test.sonara")
        let song = try await findTide(client, source: source)
        XCTAssertEqual(song.title, "Tide One")
        XCTAssertEqual(song.artist, "Sonara")
        XCTAssertNotEqual(song.id, "demo-1")
        client.playSharedSong(song.id)
        for _ in 0..<200 where player.current == nil || !player.playing || client.catalogBusy {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertFalse(client.catalogBusy, client.catalogStatus)
        XCTAssertEqual(player.title, song.title, player.alert ?? client.status)
        let activeTrack = try XCTUnwrap(player.current)
        let lyrics = try await client.lyrics(activeTrack, localPlugin:false)
        XCTAssertEqual(lyrics.lines.map(\.text), ["First","Second"])
        XCTAssertEqual(lyrics.index(at:2.5), 1)
        XCTAssertEqual(player.index, 0)
        XCTAssertEqual(player.queue?.tracks.count, 3)
        XCTAssertEqual(player.queue?.pluginCount, 2)
        XCTAssertEqual(player.current?.isLocal, false)
        XCTAssertEqual(player.current?.sourceID, "test.sonara")
        XCTAssertEqual(player.current?.mimeType, "audio/wav")
        XCTAssertNotEqual(player.current?.trackID, "demo-1")
        XCTAssertGreaterThanOrEqual(player.position, 3)
        XCTAssertTrue(player.playing)
        let initialPosition = player.position
        for _ in 0..<30 where player.position <= initialPosition || player.bufferedFraction == 0 {
            try await Task.sleep(for: .milliseconds(100))
        }
        // The sender has flushed only ~5.5 s of a 48 s WAV, including the
        // 3 s offset. It cannot deliver the tail until we refresh the list.
        XCTAssertGreaterThan(player.position, initialPosition)
        XCTAssertLessThan(player.position, 6)
        XCTAssertEqual(player.duration, 48, accuracy: 0.01)
        XCTAssertGreaterThan(player.bufferedFraction, 0)
        XCTAssertLessThan(player.bufferedFraction, 0.2)
        XCTAssertNil(player.loading)
        XCTAssertFalse(player.buffering)
        XCTAssertNil(player.preloadingIndex)
        XCTAssertNil(player.preloadedIndex)
        player.seek(20)
        for _ in 0..<30 where !player.buffering {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(player.buffering, player.alert ?? client.status)
        XCTAssertEqual(player.position, 20, accuracy: 0.05)
        XCTAssertNil(player.loading)
        XCTAssertEqual(player.index, 0)
        _ = try await listSource(client, title: "Loopback Music")
        for _ in 0..<120 where player.preloadedIndex != 1 || player.position <= 20 || player.buffering {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertNil(player.alert)
        XCTAssertTrue(player.playing)
        XCTAssertNil(player.loading)
        XCTAssertFalse(player.buffering)
        XCTAssertGreaterThan(player.position, 20)
        XCTAssertLessThan(player.position, player.duration)
        XCTAssertEqual(player.bufferedFraction, 1, accuracy: 0.001)
        XCTAssertEqual(player.index, 0)
        XCTAssertEqual(player.preloadedIndex, 1, "The next item should be ready before next()")
        XCTAssertNil(player.preloadingIndex)
        XCTAssertTrue(player.nextAvailable)
        // Loopback.dart counts the local audio requests, so a
        // second download here fails even on a very fast loopback network.
        player.next()
        player.select(1)
        for _ in 0..<100 where player.index != 1 || player.artwork == nil {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(player.title, "Tide Two", player.alert ?? player.connect.status)
        XCTAssertEqual(player.index, 1)
        XCTAssertEqual(player.current?.isLocal, true)
        XCTAssertEqual(player.current?.mimeType, "audio/mpeg")
        XCTAssertNotNil(player.artwork)
        XCTAssertTrue(player.playing)
        XCTAssertNil(player.loading)
        XCTAssertFalse(player.buffering)
        XCTAssertNil(player.preloadedIndex)
        XCTAssertLessThan(player.position, 10, "The plugin seek must not leak into the local track.")
        // The fixture replies only after the third item's HTTP response has
        // actually sent its prefix. Its independent tail is still held.
        _ = try await listSource(client, title: "Loopback Music")
        XCTAssertEqual(player.index, 1)
        XCTAssertTrue(player.playing)
        XCTAssertEqual(player.preloadingIndex, 2)
        XCTAssertNil(player.preloadedIndex)
        let third = try XCTUnwrap(player.queue?.tracks.last)
        XCTAssertNotEqual(third.streamID, player.queue?.tracks.first?.streamID)
        player.select(2)
        player.select(2)
        for _ in 0..<70 where player.index != 2 || !player.playing || player.position <= 0 {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(player.current?.id, third.id, player.alert ?? client.status)
        XCTAssertEqual(player.title, "Tide Three")
        XCTAssertEqual(player.current?.isLocal, false)
        XCTAssertEqual(player.current?.mimeType, "audio/wav")
        XCTAssertTrue(player.playing)
        XCTAssertGreaterThan(player.position, 0)
        XCTAssertLessThan(player.position, 6)
        XCTAssertGreaterThan(player.bufferedFraction, 0)
        XCTAssertLessThan(player.bufferedFraction, 0.2)
        XCTAssertNil(player.loading)
        XCTAssertNil(player.artwork)
        XCTAssertFalse(player.buffering)
        XCTAssertNil(player.preloadingIndex)
        XCTAssertNil(player.preloadedIndex)
        XCTAssertFalse(player.nextAvailable)
        _ = try await listSource(client, title: "Loopback Music")
        for _ in 0..<70 where player.bufferedFraction < 1 {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(player.bufferedFraction, 1)
        XCTAssertNil(player.alert)
        XCTAssertTrue(player.playing)
        let previous = try XCTUnwrap(player.queue)
        XCTAssertTrue(client.canFetch(previous))
        // A dropped connection permits playback of the already cached track.
        client.disconnect()
        XCTAssertFalse(player.queueAvailable)
        player.pause()
        player.play()
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(player.playing)
        XCTAssertEqual(player.title, "Tide Three")
        if let phone {
            // Selecting a different source must also discard that cached queue.
            try await client.selectDevice(phone.id)
            XCTAssertTrue(client.isConnected)
            XCTAssertFalse(client.canFetch(previous))
            XCTAssertFalse(player.queueAvailable)
            XCTAssertNil(player.queue)
            XCTAssertFalse(player.playing)
            XCTAssertTrue(client.pluginSources.isEmpty && client.pluginSongs.isEmpty)
            _ = try await listSource(client, title: "Phone Music")
            XCTAssertNil(player.preloadingIndex)
            XCTAssertNil(player.preloadedIndex)
            XCTAssertEqual(player.bufferedFraction, 0)
            XCTAssertFalse(player.buffering)
            XCTAssertNil(player.loading)
            XCTAssertNil(player.queue)
            client.disconnect()
            XCTAssertFalse(client.isConnected)
            for _ in 0..<90 where !client.isConnected { try await Task.sleep(for:.milliseconds(100)) }
            XCTAssertTrue(client.isConnected, "Authenticated source invite should reconnect a paused TV")
            _ = try await listSource(client, title: "Phone Music")
            client.forget()
            XCTAssertFalse(client.isConnected)
            XCTAssertEqual(client.devices.map(\.id), [desktop.id])
            XCTAssertEqual(client.activeDeviceID, desktop.id)
            let remaining = ConnectClient()
            XCTAssertEqual(remaining.activeDeviceID, desktop.id)
            XCTAssertEqual(remaining.devices.map(\.name), ["Sonara Loopback"])
            XCTAssertFalse(remaining.isConnected)
            try await remaining.selectDevice(desktop.id)
            _ = try await listSource(remaining, title: "Loopback Music")
            remaining.disconnect()
        }
        client.forget()
        XCTAssertTrue(try ConnectPeer.loadAll().isEmpty)
    }
    #endif
}

final class PluginSessionTests: XCTestCase {
    @MainActor
    func testDisconnectRevokesState() throws {
        let client = ConnectClient()
        let plugin = try XCTUnwrap(TVPlugin(["id":"fixture", "name":"Test", "version":"1",
            "files":["index.js":"export default {}", "module.js":"export const n = 1"], "settings":["token":"test-only"],
            "storage":["account":["id":42]]]))
        try client.activateSessionPlugin(plugin)
        XCTAssertTrue(client.installedPlugins.contains { $0 === plugin })
        try plugin.saveSettings(["token":"test-only"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: plugin.dataDirectory.appendingPathComponent("settings.json").path))
        let host = try TVPluginHost(plugin: plugin)
        XCTAssertEqual(plugin.mergedSettings()["token"], "test-only")
        XCTAssertTrue(try host.handle(op: "storage.get", json: #"{"key":"account"}"#).contains("42"))
        _ = try host.handle(op: "storage.set", json: #"{"key":"updated","value":true}"#)
        XCTAssertEqual(try plugin.readStorage()["updated"] as? Bool, true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: plugin.dataDirectory.appendingPathComponent("storage.json").path))
        client.disconnect()
        XCTAssertFalse(client.installedPlugins.contains { $0 === plugin })
        if let local = client.installedPlugins.first(where: { $0.id == "fixture" }) {
            client.removePlugin(local)
        }
        XCTAssertTrue(plugin.mergedSettings().isEmpty)
        XCTAssertThrowsError(try plugin.readStorage())
        XCTAssertThrowsError(try plugin.saveSettings(["token":"late"]))
        XCTAssertThrowsError(try host.handle(op: "storage.get", json: "{}"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: plugin.dataDirectory.path))
    }
}

extension PluginSessionTests {
    @MainActor
    func testDartZIPAndHost() async throws {
        let client = ConnectClient()
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"SessionFixture",withExtension:"bin"))
        let data = try Data(contentsOf:url)
        var transfer = TVArchiveTransfer(id:"fixture",size:data.count)
        for offset in stride(from:0,to:data.count,by:192<<10) {
            let piece = data.subdata(in:offset..<min(offset+(192<<10),data.count))
            XCTAssertTrue(transfer.append(["offset":offset,"length":data.count,"bytes":piece.base64EncodedString()]))
        }
        XCTAssertEqual(transfer.bytes,data)
        var offer: ConnectJSON = ["id":"fixture","main":"index.js","name":"Fixture","version":"1",
            "zipLength":data.count,"zipSHA256":"broken","settings":["fixture":"hello"],"storage":["name":"World"]]
        XCTAssertNil(TVPlugin(offer:offer,transfer:transfer))
        offer["zipSHA256"] = "c206771ac8de4d64469c2d34de2a76a7c8ceddb441c633d76a57761462545e32"
        let plugin = try XCTUnwrap(TVPlugin(offer:offer,transfer:transfer))
        XCTAssertEqual(plugin.archiveSize,data.count)
        try client.activateSessionPlugin(plugin)
        let host = try TVPluginHost(plugin:plugin)
        let cipher = try host.handle(op:"aesEcbEncrypt",json:#"{"key":"0123456789abcdef","text":"sonara-test"}"#)
        XCTAssertEqual(cipher,#""2528515b48f611d3bcbe18ec1230dac9""#)
        let rows = try await plugin.search("fixture")
        XCTAssertEqual(rows.first?.title,"helloWorld")
        client.disconnect()
        let local = try XCTUnwrap(client.installedPlugins.first { $0.id == "fixture" })
        XCTAssertFalse(local.sessionOnly)
        XCTAssertEqual(local.archiveSize,data.count)
        XCTAssertNil(local.mergedSettings()["fixture"])
        XCTAssertNil(try local.readStorage()["name"])
        try local.update(["account":"tv-only"])
        let second = try XCTUnwrap(TVPlugin(offer:offer,transfer:transfer))
        try client.activateSessionPlugin(second)
        XCTAssertNil(try second.readStorage()["account"])
        client.disconnect()
        let restored = try XCTUnwrap(client.installedPlugins.first { $0.id == "fixture" })
        XCTAssertEqual(try restored.readStorage()["account"] as? String,"tv-only")
        client.removePlugin(restored)
        XCTAssertFalse(TVPlugin.loadInstalled().contains { $0.id == "fixture" })
        XCTAssertEqual(plugin.archiveSize,0)
        XCTAssertThrowsError(try plugin.readStorage())
    }
}

extension PluginSessionTests {
    @MainActor
    func testPlaybackReturnsToOriginOnlyOnce() {
        let player = TVPlayer()
        player.selectTab(.queue)
        player.showConnection()
        player.showPlayback()
        player.showPlayback()
        player.backFromRoot()
        XCTAssertEqual(player.tab, .connect)
        player.backFromRoot()
        XCTAssertEqual(player.tab, .queue)
        player.backFromRoot()
        XCTAssertEqual(player.tab, .player)
        XCTAssertNil(player.playbackOrigin)
        player.selectTab(.settings)
        player.showPlayback()
        player.selectTab(.queue)
        XCTAssertNil(player.playbackOrigin)
    }
}

extension PluginSessionTests {
    func testRawFormatFallback() throws {
        let session = UUID()
        let raw = try XCTUnwrap(ConnectTrack(info: ["sourceId":"fixture","title":"Test","isLocal":false],
            l3:["streamPath":"/stream/test"], direct:nil, sessionID:session, rawPush:true))
        let pcm = try XCTUnwrap(raw.pcmFallback(for: RawFormatRejected()))
        XCTAssertEqual(pcm.sessionID, session)
        XCTAssertEqual(pcm.streamID, raw.streamID)
        XCTAssertTrue(raw.rawPush)
        XCTAssertFalse(pcm.rawPush)
        XCTAssertThrowsError(try pcm.audioExtension(contentType:"audio/mpeg"))
        XCTAssertNil(pcm.pcmFallback(for: RawFormatRejected()))
        XCTAssertNil(raw.pcmFallback(for: CancellationError()))
    }
}

extension PluginSessionTests {
    func testTVLogin() async throws {
        let local = TVPlugin(id:"login-test",name:"Test",version:"1",main:"index.js",files:["index.js":"""
        export function search(){} export function stream(){}
        export async function signIn(){
            host.signInPrompt({qr:"fixture-qr",text:"Test"})
            await host.storage.set("account","tv")
            return {id:"ok"}
        }
        """])
        defer { local.revoke() }
        let check = try await local.invoke("check")
        XCTAssertEqual(check["signIn"] as? Bool,true)
        let prompt = TVLoginPrompt()
        let login = try await local.invoke("signIn",login:prompt)
        XCTAssertEqual(login["ok"] as? Bool,true)
        XCTAssertEqual(prompt.value.1,"fixture-qr")
        XCTAssertEqual(try local.readStorage()["account"] as? String,"tv")
    }
}

extension PluginSessionTests {
    func testQRPromptLifecycle() async throws {
        let local = TVPlugin(id:"qr-fixture", name:"Test", version:"1", main:"index.js", files:["index.js":"""
        export function search(){} export function stream(){}
        export async function signIn(){
            host.signInPrompt({text:"Preparing"})
            const token = host.crypto.md5(String(Date.now()))
            host.storage.set("deviceId",token)
            const signal = AbortSignal.timeout(20000)
            const cookies = new Headers({"Set-Cookie":"first=a; Expires=Wed, 21 Oct 2037 07:28:00 GMT, second=b; Path=/"}).getSetCookie()
            if (cookies.length !== 2 || !cookies[1].startsWith("second=")) throw new Error("cookie split")
            const qr = "https://example.invalid/?" + new URLSearchParams({token})
            host.signInPrompt({qr,text:"Scan"})
            await new Promise(resolve=>setTimeout(resolve,30))
            host.signInPrompt({qr,text:"Confirm"})
            return {id:"ok"}
        }
        """])
        defer { local.revoke() }
        let prompt = TVLoginPrompt()
        let login = try await local.invoke("signIn",login:prompt)
        XCTAssertEqual(login["ok"] as? Bool,true)
        XCTAssertTrue(prompt.value.1.hasPrefix("https://example.invalid/?token="))
        XCTAssertEqual(prompt.value.0,"Confirm")
        prompt.update(["text":"Expired"])
        XCTAssertTrue(prompt.value.1.isEmpty)
    }
}

extension PluginSessionTests {
    func testFragmentDiagnostics() throws {
        let track = try XCTUnwrap(ConnectTrack(info: ["sourceId":"fixture","isLocal":false],
            l3:["streamPath":"/stream/test"], direct:nil, sessionID:UUID()))
        for (stage, tag) in [("segmentType","styp"),("segmentIndex","sidx"),("movieExtension","mvex"),
                             ("trackExtension","traf"),("sampleGroup","sgpd"),("fragmentLayout","初始化")] {
            XCTAssertTrue(track.failure(status:415, relayError:stage).localizedDescription.contains(tag))
        }
        XCTAssertFalse(track.failure(status:415, relayError:"private-value").localizedDescription.contains("private-value"))
    }
}

extension PluginSessionTests {
    func testTrackBoxCode() throws {
        let track = try XCTUnwrap(ConnectTrack(info: ["sourceId":"fixture","isLocal":false],
            l3:["streamPath":"/stream/test"], direct:nil, sessionID:UUID()))
        func message(_ hex: String) -> String {
            track.failure(status:415, relayError:"trackExtension-" + hex).localizedDescription
        }
        XCTAssertTrue(message("7a7a7a7a").contains("「zzzz」"))
        XCTAssertTrue(message("000d0aff").contains("0x000d0aff"))
        XCTAssertFalse(message("7a7a7a7a-private").contains("private"))
        XCTAssertFalse(message("zzzzzzzz").contains("zzzz"))
    }
}

extension PluginSessionTests {
    func testTranslatedLyrics() {
        XCTAssertNotNil(TVType.wide)
        XCTAssertNotNil(TVType.sub)
        let lrc = TVLyrics(plugin:["lrc":"[00:01]A\n[00:02]B","translation":"[00:02.1]乙"])
        XCTAssertEqual(lrc.lines.map(\.translation),["","乙"])
        let rows = TVLyrics(#"{"lines":[{"start":0,"text":"A","translation":"甲"}]}"#)
        XCTAssertEqual(rows.lines.first?.translation,"甲")
        let plain = TVLyrics(plugin:["lrc":"A\nB","translation":"甲\n乙"])
        XCTAssertEqual(plain.lines.map(\.translation),["甲","乙"])
    }

    func testLyricsGlow() {
        XCTAssertEqual(TVLyrics.glow(0, reduceMotion:false),0)
        XCTAssertEqual(TVLyrics.glow(0.5, reduceMotion:false),1)
        XCTAssertEqual(TVLyrics.glow(1, reduceMotion:false),0.45)
        XCTAssertEqual(TVLyrics.glow(0.1, reduceMotion:true),TVLyrics.glow(0.8, reduceMotion:true))
    }

    func testTVWordTiming() {
        let lyrics = TVLyrics(#"{"lines":[{"start":0,"text":"A 字","words":[{"text":"A","start":100,"end":400},{"text":"字","start":700,"end":900}]}]}"#)
        XCTAssertTrue(lyrics.timed)
        XCTAssertEqual(lyrics.lines.first?.cues.last?.start,0.7)
        XCTAssertEqual(lyrics.lines.first?.cues.map { $0.text }.joined(),"A 字")
        XCTAssertEqual(TVLyrics("[00:00]Lyrics source: Test\n[00:02]AB\n[00:04]CD").lines.first?.cues.first?.end,3)
    }

    func testLyricsTiming() {
        let lyrics = TVLyrics("[offset:100]\n[00:01.20][00:05.2]A\n[00:01.200]B\n[00:02]C")
        XCTAssertTrue(lyrics.timed)
        XCTAssertEqual(lyrics.lines.map(\.text),["A\nB","C","A"])
        XCTAssertEqual(lyrics.index(at:0),-1)
        XCTAssertEqual(lyrics.index(at:1.1),0)
        XCTAssertEqual(lyrics.index(at:6),2)
        XCTAssertEqual(lyrics.index(at:2),1)
        XCTAssertFalse(TVLyrics("One\nTwo").timed)
        XCTAssertEqual(TVLyrics(plugin:["lines":[["start":3000,"text":"First"]]]).index(at:3),0)
    }
}
