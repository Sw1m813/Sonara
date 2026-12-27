import Foundation
import SwiftUI
import UIKit
import Testing
@testable import Runner

struct AppleMusicLinkTests {
    @Test func ordinaryCatalogLinksAreRebuiltWithoutTrackingOrRedirects() {
        let original = "https://music.apple.com/it/album/title/30?i=17&uo=4#share"
        #expect(AppleMusicLink.catalog(original)?.absoluteString == "https://music.apple.com/it/album/30?i=17")
        #expect(AppleMusicLink.catalog("https://music.apple.com/tw/song/77?l=zh")?.absoluteString ==
                "https://music.apple.com/tw/song/77")
        #expect(AppleMusicLink.canDisplay(URL(string: "https://idmsa.apple.com/appleauth/auth")))
        #expect(AppleMusicLink.catalog("https://idmsa.apple.com/it/song/17") == nil)
        #expect(AppleMusicLink.catalog("https://music.apple.com/it/song/title") == nil)
    }

    @Test(arguments: ["http://music.apple.com/it/album/30", "https://music.apple.com.evil.example/it/song/17",
                      "https://music.apple.com@evil.example/it/song/17", "https://me@music.apple.com/it/song/17",
                      "https://music.apple.com:8443/it/song/17", "file:///tmp/index.html",
                      "javascript:void(0)", "data:text/html,hi"])
    func rejectUntrustedDestinations(_ value: String) {
        #expect(!AppleMusicLink.canDisplay(URL(string: value)))
        #expect(AppleMusicLink.catalog(value) == nil)
    }
}

struct ImportTests {
    private let manager = FileManager.default

    private func staging(_ test: (URL, URL) throws -> Void) throws {
        let root = URL.temporaryDirectory.appending(component: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? manager.removeItem(at: root) }
        let source = root.appending(component: "External", directoryHint: .isDirectory)
        let docs = root.appending(component: "Documents", directoryHint: .isDirectory)
        for dir in [source, docs] { try manager.createDirectory(at: dir, withIntermediateDirectories: true) }
        try test(source, docs)
    }

