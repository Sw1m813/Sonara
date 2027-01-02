import Foundation

struct Song: Decodable, Hashable, Identifiable {
    let id, title, artist, album, cover, source, albumId, artistId: String
    let duration: Double
    let explicit, unavailable: Bool
    let added: Int64
    let file, url: String
    var webPlayback: Bool { source == AppleMusicLink.portableID && !url.isEmpty }

    var subtitle: String {
        if !artist.isEmpty { return artist }
        if !album.isEmpty { return album }
        return file.isEmpty ? source : (file as NSString).pathExtension.uppercased()
    }

    var folder: String {
        guard !file.isEmpty else { return "" }
        return (file as NSString).deletingLastPathComponent
    }
}

struct MusicItem: Decodable, Hashable, Identifiable {
    let kind, id, title, subtitle, cover: String
    var count = 0
    var year = 0
    var editable = false
    var detail = ""
    var identity: String { kind + "/" + id }
    var symbol: String {
        switch kind {
        case "artist": "music.microphone"
        case "album": "opticaldisc"
        case "station": "dot.radiowaves.left.and.right"
        case "folder": "folder.fill"
        case "liked": "heart.fill"
        case "recents": "clock.fill"
        default: "music.note.list"
        }
    }
}

struct CatalogPage: Decodable, Equatable {
    var title = ""
    var subtitle = ""
    var entity: MusicItem?
    var saved: Bool?
    var songs: [Song] = []
    var cards: [MusicItem] = []
    var more = false
    var isEmpty: Bool { songs.isEmpty && cards.isEmpty }
}

struct BrowsePage: Decodable {
    struct Choice: Decodable, Hashable {
        let title, page: String
        let selected: Bool
    }
    var tabs: [Choice] = []
    var filters: [[Choice]] = []
    var sections: [CatalogPage] = []
}

struct CommentsPage: Decodable {
    struct Comment: Decodable, Identifiable {
        let id, author, text, avatar, reply: String
        let time: Int64
        var likes: Int
        var liked: Bool
    }
    var total = 0
    var more = false
    var comments: [Comment] = []
}

struct Library: Decodable {
    var source = "local"
    var loading = true
    var error = ""
    var songs: [Song] = []
    var cards: [MusicItem] = []
}

struct SearchHit: Decodable, Identifiable {
    let id: String
    let item: MusicItem
    let song: Song?
}

struct CollectionState: Decodable {
    var source = "local"
    var sourceName = ""
    var ops: Set<String> = []
    var searchKinds: [String] = ["tracks"]
    var recent: [String] = []
    var queries: [String] = []
    var hits: [SearchHit] = []
    var liked: Set<String> = []
    var scanning = false
    var scanCount = 0
    var loaded = false
    var lyricsSource = ""
    var defaultTab = "albums"
    var account = ""
    var greeting = ""
    var date = ""
    var local: Bool { source == "local" }
}

struct CoverTone: Decodable {
    let deep, card, ink: UInt32
}

struct PlayerState: Decodable {
    var track: Song?
    var playing = false
    var index = 0
    var shuffle = false
    var loop = "off"
    var volume = 0.72
    var muted = false
    var remote = ""
    var peer: String?
    var offset = 0
    var loadingLyrics = false
    var lyricImportKey: String?
    var hasImportedLyrics = false
    var lyricMode = "both"
    var karaoke = true
    var sleepAt: Int64?
    var sleepAfterTrack = false
    var comments = false
    var similar = false
    var type = ""
    var sleepEnabled: Bool { sleepAt != nil || sleepAfterTrack }
}

struct Lyric: Decodable, Equatable {
    let text, translation: String
    let start, end: Int
    let timed: Bool
    let cues: [[Int]]

    var hasTranslation: Bool { !translation.trimmed.isEmpty }
    func displayedText(_ mode: String) -> String {
        mode == "trans" && hasTranslation ? translation : text
    }
}

