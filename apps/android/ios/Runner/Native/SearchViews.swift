import SwiftUI

struct SearchView: View {
    @Environment(SonaraStore.self) private var store
    @State private var query = ""
    @State private var kind = "tracks"
    @State private var page = CatalogPage()
    @State private var cursor = CatalogCursor()
    @State private var requests = CatalogRequests<RequestKey>()
    @State private var trending: [String] = []
    @State private var suggestions: [String] = []
    @State private var loading = false
    @State private var loadingMore = false
    @State private var error: String?
    @State private var revision = 0
    @State private var selection: MusicItem?

    private struct RequestKey: Equatable {
        let term, scope, source, account: String
        let revision, library: Int
    }
    private var key: RequestKey {
        RequestKey(term: query.trimmed, scope: kind, source: store.collection.source,
                   account: store.collection.account, revision: revision,
                   library: store.collection.local ? store.libraryGeneration : 0)
    }
    private var kinds: [String] { store.collection.searchKinds }
    @FocusState private var active: Bool
    @Environment(\.dynamicTypeSize) private var type
    private var empty: Bool { query.trimmed.isEmpty }
    private var prompt: String {
        store.collection.local ? "Search songs, albums, artists and playlists".localized : store.collection.sourceName
    }

    var body: some View {
        GeometryReader { geo in
            let division = SonaraDivision.active(in: geo)
            let book = division?.axis == .horizontal ? division : nil
            let layout = book.map { AnyLayout(HStackLayout(alignment: .top, spacing: $0.gap)) }
                ?? AnyLayout(VStackLayout(spacing: 0))
            // Retain field identity and its keyboard focus across a fold.
            layout {
                searchControls
                    .frame(width: book?.first)
                searchContent
                    .frame(width: book?.second)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
        }
        .modifier(SonaraPageInsets())
        .background { LibraryBackdrop() }
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(item: $selection) { item in
            ItemDetail(item: item, source: store.collection.source)
        }
        .onDisappear { active = false; requests.invalidate() }
        .onChange(of: kinds, initial: true) { _, available in
            if !available.contains(kind) { kind = available.first ?? "tracks" }
        }
        .task(id: [store.collection.source, store.collection.account]) {
            let source = store.collection.source
            trending = []
            guard store.collection.ops.contains("hotSearches") else { return }
            if let items = try? await store.fetch([String].self, "catalog.hot", ["source": source]),
               !Task.isCancelled, store.collection.source == source {
                trending = items
            }
        }
        .task(id: key) { [request = key] in await search(request) }
        .task(id: key) { [request = key] in await suggest(request) }
    }

    private var searchControls: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.sonaraMuted)
                    TextField(text: $query, prompt: Text(verbatim: prompt)) { Text("Search") }
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .font(.sonara(15, .body)).submitLabel(.search)
                        .focused($active)
                        .onSubmit { remember() }
                        .accessibilityIdentifier("search.input")
                    if !query.isEmpty {
                        Button("Clear", systemImage: "xmark.circle.fill") { query = ""; active = true }
                            .labelStyle(.iconOnly)
                            .foregroundStyle(.sonaraFaint)
                            .accessibilityIdentifier("search.clear")
                    }
                }
                .padding(.horizontal, 18)
                .frame(minHeight: 50)
                .glassEffect(.regular.tint(Color.sonaraSurface.opacity(0.52)).interactive(), in: .capsule)
                .contentShape(.capsule)
                .onTapGesture { active = true }
                if !store.collection.local || !store.plugins.sources.isEmpty {
                    Button("Music Source", systemImage: store.collection.local ? "iphone" : "cloud") {
                        active = false
                        store.modal = .chooseSource
                    }
                    .buttonStyle(.glass).buttonBorderShape(.circle).labelStyle(.iconOnly)
                }
            }
            .padding(.horizontal, 16).padding(.top, 9).padding(.bottom, 8)
            .containerCornerOffset(.horizontal, sizeToFit: true)
            if !empty && kinds.count > 1 {
                SonaraTabs(items: kinds.map { .init(id: $0, label: scopeName($0)) },
                           selected: $kind, prefix: "search.scope", underline: true)
                    .padding(.bottom, 3)
            }
        }
    }

    @ViewBuilder private var searchContent: some View {
        if empty {
            history
        } else {
            List {
                Section {
                    if active && !suggestions.isEmpty {
                        ForEach(Array(suggestions.prefix(5).enumerated()), id: \.offset) { _, term in
                            Button { use(term) } label: {
                                Label(term, systemImage: "magnifyingglass").font(.sonara(14))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if let error {
                        LoadFailure(detail: error) { revision += 1 }
                    } else if loading {
                        ProgressView().frame(maxWidth: .infinity)
                    } else if !page.isEmpty || cursor.stalled {
                        results
                    } else {
                        ContentUnavailableView.search(text: query.trimmed)
                    }
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            .listStyle(.plain).scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
        }
    }

    @ViewBuilder private var history: some View {
        let collection = store.collection
        if trending.isEmpty && collection.queries.isEmpty && collection.hits.isEmpty {
            ContentUnavailableView {
                Label("Find Music", systemImage: "magnifyingglass")
            } description: {
                if kinds.isEmpty { Text("This source does not support search.") }
                else { Text("Search by song, artist or album.") }
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    if !collection.queries.isEmpty {
                        VStack(alignment: .leading, spacing: 11) {
                            ViewThatFits(in: .horizontal) {
                                HStack {
                                    heading("Recent Searches").fixedSize()
                                    Spacer()
                                    clearHistory.fixedSize()
                                }
                                VStack(alignment: .leading, spacing: 5) {
                                    heading("Recent Searches")
                                    clearHistory
                                }
                            }
                            terms(collection.queries)
                        }
                    }
                    if !collection.hits.isEmpty {
                        VStack(alignment: .leading, spacing: 16) {
                            heading("Recent Results")
                            let column = type.isAccessibilitySize ? GridItem(.flexible(minimum: 0)) :
                                GridItem(.adaptive(minimum: 155), spacing: 18)
                            LazyVGrid(columns: [column], spacing: 21) {
                                ForEach(collection.hits) { hit in
                                    resultLink(hit)
                                }
                            }
                        }
                    }
                    if !trending.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            heading("Trending")
                            terms(trending)
                        }
                    }
                }
                .padding(.horizontal, 21).padding(.vertical, 25)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private var clearHistory: some View {
        Button("Clear") { store.command("clearQueries") }
            .font(.sonara(13, .bold)).foregroundStyle(.sonaraMuted)
            .accessibilityIdentifier("search.clearHistory")
    }

    private func heading(_ name: LocalizedStringKey) -> some View {
        Text(name).font(.sonara(18, .heading, relativeTo: .title3))
            .foregroundStyle(.sonaraInk).accessibilityAddTraits(.isHeader)
    }

    private func use(_ value: String) {
        active = false
        query = value
        store.choose("remember", value)
    }

    private func terms(_ values: [String]) -> some View {
        GlassEffectContainer(spacing: 5) {
            SearchTermsLayout {
                ForEach(Array(values.enumerated()), id: \.offset) { _, term in
                    Button { use(term) } label: {
                        Text(verbatim: term).font(.sonara(13, .bold))
                            .foregroundStyle(.sonaraInk).lineLimit(1).padding(.horizontal, 3)
                    }
                    .buttonStyle(.glass).buttonBorderShape(.capsule)
                    .accessibilityIdentifier("search.term")
                }
            }
        }
    }

    private func resultLink(_ hit: SearchHit) -> some View {
        let item = hit.item
        let label = HStack(spacing: 9) {
            Artwork(cover: item.cover, size: 43, radius: item.kind == "artist" ? 22 : 8, seed: item.title)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: item.title).font(.sonara(14, .heading)).foregroundStyle(.sonaraInk)
                if !item.subtitle.isEmpty {
                    Text(verbatim: item.subtitle).font(.sonara(12, .body, relativeTo: .footnote))
                        .foregroundStyle(.sonaraMuted)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            Image(systemName: item.kind == "track" ? "music.note" : item.symbol)
                .font(.caption2.weight(.semibold)).foregroundStyle(.sonaraFaint)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        return Group {
            if let song = hit.song {
                Button { active = false; store.play([song]) } label: { label }
            } else {
                NavigationLink { ItemDetail(item: item, source: store.collection.source) } label: { label }
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Remove", systemImage: "minus.circle", role: .destructive) { store.choose("forgetHit", hit.id) }
        }
        .accessibilityIdentifier("search.hit." + item.kind)
    }

    @ViewBuilder private var results: some View {
        if !page.songs.isEmpty {
            AdaptivePlayButtons(songs: page.songs, name: query.trimmed).listRowSeparator(.hidden)
            ForEach(Array(page.songs.enumerated()), id: \.element.id) { index, song in
                SongRow(song: song, libraryStyle: true) {
                    remember(song: song)
                    store.play(page.songs, at: index, name: query.trimmed)
                }
            }
        }
        ForEach(page.cards, id: \.identity) { item in
            Button {
                remember(item: item)
                selection = item
            } label: {
                CardRow(item: item)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("item." + item.kind)
        }
        if page.more || cursor.stalled {
            Button {
                Task { [request = key] in await loadMore(request) }
            } label: {
                if loadingMore { ProgressView() }
                else if cursor.stalled { Text("Try Again") }
                else { Text("Load More") }
            }.disabled(loadingMore)
        }
    }

    private func scopeName(_ scope: String) -> LocalizedStringKey {
        switch scope {
        case "tracks": "Songs"
        case "albums": "Albums"
        case "artists": "Artists"
        case "playlists": "Playlists"
        default: "Shows"
        }
    }

    private func remember(song: Song? = nil, item: MusicItem? = nil) {
        active = false
        suggestions = []
        guard !query.trimmed.isEmpty else { return }
        var values = ["id": query.trimmed]
        if let song { values["track"] = song.id }
        if let item {
            values["item"] = item.id
            values["title"] = item.title
            values["kind"] = item.kind
            values["subtitle"] = item.subtitle
            values["cover"] = item.cover
        }
        store.command("remember", values)
    }

    private func search(_ request: RequestKey) async {
        guard !Task.isCancelled, key == request else { return }
        let token = requests.begin(request)
        page = CatalogPage()
        cursor = CatalogCursor()
        error = nil
        loading = !request.term.isEmpty
        loadingMore = false
        guard loading else { return }
        defer { if requests.accepts(token, current: key) { loading = false } }
        do {
            try await Task.sleep(for: .milliseconds(store.collection.local ? 110 : 380))
            guard requests.accepts(token, current: key) else { return }
            if store.collection.local && request.scope == "playlists" {
                let cards = store.library.cards.filter {
                    $0.kind == "playlist" && $0.title.localizedStandardContains(request.term)
                }
                cursor.append(CatalogPage(cards: cards), scope: request.scope, to: &page)
                return
            }
            let found = try await store.fetch(CatalogPage.self, "catalog.search", [
                "source": request.source, "id": request.term, "kind": request.scope
            ])
            guard requests.accepts(token, current: key) else { return }
            cursor.append(found, scope: request.scope, to: &page)
        } catch {
            if requests.accepts(token, current: key) { self.error = error.localizedDescription }
        }
    }

    private func loadMore(_ request: RequestKey) async {
        guard !loading, !loadingMore, request == key, page.more || cursor.stalled else { return }
        let token = requests.begin(request)
        loadingMore = true
        defer { if requests.accepts(token, current: key) { loadingMore = false } }
        do {
            let found = try await store.fetch(CatalogPage.self, "catalog.search", [
                "source": request.source, "id": request.term, "kind": request.scope,
                "offset": cursor.offset
            ])
            guard requests.accepts(token, current: key) else { return }
            cursor.append(found, scope: request.scope, to: &page)
        } catch {
            guard requests.accepts(token, current: key) else { return }
            cursor.stalled = true
            store.report(error)
        }
    }

    private func suggest(_ request: RequestKey) async {
        guard !Task.isCancelled, key == request else { return }
        suggestions = []
        guard !request.term.isEmpty, store.collection.ops.contains("suggest") else { return }
        do {
            try await Task.sleep(for: .milliseconds(210))
            let items = try await store.fetch([String].self, "catalog.suggest",
                                              ["id": request.term, "source": request.source])
            if !Task.isCancelled, key == request { suggestions = items }
        } catch { /* Suggestions are optional. Search remains available. */ }
    }
}

struct SourcePicker: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section {
                row("local", "On This Device".localized, "iphone")
                ForEach(store.plugins.sources) { source in
                    row(source.id, source.name, "cloud")
                }
            } footer: {
                Text("Switching sources changes the library and playback queue.")
            }
            NavigationLink { PluginCenter() } label: {
                Label("Manage Plugins", systemImage: "puzzlepiece.extension")
            }
        }
        .navigationTitle("Music Source")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ id: String, _ title: String, _ symbol: String) -> some View {
        Button {
            if id != store.collection.source { store.choose("source", id) }
            dismiss()
        } label: {
            HStack {
                Label(title, systemImage: symbol).foregroundStyle(.primary)
                Spacer()
                if store.collection.source == id { Image(systemName: "checkmark") }
            }.contentShape(Rectangle())
        }.accessibilityAddTraits(store.collection.source == id ? .isSelected : [])
    }
}

// Short search terms keep their natural widths, wrapping a complete capsule first.
private struct SearchTermsLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = arrange(width: bounds.width, subviews: subviews).frames
        for (view, frame) in zip(subviews, frames) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
        var frames: [CGRect] = []
        var x = CGFloat.zero, y = CGFloat.zero, bottom = CGFloat.zero, right = CGFloat.zero
        for view in subviews {
            var size = view.sizeThatFits(.unspecified)
            size.width = min(width, size.width)
            if x > 0 && x + size.width > width { x = 0; y = bottom + 10 }
            frames.append(CGRect(x: x, y: y, width: size.width, height: size.height))
            right = max(right, x + size.width)
            bottom = max(bottom, y + size.height)
            x += size.width + 9
        }
        return (CGSize(width: width.isFinite ? width : right, height: bottom), frames)
    }
}