    @discardableResult private func fixture(_ path: URL, _ text: String) throws -> URL {
        try manager.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: path)
        return path
    }

    @Test func duplicateWithLyricsIsIdempotent() throws {
        try staging { from, docs in
            let name = "午后 #1"
            let old = try fixture(docs.appending(component: name + ".flac"), "original data")
            let track = try fixture(from.appending(component: name + ".flac"), "other data")
            let lines = try fixture(from.appending(component: name + ".LRC"), "[00:05]Tester")
            let translation = try fixture(from.appending(component: name + ".trans.lrc"), "[00:05]测试")
            let files = [translation, lines, track]
            let a = try Importer.importMusic(files, into: docs)
            #expect(a.copied == 3)
            #expect(a.failed.isEmpty)
            let b = try Importer.importMusic(files, into: docs)
            #expect(b.copied == 0)
            #expect(b.unchanged == 3)
            #expect(b.failed.isEmpty)
            #expect(try String(contentsOf: old, encoding: .utf8) == "original data")
            #expect(try String(contentsOf: docs.appending(component: name + " (2).flac"), encoding: .utf8) == "other data")
            #expect(try String(contentsOf: docs.appending(component: name + " (2).lrc"), encoding: .utf8) == "[00:05]Tester")
            #expect(try String(contentsOf: docs.appending(component: name + " (2).trans.lrc"), encoding: .utf8) == "[00:05]测试")
            #expect(try manager.contentsOfDirectory(atPath: docs.path).count == 4)
        }
    }

    @Test func importFolderPreservesRelativePaths() throws {
        try staging { from, docs in
            try fixture(from.appending(path: "Disc 1/Music.WAV"), "one")
            try fixture(from.appending(path: "Disc 2/Music.WAV"), "two")
            try fixture(from.appending(path: "Disc 2/Folder.JPG"), "cover")
            try fixture(from.appending(path: "Disc 2/notes.pdf"), "unrelated")
            try fixture(from.appending(path: ".hidden/hidden.mp3"), "unrelated")
            let result = try Importer.importMusic([from], into: docs)
            #expect(result.copied == 3)
            #expect(result.failed.isEmpty)
            #expect(try String(contentsOf: docs.appending(path: "External/Disc 2/Music.WAV"), encoding: .utf8) == "two")
            let again = try Importer.importMusic([docs.appending(path: "External")], into: docs)
            #expect(again.unchanged == 1)
            #expect(again.copied == 0)
        }
    }

    @Test func sidecarKeepsExistingSongAndNeverOverwrites() throws {
        try staging { from, docs in
            let song = try fixture(docs.appending(path: "One/Audio.m4a"), "audio")
            let text = try fixture(from.appending(component: "Untitled.lrc"), "[00:00]Case 1")
            let result = try Importer.importMusic([text], into: docs, lyricsFor: song)
            #expect(result.copied == 1)
            try fixture(text, "[00:00]Case 2")
            let again = try Importer.importMusic([text], into: docs, lyricsFor: song)
            #expect(again.failed.count == 1)
            #expect(try String(contentsOf: docs.appending(path: "One/Audio.lrc"), encoding: .utf8) == "[00:00]Case 1")
            let audio = try fixture(from.appending(component: "Other.wav"), "audio")
            let reject = try Importer.importMusic([audio], into: docs, lyricsFor: song)
            #expect(reject.failed.count == 1)
        }
    }

    @Test func inboxFilesAreCopiedToDocuments() throws {
        try staging { _, docs in
            let inbox = try fixture(docs.appending(path: "Inbox/Incoming.mp3"), "shared")
            let result = try Importer.importMusic([inbox], into: docs)
            #expect(result.copied == 1)
            #expect(manager.fileExists(atPath: docs.appending(component: "Incoming.mp3").path))
        }
    }

    @Test func rejectsSymlinksAndPathLookalikes() throws {
        try staging { from, docs in
            let outside = docs.deletingLastPathComponent().appending(component: "Documents 2")
            try manager.createDirectory(at: outside, withIntermediateDirectories: true)
            #expect(!Importer.contained(outside, in: docs))
            let link = docs.appending(component: "External")
            try manager.createSymbolicLink(at: link, withDestinationURL: outside)
            #expect(!Importer.contained(link, in: docs))
            try fixture(from.appending(path: "Test.wav"), "data")
            let result = try Importer.importMusic([from], into: docs)
            #expect(result.failed.count == 1)
            #expect(try manager.contentsOfDirectory(atPath: outside.path).isEmpty)
        }
    }

    @Test func supportedExtensions() {
        for name in ["file.Mp3", "Track.aif", "file.APE", "AlbumArt.WEBP", "FRONT.jpeg", "Track.trans.lrc"] {
            #expect(Importer.supported(URL(fileURLWithPath: name)))
        }
        for name in ["private.png", "notes.doc", "file.mp3.zip", ".hidden", "text.txt", "folder.mp3.exe"] {
            #expect(!Importer.supported(URL(fileURLWithPath: name)))
        }
    }
}

struct NativeModelTests {
    @MainActor @Test func headerMarginsAndCamera() {
        let size = CGSize(width: 867, height: 669)
        func inset(_ occupied: CGFloat, _ areas: [CGRect]) -> CGFloat {
            SonaraPageInsets.headerInset(size: size, occupied: occupied, radius: 80, margin: 20, occlusions: areas)
        }
        #expect(inset(0, []) == 32)
        #expect(inset(27, []) == 5)
        #expect(inset(60, []) == 0)
        #expect(inset(0, [CGRect(x: 0, y: 0, width: 65, height: 49)]) == 49)
        #expect(inset(0, [CGRect(x: 829, y: 2, width: 45, height: 48)]) == 50)
        #expect(inset(0, [CGRect(x: 869, y: 0, width: 42, height: 68)]) == 32)
        #expect(inset(0, [CGRect(x: 240, y: 560, width: 100, height: 72)]) == 32)
    }