struct AudioState: Decodable {
    struct Preset: Decodable, Identifiable {
        let id, name: String
        let gains: [Double]
        let preampDb: Double
    }
    var eq = false
    var preset = "flat"
    var bands = Array(repeating: 0.0, count: 10)
    var preamp = 0.0
    var gain = "off"
    var ceiling = 1.0
    var bypass = false
    var cacheLimit = 0
    var presets: [Preset] = []
}

struct SignalPath: Decodable {
    let source, codec, format, driver: String
    let sampleRate, depth, channels, bitrate, outputRate, volume: Int
    let gain, eq: Bool
}

struct Appearance: Decodable {
    var darkAccent, lightAccent, darkBackground, lightBackground, accent: UInt32?
    var alignment, layout: String?
    var size, spacing, blur, corner: Double?
    var gradient: [UInt32]?
    var background, text, secondary, highlight: UInt32?
    var wallpaper, lyricWallpaper: String?
    var blurRadius = 0.0, shade = 0.55, glassOpacity = 1.0
    var lyricBlurRadius = 0.0, lyricShade = 0.45
    var reducedBlur = false
}

struct Plugins: Decodable {
    struct Prompt: Decodable, Identifiable {
        let name, qr, text, source: String
        var id: String { source + qr }
    }

    struct Dialog: Decodable, Identifiable {
        let id: Int
        let plugin, title, message, confirm, cancel: String
        let danger: Bool
    }

    struct Action: Decodable, Identifiable {
        let plugin, title, subtitle, action: String
        var id: String { plugin + "/" + action }
    }

    var items: [SourcePlugin] = []
    var safe = false
    var errors: [String: String] = [:]
    var prompt: Prompt?
    var dialog: Dialog?
    var cards: [Action] = []
    var menu: [Action] = []
    var banner: Action?
    var sources: [SourcePlugin] {
        items.filter { $0.enabled && !$0.ops.isDisjoint(with: ["stream", "library", "search", "browse", "home"]) }
    }
}

struct SourcePlugin: Decodable, Identifiable {
    let id, name, version, author, detail: String
    let network, programs, ipc, player, ui, theme: [String]
    let risk, account, update: String
    let enabled, settings, signingIn, canUpdate: Bool
    let ops: Set<String>
    let policy: [String: Bool]
}

struct PluginPackage: Decodable, Identifiable {
    let token: Int
    let item: SourcePlugin
    let origin: String
    let blocked, conflict: String?
    let ops: [String]
    var id: Int { token }
}

struct PluginField: Decodable, Identifiable {
    struct Option: Decodable, Hashable { let value, label: String }
    let key, type, title, help, link: String
    var value: String
    let options: [Option]
    var id: String { key }
}

struct ConnectState: Decodable {
    struct Peer: Decodable, Identifiable {
        let id, name: String
        let online, paired: Bool
        struct TVSource: Decodable, Identifiable {
            let id, name: String
            let relay: Bool
        }
        var tvSources: [TVSource]?
        var tvPlugin, tvInstalled: Bool?
    }
    var ready = false
    var enabled = false
    var running = false
    var name = ""
    var port = 0
    var uri: String?
    var pin = ""
    var hosts: [String] = []
    var fingerprint = ""
    var device = ""
    var active = ""
    var controlling = false
    var rtt = 0
    var tier = ""
    var status = ""
    var prompt: String?
    var peers: [Peer] = []
}

extension Double {
    var clockText: String {
        let s = isFinite ? Int(max(0, min(self, 31_536_000))) : 0
        return s >= 3600
            ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
            : String(format: "%d:%02d", s / 60, s % 60)
    }
}

extension String {
    var localized: String {
        if let language = UserDefaults.standard.string(forKey: "language"), language != "system",
           let path = Bundle.main.path(forResource: language, ofType: "lproj"), let bundle = Bundle(path: path) {
            return bundle.localizedString(forKey: self, value: nil, table: nil)
        }
        return NSLocalizedString(self, comment: "")
    }
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
