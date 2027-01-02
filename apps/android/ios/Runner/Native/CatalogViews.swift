import SwiftUI

// A key alone can't distinguish two refreshes of the same query. Refresh tasks
// and manual page requests can also outlive the SwiftUI task that started them.
struct CatalogRequests<Key: Equatable> {
    private var key: Key?
    private var serial = 0

    mutating func begin(_ key: Key) -> Int {
        self.key = key
        serial &+= 1
        return serial
    }

    func accepts(_ token: Int, current: Key) -> Bool {
        !Task.isCancelled && key == current && serial == token
    }

    mutating func invalidate() { key = nil }
}

// Offsets belong to the source. It may return overlapping rows or include
// other categories on a page. A duplicate-only page requires an explicit retry.
struct CatalogCursor {
    private(set) var offset = 0
    var stalled = false

    mutating func append(_ incoming: CatalogPage, scope: String, to page: inout CatalogPage) {
        let tracks = scope == "tracks" || scope == "shows"
        let addedSongs = appendUnique(incoming.songs, to: &page.songs, by: \.id)
        let addedCards = appendUnique(incoming.cards, to: &page.cards, by: \.identity)
        let matches: (MusicItem) -> Bool = { $0.kind + "s" == scope }
        offset += tracks ? incoming.songs.count : incoming.cards.count(where: matches)
        let progressed = tracks ? !addedSongs.isEmpty : addedCards.contains(where: matches)
        stalled = incoming.more && !progressed
        page.more = incoming.more && progressed
    }

    mutating func append(_ incoming: CommentsPage, to page: inout CommentsPage) {
        let added = appendUnique(incoming.comments, to: &page.comments, by: \.id)
        offset += incoming.comments.count
        page.total = incoming.total
        stalled = incoming.more && added.isEmpty
        page.more = incoming.more && !added.isEmpty
    }

    private func appendUnique<Row>(_ rows: [Row], to existing: inout [Row],
                                   by key: KeyPath<Row, String>) -> [Row] {
        var seen = Set(existing.map { $0[keyPath: key] })
        let added = rows.filter { seen.insert($0[keyPath: key]).inserted }
        existing.append(contentsOf: added)
        return added
    }
}

struct AdaptivePlayButtons: View {
    let songs: [Song]
    let name: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            PlayButtons(songs: songs, name: name).fixedSize()
            PlayButtons(songs: songs, name: name).labelStyle(.iconOnly)
        }
    }
}

struct HeaderLink: View {
    let title: LocalizedStringKey
    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(.sonara(21, .heading, relativeTo: .title2))
            Image(systemName: "chevron.right").font(.body.bold()).foregroundStyle(.secondary)
        }.foregroundStyle(.sonaraInk)
    }
}

struct Shelf: View {
    @Environment(SonaraStore.self) private var store
    let title: LocalizedStringKey
    let songs: [Song]
    let kind: String
    @ScaledMetric private var size = 162.0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NavigationLink {
                SongList(kind: kind, title: kind == "liked" ? "Favorites".localized : "Recently Played".localized)
            } label: { HeaderLink(title: title) }.padding(.horizontal, 20)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(Array(songs.prefix(14).enumerated()), id: \.offset) { i, song in
                        Button { store.play(songs, at: i) } label: {
                            CoverTile(title: song.title, subtitle: song.subtitle,
                                      cover: song.cover, size: min(size, 230), seed: song.album + song.artist)
                        }.buttonStyle(.plain)
                    }
                }.scrollTargetLayout()
            }
            .contentMargins(.horizontal, 20, for: .scrollContent)
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
        }
    }
}

struct CoverTile: View {
    let title, subtitle, cover: String
    let size: CGFloat
    var seed = ""
    var symbol = "music.note"
    var circle = false

