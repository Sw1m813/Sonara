import SwiftUI

struct HomePluginActions: View {
    @Environment(SonaraStore.self) private var store

    var body: some View {
        if let message = store.plugins.banner { card(message) }
        ForEach(store.plugins.cards) { item in card(item) }
    }

    private func card(_ item: Plugins.Action) -> some View {
        Button {
            store.command("plugin.action", ["id": item.plugin, "value": item.action])
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "puzzlepiece.extension.fill").font(.title2).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: item.title).font(.headline)
                    if !item.subtitle.isEmpty {
                        Text(verbatim: item.subtitle).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }
            .padding(16).modifier(GlassPanel(radius: 16))
        }
        .buttonStyle(.plain)
        .disabled(item.action.isEmpty)
        .padding(.horizontal, 20)
    }
}

struct SourceHome: View {
    @Environment(SonaraStore.self) private var store
    @State private var browse = false
    @State private var route = ""
    @State private var content = BrowsePage()
    @State private var failure: String?
    @State private var loading = false
    @State private var reload = 0
    @State private var requests = CatalogRequests<BrowseKey>()

    private var canBrowse: Bool { store.collection.ops.contains("browse") }
    private var canHome: Bool { store.collection.ops.contains("home") }
    private var home: Bool { canHome && (!canBrowse || !browse) }

    private struct BrowseKey: Equatable {
        let source, account, route: String
        let home, canBrowse: Bool
        let reload: Int
    }

    private var key: BrowseKey {
        BrowseKey(source: store.collection.source, account: store.collection.account, route: route,
                  home: home, canBrowse: canBrowse, reload: reload)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                Greeting()
                if canHome && canBrowse {
                    Picker("Discover", selection: $browse) {
                        Text("For You").tag(false)
                        Text("Browse").tag(true)
                    }
                    .pickerStyle(.segmented).padding(.horizontal, 20)
                    .onChange(of: browse) { _, _ in route = "" }
                }
                HomePluginActions()
                if !content.tabs.isEmpty { choices(content.tabs) }
                if !content.filters.isEmpty {
                    ScrollView(.horizontal) {
                        HStack(spacing: 10) {
                            ForEach(Array(content.filters.enumerated()), id: \.offset) { _, row in
                                if let first = row.first {
                                    Menu {
                                        ForEach(Array(row.enumerated()), id: \.offset) { _, choice in
                                            Button {
                                                route = choice.page
                                            } label: {
                                                if choice.selected { Label(choice.title, systemImage: "checkmark") }
                                                else { Text(verbatim: choice.title) }
                                            }
                                        }
                                    } label: {
                                        HStack {
                                            Text(verbatim: (row.first(where: \.selected) ?? first).title)
                                            Image(systemName: "chevron.up.chevron.down").font(.caption)
                                        }
                                    }.buttonStyle(.glass)
                                }
                            }
                        }.padding(.horizontal, 20)
                    }.scrollIndicators(.hidden)
                }
                if loading {
                    ProgressView().frame(maxWidth: .infinity).padding()
                } else if let failure {
                    LoadFailure(detail: failure) { reload += 1 }
                } else if content.sections.allSatisfy(\.isEmpty) {
                    fallback
                } else {
                    ForEach(Array(content.sections.enumerated()), id: \.offset) { _, section in
                        if !section.cards.isEmpty {
                            ItemShelf(title: "\(section.title)", cards: section.cards)
                        }
                        if !section.songs.isEmpty {
                            DiscoverySongs(page: section)
                        }
                    }
                }
            }.padding(.vertical, 12)
        }
        .refreshable { await load(key) }
        .onChange(of: [store.collection.source, store.collection.account]) { _, _ in
            requests.invalidate()
            route = ""
            content = BrowsePage()
            reload += 1
        }
        .task(id: key) { [request = key] in await load(request) }
        .onDisappear { requests.invalidate() }
    }

    private func choices(_ values: [BrowsePage.Choice]) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 12) {
                ForEach(Array(values.enumerated()), id: \.offset) { _, choice in
                    Button(choice.title) { route = choice.page }
                        .buttonStyle(.glass).buttonBorderShape(.capsule)
                        .tint(choice.selected ? Color.accentColor : .secondary)
                        .accessibilityAddTraits(choice.selected ? .isSelected : [])
                }
            }.padding(.horizontal, 20)
        }.scrollIndicators(.hidden)
    }

    @ViewBuilder private var fallback: some View {
        if !store.library.songs.isEmpty {
            DiscoverySongs(page: CatalogPage(title: "Songs".localized, songs: store.library.songs))
        } else if !store.library.cards.isEmpty {
            ItemShelf(title: "Library", cards: store.library.cards)
        } else {
            ContentUnavailableView {
                Label(store.collection.sourceName, systemImage: "music.note")
            } description: {
                Text("Search this source or check its account and settings.")
            } actions: {
                Button("Search") { store.tab = .search }.buttonStyle(.glassProminent)
                Button("Manage Plugins") { store.modal = .plugins }.buttonStyle(.glass)
            }
        }
    }

    private func load(_ request: BrowseKey) async {
        guard !Task.isCancelled, request == key else { return }
        let token = requests.begin(request)
        guard canHome || canBrowse else {
            content = BrowsePage()
            loading = false
            failure = nil
            return
        }
        loading = true
        failure = nil
        defer { if requests.accepts(token, current: key) { loading = false } }
        do {
            let incoming = try await store.fetch(BrowsePage.self, "catalog.browse", [
                "source": request.source, "id": request.route, "home": request.home
            ])
            if requests.accepts(token, current: key) { content = incoming }
        } catch { if requests.accepts(token, current: key) { failure = error.localizedDescription } }
    }
}

