import SwiftUI

struct Greeting: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.locale) private var locale

    var body: some View {
        let c = store.collection
        let eastAsian = ["zh", "ja"].contains(locale.language.languageCode?.identifier ?? "")
        let greeting = c.greeting + (c.account.isEmpty ? "" : (eastAsian ? "，" : ", ") + c.account)
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: c.date).font(.sonara(15, .bold)).foregroundStyle(.sonaraFaint)
                Text(verbatim: greeting.isEmpty ? "Sonara" : greeting)
                    .font(.sonara(30, .title, relativeTo: .largeTitle))
                    .lineLimit(2).minimumScaleFactor(0.7)
            }.accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            GlassEffectContainer(spacing: 7) {
                HStack(spacing: 9) {
                    if !c.local || !store.plugins.sources.isEmpty {
                        Button("Music Source", systemImage: c.local ? "iphone" : "cloud") { store.modal = .chooseSource }
                    }
                    Button("Sonara Connect", systemImage: "hifispeaker.2") { store.modal = .connect }
                        .accessibilityIdentifier("open.connect")
                    if c.local { ImportMenu() }
                }.buttonStyle(.glass).buttonBorderShape(.circle).labelStyle(.iconOnly)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 6)
        .containerCornerOffset(.horizontal, sizeToFit: true)
        .foregroundStyle(.sonaraInk)
    }
}

struct HomeView: View {
    @Environment(SonaraStore.self) private var store

    var body: some View {
        Group {
            if !store.collection.local {
                SourceHome()
            } else if store.library.songs.isEmpty {
                VStack {
                    Greeting()
                    WelcomeView()
                }
            } else {
                SonaraFeed(spacing: 29) {
                    Greeting()
                    if !store.recents.isEmpty {
                        Shelf(title: "Recently Played", songs: store.recents, kind: "recents")
                    }
                    if !store.favorites.isEmpty {
                        Shelf(title: "Favorites", songs: store.favorites, kind: "liked")
                    }
                } secondary: {
                    let albums = recentAlbums
                    if !albums.isEmpty { ItemShelf(title: "Recently Added", cards: albums) }
                    let playlists = store.library.cards.filter { $0.kind == "playlist" }
                    if !playlists.isEmpty { ItemShelf(title: "Playlists", cards: playlists) }
                    HomePluginActions()
                    VStack(alignment: .leading, spacing: 12) {
                        NavigationLink {
                            SongList(kind: "all", title: "Songs".localized)
                        } label: { HeaderLink(title: "Songs") }.buttonStyle(.plain)
                        PlayButtons(songs: store.library.songs, name: "Songs".localized)
                        ForEach(Array(store.library.songs.prefix(10).enumerated()), id: \.offset) { i, song in
                            SongRow(song: song) { store.play(store.library.songs, at: i) }
                        }
                    }.padding(.horizontal, 18)
                }
                .refreshable { _ = try? await store.request("rescan") }
            }
        }
        .modifier(SonaraPageInsets())
        .background { LibraryBackdrop() }
        .toolbar(.hidden, for: .navigationBar)
        .id(store.collection.source)
    }

    private var recentAlbums: [MusicItem] {
        let albums = store.library.cards.filter { $0.kind == "album" }
        var times: [String: Int64] = [:]
        for song in store.library.songs { times[song.albumId] = max(times[song.albumId] ?? 0, song.added) }
        return albums.sorted { times[$0.id, default: 0] > times[$1.id, default: 0] }
    }
}

struct WelcomeView: View {
    @Environment(SonaraStore.self) private var store

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 23) {
                    if store.collection.scanning || store.library.loading {
                        ProgressView("Scanning Music…")
                        if store.collection.scanCount > 0 { Text("\(store.collection.scanCount) songs") }
                    } else {
                        Text("Your Library Is Empty")
                            .font(.sonara(28, .title, relativeTo: .title1)).multilineTextAlignment(.center)
                            .foregroundStyle(.sonaraInk)
                        GlassEffectContainer(spacing: 6) {
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 10) { actions }.fixedSize()
                                VStack(spacing: 12) { actions }
                            }
                        }
                        ImportButton(.music, "Import Music", "music.note")
                            .font(.sonara(14, .bold)).foregroundStyle(.sonaraMuted)
                            .accessibilityIdentifier("import.music")
                        HomePluginActions()
                    }
                }
                .frame(maxWidth: .infinity, minHeight: max(180, geo.size.height * 0.94))
                .padding(.horizontal, 16)
            }.refreshable { _ = try? await store.request("rescan") }
        }
    }

    @ViewBuilder private var actions: some View {
        ImportButton(.folder, "Add Music Folder", "folder")
            .labelStyle(.titleOnly).buttonStyle(.glassProminent)
            .tint(.sonaraInk).foregroundStyle(.sonaraGround)
            .font(.sonara(14, .bold)).controlSize(.large)
            .accessibilityIdentifier("import.folder")
        Button("Add a Music Source") { store.modal = .plugins }
            .font(.sonara(14, .bold)).controlSize(.large)
            .buttonStyle(.glass)
            .foregroundStyle(.sonaraInk)
            .accessibilityIdentifier("import.plugin")
    }
}