    var body: some View {
        VStack(alignment: circle ? .center : .leading, spacing: 4) {
            Artwork(cover: cover, size: size, radius: circle ? size / 2 : 13,
                    seed: seed.isEmpty ? title : seed, symbol: symbol)
                .padding(.bottom, 3)
            Text(verbatim: title).font(.sonara(15, .heading)).foregroundStyle(.sonaraInk).lineLimit(1)
            if !subtitle.isEmpty {
                Text(verbatim: subtitle).font(.sonara(13, .body)).foregroundStyle(.sonaraMuted).lineLimit(1)
            }
        }
        .multilineTextAlignment(circle ? .center : .leading)
        .frame(width: size, alignment: circle ? .center : .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct ItemShelf: View {
    @Environment(SonaraStore.self) private var store
    let title: LocalizedStringKey
    var cards: [MusicItem]
    var source: String? = nil
    @ScaledMetric private var size: CGFloat = 156

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if cards.count > 6 {
                NavigationLink { CardLibrary(kind: cards.first?.kind ?? "album", fixedCards: cards, source: source) } label: {
                    HeaderLink(title: title)
                }.padding(.horizontal, 20)
            } else {
                Text(title).font(.title2.bold()).padding(.horizontal, 20)
            }
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(Array(cards.prefix(14).enumerated()), id: \.offset) { _, item in
                        ItemLink(item: item, source: source ?? store.collection.source, size: min(230, size))
                    }
                }.scrollTargetLayout()
            }
            .contentMargins(.horizontal, 20, for: .scrollContent)
            .scrollIndicators(.hidden).scrollTargetBehavior(.viewAligned)
        }
    }
}

struct ItemLink: View {
    @Environment(SonaraStore.self) private var store
    let item: MusicItem
    let source: String
    var size: CGFloat?
    @State private var rename = false
    @State private var deleting = false

    var body: some View {
        Group {
            if item.kind == "station" {
                Button { store.command("catalog.station", ["id": item.id, "name": item.title, "source": source]) }
                    label: { label }
            } else {
                NavigationLink { ItemDetail(item: item, source: source) } label: { label }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("item." + item.kind)
        .contextMenu {
            if item.editable {
                if store.collection.ops.contains("renamePlaylist") {
                    Button("Rename Playlist", systemImage: "pencil") { rename = true }
                }
                if store.collection.ops.contains("deletePlaylist") {
                    Button("Delete Playlist", systemImage: "trash", role: .destructive) { deleting = true }
                }
            }
        }
        .playlistName(isPresented: $rename, source: source, existing: item)
        .confirmationDialog("Delete this playlist?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete Playlist", role: .destructive) {
                store.command("catalog.delete", ["id": item.id, "name": item.title, "source": source])
            }
        } message: { Text("Songs in your library will be kept.") }
    }

    @ViewBuilder private var label: some View {
        if let size {
            CoverTile(title: item.title, subtitle: item.subtitle, cover: item.cover, size: size,
                      symbol: item.symbol, circle: item.kind == "artist")
        } else { CardRow(item: item) }
    }
}

struct CardLibrary: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.dynamicTypeSize) private var type
    let kind: String
    var fixedCards: [MusicItem]? = nil
    var source: String? = nil
    @State private var query = ""
    @State private var create = false
    @AppStorage("library.grid") private var grid = true

    private var cards: [MusicItem] {
        let items = fixedCards ?? store.library.cards.filter { $0.kind == kind }
        if query.trimmed.isEmpty { return items }
        return items.filter { ($0.title + " " + $0.subtitle).localizedStandardContains(query.trimmed) }
    }

    var body: some View {
        let results = cards
        Group {
            if grid {
                GeometryReader { geo in
                    let metrics = LibraryGridMetrics(in: geo, accessible: type.isAccessibilitySize)
                    ScrollView {
                        LazyVGrid(columns: metrics.items, alignment: .leading, spacing: 22) {
                            ForEach(Array(results.enumerated()), id: \.offset) { index, item in
                                ItemLink(item: item, source: source ?? store.collection.source,
                                         size: metrics.columns[index % metrics.columns.count].width)
                            }
                        }
                        .padding(.leading, metrics.leading).padding(.trailing, metrics.trailing)
                        .padding(.bottom, 20)
                    }
                }
            } else {
                List(Array(results.enumerated()), id: \.offset) { _, item in
                    ItemLink(item: item, source: source ?? store.collection.source)
                }.listStyle(.plain).modifier(SonaraSinglePane())
            }
        }
        .navigationTitle(cardName(kind))
        .searchable(text: $query)
        .toolbar {
            if kind == "playlist" && store.collection.ops.contains("createPlaylist") {
                ToolbarItem { Button("New Playlist", systemImage: "plus") { create = true }
                    .accessibilityIdentifier("playlist.create") }
            }
            ToolbarItem {
                Button(grid ? "List" : "Grid", systemImage: grid ? "list.bullet" : "square.grid.2x2") { grid.toggle() }
            }
        }
        .playlistName(isPresented: $create, source: store.collection.source)
        .overlay {
            if results.isEmpty {
                if !query.isEmpty { ContentUnavailableView.search(text: query) }
                else if store.library.loading { ProgressView() }
                else {
                    ContentUnavailableView {
                        Label("Nothing Here Yet", systemImage: cardSymbol(kind))
                    } actions: {
                        if kind == "playlist" && store.collection.ops.contains("createPlaylist") {
                            Button("New Playlist") { create = true }.buttonStyle(.glass)
                        } else if store.collection.local {
                            ImportButton(.music, "Import Music", "plus").buttonStyle(.glass)
                        }
                    }
                }
            }
        }
    }
}

