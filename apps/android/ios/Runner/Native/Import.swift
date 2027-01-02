import Flutter
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let sonaraLyrics = UTType(importedAs: "com.sw1m813.sonara.lrc", conformingTo: .plainText)
}

enum ImportKind {
    case automatic, music, folder, plugin, lyrics

    var types: [UTType] {
        switch self {
        case .folder: return [.folder]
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
    @State private var lyricsTarget: String?
    let kind: ImportKind
    let title: LocalizedStringKey
    let symbol: String

    init(_ kind: ImportKind, _ title: LocalizedStringKey, _ symbol: String) {
        self.kind = kind
        self.title = title
        self.symbol = symbol
    }

    var body: some View {
        Button {
            if kind == .lyrics { lyricsTarget = store.player.lyricImportKey }
            choosing = true
        } label: { Label(title, systemImage: symbol) }
            .disabled(!store.ready || store.importProgress != nil)
            .fileImporter(isPresented: $choosing, allowedContentTypes: kind.types,
                          allowsMultipleSelection: kind == .music || kind == .folder || kind == .lyrics) { result in
                do {
                    let files = try result.get()
                    if kind == .lyrics && (lyricsTarget == nil || lyricsTarget != store.player.lyricImportKey) {
                        throw SonaraError("The song changed. Try again.".localized)
                    }
                    store.receiveFiles(files, as: kind)
                }
                catch { store.report(error) }
            }
    }
}

private extension EnvironmentValues {
    @Entry var currentLRCTarget: Binding<String?>?
}

// Keep the picker on the player or options sheet so it outlives a menu
// dismissal, a lyrics refresh, or a switch to another song.
struct CurrentLRCImporter: ViewModifier {
    @Environment(SonaraStore.self) private var store
    @State private var target: String?
    @State private var choosing = false

    func body(content: Content) -> some View {
        content
            .environment(\.currentLRCTarget, $target)
            .onChange(of: target) { _, value in
                if value != nil { choosing = true }
            }
            .fileImporter(isPresented: $choosing, allowedContentTypes: ImportKind.lyrics.types,
                          allowsMultipleSelection: false) { result in
                defer { target = nil }
                do {
                    guard let key = target, let file = try result.get().first else { return }
                    store.updateCurrentLRC(key: key, file: file)
                } catch { store.report(error) }
            } onCancellation: { target = nil }
    }
}

struct CurrentLRCButton: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.currentLRCTarget) private var target

    var body: some View {
        if let key = store.player.lyricImportKey, let target {
            Button(store.player.hasImportedLyrics ? "Replace Imported Lyrics" : "Import LRC Lyrics",
                   systemImage: "doc.badge.plus") { target.wrappedValue = key }
                .disabled(!store.ready || store.importProgress != nil)
                .accessibilityIdentifier("lyrics.importLRC")
        }
    }
}

// Copies only user-selected content. The scanner can subsequently read it
// without keeping access to the original document provider or its bookmarks.
enum Importer {
    private static let lyricFileLimit = 2 * 1024 * 1024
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

    static func readLRC(_ url: URL) throws -> Data {
        try coordinated(url) { src in
            let limit = lyricFileLimit
            let invalid = SonaraError("Choose a valid LRC file (up to 2 MB).".localized)
            let values = try src.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
            guard src.pathExtension.lowercased() == "lrc", values.isRegularFile == true,
                  values.isSymbolicLink != true, (values.fileSize ?? 0) <= limit else { throw invalid }
            let handle = try FileHandle(forReadingFrom: src)
            defer { try? handle.close() }
            guard let data = try handle.read(upToCount: limit + 1), !data.isEmpty, data.count <= limit else {
                throw invalid
            }
            return data
        }
    }

    static func stage(_ url: URL) throws -> URL {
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
        // Individual files from different folders land together in Documents.
        // A .flac and an unrelated .mp3 must not share a single .lrc there.
        lazy var rootAudioNames = Set((try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil))?
            .filter { audio.contains($0.pathExtension.lowercased()) }
            .map { $0.deletingPathExtension().lastPathComponent.lowercased() } ?? [])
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
            let parent = source.deletingLastPathComponent().resolvingSymlinksInPath().path
            let key = parent + "/" + stem
            let suffix = isLRC ? (translation ? ".trans.lrc" : ".lrc") : "." + source.pathExtension
            let isAudio = audio.contains(source.pathExtension.lowercased())
            let flatAudio = isAudio && folder == root
            var basename = isLRC ? (renamed[key] ?? stem) : stem
            if isLRC, let song {
                guard contained(song, in: root), manager.fileExists(atPath: song.path) else {
                    throw CocoaError(.fileNoSuchFile)
                }
                basename = song.deletingPathExtension().lastPathComponent
            }
            var destination = folder.appending(component: basename + suffix)
            var counter = 2
            while manager.fileExists(atPath: destination.path) ||
                    (flatAudio && renamed[key] != basename && rootAudioNames.contains(basename.lowercased())) {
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
            if flatAudio { rootAudioNames.insert(basename.lowercased()) }
            summary.copied += 1
        }

        func ordered(_ files: [URL]) -> [URL] {
            files.sorted { $0.pathExtension.lowercased() != "lrc" && $1.pathExtension.lowercased() == "lrc" }
        }