struct LibraryView: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.horizontalSizeClass) private var horizontalSize
    @State private var toolsWidth: CGFloat = 92
    @State private var section = "albums"
    @State private var sort = "added"
    @State private var descending = false
    @State private var albumOrder = "release"
    @State private var albumReverse = false
    @State private var playlistScope = "all"
    @State private var create = false
    @State private var shortcut: String?
    @State private var openShortcut = false

    private var lib: Library { store.library }
    private var choices: [SonaraTabs.Choice] {
        var items: [SonaraTabs.Choice] = [
            .init(id: "songs", label: "Songs", count: lib.songs.count),
            .init(id: "albums", label: "Albums", count: albums.count),
            .init(id: "playlists", label: "Playlists", count: playlists.count),
            .init(id: "artists", label: "Artists", count: artists.count)
        ]
        if store.collection.local {
            items.append(.init(id: "folders", label: "Folders", count: Set(lib.songs.map(\.folder)).count))
        }
        return items
    }
    private var albums: [MusicItem] { lib.cards.filter { $0.kind == "album" } }
    private var artists: [MusicItem] { lib.cards.filter { $0.kind == "artist" } }
    private var playlists: [MusicItem] { lib.cards.filter { $0.kind == "playlist" } }

    var body: some View {
        GeometryReader { geometry in
            let book = SonaraDivision.book(in: geometry)
            let centered = horizontalSize == .regular && geometry.size.width >= 560
            if let book, ["songs", "folders", "artists"].contains(section) {
                HStack(alignment: .top, spacing: book.gap) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            SonaraHeading(title: "Library")
                            SonaraTabs(items: choices, selected: $section, prefix: "library")
                            controls(centered: false)
                            libraryMenu.padding(.horizontal, 16)
                            if !lib.error.isEmpty { Text(verbatim: lib.error).font(.footnote) }
                        }
                    }.frame(width: book.first)
                    Group {
                        switch section {
                        case "songs": LibrarySongs(sort: sort, reverse: descending)
                        case "artists": LibraryArtists(artists: artists)
                        default: FolderList()
                        }
                    }.frame(width: book.second)
                }
            } else {
                page(centered: centered, firstPane: book?.first)
            }

        }
        .modifier(SonaraPageInsets())
        .background { LibraryBackdrop() }
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: store.collection.defaultTab, initial: true) { _, value in section = value }
        .onChange(of: store.collection.source) { _, _ in section = store.collection.defaultTab }
        .navigationDestination(isPresented: $openShortcut) {
            if shortcut == "favorites" { SongList(kind: "liked", title: "Favorites".localized) }
            else if shortcut == "recents" { SongList(kind: "recents", title: "Recently Played".localized) }
            else { SongList(kind: "all", title: "Songs".localized) }
        }
        .playlistName(isPresented: $create, source: store.collection.source)
    }

    private func page(centered: Bool, firstPane: CGFloat?) -> some View {
        VStack(spacing: 0) {
            if store.collection.local && lib.songs.isEmpty && lib.cards.isEmpty {
                WelcomeView()
            } else {
                SonaraTabs(items: choices, selected: $section, prefix: "library", centered: centered)
                    .frame(width: firstPane)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
                HStack(spacing: 0) {
                    HStack(spacing: 0) { controls(centered: centered) }
                        .frame(maxWidth: firstPane ?? .infinity, alignment: .leading)
                    if firstPane != nil { Spacer(minLength: 0) }
                    HStack(spacing: 6) {
                        if section == "playlists", store.collection.ops.contains("createPlaylist") {
                            Button("New Playlist", systemImage: "plus") { create = true }
                                .buttonStyle(.glass).font(.sonara(12, .bold)).controlSize(.small).fixedSize()
                                .accessibilityIdentifier("playlist.create")
                        }
                        libraryMenu
                    }
                    .fixedSize().padding(.trailing, 10)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { toolsWidth = $0 }
                }
                // Mirror the trailing tools only within the available content
                // area. In book pose the first pane owns both rows instead.
                .padding(.leading, centered && firstPane == nil ? toolsWidth : 0)
                .frame(minHeight: 44)
                if !lib.error.isEmpty { Text(verbatim: lib.error).font(.footnote).foregroundStyle(.secondary) }
                if lib.loading && lib.cards.isEmpty && lib.songs.isEmpty {
                    Spacer()
                    ProgressView()
                    Spacer()
                } else {
                    switch section {
                    case "songs":
                        LibrarySongs(sort: sort, reverse: descending)
                    case "playlists":
                        let filtered = playlists.filter { playlistScope == "all" || $0.editable == (playlistScope == "mine") }
                        LibraryGrid(cards: filtered, kind: "playlist")
                    case "artists":
                        LibraryArtists(artists: artists)
                    case "folders":
                        FolderList()
                    default:
                        LibraryGrid(cards: sortedAlbums, kind: "album")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder private func controls(centered: Bool) -> some View {
        switch section {
        case "songs":
            SonaraTabs(items: [
                .init(id: "added", label: "Date Added"),
                .init(id: "title", label: sort == "title" && descending ? "Title Z–A" : "Title A–Z"),
                .init(id: "artist", label: sort == "artist" && descending ? "Artist Z–A" : "Artist A–Z"),
                .init(id: "album", label: sort == "album" && descending ? "Album Z–A" : "Album A–Z")
            ], selected: Binding(get: { sort }, set: { sort = $0; descending = false }),
                prefix: "sort", underline: true, centered: centered, selectAgain: { _ in descending.toggle() })
        case "albums":
            SonaraTabs(items: [
                .init(id: "title", label: albumOrder == "title" && albumReverse ? "Title Z–A" : "Title A–Z"),
                .init(id: "release", label: "Release Date")
            ], selected: Binding(get: { albumOrder }, set: { albumOrder = $0; albumReverse = false }),
                prefix: "sort", underline: true, centered: centered, selectAgain: { _ in albumReverse.toggle() })
        case "playlists":
            SonaraTabs(items: [
                .init(id: "all", label: "All"),
                .init(id: "mine", label: "Created"),
                .init(id: "saved", label: "Saved")
            ], selected: $playlistScope, prefix: "scope", underline: true, centered: centered)
        default: EmptyView()
        }
    }

    private var sortedAlbums: [MusicItem] {
        let sorted = albums.sorted { a, b in
            if albumOrder == "release", a.year != b.year { return a.year > b.year }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
        return albumReverse ? sorted.reversed() : sorted
    }

    private func show(_ kind: String) {
        shortcut = kind
        openShortcut = true
    }

    private var libraryMenu: some View {
        HStack(spacing: 6) {
            Menu {
                Button("Favorites", systemImage: "heart") { show("favorites") }
                Button("Recently Played", systemImage: "clock") { show("recents") }
                Button("Select Songs", systemImage: "checkmark.circle") { show("songs") }
                Divider()
                Button("Music Source", systemImage: "music.note.house") { store.modal = .chooseSource }
                Button("Sonara Connect", systemImage: "hifispeaker.2") { store.modal = .connect }
            } label: { Label("More Options", systemImage: "ellipsis") }
                .accessibilityIdentifier("library.options")
            ImportMenu()
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .labelStyle(.iconOnly)
        .controlSize(.regular)
        .foregroundStyle(.sonaraInk)
    }
}

// Fit whole tiles on each side of an active vertical fold. The row stays
// lazy and in reading order, even when a side tab bar offsets the fold.
struct LibraryGridMetrics {
    struct Column { let width: CGFloat, spacing: CGFloat }
    private(set) var columns: [Column] = []
    private(set) var leading: CGFloat = 16
    private(set) var trailing: CGFloat = 16
    var items: [GridItem] { columns.map { GridItem(.fixed($0.width), spacing: $0.spacing, alignment: .top) } }

    init(in proxy: GeometryProxy, accessible: Bool) {
        self.init(width: proxy.size.width, accessible: accessible, division: .active(in: proxy),
                  preferEven: SonaraDivision.prefersEvenColumns(in: proxy))
    }

    init(width: CGFloat, accessible: Bool, division: SonaraDivision?, preferEven: Bool = false) {
        func append(width: CGFloat, minimum: Int, even: Bool = false, lastGap: CGFloat = 16) {
            var count = accessible ? 1 : max(minimum, Int((width + 20) / 170))
            if even && count > 2 && !count.isMultiple(of: 2) { count -= 1 }
            let size = max(1, (width - CGFloat(count - 1) * 16) / CGFloat(count))
            for i in 0..<count {
                columns.append(Column(width: size, spacing: i == count - 1 ? lastGap : 16))
            }
        }
        if let division, division.axis == .horizontal, min(division.first, division.second) >= 145 {
            // Side bars leave unequal panes. Center matching tiles within
            // each pane, distributing spare space around the wider one.
            let pane = min(division.first, division.second)
            let before = (division.first - pane) / 2
            let after = (division.second - pane) / 2
            leading += before
            trailing += after
            append(width: pane - 16, minimum: 1, lastGap: division.gap + before + after)
            append(width: pane - 16, minimum: 1)
        } else {
            append(width: width - 32, minimum: width >= 294 ? 2 : 1, even: preferEven)
        }
    }
}

private struct LibraryGrid: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.dynamicTypeSize) private var textSize
    let cards: [MusicItem]
    let kind: String

    var body: some View {
        GeometryReader { geo in
            let metrics = LibraryGridMetrics(in: geo, accessible: textSize.isAccessibilitySize)
            ScrollView {
                if cards.isEmpty {
                    VStack(spacing: 22) {
                        Text(kind == "album" ? "No Albums Yet" : "No Playlists Yet")
                            .font(.sonara(26, .title, relativeTo: .title1))
                        Button("Search") { store.tab = .search }.buttonStyle(.glass)
                    }
                    .frame(maxWidth: .infinity, minHeight: max(80, geo.size.height * 0.7))
                } else {
                    LazyVGrid(columns: metrics.items, alignment: .leading, spacing: 24) {
                        ForEach(Array(cards.enumerated()), id: \.offset) { index, item in
                            ItemLink(item: item, source: store.collection.source,
                                     size: metrics.columns[index % metrics.columns.count].width)
                        }
                    }
                    .padding(.leading, metrics.leading).padding(.trailing, metrics.trailing)
                    .padding(.top, 14).padding(.bottom, 30)
                }
            }
            .refreshable { _ = try? await store.request("rescan") }
        }
    }
}

private struct LibraryArtists: View {
    @Environment(SonaraStore.self) private var store
    let artists: [MusicItem]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(Array(artists.enumerated()), id: \.offset) { _, artist in
                    ItemLink(item: artist, source: store.collection.source)
                }
            }.padding(.horizontal, 16).padding(.bottom, 24)
        }
        .refreshable { _ = try? await store.request("rescan") }
        .overlay {
            if artists.isEmpty { Text("No Artists Yet").font(.sonara(25, .title, relativeTo: .title1)) }
        }
    }
}

private struct SongOrdering {
    struct SectionInfo: Identifiable {
        let id: String
        let title: String
        let indexLabel: String?
        var rows: Range<Int>
    }
    var songs: [Song] = []
    var sections: [SectionInfo] = []

    init() {}

    init(songs: [Song], by sort: String, reverse: Bool, locale: Locale) {
        func field(_ s: Song) -> String {
            switch sort {
            case "artist": s.artist
            case "album": s.album
            default: s.title
            }
        }
        var sorted = songs
        if sort == "added" {
            sorted.sort { $0.added > $1.added }
        } else {
            sorted.sort {
                let order = field($0).localizedStandardCompare(field($1))
                if order == .orderedSame { return $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                return order == .orderedAscending
            }
        }
        if reverse { sorted.reverse() }
        self.songs = sorted
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate("yMMMM")
        let calendar = Calendar.autoupdatingCurrent
        var seen = Set<String>()
        for index in sorted.indices {
            let item = sorted[index]
            let header: String
            let key: String
            if sort == "added" {
                let date = Date(timeIntervalSince1970: Double(max(0, item.added)) / 1000)
                header = item.added > 0 ? formatter.string(from: date) : "Earlier".localized
                key = item.added > 0 ? String(calendar.component(.year, from: date)) : "#"
            } else {
                let first = field(item).trimmed.prefix(1).uppercased(with: locale)
                key = first.first?.isLetter == true ? first : "#"
                header = key
            }
            if sections.last?.title == header {
                let i = sections.count - 1
                sections[i].rows = sections[i].rows.lowerBound..<(index + 1)
            } else {
                let showIndex = seen.insert(key).inserted
                sections.append(SectionInfo(id: "\(header)-\(index)", title: header,
                                            indexLabel: showIndex ? key : nil, rows: index..<(index + 1)))
            }
        }
    }
}

private struct LibrarySongs: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.locale) private var locale
    let sort: String
    let reverse: Bool
    @State private var ordered = SongOrdering()
    @State private var pending = true

    var body: some View {
        List {
            if !ordered.songs.isEmpty {
                PlayButtons(songs: ordered.songs, name: "Songs".localized)
                    .listRowSeparator(.hidden).listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 12, trailing: 12))
            }
            ForEach(ordered.sections) { section in
                Section {
                    ForEach(section.rows, id: \.self) { i in
                        if ordered.songs.indices.contains(i) {
                            SongRow(song: ordered.songs[i], number: i + 1, libraryStyle: true) {
                                store.play(ordered.songs, at: i, name: "Songs".localized)
                            }
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 3, leading: 15, bottom: 3, trailing: 20))
                        }
                    }
                } header: {
                    HStack {
                        Text(verbatim: section.title)
                        Spacer()
                        Text("\(section.rows.count) songs")
                    }.font(.sonara(12, .bold, relativeTo: .caption1))
                        .foregroundStyle(.sonaraFaint)
                        .padding(.trailing, 6).textCase(nil)
                }.sectionIndexLabel(section.indexLabel)
            }
        }
        .listStyle(.plain)
        .listSectionIndexVisibility(ordered.sections.count > 3 ? .visible : .hidden)
        .scrollContentBackground(.hidden)
        .refreshable { _ = try? await store.request("rescan") }
        .overlay {
            if pending { ProgressView() }
            else if ordered.songs.isEmpty { Text("No Songs").font(.sonara(25, .title, relativeTo: .title1)) }
        }
        .task(id: "\(store.libraryGeneration):\(sort):\(reverse):\(locale.identifier)") {
            let songs = store.library.songs
            let currentLocale = locale
            pending = true
            let next = await Task.detached(priority: .userInitiated) {
                SongOrdering(songs: songs, by: sort, reverse: reverse, locale: currentLocale)
            }.value
            if !Task.isCancelled {
                ordered = next
                pending = false
            }
        }
    }
}