struct SongList: View {
    @Environment(SonaraStore.self) private var store
    let kind, title: String
    var folder = ""
    @State private var query = ""
    @State private var sort = "default"
    @State private var reverse = false
    @State private var confirmClear = false
    @State private var selected = Set<String>()
    @State private var add = false
    @State private var editing: EditMode = .inactive

    private var songs: [Song] {
        var items: [Song] = switch kind {
        case "liked": store.favorites
        case "recents": store.recents
        case "folder": store.library.songs.filter { $0.folder == folder }
        default: store.library.songs
        }
        let term = query.trimmed
        if !term.isEmpty { items = items.filter { ($0.title + " " + $0.artist + " " + $0.album).localizedStandardContains(term) } }
        if sort != "default" {
            items.sort { a, b in
                let field: (Song) -> String = { sort == "artist" ? $0.artist : sort == "album" ? $0.album : $0.title }
                return field(a).localizedStandardCompare(field(b)) == .orderedAscending
            }
        }
        if reverse { items.reverse() }
        return items
    }

    var body: some View {
        let items = songs
        List(selection: $selected) {
            if !items.isEmpty && !editing.isEditing {
                AdaptivePlayButtons(songs: items, name: title).listRowSeparator(.hidden).selectionDisabled()
            }
            ForEach(Array(items.enumerated()), id: \.element.id) { index, song in
                if editing.isEditing {
                    SongLabel(song: song).tag(song.id)
                } else {
                    SongRow(song: song) { store.play(items, at: index, name: title) }.selectionDisabled()
                }
            }
        }
        .listStyle(.plain)
        .modifier(SonaraSinglePane())
        .navigationTitle(title)
        .searchable(text: $query)
        .toolbar {
            if editing.isEditing {
                ToolbarItem {
                    Button("Add to Playlist", systemImage: "text.badge.plus") { add = true }.disabled(selected.isEmpty)
                }
                ToolbarItem {
                    Button("Done") { editing = .inactive; selected.removeAll() }
                }
            } else {
                ToolbarItem { listOptions }
            }
        }
        .environment(\.editMode, $editing)
        .sheet(isPresented: $add) {
            AddToPlaylist(songs: items.filter { selected.contains($0.id) })
        }
        .confirmationDialog("Clear recently played?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { store.command("clearRecents") }
        }
        .overlay {
            if items.isEmpty {
                if !query.isEmpty { ContentUnavailableView.search(text: query) }
                else {
                    ContentUnavailableView {
                        Label("No Songs", systemImage: kind == "liked" ? "heart" : "music.note")
                    } description: {
                        if kind == "liked" { Text("Tap the heart on a song to find it here.") }
                    } actions: {
                        if store.collection.local && kind == "all" { ImportButton(.music, "Import Music", "plus").buttonStyle(.glass) }
                    }
                }
            }
        }
    }

    private var listOptions: some View {
        Menu {
            if store.collection.ops.contains("addToPlaylist") {
                Button("Select Songs", systemImage: "checkmark.circle") { editing = .active }
            }
            Picker("Sort By", selection: $sort) {
                Text("Default Order").tag("default")
                Text("Title").tag("title")
                Text("Artist").tag("artist")
                Text("Album").tag("album")
            }
            Toggle("Reverse Order", isOn: $reverse)
            if kind == "recents" {
                Button("Clear Recently Played", systemImage: "trash", role: .destructive) { confirmClear = true }
            }
        } label: { Label("More Options", systemImage: "ellipsis") }
    }
}