        // A provider may grant access only to the selected audio. Probe
        // exact sibling names without listing or requesting the whole folder.
        let selected = Set(urls.filter { $0.pathExtension.lowercased() == "lrc" }
            .map { $0.standardizedFileURL.resolvingSymlinksInPath().path.lowercased() })
        func copyCompanions(of track: URL) {
            let parent = track.deletingLastPathComponent()
            let stem = track.deletingPathExtension().lastPathComponent
            for suffix in [".lrc", ".trans.lrc"] {
                let expected = parent.appending(component: stem + suffix)
                guard !selected.contains(expected.standardizedFileURL.resolvingSymlinksInPath().path.lowercased()) else { continue }
                let stems = suffix == ".lrc" ? [stem] : [stem + ".trans", stem + ".TRANS", stem + ".Trans"]
                let names = stems.flatMap { prefix in
                    ["lrc", "LRC", "Lrc", "lRC", "lRc", "LrC", "lrC", "LRc"].map { prefix + "." + $0 }
                }
                for name in names {
                    let file = parent.appending(component: name)
                    guard manager.isReadableFile(atPath: file.path),
                          let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                          info.isRegularFile == true, info.isSymbolicLink != true,
                          let size = info.fileSize, (1...lyricFileLimit).contains(size) else { continue }
                    // A missing, inaccessible or conflicting optional file
                    // must not turn a successful audio import into a failure.
                    try? copy(file, to: root)
                    break
                }
            }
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
                        // The enumerator can return /private/var/... for a
                        // provider URL under /var/.... Compare canonical paths.
                        let baseDepth = input.resolvingSymlinksInPath().pathComponents.count
                        let files = iterator.compactMap { $0 as? URL }.filter(supported)
                        for file in ordered(files) {
                            guard contained(file, in: input) else { continue }
                            let components = file.deletingLastPathComponent().resolvingSymlinksInPath()
                                .pathComponents.dropFirst(baseDepth)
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
                        if metadata.isRegularFile == true, audio.contains(input.pathExtension.lowercased()) {
                            copyCompanions(of: input)
                        }
                    }
                }
            } catch {
                summary.failed.append(url.lastPathComponent + " · " + error.localizedDescription)
            }
        }
        return summary
    }
}

// Dart directory streams are unavailable on iOS. Observe the parent for
// newly copied or atomically replaced sidecars, and the files for edits.
@MainActor
final class LyricFileObserver {
    private struct Stamp: Equatable {
        let inode: UInt64
        let date: Date
        let size: UInt64

        init?(_ file: URL) {
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: file.path),
                  attrs[.type] as? FileAttributeType == .typeRegular,
                  let inode = attrs[.systemFileNumber] as? NSNumber,
                  let date = attrs[.modificationDate] as? Date,
                  let size = attrs[.size] as? NSNumber else { return nil }
            self.inode = inode.uint64Value
            self.date = date
            self.size = size.uint64Value
        }
    }

    private let files: [URL]
    private let reload: () -> Void
    private var stamps: [Stamp?] = []
    private var sources: [DispatchSourceFileSystemObject] = []
    private var pending: Task<Void, Never>?

    init(song: URL, reload: @escaping () -> Void) {
        let base = song.deletingPathExtension()
        files = [base.appendingPathExtension("lrc"), base.appendingPathExtension("trans.lrc")]
        self.reload = reload
        observe()
    }

    deinit {
        pending?.cancel()
        for source in sources { source.cancel() }
    }

    private func observe() {
        for source in sources { source.cancel() }
        sources.removeAll()
        stamps = files.map(Stamp.init)
        var paths = [files[0].deletingLastPathComponent()]
        for (file, stamp) in zip(files, stamps) where stamp != nil { paths.append(file) }
        for file in paths {
            let fd = open(file.path, O_EVTONLY | O_NOFOLLOW)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
            source.setCancelHandler { close(fd) }
            source.setEventHandler { [weak self] in self?.changed() }
            sources.append(source)
            source.resume()
        }
    }

    private func changed() {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self, stamps != files.map(Stamp.init) else { return }
            observe()
            reload()
        }
    }
}

extension SonaraStore {
    func updateCurrentLRC(key: String, file: URL?) {
        guard importProgress == nil else { return }
        guard key == player.lyricImportKey else { show("The song changed. Try again.".localized); return }
        if file != nil { importProgress = "Importing…".localized }
        Task {
            defer { if file != nil { importProgress = nil } }
            do {
                try await applyCurrentLRC(key: key, file: file)
                show(file == nil ? "Imported lyrics removed".localized : "Lyrics imported".localized)
            } catch { report(error) }
        }
    }

    func applyCurrentLRC(key: String, file: URL?) async throws {
        let result: String
        if let file {
            let bytes = try await Task.detached(priority: .userInitiated) { try Importer.readLRC(file) }.value
            result = try await fetch(String.self, "importLrc", ["id": key, "value": FlutterStandardTypedData(bytes: bytes)])
        } else {
            result = try await fetch(String.self, "removeLrc", ["id": key])
        }
        switch result {
        case "ok": return
        case "changed": throw SonaraError("The song changed. Try again.".localized)
        case "invalid": throw SonaraError("Choose a valid LRC file (up to 2 MB).".localized)
        default: throw SonaraError("Couldn’t update lyrics.".localized)
        }
    }

    func receiveFiles(_ urls: [URL], as kind: ImportKind) {
        guard let first = urls.first, importProgress == nil else { return }
        let ext = first.pathExtension.lowercased()
        let mode: ImportKind = kind == .automatic
            ? (ext == "zip" ? .plugin : .music) : kind
        let song: URL?
        if mode == .lyrics {
            guard let track = player.track, !track.file.isEmpty else { return }
            song = URL.documentsDirectory.appending(path: track.file)
        } else { song = nil }
        importProgress = "Importing…".localized
        Task {
            defer { importProgress = nil }
            do {
                if mode == .plugin {
                    let staged = try await Task.detached { try Importer.stage(first) }.value
                    defer { try? FileManager.default.removeItem(at: staged.deletingLastPathComponent()) }
                    let path = staged.path(percentEncoded: false)
                    try await stagePlugin(path, local: true)
                    return
                }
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