private struct DiscoverySongs: View {
    @Environment(SonaraStore.self) private var store
    let page: CatalogPage
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if page.songs.count > 6 {
                NavigationLink {
                    List {
                        AdaptivePlayButtons(songs: page.songs, name: page.title)
                        rows(page.songs.count)
                    }.listStyle(.plain).navigationTitle(page.title)
                } label: { HeaderLink(title: "\(page.title)") }
            } else if !page.title.isEmpty {
                Text(verbatim: page.title).font(.title2.bold())
            }
            if !page.subtitle.isEmpty { Text(verbatim: page.subtitle).font(.subheadline).foregroundStyle(.secondary) }
            if UIDevice.current.userInterfaceIdiom == .pad {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 28)],
                          alignment: .leading, spacing: 12) { rows(6) }
            } else {
                rows(6)
            }
        }.padding(.horizontal, 20)
    }

    private func rows(_ count: Int) -> some View {
        ForEach(Array(page.songs.prefix(count).enumerated()), id: \.offset) { index, song in
            SongRow(song: song) { store.play(page.songs, at: index, name: page.title) }
        }
    }
}

struct CommentsView: View {
    @Environment(SonaraStore.self) private var store
    let song: Song

    var body: some View {
        SongComments(song: song).id([song.source, song.id, store.collection.account])
    }
}

private struct SongComments: View {
    @Environment(SonaraStore.self) private var store
    let song: Song
    @State private var content = CommentsPage()
    @State private var cursor = CatalogCursor()
    @State private var requests = CatalogRequests<String>()
    @State private var displayedSort = ""
    @State private var liking = Set<String>()
    @State private var revision = 0
    @State private var sort = "hot"
    @State private var writing = ""
    @State private var replying: CommentsPage.Comment?
    @State private var loading = false
    @State private var sending = false
    @State private var failure: String?
    @FocusState private var focused: Bool
    private var canPost: Bool { store.collection.ops.contains("postComment") }
    private var query: [String: Any] { ["source": song.source, "id": song.id] }

    var body: some View {
        List {
            Picker("Sort", selection: $sort) {
                Text("Popular").tag("hot")
                Text("Newest").tag("new")
            }.pickerStyle(.segmented).listRowSeparator(.hidden)
            if displayedSort == sort {
                ForEach(content.comments) { row in comment(row) }
                if let failure {
                    LoadFailure(detail: failure) { Task { await load() } }
                } else if !loading {
                    if cursor.stalled {
                        Button("Try Again") { Task { await load(next: true) } }
                    } else if content.more {
                        Button("Load More") { Task { await load(next: true) } }
                    } else if content.comments.isEmpty {
                        ContentUnavailableView("No Comments", systemImage: "bubble.left")
                    }
                }
            }
            if loading { ProgressView().frame(maxWidth: .infinity) }
        }
        .listStyle(.plain)
        .navigationTitle("Comments")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaBar(edge: .bottom) {
            if canPost { editor }
        }
        .task(id: sort) { await load() }
        .refreshable { await load() }
        .onDisappear { requests.invalidate(); revision &+= 1 }
    }