struct ItemDetail: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var item: MusicItem
    let source: String
    @State private var page: CatalogPage?
    @State private var error = ""
    @State private var reload = 0
    @State private var rename = false
    @State private var deleting = false
    @State private var editMode: EditMode = .inactive
    @State private var moving = false
    @State private var artistLink: MusicItem?
    @State private var requests = CatalogRequests<DetailKey>()

    private struct DetailKey: Equatable {
        let source, identity, account: String
        let reload: Int
    }

    private var key: DetailKey {
        DetailKey(source: source, identity: item.identity, account: store.collection.account, reload: reload)
    }

    private var title: String { page?.title.nilIfEmpty ?? item.title }
    private var canMove: Bool { item.editable && store.collection.ops.contains("movePlaylistTrack") }
    private var canRemove: Bool { item.editable && store.collection.ops.contains("removeFromPlaylist") }

    var body: some View {
        Group {
            if let page { contents(page) }
            else if error.isEmpty { ProgressView() }
            else { LoadFailure(detail: error) { reload += 1 } }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if canMove && (page?.songs.count ?? 0) > 1 { ToolbarItem { EditButton() } }
            if item.editable {
                ToolbarItem {
                    Menu {
                        if store.collection.ops.contains("renamePlaylist") {
                            Button("Rename Playlist", systemImage: "pencil") { rename = true }
                        }
                        if store.collection.ops.contains("deletePlaylist") {
                            Button("Delete Playlist", systemImage: "trash", role: .destructive) { deleting = true }
                        }
                    } label: { Label("More Options", systemImage: "ellipsis") }
                }
            }
        }
        .environment(\.editMode, $editMode)
        .navigationDestination(item: $artistLink) { artist in
            ItemDetail(item: artist, source: source)
        }
        .onChange(of: [source, item.identity, store.collection.account]) { _, _ in
            page = nil
            error = ""
        }
        .task(id: key) { [request = key] in await load(request) }
        .onDisappear { requests.invalidate() }
        .playlistName(isPresented: $rename, source: source, existing: item) { reload += 1 }
        .confirmationDialog("Delete this playlist?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete Playlist", role: .destructive) {
                Task {
                    do {
                        if try await store.fetch(Bool.self, "catalog.delete",
                            ["source": source, "id": item.id, "name": title]) { dismiss() }
                    } catch { store.report(error) }
                }
            }
        } message: { Text("Songs in your library will be kept.") }
    }

    @State private var tone: CoverTone?
    @State private var scrollOffset: CGFloat = 0

    private func contents(_ value: CatalogPage) -> some View {
        let entity = value.entity ?? item
        let image = entity.cover.nilIfEmpty ?? item.cover.nilIfEmpty ?? value.songs.first?.cover ?? ""
        return List {
            Section {
                if !error.isEmpty { LoadFailure(detail: error) { reload += 1 } }
                if !editMode.isEditing {
                    CatalogHeader(title: title, item: item, source: source, page: value, cover: image,
                                  saved: Binding(get: { page?.saved }, set: { page?.saved = $0 }),
                                  artistLink: $artistLink)
                        .listRowInsets(.init(top: 8, leading: 20, bottom: 1, trailing: 20))
                }
                ForEach(Array(value.songs.enumerated()), id: \.offset) { i, song in
                    SongRow(song: song, artwork: item.kind != "album", number: i + 1,
                            remove: canRemove ? { remove(song) } : nil) {
                        store.play(value.songs, at: i, name: title, from: "\(item.kind):\(item.id)")
                    }
                    .moveDisabled(!canMove || moving)
                    .listRowInsets(.init(top: 4, leading: 20, bottom: 4, trailing: 7))
                }
                .onMove(perform: canMove ? reorder : nil)
                if value.isEmpty {
                    Text(item.editable ? "Add songs from their More Options menu." : "No Songs")
                        .foregroundStyle(.sonaraMuted)
                }
                if !value.subtitle.isEmpty {
                    Text(verbatim: value.subtitle).font(.footnote).foregroundStyle(.sonaraMuted)
                }
            }
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            if !value.cards.isEmpty {
                Section("More") {
                    ForEach(Array(value.cards.enumerated()), id: \.offset) { _, card in
                        ItemLink(item: card, source: source)
                    }
                }
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background {
            ZStack(alignment: .top) {
                LibraryBackdrop()
                if let tone, !editMode.isEditing {
                    LinearGradient(colors: [Color(argb: tone.deep), Color(argb: tone.deep).opacity(0.7), .clear],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: max(0, 495 - scrollOffset))
                        .frame(maxHeight: .infinity, alignment: .top)
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
        .modifier(SonaraSinglePane())
        .navigationTitle(scrollOffset > 333 || editMode.isEditing ? title : "")
        .onScrollGeometryChange(for: CGFloat.self) { metrics in
            min(500, max(-150, metrics.contentOffset.y + metrics.contentInsets.top)).rounded()
        } action: { _, value in scrollOffset = value }
        .task(id: image) {
            let swatch = try? await store.fetch(CoverTone.self, "coverTone", ["id": image])
            if !Task.isCancelled { tone = swatch }
        }
        .refreshable { await load(key) }
    }

    private func load(_ request: DetailKey) async {
        guard !Task.isCancelled, request == key else { return }
        let token = requests.begin(request)
        error = ""
        do {
            let loaded = try await store.fetch(CatalogPage.self, "catalog." + item.kind, ["id": item.id, "source": source])
            if requests.accepts(token, current: key) { page = loaded }
        } catch {
            if requests.accepts(token, current: key) { self.error = error.localizedDescription }
        }
    }

    private func remove(_ song: Song) {
        Task {
            do {
                if try await store.fetch(Bool.self, "catalog.remove",
                    ["source": source, "id": item.id, "keys": [song.id]]) { reload += 1 }
            } catch { store.report(error) }
        }
    }

    private func reorder(_ offsets: IndexSet, _ destination: Int) {
        guard let old = offsets.first, !moving else { return }
        let target = destination > old ? destination - 1 : destination
        guard old != target else { return }
        moving = true
        page?.songs.move(fromOffsets: offsets, toOffset: destination)
        Task {
            defer { moving = false; reload += 1 }
            do { try await store.request("catalog.move", ["source": source, "id": item.id, "from": old, "to": target]) }
            catch { store.report(error) }
        }
    }
}

private struct CatalogHeader: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.dynamicTypeSize) private var type
    let title: String
    let item: MusicItem
    let source: String
    let page: CatalogPage
    let cover: String
    @Binding var saved: Bool?
    @Binding var artistLink: MusicItem?
    @State private var changing = false
    @State private var adding = false
    @State private var create = false

    private var entity: MusicItem { page.entity ?? item }
    private var artist: String { entity.subtitle.nilIfEmpty ?? item.subtitle }
    private var year: Int { entity.year > 0 ? entity.year : item.year }
    private var path: String { "\(item.kind):\(item.id)" }
    private var tracks: [Song] { page.songs }
    private var byline: LocalizedStringKey {
        switch item.kind {
        case "album": "Album"
        case "artist": "Artist"
        case "playlist": "Playlist"
        default: "Similar Songs"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Artwork(cover: cover, size: item.kind == "artist" ? 178 : 222, radius: item.kind == "artist" ? 96 : 14,
                    seed: title, symbol: item.symbol)
                .shadow(color: .black.opacity(0.27), radius: 21, y: 12)
                .padding(.bottom, 14)
                .frame(maxWidth: .infinity)
            Text(verbatim: title).font(.sonara(28, .title, relativeTo: .title1))
                .foregroundStyle(.sonaraInk).lineLimit(3).minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 6) {
                Text(byline)
                if year > 0 { Text("·"); Text(verbatim: String(year)) }
            }
            .font(.sonara(13, .bold, relativeTo: .subheadline))
            .foregroundStyle(.sonaraMuted)
            if !artist.isEmpty && item.kind != "artist" {
                byArtist
            }
            if !tracks.isEmpty {
                actions.padding(.vertical, 8)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Songs").font(.sonara(18, .heading, relativeTo: .headline))
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    HStack(spacing: 5) {
                        Text("\(tracks.count) songs")
                        let duration = tracks.reduce(0) { $0 + $1.duration }
                        if duration > 0 { Text("·"); Text(verbatim: duration.clockText) }
                    }
                    .font(.sonara(12, .body, relativeTo: .footnote))
                    .foregroundStyle(.sonaraMuted)
                }
                .padding(.top, 5)
            }
        }
        .padding(.bottom, 5)
        .sheet(isPresented: $adding) { AddToPlaylist(songs: tracks) }
        .playlistName(isPresented: $create, source: source, keys: tracks.map(\.id))
    }

    @ViewBuilder private var byArtist: some View {
        if item.kind == "album", let song = tracks.first,
           !song.artistId.isEmpty && store.collection.ops.contains("artist") {
            let matching = store.library.cards.first { $0.kind == "artist" && $0.id == song.artistId }
            let target = matching ?? MusicItem(kind: "artist", id: song.artistId, title: artist,
                                             subtitle: "", cover: song.cover)
            Button {
                artistLink = target
            } label: {
                HStack(spacing: 8) {
                    Artwork(cover: target.cover.nilIfEmpty ?? cover, size: 31, radius: 16,
                            seed: artist, symbol: "music.microphone")
                    Text(verbatim: artist).font(.sonara(14, .heading)).foregroundStyle(.sonaraInk)
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.sonaraFaint)
                }
                .frame(minHeight: 40)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("album.artist")
        } else {
            Text(verbatim: artist).font(.sonara(14, .body)).foregroundStyle(.sonaraMuted)
        }
    }

    @ViewBuilder private var actions: some View {
        if type.isAccessibilitySize {
            actionButtons(stacked: true)
        } else {
            ViewThatFits(in: .horizontal) {
                actionButtons(stacked: false).fixedSize()
                actionButtons(stacked: true)
            }
        }
    }

    private func actionButtons(stacked: Bool) -> some View {
        let row = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) :
            AnyLayout(HStackLayout(spacing: 10))
        return GlassEffectContainer(spacing: 6) {
            row {
                Button { store.play(tracks, name: title, from: path) } label: {
                    Label("Play", systemImage: "play.fill").font(.sonara(14, .bold))
                }
                .buttonStyle(.glassProminent).tint(.sonaraInk).foregroundStyle(.sonaraGround)
                .buttonBorderShape(.capsule)
                .accessibilityIdentifier("list.play")
                HStack(spacing: 10) {
                    Button("Shuffle", systemImage: "shuffle") { store.play(tracks, shuffle: true, name: title, from: path) }
                        .accessibilityIdentifier("list.shuffle")
                    if let saved {
                        Button(saved ? "Remove from Favorites" : "Favorite", systemImage: saved ? "heart.fill" : "heart") {
                            toggle(!saved)
                        }
                        .foregroundStyle(saved ? Color.sonaraHeart : .sonaraInk)
                        .disabled(changing)
                        .accessibilityIdentifier("item.bookmark")
                        .accessibilityAddTraits(saved ? .isSelected : [])
                    }
                    Menu {
                        if store.collection.ops.contains("addToPlaylist") {
                            Button("Add to Playlist", systemImage: "text.badge.plus") { adding = true }
                        }
                        if store.collection.ops.contains("createPlaylist") {
                            Button("Save as Playlist", systemImage: "plus") { create = true }
                        }
                        if !store.connect.controlling {
                            Button("Play Last", systemImage: "text.append") {
                                store.command("appendList", ["keys": tracks.filter { !$0.unavailable }.map(\.id)])
                            }
                        }
                        Button("Play", systemImage: "play.fill") { store.play(tracks, name: title, from: path) }
                    } label: { Label("More Options", systemImage: "ellipsis") }
                    .accessibilityIdentifier("item.more")
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .foregroundStyle(.sonaraInk)
            }
        }
        .controlSize(.large)
    }

    private func toggle(_ value: Bool) {
        guard !changing else { return }
        changing = true
        Task {
            defer { changing = false }
            do {
                saved = try await store.fetch(Bool.self, "catalog.bookmark",
                    ["source": source, "kind": item.kind, "id": item.id, "value": value])
            } catch { store.report(error) }
        }
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
