// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

final class TVPlugin: Identifiable, @unchecked Sendable {
    let id: String
    let name: String
    let version: String
    let main: String
    let files: [String: String]
    let manifest: String
    private let lock = NSLock()
    private var settings: [String: String]
    private var storage: ConnectJSON = [:]
    private var active = true
    private var archive: Data?
    var supportsSignIn = false
    private(set) var requiresSource = false
    var needsSession: Bool { relay != nil || lock.withLock { !settings.isEmpty || !storage.isEmpty } }
    var credentialSetting: Bool {
        settingDefinitions.contains { $0.type == "password" || $0.key.range(of: "cookie|token|password", options: .caseInsensitive) != nil }
    }
    func localCopy() -> TVPlugin {
        let local = TVPlugin(id:id, name:name, version:version, main:main, files:files, manifest:manifest)
        local.archive = lock.withLock { archive }
        local.supportsSignIn = supportsSignIn
        local.requiresSource = relay != nil || requiresSource
        return local
    }
    private(set) var relay: PluginRow?
    var archiveSize: Int { lock.withLock { archive?.count ?? 0 } }
    private weak var request: URLSessionTask?
    // Data survives app restarts so a plugin installed once (with its login
    // settings) keeps running on its own after the source device disconnects.
    static var root: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("sonara-tv-plugin-data", isDirectory: true)
    }
    static func directory(for id: String) -> URL { root.appendingPathComponent(id, isDirectory: true) }
    // Only the local initializer may restore persistent data. Network offers
    // cannot opt themselves into persistence or read a prior account.
    static var scratch: URL { FileManager.default.temporaryDirectory.appendingPathComponent("sonara-tv-sessions") }
    private let temporaryDirectory: URL?
    var sessionOnly: Bool { temporaryDirectory != nil }
    var dataDirectory: URL { temporaryDirectory ?? Self.directory(for: id) }
    var valid: Bool { lock.withLock { active } }

    func start(_ task: URLSessionTask) throws {
        try lock.withLock {
            guard active else { throw CancellationError() }
            request = task
            task.resume()
        }
    }

    /// Invalidates this instance. Uninstalling also removes its data directory;
    /// replacing the package keeps the directory so settings and cached audio
    /// stay usable.
    func revoke(removeData: Bool = true) {
        lock.withLock {
            active = false
            archive = nil
            request?.cancel()
            settings.removeAll()
            storage.removeAll()
        }
        guard sessionOnly || removeData else { return }
        let directory = dataDirectory
        try? FileManager.default.removeItem(at: directory)
        // A file operation already inside QuickJS may finish after revocation.
        DispatchQueue.global().async {
            TVPluginGate.lock.lock()
            defer { TVPluginGate.lock.unlock() }
            try? FileManager.default.removeItem(at: directory)
        }
    }

    func readStorage() throws -> ConnectJSON {
        try lock.withLock {
            guard active else { throw CancellationError() }
            if !sessionOnly, storage.isEmpty,
               let data = try? Data(contentsOf: dataDirectory.appendingPathComponent("storage.json")),
               data.count <= 2 << 20,
               let saved = try? JSONSerialization.jsonObject(with: data) as? ConnectJSON,
               saved.count <= 4096 {
                storage = saved
            }
            return storage
        }
    }

    func update(_ values: ConnectJSON) throws {
        try lock.withLock {
            guard active else { throw CancellationError() }
            storage = values
            guard !sessionOnly else { return }
            try? FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
            if let data = try? JSONSerialization.data(withJSONObject: values) {
                try? data.write(to: dataDirectory.appendingPathComponent("storage.json"), options: .atomic)
            }
        }
    }


    struct SettingOption: Identifiable, Hashable, Sendable {
        let value: String
        let label: String
        var id: String { value }
    }

    struct SettingDefinition: Identifiable, Hashable, Sendable {
        let key: String
        let label: String
        let type: String
        let help: String
        let defaultValue: String
        let options: [SettingOption]
        var id: String { key }
    }

    convenience init?(offer: ConnectJSON, transfer: TVArchiveTransfer) {
        guard transfer.verified(offer), let zip = try? TVArchive(transfer.bytes, offer:offer) else { return nil }
        var package = offer
        package["files"] = zip.modules
        package["manifest"] = zip.manifest
        package.removeValue(forKey:"source")
        self.init(package)
        if let handle = offer["relayHandle"] {
            guard ["apple-music-catalog","jdxb.apple-music"].contains(id),
                  let row = PluginRow(["id":handle,"title":name,"search":true]) else { return nil }
            relay = row
        }
        archive = zip.bytes
    }

    init?(_ payload: ConnectJSON) {
        guard let id = payload["id"] as? String,
              id.range(of: #"^[a-z0-9][a-z0-9._-]{0,63}$"#, options: .regularExpression) != nil,
              let name = payload["name"] as? String, (1...80).contains(name.count),
              let version = payload["version"] as? String, (1...32).contains(version.count),
              (name + version + id).rangeOfCharacter(from: .controlCharacters) == nil else { return nil }

        let main = (payload["main"] as? String) ?? "index.js"
        guard Self.safePath(main), main.hasSuffix(".js") || main.hasSuffix(".mjs") else { return nil }
        var bundle: [String: String]
        if let offered = payload["files"] as? [String: String], !offered.isEmpty {
            guard offered.count <= 512 else { return nil }
            var total = 0
            for (path, text) in offered {
                guard Self.safePath(path), !text.contains("\0") else { return nil }
                total += text.utf8.count
                guard total <= 4 << 20 else { return nil }
            }
            bundle = offered
        } else if let source = payload["source"] as? String, !source.contains("\0"),
                  (1...4 << 20).contains(source.utf8.count) {
            bundle = [main: source]
        } else {
            return nil
        }
        guard bundle[main] != nil else { return nil }
        let manifest = (payload["manifest"] as? String) ?? "{}"
        guard manifest.utf8.count <= 256 << 10, !manifest.contains("\0") else { return nil }
        let settings = (payload["settings"] as? [String: String]) ?? [:]
        guard settings.count <= 64, settings.allSatisfy({ $0.key.utf8.count <= 80 && $0.value.utf8.count <= 65536 })
        else { return nil }

        guard let state = (payload["storage"] ?? ConnectJSON()) as? ConnectJSON,
              let data = try? JSONSerialization.data(withJSONObject: state),
              data.count <= 2 << 20 else { return nil }
        storage = state
        self.id = id
        self.name = name
        self.version = version
        self.main = main
        self.files = Self.rewriteImports(bundle, entry: main)
        self.manifest = manifest
        temporaryDirectory = Self.scratch.appendingPathComponent(UUID().uuidString)
        self.settings = settings
    }

    init(id: String, name: String, version: String, main: String, files: [String: String],
         manifest: String = "{}", settings: [String: String] = [:]) {
        self.id = id
        self.name = name
        self.version = version
        self.main = main
        self.files = Self.rewriteImports(files, entry: main)
        self.manifest = manifest
        temporaryDirectory = nil
        self.settings = settings.merging(Self.loadStoredSettings(id: id)) { _, saved in saved }
    }

    static func loadStoredSettings(id: String) -> [String: String] {
        guard let data = try? Data(contentsOf: directory(for: id).appendingPathComponent("settings.json")),
              data.count <= 1 << 20,
              let saved = try? JSONDecoder().decode([String: String].self, from: data),
              saved.count <= 64 else { return [:] }
        return saved
    }

    // MARK: - Module bundle

    static func safePath(_ path: String) -> Bool {
        guard !path.isEmpty, path.utf8.count <= 240, !path.hasPrefix("/"), !path.contains("\0") else { return false }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return !parts.isEmpty && parts.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    private static func resolve(_ specifier: String, from directory: String) -> String? {
        var parts = directory.split(separator: "/").map(String.init)
        for part in specifier.split(separator: "/") {
            if part == "." { continue }
            if part == ".." {
                guard !parts.isEmpty else { return nil }
                parts.removeLast()
            } else {
                parts.append(String(part))
            }
        }
        return parts.joined(separator: "/")
    }

    /// QuickJS asks the loader for the import specifier verbatim. Rewrite
    /// relative specifiers (`./lib/x.js`, `../apple.js`) to bundle-root paths so
    /// the loader only needs a flat lookup table.
    static func rewriteImports(_ files: [String: String], entry: String) -> [String: String] {
        guard let regex = try? NSRegularExpression(pattern: #"(["'])(\.\.?/[^"'\r\n]+)\1"#) else { return files }
        var out: [String: String] = [:]
        for (path, source) in files {
            guard path.hasSuffix(".js") || path.hasSuffix(".mjs") || path.hasSuffix(".mjs.js") else {
                out[path] = source
                continue
            }
            let directory = path.contains("/")
                ? String(path[..<path.lastIndex(of: "/")!])
                : ""
            let ns = source as NSString
            var result = ""
            var cursor = 0
            for match in regex.matches(in: source, range: NSRange(location: 0, length: ns.length)) {
                let specifier = ns.substring(with: match.range(at: 2))
                guard let resolved = resolve(specifier, from: directory) else { continue }
                result += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
                let quote = ns.substring(with: match.range(at: 1))
                result += quote + resolved + quote
                cursor = match.range.location + match.range.length
            }
            result += ns.substring(from: cursor)
            out[path] = result
        }
        return out
    }

    func moduleSource(named name: String) -> String? {
        if let source = files[name] { return source }
        for suffix in [".js", ".mjs"] where files[name + suffix] != nil {
            return files[name + suffix]
        }
        if name.hasPrefix("./") {
            let trimmed = String(name.dropFirst(2))
            return files[trimmed]
        }
        return nil
    }

    // MARK: - Manifest

    private var manifestJSON: ConnectJSON {
        guard let data = manifest.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? ConnectJSON else { return [:] }
        return object
    }

    /// Host patterns from permissions.network. `*.example.com` also matches
    /// subdomains of example.com.
    var networkHosts: [String] {
        let permissions = manifestJSON["permissions"] as? ConnectJSON
        let hosts = permissions?["network"] as? [String] ?? []
        return hosts.prefix(256).compactMap { entry in
            let value = entry.lowercased()
            guard !value.isEmpty, value.utf8.count <= 253,
                  value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "*") })
            else { return nil }
            return value
        }
    }

    var settingDefinitions: [SettingDefinition] {
        let list = manifestJSON["settings"] as? [ConnectJSON] ?? []
        return list.prefix(64).compactMap { item in
            guard let key = item["key"] as? String, !key.isEmpty else { return nil }
            let options = (item["options"] as? [ConnectJSON] ?? []).prefix(64).compactMap { option -> SettingOption? in
                guard let value = option["value"] as? String else { return nil }
                return SettingOption(value: value, label: (option["label"] as? String) ?? value)
            }
            let fallback: String
            if let string = item["default"] as? String {
                fallback = string
            } else if let boolean = item["default"] as? Bool {
                fallback = boolean ? "true" : "false"
            } else if let number = item["default"] as? NSNumber {
                fallback = number.stringValue
            } else {
                fallback = ""
            }
            let rawType = (item["type"] as? String) ?? "text"
            let type: String
            switch rawType {
            case "select", "boolean", "password", "text": type = rawType
            default: type = "text"
            }
            return SettingDefinition(key: key, label: (item["label"] as? String) ?? key,
                                     type: type, help: (item["help"] as? String) ?? "",
                                     defaultValue: fallback, options: Array(options))
        }
    }

    func mergedSettings() -> [String: String] {
        var values: [String: String] = [:]
        for definition in settingDefinitions { values[definition.key] = definition.defaultValue }
        return lock.withLock { active ? values.merging(settings) { _, value in value } : [:] }
    }

    func saveSettings(_ values: [String: String]) throws {
        try lock.withLock {
            guard active else { throw CancellationError() }
            guard values.count <= 64 else { throw ConnectFailure("插件设置过多。") }
            settings = values
            guard !sessionOnly else { return }
            try FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(values)
            try data.write(to: dataDirectory.appendingPathComponent("settings.json"), options: .atomic)
        }
    }

    private func settingsSnapshot() -> [String: String] {
        lock.withLock { settings }
    }

    // MARK: - Installed list (persisted in the cache directory)

    private struct StoredPlugin: Codable {
        let id: String
        let name: String
        let version: String
        let main: String
        let files: [String: String]
        let manifest: String
        let settings: [String: String]
        let archive: Data?
        let signIn: Bool?
        let requiresSource: Bool?
    }

    private static var store: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("sonara-tv-plugins.json")
    }

    static func loadInstalled() -> [TVPlugin] {
        guard let data = try? Data(contentsOf: store), data.count <= 200 << 20,
              let records = try? JSONDecoder().decode([StoredPlugin].self, from: data) else { return [] }
        return records.prefix(12).map { record in
            let plugin = TVPlugin(id: record.id, name: record.name, version: record.version, main: record.main,
                     files: record.files, manifest: record.manifest, settings: record.settings)
            plugin.archive = record.archive
            plugin.supportsSignIn = record.signIn ?? false
            plugin.requiresSource = record.requiresSource ?? false
            return plugin
        }
    }

    static func saveInstalled(_ plugins: [TVPlugin]) throws {
        guard plugins.count <= 12 else { throw ConnectFailure("插件数量已达上限") }
        let records = plugins.filter { !$0.sessionOnly }.map { plugin in
            StoredPlugin(id: plugin.id, name: plugin.name, version: plugin.version, main: plugin.main,
                         files: plugin.files, manifest: plugin.manifest, settings: plugin.settingsSnapshot(), archive: plugin.archive, signIn: plugin.supportsSignIn, requiresSource: plugin.requiresSource)
        }
        guard plugins.reduce(0, { $0 + $1.archiveSize }) <= 96 << 20 else { throw ConnectFailure("电视插件总大小超过 96 MB。") }
        let data = try JSONEncoder().encode(records)
        guard data.count <= 200 << 20 else { throw ConnectFailure("插件空间不足，请先移除其他插件。") }
        try data.write(to: store, options: .atomic)
    }

    // MARK: - Calls

    func invoke(_ op: String, _ args: [String: Any] = [:], login: TVLoginPrompt? = nil) async throws -> ConnectJSON {
        let input: [String: Any] = ["op": op, "args": args, "entry": main]
        let data = try JSONSerialization.data(withJSONObject: input)
        let text = String(decoding: data, as: UTF8.self)
        let reply: String? = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String?, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                TVPluginGate.lock.lock()
                defer { TVPluginGate.lock.unlock() }
                do {
                    let host = try TVPluginHost(plugin: self)
                    host.login = login
                    TVPluginGate.current = host
                    defer { TVPluginGate.current = nil }
                    let out = TVPluginPrelude.source.withCString { prelude in
                        text.withCString { input in
                            if op == "signIn" {
                                return sonara_tv_run_login(prelude, input, TVPluginGate.callback)
                            }
                            return sonara_tv_run_host(prelude, input, TVPluginGate.callback)
                        }
                    }
                    guard let out else { throw ConnectFailure("插件运行失败或超时，请稍后重试。") }
                    defer { free(out) }
                    continuation.resume(returning: String(cString: out))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
        guard valid else { throw CancellationError() }
        guard let reply, let object = try JSONSerialization.jsonObject(with: Data(reply.utf8)) as? ConnectJSON else {
            throw ConnectFailure("插件没有返回有效结果。")
        }
        if let failure = object["__tvError"] as? ConnectJSON {
            let message = (failure["message"] as? String) ?? "插件运行失败。"
            throw ConnectFailure(message)
        }
        return object
    }

    struct Song: Identifiable, Hashable {
        let id: String
        let title: String
        let artist: String
        let duration: Double
    }

    func search(_ query: String) async throws -> [Song] {
        let result = try await invoke("search", ["query": String(query.prefix(120))])
        guard let rows = result["tracks"] as? [ConnectJSON] else { throw ConnectFailure("插件未返回歌曲列表。") }
        var seen = Set<String>()
        return rows.prefix(100).compactMap { row in
            let rawID: String
            if let id = row["id"] as? String { rawID = id }
            else if let number = row["id"] as? NSNumber { rawID = number.stringValue }
            else { return nil }
            guard (1...200).contains(rawID.utf8.count), seen.insert(rawID).inserted,
                  let title = row["name"] as? String, !title.isEmpty else { return nil }
            let artist: String
            if let name = row["artist"] as? String {
                artist = name
            } else if let artists = row["artists"] as? [ConnectJSON] {
                artist = artists.compactMap { $0["name"] as? String }.joined(separator: ", ")
            } else {
                artist = ""
            }
            let duration = (row["duration"] as? NSNumber)?.doubleValue ?? 0
            return Song(id: rawID, title: String(title.prefix(180)),
                        artist: String(artist.prefix(120)), duration: max(0, duration) / 1000)
        }
    }

    func queue(for song: Song) async throws -> ConnectQueue {
        let response = try await invoke("stream", ["id": song.id])
        guard response["headers"] == nil, let route = localRoute(response, duration: song.duration) else {
            throw ConnectFailure("此插件没有提供可在电视独立播放的音频。")
        }
        let info: ConnectJSON = ["sourceId": id, "trackId": song.id, "title": song.title,
                                 "artist": song.artist, "isLocal": false,
                                 "durationMs": Int((song.duration * 1000).rounded())]
        let l1: ConnectJSON = ["queueIndex": 0, "url": route.url.absoluteString,
                               "mimeType": route.mimeType, "durationMs": Int((song.duration * 1000).rounded())]
        return try ConnectQueue(payload: ["handoffId": UUID().uuidString,
            "snapshot": ["queueIndex": 0, "queue": [info]], "l1Tracks": [l1]],
            sessionID: UUID(), localPlugin: true)
    }

    /// Accepts an HTTPS URL the television may load, or a `file://` URL inside
    /// this plugin's own data directory (decrypted audio written by the plugin).
    private func localRoute(_ response: ConnectJSON, duration: Double) -> DirectRoute? {
        guard let raw = response["url"] as? String, raw.utf8.count <= 4096,
              let url = URL(string: raw) else { return nil }
        let mime = ((response["mimeType"] as? String) ?? "").lowercased()
        let kind = ((response["type"] as? String) ?? "").lowercased()
        let hint = mime.isEmpty
            ? (["m4a": "audio/mp4", "mp3": "audio/mpeg", "wav": "audio/wav", "flac": "audio/flac"][kind] ?? "")
            : mime
        if url.scheme?.lowercased() == "https" {
            return DirectRoute.parse(["url": raw, "mimeType": hint, "durationMs": duration * 1000])
        }
        guard url.isFileURL, url.host == nil || url.host == "" else { return nil }
        let filesDir = URL(fileURLWithPath: dataDirectory.path)
            .appendingPathComponent("files", isDirectory: true).standardizedFileURL.path
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(filesDir + "/") else { return nil }
        let ext = (path as NSString).pathExtension.lowercased()
        guard ["m4a", "mp4", "mp3", "aac", "wav", "flac", "aiff"].contains(ext),
              FileManager.default.fileExists(atPath: path) else { return nil }
        return DirectRoute(url: url, mimeType: hint, duration: duration)
    }
}
