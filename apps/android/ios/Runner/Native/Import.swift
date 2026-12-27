import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let sonaraTheme = UTType(importedAs: "com.sw1m813.sonara.ypmtheme", conformingTo: .zip)
    static let sonaraLyrics = UTType(importedAs: "com.sw1m813.sonara.lrc", conformingTo: .plainText)
}

enum ImportKind {
    case automatic, music, folder, theme, plugin, lyrics

    var types: [UTType] {
        switch self {
        case .folder: return [.folder]
        case .theme: return [.sonaraTheme, .zip, .data]
        case .plugin: return [.zip, .archive]
        case .lyrics: return [.sonaraLyrics, .plainText, .data]
        case .automatic, .music:
            return [.audio, .sonaraLyrics, .image, .data] + Importer.audio.compactMap { UTType(filenameExtension: $0) }
        }
    }
}

struct ImportButton: View {
    @Environment(SonaraStore.self) private var store
    @State private var choosing = false
    let kind: ImportKind
    let title: LocalizedStringKey
    let symbol: String

    init(_ kind: ImportKind, _ title: LocalizedStringKey, _ symbol: String) {
        self.kind = kind
        self.title = title
        self.symbol = symbol
    }

    var body: some View {
        Button { choosing = true } label: { Label(title, systemImage: symbol) }
            .disabled(!store.ready || store.importProgress != nil)
            .fileImporter(isPresented: $choosing, allowedContentTypes: kind.types,
                          allowsMultipleSelection: kind == .music || kind == .folder || kind == .lyrics) { result in
                do { store.receiveFiles(try result.get(), as: kind) }
                catch { store.report(error) }
            }
    }
}

// Copies only user-selected content. The scanner can subsequently read it
// without keeping access to the original document provider or its bookmarks.
enum Importer {
    static let audio: Set<String> = ["mp3", "flac", "m4a", "mp4", "aac", "ogg", "opus", "wav", "aif", "aiff", "aifc", "ape"]
    static let cover: Set<String> = ["jpg", "jpeg", "png", "webp"]
    static let artStems: Set<String> = ["cover", "folder", "front", "album", "albumart"]

    struct Summary {
        var copied = 0
        var unchanged = 0
        var failed: [String] = []
        var visited = 0
    }

    static func supported(_ file: URL) -> Bool {
        let ext = file.pathExtension.lowercased()
        return audio.contains(ext) || ext == "lrc" ||
            (cover.contains(ext) && artStems.contains(file.deletingPathExtension().lastPathComponent.lowercased()))
    }