    @Test func foldingAndResizing() throws {
        let compact = SettingsLayout(size: CGSize(width: 403, height: 678), type: .large, division: nil)
        #expect(compact.rail == nil && compact.columns == 1)
        let size = CGSize(width: 884, height: 627)
        let open = SettingsLayout(size: size, type: .large, division: nil)
        #expect(open.rail != nil && open.columns == 2)
        let fold = try #require(SonaraDivision(size: size, frame: CGRect(x: 455, y: 0, width: 26, height: 627)))
        let book = SettingsLayout(size: size, type: .large, division: fold)
        #expect(fold.axis == .horizontal)
        #expect((book.rail ?? 0) + book.inset == 455)
        #expect(book.spacing == 26 && book.columns == 1)
        let flat = LibraryGridMetrics(width: size.width, accessible: false, division: nil, preferEven: true)
        #expect(flat.columns.count == 4)
        #expect(flat.columns.allSatisfy { $0.spacing == 16 })
        for x in [370.0, 429.0, 455.0, 500.0] {
            let region = CGRect(x: x, y: 0, width: 26, height: size.height)
            let split = try #require(SonaraDivision(size: size, frame: region))
            let grid = LibraryGridMetrics(width: size.width, accessible: false, division: split)
            #expect(grid.columns.count.isMultiple(of: 2))
            #expect(Set(grid.columns.map(\.width)).count == 1)
            var start = grid.leading
            for (index, column) in grid.columns.enumerated() {
                if index < grid.columns.count / 2 {
                    #expect(start + column.width <= region.minX)
                } else {
                    #expect(start >= region.maxX)
                }
                start += column.width + column.spacing
            }
            #expect(abs(start - 16 + grid.trailing - size.width) < 0.001)
        }
        let shelf = SonaraDivision(size: size, frame: CGRect(x: 0, y: 303, width: 884, height: 18))
        #expect(shelf?.axis == .vertical && shelf?.gap == 20)
        #expect(SonaraDivision(size: size, frame: .null) == nil)
        #expect(SettingsLayout(size: size, type: .accessibility2, division: nil).columns == 1)
    }

    @Test func playbackClock() {
        #expect(Double.nan.clockText == "0:00")
        #expect(Double.infinity.clockText == "0:00")
        #expect((-1.5).clockText == "0:00")
        #expect(59.99.clockText == "0:59")
        #expect(60.0.clockText == "1:00")
        #expect(3723.8.clockText == "1:02:03")
    }

    @MainActor @Test func playheadIgnoresIncompleteMessages() {
        let clock = Playhead()
        clock.update([3.5, 120, 4, 3275, 1, 4])
        let sample = clock.lyricClock
        clock.update([0, 0])
        clock.update([0, 0, 0, NSNumber(value: Double.nan), 0, 0])
        #expect(clock.position == 3.5)
        #expect(clock.duration == 120)
        #expect(clock.line == 4)
        #expect(clock.lyricAnchor == 4)
        #expect(sample.milliseconds == 3275)
        #expect(sample.running)
        clock.update([3.5, 120, 4, 3275, 1, 4])
        #expect(clock.lyricClock == sample)
        #expect(sample.position(at: sample.sampledAt + 1) == 3525)
        clock.update([6, 120, -1, 5775, 1, 5])
        #expect(clock.line == -1)
        #expect(clock.lyricAnchor == 5)
        #expect(!clock.lyricClock.running)
        clock.update([1, 120, 0, 775, 0, 0])
        #expect(clock.lyricClock.position(at: sample.sampledAt + 1) == 775)
        clock.reset()
        #expect(clock.duration == 0)
        #expect(clock.lyricAnchor == -1)
        #expect(clock.lyricClock == .stopped)
    }

    @Test func pairingPreviewValidatesLinkBeforeConnecting() {
        let fp = String(repeating: "ab", count: 32)
        let url = "ypmconnect://v1?hosts=192.0.2.1&port=9090&fp=\(fp)&code=123456&id=test&name=Test+Device"
        #expect(PairingLink(url)?.name == "Test Device")
        #expect(PairingLink(url)?.hosts == "192.0.2.1")
        #expect(PairingLink(url + "&port=1") == nil)
        #expect(PairingLink(url.replacingOccurrences(of: "9090", with: "0")) == nil)
        #expect(PairingLink(url.replacingOccurrences(of: "123456", with: "test")) == nil)
        #expect(PairingLink(url.replacingOccurrences(of: fp, with: "bad")) == nil)
        #expect(PairingLink("https://example.com") == nil)
    }

