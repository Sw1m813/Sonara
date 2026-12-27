import SwiftUI

struct MusicToolbar: ToolbarContent {
    @Environment(SonaraStore.self) private var store

    var body: some ToolbarContent {
        if store.collection.local && !store.plugins.sources.isEmpty || !store.collection.local {
            ToolbarItem(placement: .topBarLeading) {
                Button { store.modal = .chooseSource } label: {
                    Label(store.collection.sourceName, systemImage: store.collection.local ? "iphone" : "cloud")
                }
                .accessibilityLabel("Music Source")
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button("Sonara Connect", systemImage: store.connect.controlling ? "hifispeaker.2.fill" : "hifispeaker.2") {
                store.modal = .connect
            }
            .accessibilityIdentifier("open.connect")
        }
        ToolbarItem(placement: .topBarTrailing) {
            ImportMenu()
        }
    }
}

struct ImportMenu: View {
    @Environment(SonaraStore.self) private var store
    @State private var mode = ImportKind.music
    @State private var importing = false
    @State private var create = false

    var body: some View {
        Menu {
            Button("Import Music", systemImage: "music.note") { pick(.music) }
            Button("Import Folder", systemImage: "folder") { pick(.folder) }
            if store.collection.ops.contains("createPlaylist") {
                Button("New Playlist", systemImage: "text.badge.plus") { create = true }
            }
            Divider()
            Button("Plugins", systemImage: "puzzlepiece.extension") { store.modal = .plugins }
            Button("Refresh Library", systemImage: "arrow.clockwise") { store.set("rescan", "full") }
        } label: {
            Label("Add", systemImage: "plus")
        }
        .accessibilityIdentifier("music.add")
        .disabled(!store.ready || store.importProgress != nil)
        .fileImporter(isPresented: $importing, allowedContentTypes: mode.types, allowsMultipleSelection: true) { result in
            do { store.receiveFiles(try result.get(), as: mode) }
            catch { store.report(error) }
        }
        .playlistName(isPresented: $create, source: store.collection.source)
    }

    private func pick(_ kind: ImportKind) { mode = kind; importing = true }
}

private struct NamePrompt: ViewModifier {
    @Environment(SonaraStore.self) private var store
    @Binding var isPresented: Bool
    var source: String
    var keys: [String]
    var existing: MusicItem?
    var saveQueue: Bool
    var completion: (() -> Void)?
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .onChange(of: isPresented) { _, flag in if flag { name = existing?.title ?? "" } }
            .alert(existing == nil ? "New Playlist" : "Rename Playlist", isPresented: $isPresented) {
                TextField("Playlist Name", text: $name)
                    .accessibilityIdentifier("playlist.name")
                Button("Cancel", role: .cancel) {}
                Button("Save") {
                    let clean = name.trimmed
                    Task {
                        do {
                            let operation = saveQueue ? "catalog.saveQueue" : existing == nil ? "catalog.create" : "catalog.rename"
                            let success = try await store.fetch(Bool.self, operation, [
                                "source": source, "name": clean, "keys": keys, "id": existing?.id ?? ""
                            ])
                            if success { completion?() }
                        } catch { store.report(error) }
                    }
                }
                .disabled(name.trimmed.isEmpty)
            }
    }
}

extension View {
    func playlistName(isPresented: Binding<Bool>, source: String, keys: [String] = [],
                      existing: MusicItem? = nil, saveQueue: Bool = false,
                      completion: (() -> Void)? = nil) -> some View {
        modifier(NamePrompt(isPresented: isPresented, source: source, keys: keys, existing: existing,
                            saveQueue: saveQueue, completion: completion))
    }
}