    static func coordinated<T>(_ url: URL, body: (URL) throws -> T) throws -> T {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        var error: NSError?
        var result: Result<T, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &error) { local in
            result = Result { try body(local) }
        }
        if let result { return try result.get() }
        throw error ?? CocoaError(.fileReadUnknown)
    }

    static func stage(_ url: URL, as kind: ImportKind) throws -> URL {
        try coordinated(url) { src in
            let values = try src.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true,
                  (values.fileSize ?? 0) <= 64 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
            let dir = URL.temporaryDirectory.appending(path: "Sonara-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let dest = dir.appending(component: src.lastPathComponent)
            try FileManager.default.copyItem(at: src, to: dest)
            return dest
        }
    }

    static func contained(_ file: URL, in root: URL) -> Bool {
        let path = file.standardizedFileURL.resolvingSymlinksInPath().path
        let home = root.standardizedFileURL.resolvingSymlinksInPath().path
        return path == home || path.hasPrefix(home + "/")
    }

    static func importMusic(_ urls: [URL], into root: URL, lyricsFor song: URL? = nil,
                            progress: @Sendable (Int) -> Void = { _ in }) throws -> Summary {
        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        var summary = Summary()
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey]
        var renamed: [String: String] = [:]
        func copy(_ source: URL, to folder: URL) throws {
            guard supported(source) else { return }
            let attrs = try source.resourceValues(forKeys: keys)
            guard attrs.isRegularFile == true, attrs.isSymbolicLink != true else { return }
            summary.visited += 1
            if summary.visited % 20 == 0 { progress(summary.visited) }
            guard contained(folder, in: root) else { throw CocoaError(.fileWriteNoPermission) }
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            let isLRC = source.pathExtension.lowercased() == "lrc"
            let translation = source.lastPathComponent.lowercased().hasSuffix(".trans.lrc")
            var stem = source.deletingPathExtension().lastPathComponent
            if translation { stem = String(stem.dropLast(6)) }
            let parent = source.deletingLastPathComponent().path
            let key = parent + "/" + stem
            let suffix = isLRC ? (translation ? ".trans.lrc" : ".lrc") : "." + source.pathExtension
            let isAudio = audio.contains(source.pathExtension.lowercased())
            var basename = isLRC ? (renamed[key] ?? stem) : stem
            if isLRC, let song {
                guard contained(song, in: root), manager.fileExists(atPath: song.path) else {
                    throw CocoaError(.fileNoSuchFile)
                }
                basename = song.deletingPathExtension().lastPathComponent
            }
            var destination = folder.appending(component: basename + suffix)
            var counter = 2
            while manager.fileExists(atPath: destination.path) {
                guard contained(destination, in: root) else { throw CocoaError(.fileWriteNoPermission) }
                if source.standardizedFileURL == destination.standardizedFileURL ||
                    manager.contentsEqual(atPath: source.path, andPath: destination.path) {
                    if isAudio { renamed[key] = basename }
                    summary.unchanged += 1
                    return
                }
                // Never overwrite an existing track or sidecar. When a song
                // collides, its accompanying LRC follows the new basename.
                if isLRC || cover.contains(source.pathExtension.lowercased()) {
                    throw CocoaError(.fileWriteFileExists)
                }
                basename = "\(stem) (\(counter))"
                destination = folder.appending(component: basename + suffix)
                counter += 1
            }
            let temporary = folder.appending(component: ".sonara-\(UUID().uuidString).partial")
            defer { try? manager.removeItem(at: temporary) }
            try manager.copyItem(at: source, to: temporary)
            try manager.moveItem(at: temporary, to: destination)
            if isAudio { renamed[key] = basename }
            summary.copied += 1
        }

        func ordered(_ files: [URL]) -> [URL] {
            files.sorted { $0.pathExtension.lowercased() != "lrc" && $1.pathExtension.lowercased() == "lrc" }
        }

        for url in ordered(urls) {
            do {
                try coordinated(url) { input in
                    let metadata = try input.resourceValues(forKeys: keys)
                    guard metadata.isSymbolicLink != true else { throw CocoaError(.fileReadNoPermission) }
                    if metadata.isDirectory == true {
                        if contained(input, in: root) { summary.unchanged += 1; return }
                        guard !contained(root, in: input),
                              let iterator = manager.enumerator(at: input, includingPropertiesForKeys: Array(keys),
                                  options: [.skipsHiddenFiles, .skipsPackageDescendants],
                                  errorHandler: { url, _ in summary.failed.append(url.lastPathComponent); return true })
                        else { throw CocoaError(.fileReadNoPermission) }
                        let name = input.lastPathComponent
                        let folder = root.appending(component: name.lowercased() == "inbox" ? "Inbox (2)" : name,
                                                    directoryHint: .isDirectory)
                        let files = iterator.compactMap { $0 as? URL }.filter(supported)
                        for file in ordered(files) {
                            guard contained(file, in: input) else { continue }
                            let components = file.deletingLastPathComponent().pathComponents.dropFirst(input.pathComponents.count)
                            let target = components.reduce(folder) { $0.appending(component: $1, directoryHint: .isDirectory) }
                            do { try copy(file, to: target) }
                            catch { summary.failed.append(file.lastPathComponent) }
                        }
                    } else {
                        if contained(input, in: root) && song == nil &&
                            !contained(input, in: root.appending(component: "Inbox")) {
                            if supported(input) { summary.unchanged += 1 }
                            return
                        }
                        if song != nil && input.pathExtension.lowercased() != "lrc" { throw CocoaError(.fileReadUnknown) }
                        try copy(input, to: song?.deletingLastPathComponent() ?? root)
                    }
                }
            } catch {
                summary.failed.append(url.lastPathComponent + " · " + error.localizedDescription)
            }
        }
        return summary
    }
}

extension SonaraStore {
    func receiveFiles(_ urls: [URL], as kind: ImportKind) {
        guard let first = urls.first, importProgress == nil else { return }
        let ext = first.pathExtension.lowercased()
        let mode: ImportKind = kind == .automatic
            ? (ext == "ypmtheme" ? .theme : ext == "zip" ? .plugin : .music) : kind
        importProgress = "Importing…".localized
        Task {
            defer { importProgress = nil }
            do {
                if mode == .theme || mode == .plugin {
                    let staged = try await Task.detached { try Importer.stage(first, as: mode) }.value
                    defer { try? FileManager.default.removeItem(at: staged.deletingLastPathComponent()) }
                    let path = staged.path(percentEncoded: false)
                    if mode == .theme {
                        try await request("theme.import", ["id": path])
                        show("Theme applied".localized)
                    } else {
                        try await stagePlugin(path, local: true)
                    }
                    return
                }
                let song: URL?
                if mode == .lyrics {
                    guard let track = player.track, !track.file.isEmpty else { return }
                    song = URL.documentsDirectory.appending(path: track.file)
                } else { song = nil }
                let result = try await Task.detached(priority: .userInitiated) {
                    try Importer.importMusic(urls, into: .documentsDirectory, lyricsFor: song) { [weak self] n in
                        Task { @MainActor in self?.importProgress = String(format: "Importing %d files…".localized, n) }
                    }
                }.value
                if result.copied + result.unchanged > 0 {
                    ArtworkCache.shared.clear()
                    try await request("rescan", ["value": mode == .lyrics ? "full" : "import"])
                    if mode == .lyrics { try await request("reloadLyrics") }
                    if result.failed.isEmpty {
                        show(result.copied == 0 ? "Already in library".localized :
                             String(format: "Imported %d files".localized, result.copied))
                    }
                }
                if !result.failed.isEmpty {
                    throw SonaraError("Some files could not be imported. Existing files are kept.".localized +
                                      "\n" + result.failed.prefix(4).joined(separator: "\n"))
                } else if result.copied + result.unchanged == 0 {
                    throw SonaraError("No supported audio, lyrics or cover files found.".localized)
                }
            } catch { report(error) }
        }
    }

    func stagePlugin(_ link: String, local: Bool) async throws {
        guard !checkingPackage, pendingPackage == nil else { return }
        checkingPackage = true
        defer { checkingPackage = false }
        pendingPackage = try await fetch(PluginPackage.self, "plugin.stage", ["id": link, "local": local])
    }
}