    @Test func localizationsAreAvailable() throws {
        let english = try #require(Bundle.main.path(forResource: "en", ofType: "lproj"))
        #expect(Bundle(path: english)?.localizedString(forKey: "Library", value: nil, table: nil) == "Library")
        for (locale, title) in [("zh-Hans", "音乐库"), ("zh-Hant", "資料庫"),
                                ("ja", "ライブラリ"), ("de", "Mediathek")] {
            let path = try #require(Bundle.main.path(forResource: locale, ofType: "lproj"))
            let bundle = try #require(Bundle(path: path))
            #expect(bundle.localizedString(forKey: "Library", value: nil, table: nil) == title)
        }
    }
}

// Run these only in the dedicated test sandbox seeded by Tools/test.sh.
@Suite(.serialized, .enabled(if: Bundle.main.bundleIdentifier == "com.Fclosesource.sonara.qa",
                             "The playback suite uses the private Sonara QA bundle."))
@MainActor
struct NativePlaybackTests {
    private func waitFor(_ condition: () -> Bool, timeout: Int = 100) async throws {
        for _ in 0..<timeout {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        try #require(condition(), "The expected engine snapshot did not arrive.")
    }

    private func getSession() async throws -> SonaraStore {
        let session = try #require((UIApplication.shared.delegate as? AppDelegate)?.sonara)
        try await waitFor({ session.ready && !session.collection.scanning && !session.library.songs.isEmpty }, timeout: 200)
        try #require(session.collection.local && session.player.remote.isEmpty)
        try #require(session.library.songs.allSatisfy { $0.file.hasPrefix("Sonara QA/") })
        return session
    }

    @Test func changeLibraryLanguage() async throws {
        let session = try await getSession()
        defer { session.choose("language", UserDefaults.standard.string(forKey: "language") ?? "system") }
        for (locale, sourceName) in [("de", "Lokale Musik"), ("ja", "ローカル音楽"), ("en", "Local Music")] {
            try await session.request("language", ["id": locale])
            try await waitFor { session.collection.sourceName == sourceName }
        }
    }

    @Test func playLocalFile() async throws {
        let session = try await getSession()
        let song = try #require(session.library.songs.first { $0.file == "Sonara QA/Aurora/Aurora 01.flac" })
        session.play([song])
        defer { session.command("pause") }
        try await waitFor { session.player.track?.id == song.id && session.player.playing && session.playhead.position > 1 }
        try await waitFor { session.lyrics.count == 30 }
        #expect(session.lyrics[2].start == 6000)
        #expect(session.lyrics[2].translation.contains("06"))
        let signal = try await session.fetch(SignalPath.self, "signal")
        #expect(signal.driver == "audiounit")
        #expect(signal.sampleRate == 44100)
        #expect(signal.channels == 2)
        #expect(signal.outputRate > 0)
        #expect(signal.codec.lowercased().contains("flac"))
        try await session.request("pause")
        try await waitFor { !session.player.playing }
        try await session.request("seek", ["value": 21.0])
        try await waitFor { abs(session.playhead.position - 21) < 0.7 && session.playhead.line == 7 }
        try await session.request("play")
        try await waitFor { session.player.playing && session.playhead.position > 22 }
        try await session.request("pause")
        try await waitFor { !session.player.playing }
    }

    @Test func searchAndBrowse() async throws {
        let session = try await getSession()
        #expect(session.library.songs.count == 17)
        let result = try await session.fetch(CatalogPage.self, "catalog.search", ["id": "Aurora", "kind": "tracks"])
        #expect(result.songs.count == 4)
        #expect(result.songs.allSatisfy { $0.artist == "Sonara Lab" && $0.album == "Aurora" })
        let chinese = try await session.fetch(CatalogPage.self, "catalog.search", ["id": "琥珀色", "kind": "albums"])
        let album = try #require(chinese.cards.first)
        let page = try await session.fetch(CatalogPage.self, "catalog.album", ["id": album.id])
        #expect(page.songs.count == 4)
        let item = try #require(session.library.cards.first { $0.kind == "artist" && $0.title == "Sonara Lab" })
        let artist = try await session.fetch(CatalogPage.self, "catalog.artist", ["id": item.id])
        #expect(artist.songs.count == 8)
        #expect(artist.cards.filter { $0.kind == "album" }.count == 2)
    }

    @Test func playlistsAndFavorites() async throws {
        let session = try await getSession()
        let keys = session.library.songs.prefix(3).map(\.id)
        try #require(keys.count == 3)
        let initial = session.collection.liked.contains(keys[0])
        try await session.request("like", ["id": keys[0]])
        try await waitFor { session.collection.liked.contains(keys[0]) != initial }
        try await session.request("like", ["id": keys[0]])
        try await waitFor { session.collection.liked.contains(keys[0]) == initial }
        let title = "Sonara QA \(UUID().uuidString)"
        let made = try await session.fetch(Bool.self, "catalog.create", ["name": title, "keys": Array(keys.prefix(2))])
        try #require(made)
        try await waitFor { session.library.cards.contains { $0.kind == "playlist" && $0.title == title } }
        let list = try #require(session.library.cards.first { $0.title == title })
        #expect(list.editable)
        let args = ["source": "local", "id": list.id, "name": title]
        func contents() async throws -> [String] {
            try await session.fetch(CatalogPage.self, "catalog.playlist", args).songs.map(\.id)
        }
        #expect(try await contents() == Array(keys.prefix(2)))
        try await session.request("catalog.add", ["id": list.id, "name": title, "keys": [keys[2]]])
        #expect(try await contents() == keys)
        try await session.request("catalog.move", ["id": list.id, "from": 2, "to": 0])
        #expect(try await contents() == [keys[2], keys[0], keys[1]])
        try await session.request("catalog.remove", ["id": list.id, "keys": [keys[0]]])
        #expect(try await contents() == [keys[2], keys[1]])
        try await session.request("catalog.rename", ["id": list.id, "name": title + " Updated"])
        try await waitFor { session.library.cards.contains { $0.title == title + " Updated" } }
        try await session.request("catalog.delete", args)
        try await waitFor { !session.library.cards.contains { $0.id == list.id } }
    }

    @Test func equalizerAndTimer() async throws {
        let session = try await getSession()
        try await session.request("eq", ["value": true])
        try await session.request("preset", ["id": "rock"])
        try await waitFor { session.audio.eq && session.audio.preset == "rock" }
        #expect(session.audio.bands.count == 10)
        try await session.request("band", ["index": 2, "value": 1.5])
        try await waitFor { session.audio.preset == "custom" && session.audio.bands[2] == 1.5 }
        let name = "Test Preset \(UUID().uuidString)"
        try await session.request("savePreset", ["id": name])
        try await waitFor { session.audio.presets.contains { $0.name == name } }
        let id = try #require(session.audio.presets.first { $0.name == name }?.id)
        try await session.request("deletePreset", ["id": id])
        try await session.request("gain", ["id": "track"])
        try await waitFor { session.audio.gain == "track" && !session.audio.presets.contains { $0.id == id } }
        try await session.request("gain", ["id": "off"])
        try await session.request("eq", ["value": false])
        try await session.request("preset", ["id": "flat"])
        try await session.request("sleep", ["value": 5])
        try await waitFor { session.player.sleepAt != nil }
        try await session.request("sleep", ["value": -1])
        try await waitFor { session.player.sleepAfterTrack }
        try await session.request("sleep", ["value": 0])
        try await waitFor { !session.player.sleepEnabled }
    }

    @Test func albumBookmarks() async throws {
        let session = try await getSession()
        let album = try #require(session.library.cards.first { $0.kind == "album" && $0.title == "Aurora" })
        let before = try await session.fetch(CatalogPage.self, "catalog.album", ["id": album.id])
        let old = try #require(before.saved as Bool?)
        for state in [!old, old] {
            let result = try await session.fetch(Bool.self, "catalog.bookmark", [
                "id": album.id, "kind": "album", "value": state
            ])
            let refreshed = try await session.fetch(CatalogPage.self, "catalog.album", ["id": album.id])
            #expect(result == state)
            #expect(refreshed.saved == state)
        }
    }

    @Test(.enabled(if: FileManager.default.fileExists(
        atPath: URL.documentsDirectory.appending(path: "Sonara QA/MusicKitPlugin.zip").path(percentEncoded: false)
    ), "Requires the optional MusicKit test package"))
    func musicKitServiceSetup() async throws {
        let session = try await getSession()
        let package = URL.documentsDirectory.appending(path: "Sonara QA/MusicKitPlugin.zip")
        let id = AppleMusicLink.portableID
        try #require(!session.plugins.items.contains { $0.id == id })
        func configure(_ value: String, for source: String) async throws -> String {
            try await session.fetch(String.self, "plugin.musicKitService", ["id": source, "value": value])
        }
        #expect(try await configure("", for: id) == "unavailable")
        let review = try await session.fetch(PluginPackage.self, "plugin.stage", [
            "local": true, "id": package.path(percentEncoded: false)
        ])
        try #require(review.item.id == id && review.blocked == nil && review.ops.contains("signIn"))
        try await session.request("plugin.confirm", ["value": review.token])
        do {
            try await waitFor { session.plugins.items.contains { $0.id == id && $0.enabled && $0.musicKitVerified } }
            // Exercise the production bridge, without contacting Apple or prompting for media access.
            #expect(try await configure("", for: "local") == "unavailable")
            #expect(try await configure("http://example.invalid/token", for: id) == "address")
            #expect(try await configure("https://example.invalid/token?x=1", for: id) == "address")
            #expect(try await configure("", for: id) == "ok")
            try await session.request("plugin.policy", ["id": id, "permission": "allowNetwork", "value": false])
            try await waitFor { session.plugins.items.contains { $0.id == id && $0.policy["allowNetwork"] == false } }
            #expect(try await configure("", for: id) == "unavailable")
            try await session.request("plugin.policy", ["id": id, "permission": "allowNetwork", "value": true])
        } catch {
            if session.collection.source == id { _ = try? await session.request("source", ["id": "local"]) }
            _ = try? await session.request("plugin.uninstall", ["id": id])
            throw error
        }
        if session.collection.source == id { try await session.request("source", ["id": "local"]) }
        try await session.request("plugin.uninstall", ["id": id])
        try await waitFor { !session.plugins.items.contains { $0.id == id } && session.collection.local }
    }

    @Test func offlinePlugin() async throws {
        let session = try await getSession()
        let package = URL.documentsDirectory.appending(path: "Sonara QA/OfflinePlugin.zip")
        let fixture = "iosfixture"
        try #require(!session.plugins.items.contains { $0.id == fixture })
        let review = try await session.fetch(PluginPackage.self, "plugin.stage", [
            "local": true, "id": package.path(percentEncoded: false)
        ])
        try #require(review.item.id == fixture && review.item.network.isEmpty && review.blocked == nil)
        #expect(review.ops.contains("search"))
        try await session.request("plugin.confirm", ["value": review.token])
        do {
            try await waitFor { session.plugins.items.contains { $0.id == fixture && $0.enabled } }
            let fields = try await session.fetch([PluginField].self, "plugin.settings", ["id": fixture])
            #expect(fields.first?.key == "city")
            let message = try await session.fetch(String.self, "plugin.test", [
                "id": fixture, "value": ["city": "Venezia"]
            ])
            #expect(message == "Connected Venezia")
            let songs = try await session.fetch(CatalogPage.self, "catalog.search", [
                "source": fixture, "id": "離線", "kind": "tracks"
            ])
            try #require(songs.songs.first?.title == "離線")
            #expect(songs.songs.first?.source == fixture)
            #expect(songs.songs.first?.duration == 123)
        } catch {
            if session.collection.source == fixture { _ = try? await session.request("source", ["id": "local"]) }
            _ = try? await session.request("plugin.uninstall", ["id": fixture])
            throw error
        }
        if session.collection.source == fixture { try await session.request("source", ["id": "local"]) }
        try await session.request("plugin.uninstall", ["id": fixture])
        try await waitFor { !session.plugins.items.contains { $0.id == fixture } && session.collection.local }
    }

    @Test func builtInTheme() async throws {
        let session = try await getSession()
        let theme = "theme-vinyl-noir"
        try #require(session.appearance.builtins.contains(theme))
        let original = session.appearance
        try #require(original.ui.isEmpty && original.lyrics.isEmpty && original.accent == nil)
        do {
            try await session.request("theme.apply", ["id": theme, "scope": "full"])
            try await waitFor { session.appearance.layout == "vinyl" && session.appearance.ui == theme }
            #expect(session.appearance.lyrics == theme)
            let path = try await session.fetch(String.self, "theme.export", ["id": "full"])
            let exported = URL(fileURLWithPath: path)
            #expect(exported.pathExtension == "ypmtheme")
            #expect(try Data(contentsOf: exported).count > 150)
            try? FileManager.default.removeItem(at: exported)
        } catch {
            _ = try? await session.request("theme.apply", ["id": "", "scope": "full"])
            throw error
        }
        try await session.request("theme.apply", ["id": "", "scope": "full"])
        try await waitFor { session.appearance.ui.isEmpty && session.appearance.lyrics.isEmpty }
    }

    @Test func wallpaperAndSettingsWidths() async throws {
        let session = try await getSession()
        let prefs = session.appearance
        try #require(prefs.wallpaper == nil && prefs.lyricWallpaper == nil)
        let artwork = try #require(UIImage(named: "PulsePreview3")?.pngData())
        let example = try BackgroundFile.save(artwork)
        defer { BackgroundFile.discardPrivateCopy(example) }
        let prior = UserDefaults.standard.object(forKey: "language")
        UserDefaults.standard.set("zh-Hans", forKey: "language")
        defer { UserDefaults.standard.set(prior, forKey: "language") }
        do {
            try await session.request("theme.wallpaper", ["id": example.path(percentEncoded: false)])
            try await session.request("theme.display", ["blur": 0.0, "shade": 0.46, "opacity": 0.65])
            try await waitFor { session.appearance.hasBackdrop && abs(session.appearance.shade - 0.46) < 0.01 }
            #expect(!session.appearance.hasPlayerBackdrop)
            let path = try #require(session.appearance.wallpaper)
            let loaded = await ArtworkCache.shared.load(path, width: 2400, store: session)
            try #require(loaded != nil)
            try await capture(session, name: "settings-wide", size: CGSize(width: 1194, height: 834))
            try await capture(session, name: "settings-medium", size: CGSize(width: 884, height: 627))
            try await capture(session, name: "settings-outer", size: CGSize(width: 403, height: 678))
            try await capture(session, name: "settings-small", size: CGSize(width: 320, height: 568))
            try await capture(session, name: "settings-large-type", size: CGSize(width: 402, height: 780),
                              type: .accessibility2)
            try await session.request("theme.wallpaper", ["id": example.path(percentEncoded: false), "lyrics": true])
            try await waitFor { session.appearance.hasPlayerBackdrop }
        } catch {
            try? await resetBackground(session, prefs: prefs)
            throw error
        }
        try await resetBackground(session, prefs: prefs)
        try await waitFor { !session.appearance.hasBackdrop && !session.appearance.hasPlayerBackdrop }
    }

    private func resetBackground(_ session: SonaraStore, prefs: Appearance) async throws {
        try await session.request("theme.wallpaper", ["id": "", "lyrics": true])
        try await session.request("theme.wallpaper", ["id": ""])
        try await session.request("theme.display", [
            "blur": prefs.blurRadius, "shade": prefs.shade, "opacity": prefs.glassOpacity
        ])
    }

    // Drive the real settings view in three window sizes in a single simulator.
    // This verifies width breakpoints without claiming a physical iPad run.
    private func capture(_ session: SonaraStore, name: String, size: CGSize,
                         type: DynamicTypeSize = .large) async throws {
        let window = try #require(session.window)
        let content = NavigationStack { SettingsView() }
            .environment(session)
            .environment(\.locale, Locale(identifier: "zh-Hans"))
            .environment(\.colorScheme, .dark)
            .environment(\.horizontalSizeClass, size.width >= 820 ? .regular : .compact)
            .environment(\.dynamicTypeSize, type)
            .frame(width: size.width, height: size.height)
        let host = UIHostingController(rootView: content)
        host.safeAreaRegions = []
        host.overrideUserInterfaceStyle = .dark
        host.traitOverrides.preferredContentSizeCategory = type.isAccessibilitySize ? .accessibilityLarge : .large
        host.view.frame = CGRect(origin: .zero, size: size)
        window.addSubview(host.view)
        defer { host.view.removeFromSuperview() }
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(520))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            host.view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
        }
        let data = try #require(image.pngData())
        #expect(data.count > 16_384)
        Attachment.record(data, named: name + ".png")
    }
}
