import SwiftUI

struct AlbumBrowser: View {
    typealias Album = WatchLibraryPage.Item
    let remote: WatchRemote
    let device: WatchPlayer
    let close: () -> Void
    @AppStorage("albumOrder") private var order: AlbumOrder = .title
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.isLuminanceReduced) private var dimmed
    @FocusState private var focused: Bool
    @State private var albums: [Album] = []
    @State private var index = AlbumIndex()
    @State private var current = 0
    @State private var starting = true
    @State private var error: String?
    @State private var request = 0
    @State private var detail: Album?
    @State private var sorting = false
    @State private var detent = AlbumCrown.dial.count / 2
    @State private var crown = AlbumCrown()
    @Environment(\.scenePhase) private var phase
    @State private var direction = 1
    @State private var moved = false

    private var selected: AlbumIndex.Entry? {
        index.entries.indices.contains(current) ? index.entries[current] : nil
    }

    var body: some View {
        Group {
            if let selected {
                carousel(selected)
            } else if starting {
                ProgressView("Opening your library…")
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "square.stack").font(.title2).foregroundStyle(.secondary)
                    if error == nil { Text("No Albums Yet") }
                    else if error == "unsupported" { Text("Update Sonara on the computer to browse albums.") }
                    else {
                        Text("Couldn’t load albums.")
                        retry
                    }
                }
                .font(.footnote).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { backdrop }
        .privacySensitive()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { sorting = true } label: {
                    HStack(spacing: 3) {
                        if let selected { Text(verbatim: selected.group).font(.caption2.weight(.semibold)) }
                        Image(systemName: "arrow.up.arrow.down").font(.caption2.bold())
                    }.foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.75)
                }
                .tint(.white.opacity(0.14))
                .accessibilityLabel("Sort By")
                .accessibilityValue(Text(order.label))
                .accessibilityIdentifier("watch.albumSort")
            }
        }
        .sheet(isPresented: $sorting, onDismiss: { focused = true }) {
            NavigationStack {
                List {
                    ForEach(AlbumOrder.allCases, id: \.self) { choice in
                        Button {
                            order = choice
                            sorting = false
                        } label: {
                            HStack {
                                Label(choice.label, systemImage: choice.symbol)
                                Spacer(minLength: 0)
                                if choice == order { Image(systemName: "checkmark").foregroundStyle(.tint) }
                            }
                        }
                        .accessibilityIdentifier("watch.order." + choice.rawValue)
                        .accessibilityAddTraits(choice == order ? .isSelected : [])
                    }
                    if remote.coverLibrary.total > 0 {
                        Section {
                            let cache = remote.coverLibrary
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Image(systemName: cache.saved == cache.total ? "checkmark.circle.fill" : "photo.stack")
                                    Text(verbatim: "\(cache.saved) / \(cache.total)").monospacedDigit()
                                }.font(.footnote.weight(.medium))
                                ProgressView(value: Double(cache.saved), total: Double(cache.total))
                                    .progressViewStyle(.linear)
                            }
                            .accessibilityIdentifier("watch.coverProgress")
                            if !cache.syncing && cache.saved < cache.total {
                                Button("Retry Missing Covers") { cache.resume() }
                            }
                        } header: {
                            Text("Album Artwork")
                        }
                    }
                }
                .navigationTitle("Sort By")
            }
        }
        .navigationDestination(item: $detail) { album in
            WatchLibrary(remote: remote, device: device, playlist: album, album: true, close: close)
                .navigationTitle("Songs")
        }
        .onChange(of: order) { _, _ in
            moved = true
            reindex(keeping: selected?.album.id)
        }
        .onChange(of: detail) { _, album in if album == nil { focused = true } }
        .task(id: request) { await load() }
    }

    private var retry: some View {
        Button("Retry", systemImage: "arrow.clockwise") { request += 1 }
            .controlSize(.small)
    }

    @ViewBuilder private var backdrop: some View {
        Color.black.overlay {
            if !opaque && !dimmed, let id = selected?.album.id, let image = remote.cover(id, target: device.id) {
                GeometryReader { proxy in
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .blur(radius: 36).scaleEffect(1.45).opacity(0.57)
                        .overlay { LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom) }
                        .clipped()
                }
            }
        }.ignoresSafeArea()
    }

    private func carousel(_ entry: AlbumIndex.Entry) -> some View {
        GeometryReader { geo in
            let side = max(60, min(geo.size.width * 0.61, geo.size.height - 49))
            let width = geo.size.width
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                ZStack {
                    ForEach(visible, id: \.album.id) { row in
                        let distance = row.position - current
                        Sleeve(image: remote.cover(row.album.id, target: device.id), side: side, distance: distance)
                            .modifier(ShelfPerspective(position: CGFloat(distance), flat: reduceMotion))
                            .zIndex(-Double(abs(distance)))
                            .allowsHitTesting(false)
                    }
                }
                .frame(width: width, height: side)
                .overlay {
                    if crown.fast {
                        Text(verbatim: entry.group)
                            .font(.title2.bold().monospacedDigit()).minimumScaleFactor(0.65)
                            .lineLimit(1).padding(7).background(.black.opacity(0.82), in: Capsule())
                            .frame(maxWidth: side)
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 10).onEnded { value in
                    let amount = value.translation.width
                    if abs(amount) > abs(value.translation.height) { move(amount < 0 ? 1 : -1) }
                })
                .onTapGesture { point in
                    if abs(point.x - width / 2) <= side / 2 { detail = entry.album }
                    else { move(point.x < width / 2 ? -1 : 1) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityIdentifier("watch.albumCover")
                .accessibilityLabel(Text(verbatim: entry.album.title + ", " + entry.album.subtitle))
                .accessibilityValue(Text(verbatim: "\(current + 1) / \(index.entries.count)"))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { detail = entry.album }
                .accessibilityAdjustableAction { move($0 == .increment ? 1 : -1) }
                .focusable(detail == nil && !sorting)
                .focused($focused)
                .digitalCrownRotation(detent: $detent, from: AlbumCrown.dial.lowerBound,
                                      through: AlbumCrown.dial.upperBound,
                                      by: 1, sensitivity: .medium, isContinuous: true,
                                      isHapticFeedbackEnabled: true, onIdle: { crown = AlbumCrown() })
                .onChange(of: detent) { old, new in
                    guard detail == nil, !sorting else { return }
                    let delta = AlbumCrown.delta(from: old, to: new)
                    let shift = crown.turn(delta, at: ProcessInfo.processInfo.systemUptime)
                    if shift != 0 { move(shift, jump: crown.fast) }
                }
                .onAppear { focused = true }
                .animation(reduceMotion || crown.fast ? nil : .easeOut(duration: 0.19), value: current)
                .task(id: coverWindow) { await loadCovers() }
                .onDisappear { remote.stopCovers() }

                Button { detail = entry.album } label: {
                    VStack(spacing: 0) {
                        Text(verbatim: entry.album.title)
                            .font(.system(.headline, design: .rounded)).bold()
                        Text(verbatim: entry.album.subtitle.isEmpty ? entry.group : entry.album.subtitle)
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    .lineLimit(1).minimumScaleFactor(0.75)
                    .padding(.horizontal, 7).frame(maxWidth: .infinity, minHeight: 40)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("watch.albumTitle")
                .overlay(alignment: .bottom) {
                    Group {
                        if starting {
                            ProgressView().controlSize(.mini).frame(width: 14, height: 14)
                        } else {
                            Text(verbatim: "\(current + 1) / \(index.entries.count)")
                            .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.62))
                        }
                    }
                    .offset(y: 13).allowsHitTesting(false).accessibilityHidden(true)
                }
                Spacer(minLength: 0)
            }
            .frame(width: width, height: geo.size.height)
        }
    }

    private struct Visible {
        let position: Int
        let album: Album
    }

    private var visible: [Visible] {
        let rows = index.entries
        return (max(0, current - 3)..<min(rows.count, current + 4)).map {
            Visible(position: $0, album: rows[$0].album)
        }
    }

    private func move(_ step: Int, jump: Bool = false) {
        moved = true
        direction = step.signum()
        current = index.advance(from: current, by: step, jump: jump)
    }

    private func reindex(keeping id: String?) {
        index = AlbumIndex(albums, by: order)
        current = index.entries.firstIndex { $0.album.id == id } ?? 0
    }

    private func load() async {
        guard albums.isEmpty || starting else { return }
        starting = true
        error = nil
        defer { if !Task.isCancelled { starting = false } }
        // The last complete index makes reopening instant. Refresh in place.
        if albums.isEmpty, let cached = remote.cachedAlbums(target: device.id) {
            albums = cached
            reindex(keeping: nil)
        }
        var rows: [Album] = []
        var seen = Set<String>()
        var offset = 0
        repeat {
            let page = await remote.library(.init(action: .albums, target: device.id, offset: offset,
                                                   compactAlbums: true))
            guard !Task.isCancelled else { return }
            let fresh = page.items.filter { seen.insert($0.id).inserted }
            if page.error != nil || (page.more && fresh.isEmpty) {
                error = page.error ?? "unavailable"
                albums = []
                index = AlbumIndex()
                return
            }
            rows.append(contentsOf: fresh)
            offset += page.items.count
            if !page.more { break }
            // Show the first page immediately, without re-sorting under the
            // user's finger every time the following 20 records arrive.
            if albums.isEmpty {
                albums = rows
                reindex(keeping: nil)
            }
        } while true
        remote.rememberAlbums(rows, target: device.id)
        if albums != rows {
            let pinned = moved ? selected?.album.id : nil
            albums = rows
            reindex(keeping: pinned)
        }
        remote.cacheLibrary(index, target: device.id)
    }

    private struct CoverWindow: Equatable {
        let ids: [String]
        let active, fast: Bool
    }

    private var coverWindow: CoverWindow {
        CoverWindow(ids: index.coverIDs(at: current, direction: direction),
                    active: phase == .active && detail == nil && !sorting, fast: crown.fast)
    }

    private func loadCovers() async {
        let window = coverWindow
        guard window.active else { remote.stopCovers(); return }
        // Cache reads happen directly in the view. Only defer new network work
        // while the crown is crossing groups. The final detent loads immediately.
        if window.fast {
            remote.stopCovers()
            try? await Task.sleep(for: .milliseconds(95))
        }
        guard !Task.isCancelled, window == coverWindow else { return }
        remote.requestCovers(window.ids, target: device.id)
    }
}

