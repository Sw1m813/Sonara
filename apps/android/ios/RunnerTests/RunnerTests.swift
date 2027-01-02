import AVFoundation
import Foundation
import ImageIO
import SwiftUI
import UIKit
import Testing
@testable import Runner

struct AppleMusicLinkTests {
    @Test func websiteRespectsPermissionsWithoutPluginSignIn() throws {
        func plugin(_ id: String, enabled: Bool = true, allowNetwork: Bool = true,
                    domain: String = "music.apple.com") throws -> SourcePlugin {
            let manifest: [String: Any] = [
                "id": id, "name": "", "version": "", "author": "", "detail": "",
                "network": [domain], "programs": [], "ipc": [], "player": [], "ui": [], "theme": [],
                "risk": "", "account": "", "update": "", "enabled": enabled, "settings": false,
                "signingIn": false, "canUpdate": false, "ops": ["search"],
                "policy": ["allowNetwork": allowNetwork]
            ]
            let data = try JSONSerialization.data(withJSONObject: manifest)
            return try JSONDecoder().decode(SourcePlugin.self, from: data)
        }
        let id = AppleMusicLink.portableID
        #expect(try plugin(id).appleWebsite)
        #expect(try !plugin(id, enabled: false).appleWebsite)
        #expect(try !plugin(id, allowNetwork: false).appleWebsite)
        #expect(try !plugin(id, domain: "example.com").appleWebsite)
        #expect(try !plugin("example").appleWebsite)
    }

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
            try fixture(from.appending(path: "Disc 2/Music.LRC"), "[00:05]Two")
            try fixture(from.appending(path: "Disc 2/Folder.JPG"), "cover")
            try fixture(from.appending(path: "Disc 2/notes.pdf"), "unrelated")
            try fixture(from.appending(path: ".hidden/hidden.mp3"), "unrelated")
            let result = try Importer.importMusic([from], into: docs)
            #expect(result.copied == 4 && result.unchanged == 0)
            #expect(result.failed.isEmpty)
            #expect(try String(contentsOf: docs.appending(path: "External/Disc 2/Music.WAV"), encoding: .utf8) == "two")
            #expect(try String(contentsOf: docs.appending(path: "External/Disc 2/Music.lrc"), encoding: .utf8) == "[00:05]Two")
            let again = try Importer.importMusic([docs.appending(path: "External")], into: docs)
            #expect(again.unchanged == 1)
            #expect(again.copied == 0)
        }
    }

    @Test func audioImportFindsSiblingLyricsAndKeepsCollisionNamesPaired() throws {
        try staging { from, docs in
            try fixture(docs.appending(component: "One.flac"), "old audio")
            try fixture(docs.appending(component: "One.lrc"), "[00:05]Old")
            let song = try fixture(from.appending(component: "One.flac"), "new audio")
            try fixture(from.appending(component: "One.LRC"), "[00:05]New")
            try fixture(from.appending(component: "One.trans.lrc"), "[00:05]译文")
            try fixture(from.appending(component: "Other.lrc"), "[00:05]Not selected")
            let result = try Importer.importMusic([song], into: docs)
            #expect(result.copied == 3 && result.unchanged == 0 && result.failed.isEmpty)
            #expect(try String(contentsOf: docs.appending(component: "One.lrc"), encoding: .utf8) == "[00:05]Old")
            #expect(try String(contentsOf: docs.appending(component: "One (2).lrc"), encoding: .utf8) == "[00:05]New")
            #expect(try String(contentsOf: docs.appending(component: "One (2).trans.lrc"), encoding: .utf8) == "[00:05]译文")
            #expect(!manager.fileExists(atPath: docs.appending(component: "Other.lrc").path))
            let again = try Importer.importMusic([song], into: docs)
            #expect(again.copied == 0 && again.unchanged == 3 && again.failed.isEmpty)
        }
    }

    @Test func sameNameAcrossFoldersAndFormatsKeepsLyricsSeparate() throws {
        try staging { from, docs in
            let a = try fixture(from.appending(path: "A/Song.flac"), "audio A")
            let b = try fixture(from.appending(path: "B/Song.mp3"), "audio B")
            try fixture(from.appending(path: "A/Song.lrc"), "[00:00]A")
            let explicit = try fixture(from.appending(path: "B/Song.lrc"), "[00:00]B")
            let result = try Importer.importMusic([explicit, a, b], into: docs)
            #expect(result.copied == 4 && result.failed.isEmpty)
            #expect(try String(contentsOf: docs.appending(component: "Song.lrc"), encoding: .utf8) == "[00:00]A")
            #expect(try String(contentsOf: docs.appending(component: "Song (2).mp3"), encoding: .utf8) == "audio B")
            #expect(try String(contentsOf: docs.appending(component: "Song (2).lrc"), encoding: .utf8) == "[00:00]B")
            let again = try Importer.importMusic([b, a], into: docs)
            #expect(again.copied == 0 && again.unchanged == 4 && again.failed.isEmpty)
        }
    }

    @Test func audioImportIgnoresSymlinksAndDoesNotDuplicateExplicitLyrics() throws {
        try staging { from, docs in
            let song = try fixture(from.appending(component: "Two.wav"), "audio")
            let original = try fixture(from.appending(component: "Two.lrc"), "[00:00]Original")
            let outside = try fixture(docs.appending(component: "Unrelated.lrc"), "unrelated")
            try manager.createSymbolicLink(at: from.appending(component: "Two.trans.lrc"), withDestinationURL: outside)
            let result = try Importer.importMusic([original, song], into: docs)
            #expect(result.copied == 2 && result.unchanged == 0 && result.failed.isEmpty)
            #expect(!manager.fileExists(atPath: docs.appending(component: "Two.trans.lrc").path))
            try fixture(original, "[00:00]Updated")
            let again = try Importer.importMusic([song], into: docs)
            #expect(again.copied == 0 && again.unchanged == 1 && again.failed.isEmpty)
            #expect(try String(contentsOf: docs.appending(component: "Two.lrc"), encoding: .utf8) == "[00:00]Original")
        }
    }

    @Test func currentLRCReadsOnlyBoundedRegularFiles() throws {
        try staging { from, _ in
            let line = "[00:01.00]测试"
            let lrc = try fixture(from.appending(component: "Other Name.LRC"), line)
            #expect(try Importer.readLRC(lrc) == Data(line.utf8))
            let text = try fixture(from.appending(component: "Lyrics.txt"), line)
            let empty = try fixture(from.appending(component: "Empty.lrc"), "")
            let large = from.appending(component: "Large.lrc")
            try Data(count: 2 * 1024 * 1024 + 1).write(to: large)
            for url in [text, empty, large] {
                #expect(throws: SonaraError.self) { try Importer.readLRC(url) }
            }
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

    @Test func appleTVPairingRequiresCanonicalPrivateAddressAndKey() throws {
        let key = String(repeating: "ab", count: 32)
        func link(_ host: String, _ port: String = "1024") -> String {
            "ypmconnect://tv1?host=\(host)&port=\(port)&key=\(key)"
        }
        for address in ["10.0.0.1", "172.16.0.1", "172.31.255.254", "192.168.1.15"] {
            let tv = try #require(TVPairing(link(address)))
            #expect(tv.host == address)
            #expect(tv.port == 1024)
            #expect(PairingLink(link(address)) == nil)
        }
        for host in ["localhost", "tv.local", "::1", "127.0.0.1", "169.254.1.2", "8.8.8.8",
                     "172.15.0.1", "172.32.0.1", "192.169.0.1", "10.0.0", "10.00.0.1",
                     "10.0.0.256", "10.0.0.1:1024", "10.0.0.%31", "10.0.0.1@8.8.8.8"] {
            #expect(TVPairing(link(host)) == nil)
        }
        let host = "192.168.1.8"
        let valid = link(host, "65535")
        #expect(TVPairing(valid)?.port == 65535)
        for port in ["0", "1023", "65536", "01024", "+1024", "-1"] {
            #expect(TVPairing(link(host, port)) == nil)
        }
        for invalid in [valid + "&host=10.0.0.2", valid + "&port=1234", valid + "&key=\(key)",
                        valid + "&extra=1", valid + "#more", valid + "&", valid + "0", String(valid.dropLast()),
                        valid.replacingOccurrences(of: key, with: key.uppercased()),
                        valid.replacingOccurrences(of: "tv1?", with: "tv1/?"),
                        valid.replacingOccurrences(of: "tv1?", with: "user@tv1?"),
                        valid.replacingOccurrences(of: "tv1?", with: "v1?")] {
            #expect(TVPairing(invalid) == nil)
        }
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

    @Test func exportLogs() async throws {
        let session = try await getSession()
        let text = try await session.fetch(String.self, "logs.export")
        let lines = text.split(separator: "\n", maxSplits: 2)
        try #require(lines.count >= 2)
        #expect(lines[0].contains("Sonara"))
        #expect(lines[1].lowercased().contains("ios"))
        #expect(!text.contains(URL.documentsDirectory.path(percentEncoded: false)))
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
        try await session.request("seek", ["value": 21.0, "targetPeer": "", "targetTrack": song.id])
        try await waitFor { abs(session.playhead.position - 21) < 0.7 && session.playhead.line == 7 }
        // A release from a previous track or output must not reposition this track.
        try await session.request("seek", ["value": 54.0, "targetPeer": "old-peer", "targetTrack": song.id])
        try await session.request("seek", ["value": 72.0, "targetPeer": "", "targetTrack": "old-song"])
        let logs = try await session.fetch(String.self, "logs.export")
        #expect(!logs.contains("Playback seek 54000 ms (local, paused)"))
        #expect(!logs.contains("Playback seek 72000 ms (local, paused)"))
        #expect(logs.contains("Playback seek 21000 ms (local, paused)"))
        try await session.request("play")
        try await waitFor { session.player.playing && session.playhead.position > 22 }
        try await session.request("pause")
        try await waitFor { !session.player.playing }
    }

    @Test func addingLyricsToPlayingAudio() async throws {
        let session = try await getSession()
        let song = try #require(session.library.songs.first { $0.file == "Sonara QA/Waveform Check.wav" })
        let file = URL.documentsDirectory.appending(path: song.file).deletingPathExtension().appendingPathExtension("lrc")
        try #require(!FileManager.default.fileExists(atPath: file.path))
        session.play([song])
        defer {
            session.command("pause")
            try? FileManager.default.removeItem(at: file)
        }
        try await waitFor { session.player.track?.id == song.id && session.player.playing && !session.player.loadingLyrics }
        #expect(session.lyrics.isEmpty)
        try Data("[00:00.00]Added".utf8).write(to: file, options: .atomic)
        try await waitFor { session.lyrics.first?.text == "Added" }
        try Data("[00:00.00]Edited in place".utf8).write(to: file)
        try await waitFor { session.lyrics.first?.text == "Edited in place" }
        try FileManager.default.removeItem(at: file)
        try await waitFor { session.lyrics.isEmpty && !session.player.loadingLyrics }
        #expect(session.player.playing && session.player.track?.id == song.id)
    }

    @Test func importCurrentLyrics() async throws {
        let session = try await getSession()
        let song = try #require(session.library.songs.first { $0.file == "Sonara QA/Aurora/Aurora 02.flac" })
        let file = URL.temporaryDirectory.appending(component: "\(UUID().uuidString).lrc")
        defer { try? FileManager.default.removeItem(at: file) }
        session.play([song])
        defer { session.command("pause") }
        try await waitFor { session.player.track?.id == song.id && session.player.playing && session.lyrics.count == 30 }
        try await session.request("pause")
        try await waitFor { !session.player.playing }
        let key = try #require(session.player.lyricImportKey)
        try #require(!session.player.hasImportedLyrics)
        let original = session.lyrics
        let time = session.playhead.position
        try Data("[00:00.00]Custom A\n[00:04.25]Custom B".utf8).write(to: file)
        await #expect(throws: SonaraError.self) { try await session.applyCurrentLRC(key: "stale", file: file) }
        try await session.applyCurrentLRC(key: key, file: file)
        defer { if session.player.hasImportedLyrics { session.command("removeLrc", ["id": key]) } }
        try await waitFor { session.player.hasImportedLyrics && session.lyrics.first?.text == "Custom A" }
        #expect(session.lyrics.last?.start == 4250)
        #expect(!session.player.playing && abs(session.playhead.position - time) < 0.5)
        try Data([0, 0, 0]).write(to: file)
        await #expect(throws: SonaraError.self) { try await session.applyCurrentLRC(key: key, file: file) }
        #expect(session.player.hasImportedLyrics && session.lyrics.first?.text == "Custom A")
        try await session.applyCurrentLRC(key: key, file: nil)
        try await waitFor { !session.player.hasImportedLyrics && session.lyrics == original }
    }

    @Test func watchCompanionPlayback() async throws {
        let session = try await getSession()
        let songs = session.library.songs.filter { $0.album == "Aurora" }.sorted { $0.title < $1.title }
        try #require(songs.count == 4)
        session.play(songs)
        defer { session.command("pause") }
        try await waitFor { session.player.track?.id == songs[0].id && session.player.playing }
        @discardableResult
        func send(_ request: WatchRequest) async throws -> WatchSnapshot {
            let bytes = await session.watch.response(to: try JSONEncoder().encode(request))
            return try JSONDecoder().decode(WatchSnapshot.self, from: bytes)
        }
        let state = try await send(WatchRequest(action: .state))
        let local = try #require(state.players.first)
        #expect(local.local && local.playing && local.title == songs[0].title)
        #expect(local.hasArtwork == true && local.cover == nil)
        let art = await session.watch.response(to: try JSONEncoder().encode(local.request(.artwork)))
        #expect(UIImage(data: art) != nil && art.count <= 32 * 1024)
        try await send(local.request(.pause))
        try await waitFor { !session.player.playing }
        try await send(local.request(.seek, value: 31))
        try await waitFor { abs(session.playhead.position - 31) < 0.7 }
        try await send(local.request(.play))
        try await waitFor { session.player.playing }
        try await send(local.request(.next))
        try await waitFor { session.player.track?.id == songs[1].id }
        let stale = try await send(local.request(.seek, value: 80))
        #expect(stale.error == "stale")
        let current = try #require(stale.players.first)
        try await send(current.request(.pause))
        try await waitFor { !session.player.playing }
        let result = try await send(current.request(.seek, value: 34))
        #expect(result.error == nil)
        try await waitFor { abs(session.playhead.position - 34) < 0.7 }

        func browse(_ request: WatchRequest) async throws -> WatchLibraryPage {
            let bytes = await session.watch.response(to: try JSONEncoder().encode(request))
            return try JSONDecoder().decode(WatchLibraryPage.self, from: bytes)
        }
        let albums = try await browse(.init(action: .albums, target: local.id, offset: 0))
        #expect(albums.error == nil && albums.thumbnail == nil)
        let aurora = try #require(albums.items.first { $0.title == "Aurora" })
        #expect(aurora.subtitle == "Sonara Lab" && aurora.count == 4)
        let image = try await browse(.init(action: .albumCover, target: local.id, playlistID: aurora.id))
        let thumbnail = try #require(image.thumbnailData)
        #expect(UIImage(data: thumbnail) != nil && thumbnail.count <= 30 * 1024)
        let multi = WatchRequest(action: .albumCover, target: local.id, playlistID: aurora.id,
                                 neighbors: [String(repeating: "f", count: 64)])
        let payload = await session.watch.response(to: try JSONEncoder().encode(multi))
        let batch = try #require(WatchCoverBatch.decode(payload, requested: [aurora.id] + multi.neighbors!))
        #expect(batch[aurora.id] == thumbnail && batch.count == 1)
        let tracks = try await browse(.init(action: .albumTracks, target: local.id, playlistID: aurora.id, offset: 0))
        #expect(tracks.items.count == 4 && !tracks.more)
        let albumSong = try #require(tracks.items.first { $0.title == songs[3].title })
        let played = try await browse(.init(action: .playAlbum, target: local.id,
                                            trackID: albumSong.id, playlistID: aurora.id))
        #expect(played.error == nil)
        try await waitFor { session.player.playing && session.player.track?.id == songs[3].id }

        let lists = try await browse(.init(action: .playlists, target: local.id, offset: 0))
        #expect(lists.error == nil)
        let library = try #require(lists.items.first { $0.count == 17 })
        let page = try await browse(.init(action: .tracks, target: local.id, playlistID: library.id, offset: 0))
        let selected = try #require(page.items.first { $0.title == songs[2].title })
        let started = try await browse(.init(action: .playPlaylist, target: local.id,
                                             trackID: selected.id, playlistID: library.id))
        #expect(started.error == nil)
        try await waitFor { session.player.playing && session.player.track?.id == songs[2].id }
        try await waitFor { session.playhead.position >= 2 && session.playhead.position < 10 }
        let updated = try await send(WatchRequest(action: .state))
        let playing = try #require(updated.players.first)
        #expect(playing.title == selected.title)
        try await send(playing.request(.pause))
        try await waitFor { !session.player.playing }
        try await send(playing.request(.seek, value: 34))
        try await waitFor { abs(session.playhead.position - 34) < 0.7 }
        _ = try await session.request("lifecycle", ["value": "background"])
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

    @Test func appearancePreferences() async throws {
        let session = try await getSession()
        let previous = session.appearance.accent
        let accent: UInt32 = previous == 0xff7c4fd6 ? 0xff2f7de1 : 0xff7c4fd6
        defer { session.command("theme.accent", previous.map { ["value": Int($0)] } ?? [:]) }
        try await session.request("theme.accent", ["value": Int(accent)])
        try await waitFor { session.appearance.accent == accent }
        try await session.request("theme.accent")
        try await waitFor { session.appearance.accent == nil }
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

struct WatchProtocolTests {
    private let phone = WatchPlayer(id: "local", name: "iPhone", title: "Test", artist: "Artist",
                                    album: "", trackID: "one", playing: false, position: 11,
                                    duration: 110, volume: 0.6, volumeCeiling: 0.8, supportsVolume: true,
                                    muted: false, shuffle: false, loop: "off", cover: "/private/Library/album.jpg")
    private let peer = WatchPlayer(id: "peer:one", name: "Desktop", title: "Test", artist: "Artist",
                                   album: "", trackID: "two", playing: true, position: 95,
                                   duration: 100, volume: 0.5, volumeCeiling: 1, supportsVolume: false,
                                   muted: false, shuffle: true, loop: "one", cover: "https://example.com/?token=secret")

    @Test func directMacSurvivesPhoneLossAndWinsOverRelay() throws {
        var routes = WatchRoutes()
        let now = Date()
        var relay = peer
        relay.title = "Old relay"
        let state = WatchSnapshot(active: phone.id, players: [phone, relay], sampledAt: now)
        let acceptedPhone = routes.receivePhone(state)
        #expect(acceptedPhone)
        let mac = WatchSnapshot(active: peer.id, players: [peer])
        let mismatched = routes.receiveDesktop(mac, id: "peer:another", at: now)
        let acceptedMac = routes.receiveDesktop(mac, id: peer.id, at: now)
        #expect(!mismatched)
        #expect(acceptedMac)
        let merged = try #require(routes.merged(at: now.addingTimeInterval(2)))
        #expect(merged.players.map(\.id) == [phone.id, peer.id])
        #expect(merged.players.last?.title == peer.title)
        #expect(merged.players.last?.position == 97)
        #expect(merged.players.first?.position == phone.position)
        routes.dropPhone()
        #expect(routes.merged(at: now)?.players.map(\.id) == [peer.id])
        let reconnectedPhone = routes.receivePhone(state)
        #expect(reconnectedPhone)
        routes.dropDesktop(peer.id)
        #expect(routes.merged(at: now)?.players.last?.title == relay.title)
        routes.dropPhone()
        #expect(routes.merged(at: now) == nil)
    }

    @Test func wirePayloadHasNoPathsOrURLs() throws {
        let state = WatchSnapshot(active: phone.id, players: [phone, peer])
        let data = try state.packet(at: Date(), accent: 0xffd6b0fa)
        #expect(!String(decoding: data, as: UTF8.self).contains("private"))
        #expect(!String(decoding: data, as: UTF8.self).contains("secret"))
        let packet = try JSONDecoder().decode(WatchSnapshot.self, from: data)
        #expect(packet.players.count == 2)
        #expect(packet.players.allSatisfy { $0.cover == nil && $0.hasArtwork == true })
        #expect(packet.accent == 0xffd6b0fa)
        #expect(state.cover(for: phone.request(.artwork)) == phone.cover)
        #expect(state.cover(for: WatchRequest(action: .artwork, target: peer.id, trackID: phone.trackID)) == nil)
    }

    @Test func commandsAreScopedAndBounded() throws {
        let data = try JSONEncoder().encode(peer.request(.seek, value: 42.5))
        let seek = try JSONDecoder().decode(WatchRequest.self, from: data)
        #expect(seek.valid)
        #expect(seek.arguments["target"] as? String == peer.id)
        #expect(seek.arguments["trackID"] as? String == peer.trackID)
        #expect(seek.arguments["value"] as? Double == 42.5)
        #expect(!WatchRequest(action: .next).valid)
        #expect(!phone.request(.seek, value: -1).valid)
        #expect(!phone.request(.volume, value: 1.2).valid)
        #expect(!phone.request(.volume, value: .nan).valid)
        #expect(!peer.request(.play, value: 5).valid)
        #expect((try? JSONDecoder().decode(WatchRequest.self, from:
            Data(#"{"action":"connect.pull","target":"local","trackID":"one"}"#.utf8))) == nil)
    }

    @Test func libraryRequestsRequireAnExplicitDestinationAndBoundedPage() throws {
        #expect(!WatchRequest(action: .playlists).valid)
        #expect(!WatchRequest(action: .tracks, target: peer.id).valid)
        #expect(!WatchRequest(action: .tracks, target: peer.id, playlistID: "one", offset: -1).valid)
        #expect(!WatchRequest(action: .playPlaylist, target: phone.id, playlistID: "one", offset: 1).valid)
        #expect(WatchRequest(action: .playPlaylist, target: peer.id, playlistID: "one").valid)
        let song = WatchRequest(action: .playPlaylist, target: peer.id, trackID: "two", playlistID: "one")
        #expect(song.valid)
        #expect(song.arguments["playlistID"] as? String == "one")
        let item = WatchLibraryPage.Item(id: "one", title: "Test", subtitle: "", count: 0)
        let oversized = WatchLibraryPage(items: Array(repeating: item, count: 21), more: false)
        let rejected = try JSONDecoder().decode(WatchLibraryPage.self, from: oversized.packet())
        #expect(rejected.error == "invalid" && rejected.items.isEmpty)
    }

    @Test func albumRequestsAreScopedToOnePlayerAndAlbum() throws {
        let token = String(repeating: "a", count: 64)
        #expect(!WatchRequest(action: .albums).valid)
        #expect(WatchRequest(action: .albums, target: phone.id, offset: 20).valid)
        #expect(!WatchRequest(action: .albums, target: phone.id, playlistID: token).valid)
        #expect(!WatchRequest(action: .albums, target: peer.id, offset: 1_000_001).valid)
        #expect(!WatchRequest(action: .albumCover, target: peer.id).valid)
        #expect(!WatchRequest(action: .albumCover, target: peer.id, trackID: "one", playlistID: token).valid)
        #expect(!WatchRequest(action: .albumCover, target: peer.id, playlistID: token, offset: 0).valid)
        let cover = WatchRequest(action: .albumCover, target: peer.id, playlistID: token)
        #expect(cover.valid && cover.action.library)
        #expect(cover.arguments["trackID"] == nil && cover.arguments["offset"] == nil)
        #expect(!WatchRequest(action: .albumTracks, target: peer.id, trackID: "one", playlistID: token).valid)
        #expect(WatchRequest(action: .albumTracks, target: peer.id, playlistID: token, offset: 20).valid)
        #expect(WatchRequest(action: .playAlbum, target: peer.id, playlistID: token).valid)
        #expect(!WatchRequest(action: .playAlbum, target: peer.id, playlistID: token, offset: 1).valid)
        let request = WatchRequest(action: .playAlbum, target: peer.id, trackID: "two", playlistID: token)
        let song = try JSONDecoder().decode(WatchRequest.self, from: JSONEncoder().encode(request))
        #expect(song.valid && song.action.startsPlayback)
        #expect(song.arguments["action"] as? String == "playAlbum")
        #expect(song.arguments["target"] as? String == peer.id)
        #expect(song.arguments["playlistID"] as? String == token)
        #expect(song.arguments["trackID"] as? String == "two")
    }

    @Test func albumBatchesPreserveOrderAndRespectTheTransferBudget() throws {
        typealias Page = WatchLibraryPage
        let items = (0..<200).map { Page.Item(id: String($0), title: "Test", subtitle: "Artist", count: 1) }
        var page = Page(items: [], more: true)
        for offset in stride(from: 0, to: items.count, by: 20) {
            let next = Page(items: Array(items[offset..<(offset + 20)]), more: offset < 180)
            page = try #require(try page.appendingAlbums(next))
        }
        let data = try page.packet(for: .albums)
        let decoded = try JSONDecoder().decode(Page.self, from: data)
        #expect(!decoded.more && decoded.items == items)
        #expect(try page.appendingAlbums(page) == nil)
        let large = Page.Item(id: "a", title: String(repeating: "山", count: 100), subtitle: "", count: 0)
        let nearLimit = Page(items: Array(repeating: large, count: 120), more: true)
        let extra = Page(items: Array(repeating: large, count: 20), more: false)
        #expect(try nearLimit.appendingAlbums(extra) == nil)
    }

    @Test func albumPacketsCarryOnlySmallSeparateJPEGsAndOptionalMetadata() throws {
        let album = WatchLibraryPage.Item(id: "album", title: "Test", subtitle: "Artist", count: 4,
                                          year: 2026, added: 1_750_000_000_000)
        let older = WatchLibraryPage.Item(id: "old", title: "Old", subtitle: "", count: 1)
        let page = WatchLibraryPage(items: [album, older], more: true)
        let list = try JSONDecoder().decode(WatchLibraryPage.self, from: page.packet(for: .albums))
        #expect(list.items == [album, older] && list.more && list.thumbnail == nil)
        let jpeg = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8))
            .jpegData(withCompressionQuality: 0.6) { _ in }
        let cover = WatchLibraryPage(items: [], more: false, thumbnail: jpeg.base64EncodedString())
        let packet = try cover.packet(for: .albumCover)
        let decoded = try JSONDecoder().decode(WatchLibraryPage.self, from: packet)
        #expect(decoded.thumbnailData == jpeg && decoded.items.isEmpty && !decoded.more)
        let wrongPage = try JSONDecoder().decode(WatchLibraryPage.self, from: cover.packet(for: .albums))
        #expect(wrongPage.error == "invalid" && wrongPage.thumbnail == nil)
        let tooLarge = Data(repeating: 0xff, count: 30 * 1024 + 1).base64EncodedString()
        for value in [tooLarge, "/private/album.jpg", "https://example.com/?token=secret",
                      Data("not a JPEG".utf8).base64EncodedString()] {
            let bad = WatchLibraryPage(items: [], more: false, thumbnail: value)
            let result = try JSONDecoder().decode(WatchLibraryPage.self, from: bad.packet(for: .albumCover))
            #expect(result.thumbnail == nil && result.error == "invalid")
        }
    }

    @MainActor @Test func albumArtworkIsCoalescedBoundedAndIsolatedAcrossDevices() async {
        let cache = WatchAlbumCovers<Int>()
        cache.select(phone.id)
        var calls = [[String]]()
        let load: WatchAlbumCovers<Int>.Load = { ids in
            calls.append(ids)
            return Dictionary(uniqueKeysWithValues: ids.map { ($0, Int($0)!) })
        }
        let window = (0..<8).map(String.init)
        for _ in 0..<5 { cache.request(window, target: phone.id, load: load) }
        for _ in 0..<100 where cache.cached("7", target: phone.id) == nil { await Task.yield() }
        #expect(calls == [["0", "1", "2", "3"], ["4", "5", "6", "7"]])
        cache.request(Array(window.reversed()), target: phone.id, load: load)
        #expect(cache.cached("3", target: phone.id) == 3 && calls.count == 2)
        for start in stride(from: 8, to: 56, by: 8) {
            let ids = (start..<(start + 8)).map(String.init)
            cache.request(ids, target: phone.id, load: load)
            for _ in 0..<100 where cache.cached(ids.last!, target: phone.id) == nil { await Task.yield() }
        }
        #expect(cache.cached("0", target: phone.id) == nil)
        #expect(cache.cached("55", target: phone.id) == 55)
        cache.request(["late"], target: phone.id) { _ in
            cache.select(self.peer.id)
            cache.select(self.phone.id)
            return ["late": 1]
        }
        for _ in 0..<100 where cache.cached("55", target: phone.id) != nil { await Task.yield() }
        #expect(cache.cached("55", target: phone.id) == nil && cache.cached("late", target: phone.id) == nil)
        cache.select(peer.id)
        cache.request(["1"], target: phone.id, load: load)
        cache.request(["1"], target: peer.id, load: load)
        for _ in 0..<100 where cache.cached("1", target: peer.id) == nil { await Task.yield() }
        #expect(cache.cached("1", target: phone.id) == nil && cache.cached("1", target: peer.id) == 1)
    }

    @MainActor @Test func fastTurnsDropQueuedWorkAndRetryOverflowWithoutMixingCovers() async {
        let cache = WatchAlbumCovers<String>()
        cache.select(phone.id)
        var batches = [[String]]()
        var finish: CheckedContinuation<[String: String], Never>?
        let load: WatchAlbumCovers<String>.Load = { ids in
            batches.append(ids)
            if ids.first == "a" { return await withCheckedContinuation { finish = $0 } }
            return [ids[0]: ids[0]]
        }
        cache.request(["a","b","c","d","e"], target: phone.id, load: load)
        for _ in 0..<100 where finish == nil { await Task.yield() }
        cache.request(["x","y"], target: phone.id, load: load)
        for _ in 0..<100 where cache.cached("x", target: phone.id) == nil { await Task.yield() }
        #expect(cache.cached("x", target: phone.id) == "x")
        finish?.resume(returning: ["a":"a", "y":"wrong"])
        for _ in 0..<100 where cache.cached("y", target: phone.id) == nil { await Task.yield() }
        #expect(cache.cached("y", target: phone.id) == "y")
        #expect(batches == [["a","b","c","d"], ["x","y"], ["y"]])
    }

    @Test func dropDoesNotRedirectActionsOrAcceptLatePackets() {
        let now = Date()
        var selection = WatchSelection()
        let live = WatchSnapshot(active: peer.id, players: [phone, peer], sampledAt: now)
        let first = selection.update(live)
        #expect(first)
        #expect(selection.player?.id == peer.id)
        let offline = WatchSnapshot(active: phone.id, players: [phone], sampledAt: now.addingTimeInterval(1))
        let disconnected = selection.update(offline)
        #expect(disconnected)
        #expect(selection.player == nil)
        let late = selection.update(live)
        #expect(!late)
        #expect(selection.player == nil)
        selection.target = phone.id
        #expect(selection.player?.id == phone.id)
        #expect(phone.elapsed(since: now, at: now.addingTimeInterval(5)) == 11)
        #expect(peer.elapsed(since: now, at: now.addingTimeInterval(2)) == 97)
        #expect(peer.elapsed(since: now, at: now.addingTimeInterval(8)) == 100)
    }
}

struct WatchCoverBatchTests {
    private let ids = ["focus", "next", "previous", "far"]

    // Pad a real JPEG with a comment segment to exercise exact wire limits.
    private func jpeg(bytes: Int? = nil) -> Data {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4))
            .jpegData(withCompressionQuality: 0.6) { _ in }
        guard let bytes, bytes >= image.count + 4 else { return image }
        let extra = bytes - image.count
        let length = extra - 2
        let header = Data([0xff, 0xfe, UInt8(length >> 8), UInt8(length & 0xff)])
        return image.prefix(2) + header + Data(repeating: 0x20, count: extra - 4) + image.dropFirst(2)
    }

    private func binary(_ images: [String: Data]) throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(images)
    }

    @Test func neighborsStayOnThePhoneAndRequireDistinctBoundedAlbumIDs() throws {
        let request = WatchRequest(action: .albumCover, target: "peer:one", playlistID: ids[0],
                                   neighbors: Array(ids.dropFirst()))
        let wire = try JSONEncoder().encode(request)
        var decoded = try JSONDecoder().decode(WatchRequest.self, from: wire)
        #expect(decoded.valid && decoded.neighbors == request.neighbors)
        #expect(decoded.arguments["playlistID"] as? String == ids[0])
        #expect(decoded.arguments["neighbors"] == nil)
        decoded.neighbors = [String(repeating: "é", count: 64)]
        #expect(decoded.valid)
        for invalid in [[], [""], [ids[0]], ["a", "a"], ["a", "b", "c", "d"], [String(repeating: "é", count: 65)]] {
            decoded.neighbors = invalid
            #expect(!decoded.valid)
        }
        #expect(!WatchRequest(action: .state, neighbors: ["x"]).valid)
        #expect(!WatchRequest(action: .play, target: "local", trackID: "one", neighbors: ["x"]).valid)
        #expect(!WatchRequest(action: .albumTracks, target: "local", playlistID: "one", neighbors: ["x"]).valid)
    }

    @Test func legacySingleCoverUsesTheOriginalJSON() throws {
        let old = Data(#"{"action":"albumCover","target":"local","trackID":"","playlistID":"focus"}"#.utf8)
        let request = try JSONDecoder().decode(WatchRequest.self, from: old)
        #expect(request.valid && request.neighbors == nil)
        let message = try JSONEncoder().encode(request)
        #expect(!String(decoding: message, as: UTF8.self).contains("neighbors"))
        let image = jpeg()
        let page = WatchLibraryPage(items: [], more: false, thumbnail: image.base64EncodedString())
        let packet = try page.packet(for: .albumCover)
        #expect(WatchCoverBatch.decode(packet, requested: ids) == nil)
        let decoded = try JSONDecoder().decode(WatchLibraryPage.self, from: packet)
        #expect(decoded.thumbnailData == image)
    }

    @Test func binaryCoversAreAssociatedByIDRegardlessOfOrderOrMissingImages() throws {
        let first = jpeg()
        let second = jpeg(bytes: 12 * 1024)
        let packet = try WatchCoverBatch.encode(ids, images: ["previous": second, "focus": first, "extra": first])
        #expect(packet.starts(with: "bplist00".utf8))
        let result = WatchCoverBatch.decode(packet, requested: Array(ids.reversed()))
        #expect(result == ["focus": first, "previous": second])
        let empty = try WatchCoverBatch.encode(ids, images: [:])
        #expect(WatchCoverBatch.decode(empty, requested: ids)?.isEmpty == true)
    }

    @Test func prioritySkipsOversizeImagesAndNeverReaches48KiB() throws {
        let limit = 48 * 1024
        let first = jpeg(bytes: 30 * 1024)
        let overhead = try binary(["focus": first, "next": jpeg(bytes: 18 * 1024)]).count - limit
        let second = jpeg(bytes: 18 * 1024 - overhead)
        let atLimit = try binary(["focus": first, "next": second])
        #expect(atLimit.count == limit)
        #expect(WatchCoverBatch.decode(atLimit, requested: ids) == nil)
        let small = jpeg()
        let images = ["focus": first, "next": second, "previous": small, "far": jpeg(bytes: 30 * 1024 + 1)]
        let packet = try WatchCoverBatch.encode(ids, images: images)
        #expect(packet.count < limit)
        #expect(WatchCoverBatch.decode(packet, requested: ids) == ["focus": first, "previous": small])
        let reordered = try WatchCoverBatch.encode(["next", "focus"], images: images)
        #expect(WatchCoverBatch.decode(reordered, requested: ids) == ["next": second])
    }

    @Test func invalidMixedOrUnsolicitedBatchesAreRejected() throws {
        let image = jpeg()
        let packet = try binary(["focus": image])
        for bad in [[], ["focus", "focus"], ["focus", ""], ids + ["fifth"], [String(repeating: "x", count: 129)]] {
            #expect(WatchCoverBatch.decode(packet, requested: bad) == nil)
            #expect(throws: EncodingError.self) { try WatchCoverBatch.encode(bad, images: [:]) }
        }
        for bad in [["focus": image, "unrequested": image],
                    ["focus": image, "next": jpeg(bytes: 30 * 1024 + 1)],
                    ["focus": image, "next": Data([0xff, 0xd8, 0xff, 0xd9])],
                    ["focus": image, "next": Data("file:///private/cover.jpg".utf8)]] {
            let mixed = try binary(bad)
            #expect(WatchCoverBatch.decode(mixed, requested: ids) == nil)
        }
        let xml = PropertyListEncoder()
        xml.outputFormat = .xml
        let wrongFormat = try xml.encode(["focus": image])
        #expect(WatchCoverBatch.decode(wrongFormat, requested: ids) == nil)
        #expect(WatchCoverBatch.decode(Data(packet.dropLast()), requested: ids) == nil)
    }
}

struct WatchAlbumPacketTests {
    private typealias Page = WatchLibraryPage

    // Real album IDs are 64 hexadecimal characters. Vary all their digits
    // so the size test cannot pass just by compressing long runs of zeros.
    private func identifier(_ index: Int) -> String {
        var seed = UInt64(index + 1) &* 0x9e3779b97f4a7c15
        let digits = Array("0123456789abcdef".utf8)
        return String(decoding: (0..<64).map { _ in
            seed = seed &* 6_364_136_223_846_793_005 &+ 1
            return digits[Int(seed >> 60)]
        }, as: UTF8.self)
    }

    private func sample(_ count: Int) -> Page {
        let titles = ["夏日的夜空", "Paper Satellites", "ガラスの海", "Northern Lights", "吉他与钢琴"]
        let items = (0..<count).map { i in
            Page.Item(id: identifier(i), title: titles[i % titles.count] + " \(i)",
                      subtitle: "Artist \(i % 71)", count: 1 + i % 23, year: 1978 + i % 48,
                      added: 1_726_000_000_000 + Int64(i) * 51_380_103)
        }
        return Page(items: items, more: false)
    }

    @Test func aWholeShelfFitsAndPreservesOrder() throws {
        let page = sample(405)
        let raw = try JSONEncoder().encode(page)
        let packet = try #require(try WatchAlbumPacket.encode(page))
        #expect(raw.count > 45 * 1024)
        #expect(packet.count < 45 * 1024)
        let decoded = try #require(WatchAlbumPacket.decode(packet))
        #expect(decoded.items == page.items)
        #expect(!decoded.more && decoded.thumbnail == nil && decoded.error == nil)
    }

    @Test func longTitlesAndMoreSurviveCompression() throws {
        let items = (0..<200).map {
            Page.Item(id: identifier($0), title: String(repeating: "夜", count: 100), subtitle: "Artist", count: 9)
        }
        let page = Page(items: items, more: true)
        let data = try #require(try WatchAlbumPacket.encode(page))
        #expect(data.count < 45 * 1024)
        let result = try #require(WatchAlbumPacket.decode(data))
        #expect(result.items == items && result.more)
    }

    @Test func oldPagesAndSmallResponsesUsePlainJSON() throws {
        let old = Page(items: [.init(id: "old-1", title: "Test", subtitle: "", count: 0)], more: true)
        let bytes = try old.packet(for: .albums)
        #expect(WatchAlbumPacket.decode(bytes)?.items == old.items)
        for page in [old, Page(items: [], more: false), .failure("unavailable")] {
            let packet = try #require(try WatchAlbumPacket.encode(page))
            let json = try JSONDecoder().decode(Page.self, from: packet)
            #expect(json.items == page.items && json.more == page.more && json.error == page.error)
            #expect(WatchAlbumPacket.decode(packet)?.error == page.error)
        }
    }

    @Test func oversizedInputDoesNotSilentlyDropRows() throws {
        let rows = (0...600).map { Page.Item(id: String($0), title: "A", subtitle: "", count: 0) }
        #expect(try WatchAlbumPacket.encode(Page(items: Array(rows.prefix(600)), more: true)) != nil)
        #expect(try WatchAlbumPacket.encode(Page(items: rows, more: false)) == nil)
        let tooLong = (0..<450).map {
            Page.Item(id: identifier($0), title: String(repeating: "山", count: 100), subtitle: "", count: 0)
        }
        #expect(try WatchAlbumPacket.encode(Page(items: tooLong, more: false)) == nil)
        let noisy = (0..<430).map { i in
            Page.Item(id: identifier(i), title: identifier(i + 500) + String(identifier(i + 1000).prefix(36)),
                      subtitle: identifier(i + 1500) + String(identifier(i + 2000).prefix(36)), count: 1)
        }
        let full = Page(items: noisy, more: true)
        #expect(try JSONEncoder().encode(full).count < 160 * 1024)
        #expect(try WatchAlbumPacket.encode(full) == nil)
    }

    @Test func malformedAndNonMetadataPacketsAreRejected() throws {
        let packet = try #require(try WatchAlbumPacket.encode(sample(405)))
        #expect(WatchAlbumPacket.decode(Data()) == nil)
        #expect(WatchAlbumPacket.decode(Data(packet.prefix(4))) == nil)
        #expect(WatchAlbumPacket.decode(Data(packet.prefix(packet.count / 2))) == nil)
        #expect(WatchAlbumPacket.decode(Data(repeating: 0xff, count: 48 * 1024)) == nil)
        let bad = Page.Item(id: "/private/cover.jpg", title: "A", subtitle: "", count: 0)
        let url = Page.Item(id: "valid", title: "https://example.com/art", subtitle: "", count: 1)
        let row = Page.Item(id: "same", title: "A", subtitle: "", count: 0)
        for page in [Page(items: [bad], more: false), Page(items: [url], more: false),
                     Page(items: [row, row], more: false), Page(items: [], more: false, thumbnail: "abc")] {
            #expect(try WatchAlbumPacket.encode(page) == nil)
            #expect(WatchAlbumPacket.decode(try JSONEncoder().encode(page)) == nil)
        }
        let extra = Data(#"{"items":[{"id":"one","title":"A","subtitle":"","count":1,"cover":"x"}],"more":false}"#.utf8)
        #expect(WatchAlbumPacket.decode(extra) == nil)
    }
}

struct WatchCoverStoreTests {
    private let files = FileManager.default
    private var scratch: URL { files.temporaryDirectory.appendingPathComponent(UUID().uuidString) }

    private func jpeg(width: Int = 8) throws -> Data {
        let context = try #require(CGContext(data: nil, width: width, height: 8, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try #require(context.makeImage())
        let buffer = NSMutableData()
        let sink = try #require(CGImageDestinationCreateWithData(buffer, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(sink, image, nil)
        try #require(CGImageDestinationFinalize(sink))
        return buffer as Data
    }

    private func singleFile(in root: URL) throws -> URL {
        let list = try #require(files.enumerator(at: root, includingPropertiesForKeys: nil))
        let images = list.compactMap { $0 as? URL }.filter { $0.pathExtension == "jpg" }
        try #require(images.count == 1)
        return try #require(images.first)
    }

    @Test func persistsAndFillsAnEntireShelfWithoutEvictingAnotherDevice() async throws {
        let root = scratch
        defer { try? files.removeItem(at: root) }
        let store = WatchCoverStore(root: root)
        let image = try jpeg()
        let ids = (0..<405).map { "album-\($0)" }
        let first = Dictionary(uniqueKeysWithValues: ids.prefix(400).map { ($0, image) })
        try #require(await store.save(target: "peer:one", images: first) == Set(first.keys))
        let reopened = WatchCoverStore(root: root)
        let missing = Set(ids).subtracting(await reopened.index(target: "peer:one", ids: ids))
        try #require(missing == Set(ids.suffix(5)))
        let fill = Dictionary(uniqueKeysWithValues: missing.map { ($0, image) })
        try #require(await reopened.save(target: "peer:one", images: fill) == missing)
        try #require(await reopened.index(target: "peer:one", ids: ids) == Set(ids))
        try #require(await reopened.read(target: "local", ids: ids).isEmpty)
        let phone = try jpeg(width: 12)
        try #require(await reopened.save(target: "local", images: [ids[0]: phone]) == [ids[0]])
        try #require(await reopened.index(target: "peer:one", ids: [ids[1]]) == [ids[1]])
        try #require(await reopened.read(target: "peer:one", ids: ids) == [ids[1]: image])
        try #require(await reopened.read(target: "local", ids: ids) == [ids[0]: phone])
    }

    @Test func invalidImagesAndStaleRefreshNeverReplaceGoodData() async throws {
        let root = scratch
        defer { try? files.removeItem(at: root) }
        let store = WatchCoverStore(root: root)
        let image = try jpeg()
        let bad = ["large": Data(repeating: 0, count: 30 * 1024 + 1), "tall": try jpeg(width: 8192),
                   "fake": Data([0xff, 0xd8, 0xff, 0xd9]), "": image, String(repeating: "é", count: 65): image]
        try #require(await store.save(target: "local", images: bad).isEmpty)
        try #require(await store.save(target: "local", images: ["ok": image]) == ["ok"])
        let file = try singleFile(in: root)
        let old = Date().addingTimeInterval(-8 * 86_400)
        try files.setAttributes([.modificationDate: old], ofItemAtPath: file.path)
        try #require(await store.stale(target: "local", ids: ["ok", "missing"]) == ["ok"])
        try #require(await store.save(target: "local", images: ["ok": Data()]).isEmpty)
        try #require(await store.read(target: "local", ids: ["ok"]) == ["ok": image])
        try #require(await store.save(target: "local", images: ["ok": image]) == ["ok"])
        try #require(await store.stale(target: "local", ids: ["ok"]).isEmpty)
        try Data("damaged".utf8).write(to: file)
        try #require(await store.read(target: "local", ids: ["ok"]).isEmpty)
        try #require(await store.index(target: "local", ids: ["ok"]).isEmpty)
        try #require(await store.save(target: "local", images: ["ok": image]) == ["ok"])
    }

    @Test func opaqueNamesAndPruningStayInsideAnOwnedDirectory() async throws {
        let root = scratch
        defer { try? files.removeItem(at: root) }
        let store = WatchCoverStore(root: root)
        let image = try jpeg()
        let target = "../../device-name"
        let id = "../../album-name.jpg"
        try #require(await store.save(target: target, images: [id: image]) == [id])
        let file = try singleFile(in: root)
        let dir = file.deletingLastPathComponent()
        try #require(!file.path.contains("album-name") && !file.path.contains("device-name"))
        try #require(dir.lastPathComponent.count == 64 && file.lastPathComponent.count == 68)
        let other = dir.appendingPathComponent("unrelated.jpg")
        try image.write(to: other)
        try #require(await store.index(target: target, ids: []).isEmpty)
        try #require(!files.fileExists(atPath: file.path))
        try #require(files.fileExists(atPath: other.path))
        try files.createSymbolicLink(at: file, withDestinationURL: other)
        try #require(await store.read(target: target, ids: [id]).isEmpty)
        try #require(await store.save(target: target, images: [id: image]).isEmpty)
        let moved = root.appendingPathComponent("separate")
        try files.moveItem(at: dir, to: moved)
        try files.createSymbolicLink(at: dir, withDestinationURL: moved)
        try #require(await store.save(target: target, images: ["new": image]).isEmpty)
        try #require(await store.index(target: target, ids: []).isEmpty)
        try #require(try files.contentsOfDirectory(atPath: moved.path).count == 2)
    }

    @MainActor private func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(condition())
    }

    @MainActor @Test func missingNeighborsGetTheirTurnAndReopeningUsesOnlyDisk() async throws {
        let root = scratch
        defer { try? files.removeItem(at: root) }
        let image = try jpeg()
        let ids = ["a", "b", "c", "d", "e", "f", "g"]
        let library = WatchCoverLibrary(store: WatchCoverStore(root: root))
        library.select("peer:one")
        library.setActive(true)
        var requests: [[String]] = []
        library.sync(ids, target: "peer:one") { batch in
            requests.append(batch)
            guard let first = batch.first else { return [:] }
            return [first: image] // Simulate a reply that could fit only the primary cover.
        }
        try await waitFor { !library.syncing }
        try #require(requests.first?.count == 4)
        try #require(requests.compactMap(\.first) == ids)
        try #require(library.saved == ids.count && library.total == ids.count)

        let reopened = WatchCoverLibrary(store: WatchCoverStore(root: root))
        reopened.select("peer:one")
        reopened.setActive(true)
        var calls = 0
        reopened.sync(Array(ids.reversed()), target: "peer:one") { _ in calls += 1; return [:] }
        try await waitFor { !reopened.syncing }
        let window = await reopened.window(["a", "g"], target: "peer:one") { _ in calls += 1; return [:] }
        try #require(reopened.saved == ids.count && calls == 0)
        try #require(window == ["a": image, "g": image])
    }

    @MainActor @Test func lateReplyAfterDisconnectCannotPopulateAReconnectedDevice() async throws {
        let root = scratch
        defer { try? files.removeItem(at: root) }
        let store = WatchCoverStore(root: root)
        let library = WatchCoverLibrary(store: store)
        library.select("peer:one")
        library.setActive(true)
        var reply: CheckedContinuation<[String: Data], Never>?
        defer { reply?.resume(returning: [:]) }
        let transfer = Task { @MainActor in
            await library.window(["a"], target: "peer:one") { _ in
                await withCheckedContinuation { reply = $0 }
            }
        }
        try await waitFor { reply != nil }
        library.select(nil)
        library.select("peer:one")
        reply?.resume(returning: ["a": try jpeg()])
        reply = nil
        let result = await transfer.value
        try #require(result.isEmpty)
        try #require(library.cached("a", target: "peer:one") == nil)
        try #require(await store.read(target: "peer:one", ids: ["a"]).isEmpty)
    }

    @MainActor @Test func reactivationResumesAnInterruptedPassWithoutAnotherScan() async throws {
        let root = scratch
        defer { try? files.removeItem(at: root) }
        let library = WatchCoverLibrary(store: WatchCoverStore(root: root))
        let image = try jpeg()
        let ids = ["a", "b", "c", "d", "e"]
        library.select("local")
        var requests = 0
        library.sync(ids, target: "local") { [weak library] batch in
            requests += 1
            if requests == 1 {
                library?.setActive(false)
                return [:]
            }
            return Dictionary(uniqueKeysWithValues: batch.map { ($0, image) })
        }
        try #require(!library.syncing && requests == 0)
        library.setActive(true)
        try await waitFor { requests == 1 && !library.syncing }
        let asleep = await library.window(["a"], target: "local") { _ in requests += 1; return [:] }
        try #require(asleep.isEmpty && requests == 1)
        library.setActive(true)
        try await waitFor { !library.syncing }
        try #require(library.saved == ids.count && requests > 1)
        try #require(library.cached("e", target: "local") == image)
    }

    @Test func manifestBoundsEachTargetAlbumAndRevision() throws {
        let revision = "01ab23cd45ef"
        let target = "peer:" + String(repeating: "a", count: 251)
        var entries = Dictionary(uniqueKeysWithValues: (1...199).map { ("album-\($0)", revision) })
        entries[String(repeating: "z", count: 128)] = ""
        let packet = try WatchCoverManifest(target: target, entries: entries).encode()
        try #require(WatchCoverManifest.decode(packet)?.entries == entries)
        entries["extra"] = revision
        let invalid = [entries, [:], ["../a": ""], [String(repeating: "x", count: 129): ""],
                       ["a": "123"], ["a": "ABCDEF123456"], ["a": "zzzzzzzzzzzz"]]
        for bad in invalid {
            let request = WatchCoverManifest(target: target, entries: bad)
            let raw = try PropertyListEncoder().encode(request)
            #expect(WatchCoverManifest.decode(raw) == nil)
            #expect(throws: CocoaError.self) { try request.encode() }
        }
        #expect(throws: CocoaError.self) { try WatchCoverManifest(target: target + "a", entries: ["a": ""]).encode() }
    }

    @Test func parcelsRejectMissingExtraAndOversizedImages() throws {
        let image = try jpeg()
        let images = Dictionary(uniqueKeysWithValues: (1...32).map { ("a\($0)", image) })
        let entries = images.mapValues { _ in "" }
        let valid = try WatchCoverParcel(target: "local", entries: entries, images: images).encode()
        try #require(WatchCoverParcel.decode(valid)?.images == images)
        let extra = images.merging(["extra": image]) { old, _ in old }
        for (fields, payload) in [(entries, extra), (extra.mapValues { _ in "" }, extra),
                                  (["a": ""], [:]), (["a": "invalid"], ["a": image]),
                                  (["a": ""], ["a": Data(repeating: 1, count: 30 * 1024 + 1)])] {
            let parcel = WatchCoverParcel(target: "local", entries: fields, images: payload)
            let raw = try PropertyListEncoder().encode(parcel)
            #expect(WatchCoverParcel.decode(raw) == nil)
            #expect(throws: CocoaError.self) { try parcel.encode() }
        }
    }

    @MainActor @Test func backgroundParcelSurvivesAColdStartWithoutFetching() async throws {
        let root = scratch
        defer { try? files.removeItem(at: root) }
        let image = try jpeg()
        let entries = ["a": "123456abcdef", "b": ""]
        let packet = try WatchCoverParcel(target: "peer:one", entries: entries, images: ["a": image, "b": image]).encode()
        let receipt = await WatchCoverStore(root: root).receive(packet)
        try #require(receipt?.1.count == 2)
        let library = WatchCoverLibrary(store: WatchCoverStore(root: root))
        library.select("peer:one")
        library.setActive(true)
        var calls = 0
        library.sync(["a", "b"], target: "peer:one", revisions: entries, enqueue: { _ in
            calls += 1
            return false
        }) { _ in calls += 1; return [:] }
        try await waitFor { !library.syncing }
        try #require(library.saved == 2 && calls == 0)
        try #require(library.cached("a", target: "peer:one") == image)
        try #require(library.cached("b", target: "peer:one") == image)
    }

    @MainActor @Test func revisedAlbumIgnoresDelayedBackgroundFile() async throws {
        let root = scratch
        defer { try? files.removeItem(at: root) }
        let store = WatchCoverStore(root: root)
        let library = WatchCoverLibrary(store: store)
        let old = ["a": "111111111111"]
        let next = ["a": "222222222222"]
        let image = try jpeg()
        let fresh = try jpeg(width: 19)
        let packet = try WatchCoverParcel(target: "local", entries: old, images: ["a": image]).encode()
        library.select("local")
        library.sync(["a"], target: "local", revisions: old) { _ in [:] }
        let first = try #require(await store.receive(packet))
        library.received(first.0, written: first.1)
        try #require(library.cached("a", target: "local") == image)
        library.sync(["a"], target: "local", revisions: next) { _ in ["a": fresh] }
        let delayed = try #require(await store.receive(packet))
        library.received(delayed.0, written: delayed.1)
        try #require(library.saved == 0 && library.cached("a", target: "local") == nil)
        library.setActive(true)
        try await waitFor { !library.syncing }
        try #require(library.cached("a", target: "local") == fresh)
    }

    @MainActor @Test func unselectedDevicesKeepSeparateLocalCoversForTheSameAlbumID() async throws {
        let root = scratch
        defer { try? files.removeItem(at: root) }
        let store = WatchCoverStore(root: root)
        let library = WatchCoverLibrary(store: store)
        let entries = ["a": "abc123abc123"]
        let devices = ["local": try jpeg(), "peer:one": try jpeg(width: 17)]
        library.select("peer:other")
        for (device, image) in devices {
            let packet = try WatchCoverParcel(target: device, entries: entries, images: ["a": image]).encode()
            let receipt = try #require(await store.receive(packet))
            library.received(receipt.0, written: receipt.1)
        }
        try #require(library.cached("a", target: "peer:other") == nil)
        library.setActive(true)
        var calls = 0
        for device in ["local", "peer:one", "local"] {
            library.select(device)
            library.sync(["a"], target: device, revisions: entries) { _ in calls += 1; return [:] }
            try await waitFor { !library.syncing }
            try #require(library.cached("a", target: device) == devices[device])
        }
        try #require(calls == 0)
    }
}

struct RoomSamplesTests {
    @Test(arguments: [44100.0, 48000.0])
    func convertsToBoundedMonoAndRejectsShortReads(_ rate: Double) throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2))
        let input = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate)))
        input.frameLength = input.frameCapacity
        input.floatChannelData?[0].update(repeating: 0.25, count: Int(input.frameLength))
        input.floatChannelData?[1].update(repeating: 0.5, count: Int(input.frameLength))
        let samples = try #require(RoomSamples(rate: rate, milliseconds: 1000))
        samples.append(input)
        samples.append(input)
        let pcm = try #require(samples.finish())
        #expect(abs(pcm.count / MemoryLayout<Float>.size - 48000) < 128)
        let value = pcm.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 12000, as: Float.self) }
        #expect(abs(value - 0.25) < 0.005)
        #expect(RoomSamples(rate: rate, milliseconds: 1000)?.finish() == nil)
        #expect(RoomSamples(rate: rate, milliseconds: 10000) == nil)
    }
}