struct AddToPlaylist: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var songs: [Song]
    @State private var lists: [MusicItem] = []
    @State private var loading = true
    @State private var create = false
    private var source: String { songs.first?.source ?? store.collection.source }

    var body: some View {
        NavigationStack {
            List {
                if store.collection.ops.contains("createPlaylist") {
                    Button("New Playlist", systemImage: "plus") { create = true }
                }
                if loading { ProgressView() }
                ForEach(lists) { list in
                    Button {
                        Task {
                            do {
                                let ok = try await store.fetch(Bool.self, "catalog.add", [
                                    "source": source, "id": list.id, "name": list.title, "keys": songs.map(\.id)
                                ])
                                if ok { dismiss() }
                            } catch { store.report(error) }
                        }
                    } label: { CardRow(item: list) }
                    .buttonStyle(.plain)
                }
            }
            .navigationTitle("Add to Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { dismiss() } } }
            .playlistName(isPresented: $create, source: source, keys: songs.map(\.id)) { dismiss() }
            .task {
                defer { loading = false }
                do { lists = try await store.fetch([MusicItem].self, "catalog.playlists", ["source": source]) }
                catch { store.report(error) }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

enum SongSheet: String, Identifiable {
    case add, album, artist, comments, similar, details, menu
    var id: String { rawValue }
}

struct SongActions: View {
    @Environment(SonaraStore.self) private var store
    let song: Song
    @Binding var sheet: SongSheet?
    var inQueue = false
    var remove: (() -> Void)?

    var body: some View {
        let liked = store.collection.liked.contains(song.id)
        let ops = store.collection.ops
        if let url = AppleMusicLink.catalog(song.url),
           store.plugins.items.contains(where: { $0.id == song.source && $0.appleWebsite }) {
            Button("Apple Music Web", systemImage: "safari") { store.showAppleMusic(url) }
            Link(destination: url) { Label("Open in Apple Music", systemImage: "arrow.up.forward.app") }
        }
        Button(liked ? "Remove from Favorites" : "Favorite", systemImage: liked ? "heart.slash" : "heart") {
            store.choose("like", song.id)
        }
        if !inQueue && !store.connect.controlling && !song.unavailable && !song.webPlayback {
            Button("Play Next", systemImage: "text.insert") { store.choose("addNext", song.id) }
            Button("Play Last", systemImage: "text.append") { store.choose("append", song.id) }
        }
        if ops.contains("addToPlaylist") {
            Button("Add to Playlist", systemImage: "text.badge.plus") { sheet = .add }
        }
        Section {
            if !song.albumId.isEmpty && ops.contains("album") {
                Button("Go to Album", systemImage: "opticaldisc") { sheet = .album }
            }
            if !song.artistId.isEmpty && ops.contains("artist") {
                Button("Go to Artist", systemImage: "music.microphone") { sheet = .artist }
            }
            if ops.contains("similar") {
                Button("Similar Songs", systemImage: "sparkles") { sheet = .similar }
            }
            if ops.contains("comments") {
                Button("Comments", systemImage: "bubble.left.and.bubble.right") { sheet = .comments }
            }
            Button("Song Info", systemImage: "info.circle") { sheet = .details }
            if !song.file.isEmpty {
                ShareLink(item: URL.documentsDirectory.appending(path: song.file))
            } else if let url = URL(string: song.url), ["http", "https"].contains(url.scheme ?? "") {
                ShareLink(item: url)
            }
        }
        if !store.plugins.menu.isEmpty {
            Section("Plugins") {
                ForEach(store.plugins.menu) { item in
                    Button(item.title, systemImage: "puzzlepiece.extension") {
                        store.command("plugin.action", ["id": item.plugin, "value": item.action, "track": song.id])
                    }
                }
            }
        }
        if let remove {
            Button("Remove", systemImage: "minus.circle", role: .destructive, action: remove)
        }
    }
}

struct SongSheetView: View {
    let sheet: SongSheet
    let song: Song

    var body: some View {
        switch sheet {
        case .add: AddToPlaylist(songs: [song])
        case .comments: ModalNavigation { CommentsView(song: song) }
        case .album, .artist, .similar:
            ModalNavigation {
                ItemDetail(item: MusicItem(kind: sheet.rawValue,
                    id: sheet == .artist ? song.artistId : sheet == .album ? song.albumId : song.id,
                    title: sheet == .artist ? song.artist : sheet == .album ? song.album : "Similar Songs".localized,
                    subtitle: sheet == .artist ? "" : song.artist, cover: song.cover), source: song.source)
            }
        case .details, .menu:
            ModalNavigation {
                Form {
                    Section {
                        HStack { Spacer(); Artwork(cover: song.cover, size: 132, radius: 15, seed: song.album); Spacer() }
                            .listRowBackground(Color.clear)
                    }
                    Section {
                        LabeledContent("Title", value: song.title)
                        LabeledContent("Artist", value: song.artist)
                        LabeledContent("Album", value: song.album)
                        LabeledContent("Duration", value: song.duration.clockText)
                        if !song.file.isEmpty {
                            LabeledContent("File", value: song.file)
                            LabeledContent("Format", value: (song.file as NSString).pathExtension.uppercased())
                        } else { LabeledContent("Music Source", value: song.source) }
                    }.textSelection(.enabled)
                }
                .navigationTitle("Song Info").navigationBarTitleDisplayMode(.inline)
            }
        }
    }
}

struct SongLabel: View {
    @Environment(SonaraStore.self) private var store
    let song: Song
    var current: Bool?
    var artwork = true
    var number: Int?
    var libraryStyle = false

    var body: some View {
        let selected = current ?? (store.player.track?.id == song.id)
        HStack(spacing: 12) {
            if libraryStyle, let number {
                Text(number, format: .number)
                    .font(.sonara(13, .bold, relativeTo: .footnote))
                    .foregroundStyle(.sonaraFaint).frame(minWidth: 22)
            }
            if artwork {
                Artwork(cover: song.cover, size: libraryStyle ? 41 : 46, radius: 8, seed: song.album + song.artist)
            } else if let number {
                Group {
                    if selected {
                        Image(systemName: "waveform").symbolEffect(.variableColor.iterative, isActive: store.player.playing)
                            .foregroundStyle(.tint)
                    } else { Text(number, format: .number).monospacedDigit().foregroundStyle(.secondary) }
                }
                .font(.subheadline).frame(minWidth: 26)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(verbatim: song.title).font(.sonara(15, .heading)).lineLimit(1)
                        .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                    if song.explicit {
                        Image(systemName: "e.square.fill").font(.caption).foregroundStyle(.secondary)
                            .accessibilityLabel("Explicit")
                    }
                }
                if !song.subtitle.isEmpty && (artwork || libraryStyle) {
                    Text(verbatim: song.subtitle).font(.sonara(13, .body, relativeTo: .footnote)).foregroundStyle(.sonaraMuted).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if !libraryStyle && store.collection.liked.contains(song.id) {
                Image(systemName: "heart.fill").font(.caption).foregroundStyle(.tint).accessibilityLabel("Favorite")
            }
            if !libraryStyle && song.duration > 0 {
                Text(verbatim: song.duration.clockText).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.leading)
        .contentShape(Rectangle())
        .opacity(song.unavailable ? 0.45 : 1)
        .accessibilityElement(children: .combine)
    }
}

struct SongRow: View {
    @Environment(SonaraStore.self) private var store
    let song: Song
    var current: Bool?
    var artwork = true
    var number: Int?
    var libraryStyle = false
    var inQueue = false
    var remove: (() -> Void)?
    var onPlay: () -> Void
    @State private var sheet: SongSheet?

    var body: some View {
        HStack(spacing: 1) {
            Button(action: onPlay) {
                SongLabel(song: song, current: current, artwork: artwork, number: number, libraryStyle: libraryStyle)
                    .frame(minHeight: 50)
            }
            .buttonStyle(.plain)
            .disabled(song.unavailable)
            .accessibilityIdentifier("song.play")
            if libraryStyle {
                let liked = store.collection.liked.contains(song.id)
                Button { store.choose("like", song.id) } label: {
                    Image(systemName: liked ? "heart.fill" : "heart")
                        .foregroundStyle(liked ? Color.sonaraHeart : .sonaraFaint)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(liked ? Text("Remove from Favorites") : Text("Favorite"))
                .accessibilityIdentifier("song.favorite")
                Menu { actions } label: {
                    Text(verbatim: song.duration > 0 ? song.duration.clockText : "···")
                        .font(.sonara(13, .body, relativeTo: .footnote))
                        .foregroundStyle(.sonaraMuted).frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("More Options")
                .accessibilityValue(Text(verbatim: song.duration.clockText))
                .accessibilityIdentifier("song.menu")
            } else if !inQueue || store.player.remote.isEmpty {
                Menu { actions } label: {
                    Image(systemName: "ellipsis").frame(width: 40, height: 44).contentShape(Rectangle())
                }
                .foregroundStyle(.secondary)
                .accessibilityLabel("More Options")
                .accessibilityIdentifier("song.menu")
            }
        }
        .contextMenu { if !inQueue || store.player.remote.isEmpty { actions } }
        .swipeActions(edge: .leading) {
            if !inQueue || store.player.remote.isEmpty {
                let liked = store.collection.liked.contains(song.id)
                Button(liked ? "Remove from Favorites" : "Favorite", systemImage: liked ? "heart.slash" : "heart.fill") {
                    store.choose("like", song.id)
                }.tint(.pink)
            }
        }
        .swipeActions(edge: .trailing) {
            if let remove {
                Button("Remove", systemImage: "minus", role: .destructive, action: remove)
            } else if !inQueue && !store.connect.controlling {
                Button("Play Next", systemImage: "text.insert") { store.choose("addNext", song.id) }.tint(.indigo)
            }
        }
        .sheet(item: $sheet) { SongSheetView(sheet: $0, song: song) }
    }

    private var actions: some View {
        SongActions(song: song, sheet: $sheet, inQueue: inQueue, remove: remove)
    }
}

struct CardRow: View {
    let item: MusicItem

    var body: some View {
        HStack(spacing: 13) {
            Artwork(cover: item.cover, size: 56, radius: item.kind == "artist" ? 28 : 9, seed: item.title, symbol: item.symbol)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: item.title).font(.sonara(15, .heading)).lineLimit(1)
                if !item.subtitle.isEmpty {
                    Text(verbatim: item.subtitle).font(.sonara(13, .body)).foregroundStyle(.sonaraMuted).lineLimit(1)
                } else if item.kind == "playlist" || item.count > 0 {
                    Text("\(item.count) songs").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

struct PlayButtons: View {
    @Environment(SonaraStore.self) private var store
    let songs: [Song]
    var name = ""
    var from = ""
    var body: some View {
        HStack(spacing: 12) {
            Button { store.play(songs, name: name, from: from) } label: {
                Label("Play", systemImage: "play.fill")
            }
            .buttonStyle(.glassProminent)
            .tint(.sonaraInk)
            .foregroundStyle(.sonaraGround)
            .accessibilityIdentifier("list.play")
            Button { store.play(songs, shuffle: true, name: name, from: from) } label: {
                Label("Shuffle", systemImage: "shuffle")
            }
            .buttonStyle(.glass)
            .foregroundStyle(.sonaraInk)
            .accessibilityIdentifier("list.shuffle")
        }
        .font(.sonara(14, .bold))
        .controlSize(.large)
        .disabled(!songs.contains { !$0.unavailable })
    }
}

struct LoadFailure: View {
    let detail: String
    var retry: () -> Void
    var body: some View {
        ContentUnavailableView {
            Label("Unable to load", systemImage: "exclamationmark.triangle")
        } description: { Text(verbatim: detail) } actions: {
            Button("Try Again", action: retry).buttonStyle(.glass)
        }
    }
}

struct LibraryBackdrop: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let theme = store.appearance
        let color = scheme == .dark ? theme.darkBackground : theme.lightBackground
        ZStack {
            color.map { Color(argb: $0) } ?? Color.sonaraGround
            ThemedBackground()
        }.ignoresSafeArea().allowsHitTesting(false)
    }
}