private extension AlbumOrder {
    var label: LocalizedStringKey {
        switch self {
        case .title: "Album A–Z"
        case .decade: "Decade"
        case .added: "Date Added"
        }
    }

    var symbol: String {
        switch self {
        case .title: "text.alignleft"
        case .decade: "calendar"
        case .added: "clock"
        }
    }
}

private struct Sleeve: View {
    let image: UIImage?
    let side: CGFloat
    let distance: Int

    private var art: some View {
        ZStack {
            Color(white: 0.115)
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note").font(.title2).foregroundStyle(.white.opacity(0.24))
            }
        }
        .frame(width: side, height: side).clipped()
    }

    var body: some View {
        art.overlay { Color.black.opacity(Double(abs(distance)) * 0.08) }
            .overlay(alignment: .bottom) {
                art.scaleEffect(x: 1, y: -1)
                    .frame(height: side * 0.42, alignment: .top).clipped()
                    .mask(LinearGradient(colors: [.white.opacity(0.24), .clear], startPoint: .top, endPoint: .bottom))
                    .offset(y: side * 0.42 + 1)
            }
            .accessibilityHidden(true)
    }
}

/// Same shared camera, 75° side rotation and shelf spacing as
/// apps/desktop/lib/pages/coverflow.dart, scaled to the current sleeve size.
private struct ShelfPerspective: GeometryEffect {
    var position: CGFloat
    let flat: Bool
    var animatableData: CGFloat {
        get { position }
        set { position = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let side = size.width
        let amount = min(1, abs(position))
        let sign: CGFloat = position < 0 ? -1 : 1
        let scale = side / 487.2
        let x = sign * (amount * 420 + max(0, abs(position) - 1) * 165) * scale
        // For each planar sleeve the camera projection is a homography.
        // Project around the shared center using watchOS's 3×3 transform.
        let center = side / 2
        let radians = flat ? 0 : sign * amount * 75 * .pi / 180
        let camera = max(1, 2000 * scale)
        let slope = -sin(radians) / camera
        let base = 1 + amount * 745 * scale / camera - slope * center
        var transform = ProjectionTransform()
        transform.m11 = cos(radians) + center * slope
        transform.m12 = center * slope
        transform.m13 = slope
        transform.m31 = x - center * cos(radians) + center * base
        transform.m32 = center * (base - 1)
        transform.m33 = base
        return transform
    }
}
