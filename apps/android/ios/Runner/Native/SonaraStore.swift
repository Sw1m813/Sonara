import Flutter
import Observation
import UIKit

struct SonaraError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

@Observable @MainActor
final class Playhead {
    var position = 0.0
    var duration = 0.0
    var line = -1
    private(set) var lyricAnchor = -1
    private(set) var lyricClock = LyricClock.stopped

    func reset() {
        position = 0
        duration = 0
        line = -1
        lyricAnchor = -1
        lyricClock = .stopped
    }

    func update(_ values: [NSNumber]) {
        guard values.count == 6, values.allSatisfy({ $0.doubleValue.isFinite }) else { return }
        position = values[0].doubleValue
        duration = values[1].doubleValue
        let next = values[2].intValue
        let milliseconds = values[3].doubleValue
        let running = values[4].boolValue && next >= 0
        let anchor = values[5].intValue
        if lyricAnchor != anchor { lyricAnchor = anchor }
        // Catalog or settings changes can repeat the last audio sample.
        // Reanchoring on duplicate values would make a held word jump back.
        if next != line || milliseconds != lyricClock.milliseconds || running != lyricClock.running {
            let continuing = line == next ? lyricClock : nil
            if line != next { line = next }
            lyricClock = LyricClock(milliseconds: milliseconds, running: running,
                                    sampledAt: CACurrentMediaTime(), continuing: continuing)
        }
    }
}

enum SonaraTab: Hashable { case home, library, settings, search }
enum Modal: String, Identifiable {
    case connect, plugins, appearance, audio, chooseSource, queue
    var id: String { rawValue }
}

@MainActor @Observable
final class SonaraStore {
    @ObservationIgnored private let engine = FlutterEngine(name: "sonara.audio", project: nil, allowHeadlessExecution: true)
    @ObservationIgnored private var channel: FlutterMethodChannel?
    @ObservationIgnored private var lyricFiles: LyricFileObserver?
    @ObservationIgnored private var microphone: RoomMicrophone?
    @ObservationIgnored private var links: FlutterMethodChannel?
    @ObservationIgnored lazy var watch = WatchBridge(store: self)
    @ObservationIgnored private lazy var media = PlaybackSession(store: self)
    @ObservationIgnored private var deferredFiles: [URL] = []
    @ObservationIgnored private var dialogID: Int?
    @ObservationIgnored private weak var pluginAlert: UIAlertController?
    @ObservationIgnored private var libraryRevision = 0
    @ObservationIgnored private var lastResume: Date?
    @ObservationIgnored weak var window: UIWindow?
    @ObservationIgnored private var bannerTask: Task<Void, Never>?
    @ObservationIgnored private var wasBackgrounded = false

    // UIKit owns the scene. The SwiftUI environment of a presented hosting
    // controller can report an inactive phase while the window is interactive.
    var sceneActive = false
    var player = PlayerState()
    let playhead = Playhead()
    var library = Library()
    var byID: [String: Song] = [:]
    var collection = CollectionState()
    var audio = AudioState()
    var room = RoomState()
    var appearance = Appearance()
    var queue: [Song] = []
    var lyrics: [Lyric] = []
    var plugins = Plugins()
    var connect = ConnectState()
    var tab = SonaraTab.library
    var modal: Modal?
    var showingPlayer = false
    var startWithLyrics = false
    var ready = false
    var failure: String?
    var notice: String?
    var importProgress: String?
    var pendingPackage: PluginPackage?
    var checkingPackage = false
    var libraryGeneration = 0

    var recents: [Song] { collection.recent.compactMap { byID[$0] } }
    var favorites: [Song] { library.songs.filter { collection.liked.contains($0.id) } }
    var hasPlayer: Bool { player.track != nil }