    private func comment(_ row: CommentsPage.Comment) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Artwork(cover: row.avatar, size: 36, radius: 18, seed: row.author, symbol: "person.fill")
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: row.author).font(.subheadline.bold())
                if !row.reply.isEmpty {
                    Text(verbatim: row.reply).font(.footnote).foregroundStyle(.secondary)
                        .padding(9).background(.quaternary, in: .rect(cornerRadius: 10))
                }
                Text(verbatim: row.text).textSelection(.enabled)
                ViewThatFits(in: .horizontal) {
                    HStack {
                        timestamp(row).fixedSize()
                        Spacer(minLength: 8)
                        actions(row).fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        timestamp(row)
                        actions(row)
                    }
                }.font(.caption).buttonStyle(.borderless)
            }
        }.padding(.vertical, 5)
    }

    @ViewBuilder private func timestamp(_ row: CommentsPage.Comment) -> some View {
        if row.time > 0 {
            let time = Double(row.time) / (row.time > 100_000_000_000 ? 1000 : 1)
            Text(Date(timeIntervalSince1970: time), style: .relative).foregroundStyle(.secondary)
        }
    }

    private func actions(_ row: CommentsPage.Comment) -> some View {
        HStack(spacing: 16) {
            if canPost {
                Button("Reply") { replying = row; focused = true }.disabled(sending)
            }
            Button {
                Task { await like(row) }
            } label: {
                Label(row.likes.formatted(), systemImage: row.liked ? "heart.fill" : "heart")
            }.disabled(!store.collection.ops.contains("likeComment") || liking.contains(row.id))
        }
    }

    private var editor: some View {
        VStack(spacing: 6) {
            if let replying {
                HStack {
                    Text(verbatim: replying.author).font(.footnote).lineLimit(1)
                    Spacer()
                    Button("Cancel Reply", systemImage: "xmark.circle.fill") { self.replying = nil }.labelStyle(.iconOnly)
                }
            }
            HStack {
                TextField("Add a Comment", text: $writing, axis: .vertical)
                    .focused($focused).lineLimit(1...4).padding(.horizontal, 16).padding(.vertical, 12)
                    .glassEffect(in: .rect(cornerRadius: 22))
                Button("Send", systemImage: "arrow.up") { Task { await post() } }
                    .labelStyle(.iconOnly).buttonStyle(.glassProminent).buttonBorderShape(.circle).controlSize(.large)
                    .disabled(writing.trimmed.isEmpty || sending)
            }
        }.disabled(sending).padding(.horizontal).padding(.bottom, 6)
    }

    private func like(_ row: CommentsPage.Comment) async {
        guard liking.insert(row.id).inserted else { return }
        let current = revision
        defer { liking.remove(row.id) }
        var args = query
        args["comment"] = row.id
        args["value"] = !row.liked
        do {
            try await store.request("catalog.likeComment", args)
            guard current == revision, displayedSort == sort else { return }
            if let i = content.comments.firstIndex(where: { $0.id == row.id }), content.comments[i].liked == row.liked {
                content.comments[i].liked.toggle()
                content.comments[i].likes = max(0, row.likes + (row.liked ? -1 : 1))
            }
        } catch { if current == revision { store.report(error) } }
    }

    private func post() async {
        guard !sending, !writing.trimmed.isEmpty else { return }
        var args = query
        args["text"] = writing.trimmed
        args["reply"] = replying?.id ?? ""
        sending = true
        defer { sending = false }
        do {
            try await store.request("catalog.post", args)
            writing = ""
            replying = nil
            focused = false
            if sort == "new" { await load() } else { sort = "new" }
        } catch { store.report(error) }
    }

    private func load(next: Bool = false) async {
        guard !Task.isCancelled else { return }
        if next {
            guard !loading, displayedSort == sort, content.more || cursor.stalled else { return }
        } else {
            revision &+= 1
            if displayedSort != sort {
                content = CommentsPage()
                cursor = CatalogCursor()
                displayedSort = sort
            }
        }
        let current = sort
        let token = requests.begin(current)
        var args = query
        args["sort"] = current
        args["offset"] = next ? cursor.offset : 0
        failure = nil
        loading = true
        defer { if requests.accepts(token, current: sort) { loading = false } }
        do {
            let page = try await store.fetch(CommentsPage.self, "catalog.comments", args)
            guard requests.accepts(token, current: sort) else { return }
            if !next {
                content = CommentsPage()
                cursor = CatalogCursor()
            }
            cursor.append(page, to: &content)
        } catch {
            guard requests.accepts(token, current: sort) else { return }
            if next {
                cursor.stalled = true
                store.report(error)
            } else { failure = error.localizedDescription }
        }
    }
}