func cardName(_ kind: String) -> LocalizedStringKey {
    switch kind { case "album": "Albums"; case "artist": "Artists"; default: "Playlists" }
}

func cardSymbol(_ kind: String) -> String {
    switch kind { case "album": "opticaldisc"; case "artist": "music.microphone"; default: "music.note.list" }
}

struct FolderList: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let folders = Dictionary(grouping: store.library.songs, by: \.folder)
        ScrollView {
            LazyVStack(spacing: 11) {
                ForEach(folders.keys.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }), id: \.self) { key in
                    let group = folders[key] ?? []
                    let title = key.isEmpty ? "Sonara" : (key as NSString).lastPathComponent
                    let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                    layout {
                        NavigationLink { SongList(kind: "folder", title: title, folder: key) } label: {
                            CardRow(item: MusicItem(kind: "folder", id: key, title: title, subtitle: "",
                                cover: group.first(where: { !$0.cover.isEmpty })?.cover ?? "", count: group.count))
                        }.buttonStyle(.plain)
                        HStack(spacing: 8) {
                            Button("Play") { store.play(group, name: title) }
                                .buttonStyle(.glassProminent).tint(store.appearance.brand(scheme))
                            Button("Shuffle") { store.play(group, shuffle: true, name: title) }.buttonStyle(.glass)
                        }.controlSize(.small).fixedSize().font(.sonara(13, .bold))
                    }
                    .padding(13).modifier(GlassPanel(radius: 16))
                }
            }.padding(.horizontal, 16).padding(.vertical, 12)
        }
        .refreshable { _ = try? await store.request("rescan") }
        .overlay {
            if folders.isEmpty {
                ContentUnavailableView {
                    Label("No Folders", systemImage: "folder")
                } actions: { ImportButton(.folder, "Import Folder", "folder.badge.plus").buttonStyle(.glass) }
            }
        }
    }
}