    func start() {
        guard channel == nil else { return }
        guard engine.run() else {
            #if DEBUG && !targetEnvironment(simulator)
            failure = "Run Debug from Xcode, or install Sonara-Device to open from the Home Screen.".localized
            #else
            failure = "The audio engine could not start.".localized
            #endif
            return
        }
        let bridge = FlutterMethodChannel(name: "com.Fclosesource.sonara/ios", binaryMessenger: engine.binaryMessenger)
        channel = bridge
        bridge.setMethodCallHandler { [weak self] call, reply in
            guard let self else { reply(FlutterMethodNotImplemented); return }
            self.handle(call, reply)
        }
        links = FlutterMethodChannel(name: "yesplaymusic/window", binaryMessenger: engine.binaryMessenger)
        links?.setMethodCallHandler { [weak self] call, reply in
            guard call.method == "openUrl", let raw = call.arguments as? String,
                  let url = URL(string: raw), let host = url.host,
                  ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
                reply(FlutterMethodNotImplemented)
                return
            }
            self?.confirmLink(url, host: host)
            reply(nil)
        }
        GeneratedPluginRegistrant.register(with: engine)
        media.prepare()
        microphone = RoomMicrophone(messenger: engine.binaryMessenger, playback: media) { [weak self] in
            self?.command("room.route")
        }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(25))
            guard let self, !self.ready, self.failure == nil else { return }
            self.failure = "The audio engine did not respond.".localized
        }
    }

    private func handle(_ call: FlutterMethodCall, _ reply: @escaping FlutterResult) {
        if call.method == "configure" {
            var config = ["documents": URL.documentsDirectory.path(percentEncoded: false),
                          "language": UserDefaults.standard.string(forKey: "language") ?? "system"]
            #if DEBUG && targetEnvironment(simulator)
            let process = ProcessInfo.processInfo
            if process.arguments.contains("--sonara-silent-clock") || process.environment["SONARA_SIMULATOR_SILENT"] == "1" {
                config["silentClock"] = "1"
            }
            #endif
            reply(config)
            return
        }
        if call.method == "activateAudio" {
            Task {
                do {
                    try await media.activateIfNeeded()
                    reply(nil)
                } catch {
                    reply(FlutterError(code: "audioSession", message: error.localizedDescription, details: nil))
                }
            }
            return
        }
        defer { reply(nil) }
        switch call.method {
        case "watchChanged": watch.publish()
        case "failure": failure = call.arguments as? String
        case "notice": if let text = call.arguments as? String { show(text) }
        case "position":
            guard let values = call.arguments as? [NSNumber] else { return }
            playhead.update(values)
            media.updateClock()
        default:
            guard let text = call.arguments as? String else { return }
            let data = Data(text.utf8)
            do {
                let decoder = JSONDecoder()
                switch call.method {
                case "player":
                    let prior = player
                    player = try decoder.decode(PlayerState.self, from: data)
                    if player.track?.id != prior.track?.id { playhead.reset() }
                    if player.track == nil { showingPlayer = false }
                    if player.track?.file != prior.track?.file || player.hasImportedLyrics != prior.hasImportedLyrics {
                        lyricFiles = nil
                        if !player.hasImportedLyrics, let key = player.lyricImportKey,
                           let path = player.track?.file, !path.isEmpty {
                            let song = URL.documentsDirectory.appending(path: path)
                            lyricFiles = LyricFileObserver(song: song) { [weak self] in
                                guard let self, player.lyricImportKey == key, !player.hasImportedLyrics else { return }
                                command("reloadLyrics", ["id": key])
                            }
                        }
                    }
                    media.update(prior: prior)
                    watch.publish()
                case "library":
                    libraryRevision += 1
                    let revision = libraryRevision
                    Task {
                        do {
                            let (value, lookup) = try await Task.detached(priority: .userInitiated) {
                                let lib = try JSONDecoder().decode(Library.self, from: data)
                                let lookup = Dictionary(lib.songs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                                return (lib, lookup)
                            }.value
                            guard revision == libraryRevision else { return }
                            byID = lookup
                            library = value
                            libraryGeneration += 1
                        } catch { report(error) }
                    }
                case "queue": queue = try decoder.decode([Song].self, from: data)
                case "lyrics": lyrics = try decoder.decode([Lyric].self, from: data)
                case "room": room = try decoder.decode(RoomState.self, from: data)
                case "audio": audio = try decoder.decode(AudioState.self, from: data)
                case "plugins":
                    plugins = try decoder.decode(Plugins.self, from: data)
                    presentPluginDialog()
                case "connect":
                    let prior = connect
                    connect = try decoder.decode(ConnectState.self, from: data)
                    if prior.active != connect.active || prior.device != connect.device ||
                        prior.controlling != connect.controlling || prior.enabled != connect.enabled {
                        watch.publish()
                    }
                case "appearance":
                    appearance = try decoder.decode(Appearance.self, from: data)
                    watch.publish()
                case "collection":
                    let oldSource = collection.source
                    collection = try decoder.decode(CollectionState.self, from: data)
                    if oldSource != collection.source && tab != .settings {
                        tab = collection.local ? .library : .home
                    }
                    media.updateLike()
                    if collection.loaded && !ready {
                        failure = nil
                        ready = true
                        watch.publish()
                        if !deferredFiles.isEmpty {
                            let files = deferredFiles
                            deferredFiles.removeAll()
                            open(files)
                        }
                    }
                default: break
                }
            } catch {
                #if DEBUG
                print("Sonara \(call.method) decode: \(error)")
                #endif
                if !ready { failure = error.localizedDescription } else { report(error) }
            }
        }
    }

    func lifecycle(background: Bool) {
        guard channel != nil else { return }
        if background {
            wasBackgrounded = true
            lastResume = Date()
            let token = UIApplication.shared.beginBackgroundTask(withName: "Save playback")
            Task {
                _ = try? await request("lifecycle", ["value": "background"])
                if token != .invalid { UIApplication.shared.endBackgroundTask(token) }
            }
        } else if wasBackgrounded {
            wasBackgrounded = false
            command("lifecycle", ["value": "foreground"])
            if collection.local, let lastResume, -lastResume.timeIntervalSinceNow > 3, importProgress == nil {
                command("rescan")
            }
        }
    }

    func open(_ urls: [URL]) {
        if !ready { deferredFiles.append(contentsOf: urls); return }
        receiveFiles(urls, as: .automatic)
    }

    @discardableResult
    func request(_ method: String, _ args: [String: Any] = [:]) async throws -> String? {
        guard let channel else { throw SonaraError("The audio engine did not respond.".localized) }
        return try await withCheckedThrowingContinuation { continuation in
            channel.invokeMethod(method, arguments: args) { result in
                if let error = result as? FlutterError {
                    continuation.resume(throwing: SonaraError(error.message ?? error.code))
                } else if let result, !(result is String) {
                    continuation.resume(throwing: SonaraError("Unsupported operation".localized))
                } else {
                    continuation.resume(returning: result as? String)
                }
            }
        }
    }

    func fetch<T: Decodable>(_ type: T.Type, _ method: String, _ args: [String: Any] = [:]) async throws -> T {
        guard let json = try await request(method, args) else { throw SonaraError("No results".localized) }
        return try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    func command(_ method: String, _ args: [String: Any] = [:]) {
        Task {
            do { try await request(method, args) }
            catch { report(error) }
        }
    }

    func set(_ method: String, _ value: Any) { command(method, ["value": value]) }
    func choose(_ method: String, _ id: String) { command(method, ["id": id]) }

    func artworkData(_ url: String, width: Int) async -> Data? {
        guard let channel else { return nil }
        return await withCheckedContinuation { continuation in
            let args: [String: Any] = ["url": url, "width": width]
            channel.invokeMethod("artwork", arguments: args) { result in
                continuation.resume(returning: (result as? FlutterStandardTypedData)?.data)
            }
        }
    }

    func play(_ songs: [Song], at index: Int = 0, shuffle: Bool = false, name: String = "", from: String = "") {
        guard songs.indices.contains(index), !songs[index].unavailable else { return }
        if songs[index].webPlayback {
            let song = shuffle ? songs.filter { !$0.unavailable && $0.webPlayback }.randomElement() ?? songs[index] : songs[index]
            guard let url = AppleMusicLink.catalog(song.url),
                  plugins.items.contains(where: { $0.id == song.source && $0.appleWebsite }) else {
                show("Check the plugin’s network permission.".localized)
                return
            }
            UIApplication.shared.open(url, options: [.universalLinksOnly: true]) { [weak self] opened in
                guard !opened, let self,
                      self.plugins.items.contains(where: { $0.id == song.source && $0.appleWebsite }) else { return }
                self.showAppleMusic(url)
            }
            return
        }
        let playable = songs.filter { !$0.unavailable && !$0.webPlayback }
        let start = songs.prefix(index).filter { !$0.unavailable && !$0.webPlayback }.count
        command("playList", ["keys": playable.map(\.id), "index": start, "shuffle": shuffle, "title": name, "from": from])
    }

    func show(_ message: String) {
        guard !message.isEmpty else { return }
        bannerTask?.cancel()
        notice = message
        bannerTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.6))
            if !Task.isCancelled { self?.notice = nil }
        }
    }

    var presenter: UIViewController? {
        var top = window?.rootViewController
        while let child = top?.presentedViewController, !child.isBeingDismissed { top = child }
        return top
    }

    func report(_ error: Error) {
        guard !(error is CancellationError) else { return }
        let message = error.localizedDescription
        guard let top = presenter, !(top is UIAlertController) else { show(message); return }
        let alert = UIAlertController(title: "Sonara", message: message, preferredStyle: .alert)
        alert.addAction(.init(title: "OK".localized, style: .default))
        top.present(alert, animated: true)
    }

    private func confirmLink(_ url: URL, host: String) {
        let alert = UIAlertController(title: "Open in browser?".localized, message: host, preferredStyle: .alert)
        alert.addAction(.init(title: "Cancel".localized, style: .cancel))
        alert.addAction(.init(title: "Open".localized, style: .default) { _ in UIApplication.shared.open(url) })
        presenter?.present(alert, animated: true)
    }

    private func presentPluginDialog() {
        guard dialogID != plugins.dialog?.id else { return }
        pluginAlert?.dismiss(animated: false)
        dialogID = plugins.dialog?.id
        guard let d = plugins.dialog else { return }
        let alert = UIAlertController(title: "\(d.plugin) · \(d.title)", message: d.message, preferredStyle: .alert)
        for confirmed in [false, true] {
            let style: UIAlertAction.Style = confirmed ? (d.danger ? .destructive : .default) : .cancel
            alert.addAction(.init(title: confirmed ? d.confirm : d.cancel, style: style) { [weak self] _ in
                self?.command("plugin.dialog", ["token": d.id, "value": confirmed])
            })
        }
        pluginAlert = alert
        presenter?.present(alert, animated: true)
    }
}
