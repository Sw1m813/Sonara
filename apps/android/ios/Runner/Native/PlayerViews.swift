import SwiftUI
import MediaPlayer

private enum PlayerPanel: String, Identifiable {
    case queue, sleep, lyrics, audio, connect, volume, signal
    var id: String { rawValue }
}

private struct PlayerControlSlot {
    enum Layout {
        case wide, folded, portrait(compact: Bool)
        var isFolded: Bool {
            if case .folded = self { return true }
            return false
        }
    }
    let bounds: Anchor<CGRect>
    let layout: Layout
}

private struct DuoControlSlot: PreferenceKey {
    static var defaultValue: PlayerControlSlot? { nil }
    static func reduce(value: inout PlayerControlSlot?, nextValue: () -> PlayerControlSlot?) {
        value = nextValue() ?? value
    }
}

private enum PortraitCoverSlot: Hashable { case full, thumbnail }

private struct PortraitCoverBounds: PreferenceKey {
    static var defaultValue: [PortraitCoverSlot: Anchor<CGRect>] { [:] }
    static func reduce(value: inout [PortraitCoverSlot: Anchor<CGRect>],
                       nextValue: () -> [PortraitCoverSlot: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

struct PlayerView: View {
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(SonaraStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var type
    @ScaledMetric(relativeTo: .subheadline) private var previewLineHeight: CGFloat = 22
    @State private var songSheet: SongSheet?
    @State private var panel: PlayerPanel?
    @AppStorage("player.showLyrics") private var savedLyrics = false
    @GestureState(resetTransaction: Transaction(animation: .easeOut(duration: 0.19)))
    private var pullDown: CGFloat = 0
    @Environment(\.layoutDirection) private var readingDirection
    @GestureState(resetTransaction: Transaction(animation: .easeOut(duration: 0.24)))
    private var pageDrag: CGFloat = 0
    @State private var hingeX: CGFloat?
    @State private var headerMidX: CGFloat?
    @State private var minimizeDistance: CGFloat = 88
    private var local: Bool { store.player.remote.isEmpty }
    // A direct iPad shortcut can open lyrics without changing the saved page.
    // A remote player only has the cover page.
    private var lyrics: Bool { local && (store.startWithLyrics || savedLyrics) }
    private var page: Binding<Bool> {
        Binding(get: { lyrics }, set: { value in
            guard local, lyrics != value else { return }
            store.startWithLyrics = false
            savedLyrics = value
        })
    }
    private var style: Appearance { store.appearance }
    private var foreground: Color {
        guard !style.hasPlayerBackdrop, style.background != nil || !(style.gradient ?? []).isEmpty,
              let ink = style.text else { return .white }
        return Color(argb: ink)
    }
    private var scheme: ColorScheme {
        guard foreground != .white, let color = style.text else { return .dark }
        let r = Double(color >> 16 & 255), g = Double(color >> 8 & 255), b = Double(color & 255)
        return 0.21 * r + 0.72 * g + 0.07 * b < 128 ? .light : .dark
    }

    var body: some View {
        NavigationStack {
            Group {
                if let song = store.player.track {
                    GeometryReader { geo in
                        adaptedPlayer(song, in: geo)
                            .offset(y: reduceMotion ? 0 : pullDown)
                    }
                    .foregroundStyle(foreground)
                    .onGeometryChange(for: CGFloat?.self) { proxy in
                        guard UIDevice.current.userInterfaceIdiom == .phone,
                              SonaraDivision.active(in: proxy) == nil,
                              let center = SonaraDivision.unfoldedCenter(in: proxy) else { return nil }
                        return proxy.frame(in: .global).minX + center
                    } action: { hingeX = $0 }
                    .background { PlayerBackground(song: song) }
                    .toolbarBackground(.hidden, for: .navigationBar)
                    .toolbar { bar(song) }
                    .sheet(item: $songSheet) {
                        SongSheetView(sheet: $0, song: song)
                            .overlay(alignment: .bottom) { StatusBanner() }
                    }
                }
            }
            .navigationTitle(local ? "Now Playing".localized : store.player.remote)
            .navigationBarTitleDisplayMode(.inline)
        }
        // Restrict dismissal to the header, artwork and title. The system
        // zoom gesture can otherwise steal a scrub or a lyrics scroll.
        .interactiveDismissDisabled()
        // A side-mounted navigation bar narrows the entire content column.
        // Resolve just the bottom row in the full-screen presentation instead.
        .overlayPreferenceValue(DuoControlSlot.self) { slot in
            if let slot, let song = store.player.track {
                GeometryReader { screen in
                    let row = screen[slot.bounds]
                    let inset: CGFloat = switch slot.layout {
                    case .wide: 24
                    case .folded: 16
                    case .portrait: min(32, row.minX)
                    }
                    let left = slot.layout.isFolded ? row.minX : min(row.minX, inset)
                    let available = max(0, bottomRight(in: screen, row: row) - left - inset)
                    // Keep the folded controls aligned with the cover inside the navigation safe area.
                    let width = slot.layout.isFolded ? min(row.width, available) : max(row.width, available)
                    controls(song, layout: slot.layout, width: width)
                        .foregroundStyle(foreground)
                        .frame(width: width, height: row.height)
                        .position(x: left + width / 2, y: row.midY)
                }
                .ignoresSafeArea(.container, edges: .horizontal)
            }
        }
        .onGeometryChange(for: CGFloat.self) { min(120, max(64, $0.size.height * 0.14)) } action: {
            minimizeDistance = $0
        }
        .tint(foreground)
        .preferredColorScheme(scheme)
        .overlay(alignment: .top) {
            if panel == nil, songSheet == nil, store.pendingPackage == nil { StatusBanner() }
        }
        .accessibilityAction(.escape) { dismiss() }
        .modifier(CurrentLRCImporter())
        .sheet(item: $panel) { item in
            ModalNavigation {
                switch item {
                case .queue: QueueView()
                case .lyrics: LyricsOptions()
                case .audio: AudioSettings()
                case .sleep: SleepView()
                case .connect: ConnectView()
                case .volume: VolumeView()
                case .signal: SignalPathView()
                }
            }
            .presentationDetents(item == .volume ? [.height(260), .medium, .large] : item == .sleep ? [.medium, .large] : [.large])
            .overlay(alignment: .bottom) { if store.pendingPackage == nil { StatusBanner() } }
        }
    }

    private var minimizeGesture: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .updating($pullDown) { drag, offset, _ in
                let dy = drag.translation.height
                offset = dy > abs(drag.translation.width) * 1.5 ? dy : 0
            }
            .onEnded { drag in
                let dy = drag.translation.height
                let speed = drag.velocity.height
                guard dy > abs(drag.translation.width) * 1.5,
                      (dy >= minimizeDistance && speed > -350) || (speed > 650 && dy > 8) else { return }
                dismiss()
            }
    }

    private var headerCorrection: CGFloat {
        guard let hingeX, let headerMidX else { return 0 }
        return hingeX - headerMidX
    }

    @ToolbarContentBuilder private func bar(_ song: Song) -> some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Minimize", systemImage: "chevron.down") { dismiss() }
                .accessibilityIdentifier("player.close")
        }
        ToolbarItem(placement: .principal) {
            VStack(spacing: 5) {
                Text(verbatim: local ? "Now Playing".localized : store.player.remote)
                    .font(.sonara(12, .bold, relativeTo: .caption1))
                    .foregroundStyle(foreground.opacity(0.82))
                    .lineLimit(1)
                if local {
                    HStack(spacing: 5) {
                        ForEach([false, true], id: \.self) { value in
                            Capsule().fill(foreground.opacity(value == lyrics ? 1 : 0.38))
                                .frame(width: value == lyrics ? 15 : 6, height: 6)
                        }
                    }
                    .accessibilityHidden(true)
                    .animation(reduceMotion ? nil : .snappy, value: lyrics)
                }
            }
            .frame(minHeight: 40)
            .contentShape(Rectangle())
            .simultaneousGesture(minimizeGesture)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("player.header")
            // Measure the toolbar slot outside the correction to avoid feedback.
            .offset(x: headerCorrection)
            .padding(.horizontal, hingeX == nil ? 0 : 64)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).midX } action: {
                headerMidX = $0
            }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            if local {
                let liked = store.collection.liked.contains(song.id)
                Button(liked ? "Remove from Favorites" : "Favorite", systemImage: liked ? "heart.fill" : "heart") {
                    store.choose("like", song.id)
                }
                .tint(liked ? .sonaraHeart : foreground)
                .accessibilityIdentifier("player.like")
            }
            Menu {
                if local {
                    SongActions(song: song, sheet: $songSheet)
                    Section {
                        CurrentLRCButton()
                        Button("Lyrics Options", systemImage: "quote.bubble") { panel = .lyrics }
                        Button("Audio Settings", systemImage: "slider.horizontal.3") { panel = .audio }
                        Button("Signal Path", systemImage: "waveform.path.ecg") { panel = .signal }
                        Button("Sleep Timer", systemImage: store.player.sleepEnabled ? "moon.fill" : "moon") { panel = .sleep }
                    }
                }
                Button("Playback Volume", systemImage: "speaker.wave.2") { panel = .volume }
                Button("Sonara Connect", systemImage: "hifispeaker.2") { panel = .connect }
            } label: { Label("More Options", systemImage: "ellipsis") }
            .accessibilityIdentifier("player.menu")
        }
    }

    // On regular, open displays the cover (or lyrics) and the transport are
    // separate regions. The system can move the division to the active hinge.
    // The lyrics and sheet selections belong to PlayerView across these moves.
    @ViewBuilder private func adaptedPlayer(_ song: Song, in geo: GeometryProxy) -> some View {
        let regular = widthClass == .regular && heightClass == .regular
        let tablet = UIDevice.current.userInterfaceIdiom == .pad
        let flatInner = SonaraDivision.hasFold(in: geo)
        let division = SonaraDivision.active(in: geo)
        if !tablet, let fold = division, fold.axis == .horizontal,
           min(fold.first, fold.second) >= 286, geo.size.height >= 360 {
            foldedPlayer(song, fold: fold, height: geo.size.height)
        } else if regular && (tablet || flatInner) && division == nil &&
            geo.size.height >= 480 && !type.isAccessibilitySize {
            VStack(spacing: 12) {
                GeometryReader { stage in
                    let size = stage.size
                    let centerX = tablet ? size.width / 2 : (SonaraDivision.unfoldedCenter(in: stage) ?? size.width / 2)
                    // Keep long titles and the cover clear of either side toolbar.
                    let centeredWidth = max(0, 2 * min(centerX, size.width - centerX))
                    let full = min(max(1, centeredWidth), size.width * 0.78, max(80, size.height - 138), 570)
                    let small = min(size.width * 0.42, size.height * 0.76, full * 0.86)
                    let shift = reduceMotion ? 0 : min(48, size.width * 0.06)
                    ZStack(alignment: .leading) {
                        if lyrics {
                            VStack(alignment: .leading, spacing: 12) {
                                title(song, compact: false, leading: true)
                                LyricsView()
                                if local { signal }
                            }
                            .frame(width: size.width - small - 32, height: size.height, alignment: .leading)
                            .transition(.offset(x: -shift).combined(with: .opacity))
                        } else {
                            VStack(spacing: 10) {
                                title(song, compact: false)
                                if local { signal }
                            }
                            .frame(width: centeredWidth, height: 110, alignment: .top)
                            .position(x: centerX, y: (size.height + full) / 2 + 12)
                            .transition(.opacity)
                        }
                        // Keep one artwork view so interrupted transitions reverse in place.
                        artwork(song, side: full)
                            .scaleEffect(lyrics ? small / full : 1)
                            .position(x: lyrics ? size.width - small / 2 : centerX,
                                      y: size.height / 2 - (lyrics ? 0 : 56))
                    }
                    .frame(width: size.width, height: size.height, alignment: .leading)
                    .animation(reduceMotion ? nil : .timingCurve(0.22, 0.75, 0.18, 1,
                                                                duration: lyrics ? 0.48 : 0.40), value: lyrics)
                }
                if !tablet && geo.size.width - 48 >= 735 {
                    Color.clear.frame(height: 52)
                        .anchorPreference(key: DuoControlSlot.self, value: .bounds) {
                            PlayerControlSlot(bounds: $0, layout: .wide)
                        }
                } else {
                    wideControls(song, width: geo.size.width - 48)
                        .frame(maxWidth: 1100)
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 10)
        } else {
            adaptivePhonePlayer(song, in: geo)
        }
    }

    // Only the bottom row can extend below the side toolbar.
    private func bottomRight(in screen: GeometryProxy, row: CGRect) -> CGFloat {
        var right = screen.size.width
        #if compiler(>=6.4.1)
        if #available(iOS 27.1, *) {
            for region in screen.reservedRegions(kind: .occlusion)
                where region.frame.maxY > row.minY && region.frame.minY < row.maxY &&
                      region.frame.midX > row.midX {
                right = min(right, region.frame.minX)
            }
        }
        #endif
        return right
    }

    private func foldedPlayer(_ song: Song, fold: SonaraDivision, height: CGFloat) -> some View {
        let side = min(fold.second - 32, height - 108)
        return HStack(spacing: fold.gap) {
            VStack(spacing: 12) {
                if local {
                    LyricsView().frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                } else {
                    title(song, compact: false).frame(maxHeight: .infinity)
                }
                TimeSlider(song: song, targetPeer: store.player.peer ?? "")
                    .id(song.id).id(store.player.peer)
                    .frame(height: 52)
            }
            .padding(.horizontal, 16).frame(width: fold.first)
            VStack(spacing: 12) {
                artwork(song, side: side, interactive: false)
                    .frame(maxHeight: .infinity)
                Color.clear.frame(height: 52)
                    .anchorPreference(key: DuoControlSlot.self, value: .bounds) {
                        PlayerControlSlot(bounds: $0, layout: .folded)
                    }
                    .padding(.horizontal, 10)
            }
            .frame(width: fold.second)
        }
        .padding(.vertical, 10)
        .frame(width: fold.first + fold.gap + fold.second, height: height)
    }

    @ViewBuilder private func adaptivePhonePlayer(_ song: Song, in geo: GeometryProxy) -> some View {
        #if compiler(>=6.4.1)
        if #available(iOS 27.1, *), useArrangement(in: geo) {
            ArrangementView {
                GeometryReader { pane in
                    if lyrics {
                        LyricsView().padding(.horizontal, min(22, pane.size.width * 0.045))
                    } else {
                        artwork(song, side: max(75, min(pane.size.width - 52, pane.size.height - 44, 454)))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            } secondary: {
                GeometryReader { pane in
                    let height = pane.size.height
                    let roomy = height > 470 && !type.isAccessibilitySize
                    ScrollView {
                        VStack(spacing: height > 445 ? 16 : 6) {
                            title(song, compact: height < 360)
                            if roomy && local { signal }
                            if !lyrics {
                                preview(height: previewHeight(for: height - (roomy ? 80 : 40)))
                            }
                            deck(song, compact: height < 445)
                        }
                        .frame(maxWidth: 510, minHeight: max(1, height - 6))
                        .padding(.horizontal, min(25, pane.size.width * 0.05))
                        .frame(maxWidth: .infinity)
                    }
                    .scrollIndicators(.hidden)
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
            .arrangementViewStyle(.split)
        } else {
            layout(song, size: geo.size)
        }
        #else
        layout(song, size: geo.size)
        #endif
    }

    private func useArrangement(in geo: GeometryProxy) -> Bool {
        // Let SwiftUI place the two panes at the actual fold, even when off-center.
        if SonaraDivision.active(in: geo) != nil { return true }
        return geo.size.width >= 660 && geo.size.height >= 420 && geo.size.width > geo.size.height
    }

    // Keep the seek and transport controls at the same height when switching pages.
    @ViewBuilder private func layout(_ song: Song, size: CGSize) -> some View {
        let wide = size.width >= 520 && size.width > size.height * 1.12
        if wide {
            let narrow = size.width < 630
            let deckWidth = min(550, max(270, size.width * 0.5))
            let inset: CGFloat = narrow ? 12 : 23
            let gap: CGFloat = narrow ? 12 : 26
            let coverWidth = size.width - deckWidth - 2 * inset - gap
            HStack(spacing: gap) {
                if lyrics {
                    LyricsView().padding(.horizontal, narrow ? 0 : 8)
                } else {
                    artwork(song, side: max(86, min(size.height - 30, coverWidth, 455)))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                ScrollView {
                    VStack(spacing: size.height > 405 ? 16 : 6) {
                        title(song, compact: size.height < 348)
                        if !lyrics { preview(height: previewHeight(for: size.height - 40)) }
                        deck(song, compact: size.height < 405)
                    }
                    .frame(maxWidth: 500, minHeight: max(1, size.height - 5))
                    .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(width: deckWidth)
            }
            .padding(.horizontal, inset)
        } else {
            VStack(spacing: 0) {
                GeometryReader { geo in
                    portraitPages(song, in: geo)
                }
                let compact = size.height < 585
                Group {
                    if UIDevice.current.userInterfaceIdiom == .phone && size.width < 650 {
                        // Reserve the slider and two button rows inside navigation.
                        Color.clear.frame(height: 52 + 44 * 2 + (compact ? 12 : 18))
                            .anchorPreference(key: DuoControlSlot.self, value: .bounds) {
                                PlayerControlSlot(bounds: $0, layout: .portrait(compact: compact))
                            }
                    } else {
                        deck(song, compact: compact)
                    }
                }
                    .padding(.horizontal, min(32, size.width * 0.053))
                    .padding(.bottom, 4)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 650)
            .frame(maxWidth: .infinity)
        }
    }

    // Keep both scroll positions alive. Only the page layers move, never the deck.
    private func portraitPages(_ song: Song, in geo: GeometryProxy) -> some View {
        let width = max(1, geo.size.width)
        let direction: CGFloat = readingDirection == .rightToLeft ? -1 : 1
        let progress = min(1, max(0, (lyrics ? 1 : 0) - pageDrag * direction / width))
        let travel = reduceMotion ? 0 : width * direction
        let motion = Animation.timingCurve(0.22, 0.75, 0.18, 1, duration: lyrics ? 0.48 : 0.40)
        return ZStack {
            coverPage(song, size: geo.size)
                .opacity(1 - Double(progress))
                .allowsHitTesting(!lyrics)
                .accessibilityHidden(lyrics)
            if local {
                VStack(spacing: 5) {
                    HStack(spacing: geo.size.width < 350 ? 6 : 12) {
                        coverSlot(.thumbnail, side: geo.size.height > 230 ? 46 : 34)
                        title(song, compact: true, leading: true)
                        Spacer(minLength: 0)
                        Button("Lyrics Options", systemImage: "textformat.size") { panel = .lyrics }
                            .buttonStyle(.glass).buttonBorderShape(.circle).labelStyle(.iconOnly)
                            .accessibilityIdentifier("player.lyricOptions")
                    }
                    .padding(.vertical, geo.size.height > 300 ? 9 : 3)
                    LyricsView(visible: lyrics)
                        .offset(x: travel * 0.35 * (1 - progress))
                }
                .padding(.horizontal, min(21, geo.size.width * 0.05))
                .opacity(Double(progress))
                .allowsHitTesting(lyrics)
                .accessibilityHidden(!lyrics)
            }
        }
        .frame(width: geo.size.width, height: geo.size.height)
        // Both slots stay in layout. A single live cover follows their centers
        // and scales about its center, including when a swipe reverses.
        .overlayPreferenceValue(PortraitCoverBounds.self) { slots in
            GeometryReader { canvas in
                if let full = slots[.full] {
                    let start = canvas[full]
                    let end = slots[.thumbnail].map { canvas[$0] } ?? start
                    artwork(song, side: start.width)
                        .scaleEffect(1 + (end.width / max(1, start.width) - 1) * progress)
                        .position(x: start.midX + (end.midX - start.midX) * progress,
                                  y: start.midY + (end.midY - start.midY) * progress)
                        .animation(reduceMotion ? nil : motion, value: lyrics)
                }
            }
        }
        .clipped()
        .contentShape(Rectangle())
        .animation(reduceMotion ? nil : motion, value: lyrics)
        .simultaneousGesture(
            DragGesture(minimumDistance: 14, coordinateSpace: .global)
                .updating($pageDrag) { drag, offset, _ in
                    guard local, !reduceMotion,
                          abs(drag.translation.width) > abs(drag.translation.height) * 1.5 else { return }
                    offset = drag.translation.width
                }
                .onEnded { drag in
                    let dx = drag.translation.width * direction
                    guard local, abs(dx) > abs(drag.translation.height) * 1.5,
                          abs(dx) > width * 0.25 || abs(drag.predictedEndTranslation.width) > width * 0.45
                    else { return }
                    page.wrappedValue = dx < 0
                }
        )
        .accessibilityScrollAction { edge in
            if edge == .leading || edge == .trailing { page.wrappedValue = edge == .trailing }
        }
    }

    private var signal: some View {
        Button { panel = .signal } label: {
            Label("Signal Path", systemImage: "waveform.path.ecg")
                .font(.sonara(11, .semi, relativeTo: .caption1)).padding(.horizontal, 3)
        }
        .buttonStyle(.glass).buttonBorderShape(.capsule)
        .controlSize(.small)
        .accessibilityIdentifier("player.signal")
    }

    // Reserve room for the cover and controls before fitting either three
    // lyric lines, just the current line, or no preview at all.
    private func previewHeight(for height: CGFloat) -> CGFloat {
        guard local, !store.lyrics.isEmpty, !type.isAccessibilitySize else { return 0 }
        let scale = max(1, previewLineHeight / 22)
        if height >= 360 * scale { return min(122 * scale, height * 0.23) }
        return height >= 250 * scale ? 32 * scale : 0
    }

    private func coverSlot(_ slot: PortraitCoverSlot, side: CGFloat) -> some View {
        Color.clear.frame(width: side, height: side)
            .anchorPreference(key: PortraitCoverBounds.self, value: .bounds) { [slot: $0] }
            .accessibilityHidden(true)
    }

    private func coverPage(_ song: Song, size: CGSize) -> some View {
        let compact = size.height < 415 || type.isAccessibilitySize
        let peek = previewHeight(for: size.height)
        let reserved: CGFloat = (compact ? 116 : 151) + peek
        let side = max(90, min(size.width * (style.layout == "immersive" ? 0.84 : 0.67), size.height - reserved, 402))
        return ScrollView {
            VStack(spacing: 0) {
                Spacer(minLength: 7)
                coverSlot(.full, side: side).padding(.bottom, compact ? 12 : 20)
                title(song, compact: compact).padding(.horizontal, 22)
                if local {
                    signal.padding(.top, compact ? 7 : 12)
                }
                Spacer(minLength: 9)
                preview(height: peek)
            }
            .frame(maxWidth: .infinity, minHeight: max(0, size.height))
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
    }

    @ViewBuilder private func artwork(_ song: Song, side: CGFloat, interactive: Bool = true) -> some View {
        let cover = Group {
            if style.layout == "vinyl" && side > 70 {
                VinylCover(song: song, side: side)
            } else {
                Artwork(cover: song.cover, size: side, radius: min(side * 0.32, style.corner ?? side * 0.058),
                        seed: song.album + song.artist)
            }
        }
        .shadow(color: .black.opacity(0.26), radius: side * 0.073, y: side * 0.045)
        .contentShape(Rectangle())
        .simultaneousGesture(minimizeGesture)
        if local && interactive {
            Button { if pullDown == 0 { toggleLyrics() } } label: { cover }
                .buttonStyle(.plain)
                .accessibilityLabel(lyrics ? Text("Now Playing") : Text("Show Lyrics"))
                .accessibilityIdentifier("player.artwork")
        } else {
            cover
        }
    }

    @ViewBuilder private func preview(height: CGFloat) -> some View {
        if height > 0 {
            Button(action: toggleLyrics) {
                LyricPreview(height: height, foreground: foreground, visible: !lyrics)
                    .frame(maxWidth: .infinity).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 24)
            .accessibilityLabel("Show Lyrics")
            .accessibilityIdentifier("player.lyricPreview")
        }
    }

    private func title(_ song: Song, compact: Bool, leading: Bool = false) -> some View {
        VStack(alignment: leading ? .leading : .center, spacing: 5) {
            Text(verbatim: song.title)
                .font(.sonara(compact ? 17 : 23, .title, relativeTo: .title2))
                .lineLimit(type.isAccessibilitySize ? 3 : 1)
                .minimumScaleFactor(0.73)
                .accessibilityIdentifier("player.title")
                .simultaneousGesture(minimizeGesture)
            if !song.subtitle.isEmpty {
                let artist = Text(verbatim: song.subtitle)
                    .font(.sonara(compact ? 12 : 14, .bold, relativeTo: .subheadline))
                    .foregroundStyle(foreground.opacity(0.76)).lineLimit(1)
                if local && !song.artistId.isEmpty && store.collection.ops.contains("artist") {
                    Button { songSheet = .artist } label: { artist }
                        .buttonStyle(.plain)
                } else {
                    artist
                }
            }
        }
        .multilineTextAlignment(leading ? .leading : .center)
    }

    private func wideButton(_ label: LocalizedStringKey, _ symbol: String, _ id: String,
                            active: Bool = false, diameter: CGFloat = 50, expand: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .foregroundStyle(active ? store.appearance.brand(.dark) : foreground)
                .frame(minWidth: diameter, maxWidth: expand ? .infinity : diameter)
                .frame(height: diameter).contentShape(Rectangle())
        }
        .accessibilityLabel(Text(label)).accessibilityIdentifier("player." + id)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    @ViewBuilder private var transportAndRepeat: some View {
        transportKeys(50)
        repeatButton
    }

    private var repeatButton: some View { repeatControl(50) }

    private func repeatControl(_ diameter: CGFloat) -> some View {
        let player = store.player
        return wideButton("Repeat", player.loop == "one" ? "repeat.1" : "repeat",
                   "repeat", active: player.loop != "off", diameter: diameter) { store.command("repeat") }
            .glassEffect(.regular, in: .circle)
    }

    private func transportKeys(_ diameter: CGFloat, expand: Bool = false) -> some View {
        let player = store.player
        return HStack(spacing: 0) {
            wideButton("Previous", "backward.fill", "prev", diameter: diameter, expand: expand) { store.command("prev") }
            wideButton(player.playing ? "Pause" : "Play", player.playing ? "pause.fill" : "play.fill",
                       "toggle", diameter: diameter, expand: expand) { store.command("toggle") }
            wideButton("Next", "forward.fill", "next", diameter: diameter, expand: expand) { store.command("next") }
        }.glassEffect(.regular, in: .capsule)
    }

    private var queueButton: some View { queueControl(50) }

    private func queueControl(_ diameter: CGFloat) -> some View {
        wideButton("Playing Queue", "list.bullet", "queue", diameter: diameter) { panel = .queue }
            .glassEffect(.regular, in: .circle)
    }

    @ViewBuilder private func controls(_ song: Song, layout: PlayerControlSlot.Layout, width: CGFloat) -> some View {
        switch layout {
        case .wide:
            centeredControls(song, width: width)
        case .portrait(let compact):
            deck(song, compact: compact)
        case .folded:
            let expanded = width >= 332
            let diameter: CGFloat = expanded && width < 382 ? 44 : 50
            HStack(spacing: diameter == 44 ? 6 : 8) {
                repeatControl(diameter)
                if expanded { shuffleControl(diameter) }
                transportKeys(diameter, expand: true)
                if expanded { volumeControl(diameter) }
                queueControl(diameter)
            }
            .font(.system(size: 19, weight: .semibold)).buttonStyle(.plain)
        }
    }

    private func shuffleControl(_ diameter: CGFloat) -> some View {
        wideButton("Shuffle", "shuffle", "shuffle", active: store.player.shuffle, diameter: diameter) {
            store.command("shuffle")
        }.glassEffect(.regular, in: .circle)
    }

    private func volumeControl(_ diameter: CGFloat) -> some View {
        wideButton("Playback Volume", store.player.muted ? "speaker.slash" : "speaker.wave.2",
                   "volumeButton", diameter: diameter) { panel = .volume }
            .glassEffect(.regular, in: .circle)
    }

    @ViewBuilder private func outputControls(showRoute: Bool) -> some View {
        volumeControl(50)
        queueButton
        wideButton("Sonara Connect", "hifispeaker.2", "connect") { panel = .connect }
            .glassEffect(.regular, in: .circle)
        if local {
            wideButton("Lyrics", lyrics ? "quote.bubble.fill" : "quote.bubble",
                       "lyrics", active: lyrics) { toggleLyrics() }
                .glassEffect(.regular, in: .circle)
                .contextMenu { Button("Lyrics Options", systemImage: "slider.horizontal.3") { panel = .lyrics } }
            if showRoute {
                RoutePicker().frame(width: 50, height: 50).glassEffect(.regular, in: .circle)
            }
        }
    }

    private func centeredControls(_ song: Song, width: CGFloat) -> some View {
        let side = (width - 150) / 2
        let showRoute = local && side >= 348
        let count: CGFloat = local ? (showRoute ? 6 : 5) : 4
        let gap = max(0, (side - count * 50) / count)
        return HStack(spacing: gap) {
            HStack(spacing: gap) {
                TimeSlider(song: song, targetPeer: store.player.peer ?? "")
                    .id(song.id).id(store.player.peer)
                shuffleControl(50)
            }.frame(width: side - gap)
            transportKeys(50)
            repeatButton
            outputControls(showRoute: showRoute)
        }
        .font(.system(size: 19, weight: .semibold)).buttonStyle(.plain)
    }

    private func wideControls(_ song: Song, width: CGFloat) -> some View {
        let player = store.player
        let layout = width >= 735 ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 8))
        return layout {
            TimeSlider(song: song, targetPeer: player.peer ?? "")
                .id(song.id).id(player.peer)
            HStack(spacing: 8) {
                shuffleControl(50)
                transportAndRepeat
                outputControls(showRoute: width >= 840)
            }
            .font(.system(size: 19, weight: .semibold)).buttonStyle(.plain)
        }
    }

    private func deck(_ song: Song, compact: Bool) -> some View {
        VStack(spacing: compact ? 6 : 9) {
            TimeSlider(song: song, targetPeer: store.player.peer ?? "")
                .id(song.id).id(store.player.peer)
            let player = store.player
            let mode = player.shuffle ? "shuffle" : player.loop == "one" ? "repeat.1" : "repeat"
            let modeName: LocalizedStringKey = player.shuffle ? "Shuffle" : player.loop == "one" ? "Repeat One" :
                player.loop == "off" ? "Off" : "Repeat All"
            HStack(spacing: 6) {
                wideButton("Playback Mode", mode, "mode", active: player.shuffle || player.loop != "off",
                           diameter: 44) { store.command("cycleMode") }
                    .glassEffect(.regular, in: .circle)
                    .accessibilityValue(Text(modeName))
                    .contextMenu {
                        Button("Shuffle", systemImage: "shuffle") { store.command("shuffle") }
                        Button("Repeat", systemImage: "repeat") { store.command("repeat") }
                    }
                transportKeys(44, expand: true)
                wideButton("Playing Queue", "list.bullet", "queue", diameter: 44) { panel = .queue }
                    .glassEffect(.regular, in: .circle)
            }
            .font(.system(size: 19, weight: .semibold)).buttonStyle(.plain)
            HStack(spacing: 8) {
                Button { panel = .connect } label: {
                    ViewThatFits(in: .horizontal) {
                        Label {
                            Text(verbatim: local ? "This Device".localized : store.player.remote)
                                .lineLimit(1)
                        } icon: { Image(systemName: "hifispeaker.2") }
                        Image(systemName: "hifispeaker.2")
                    }
                }
                .font(.sonara(12, .semi, relativeTo: .footnote))
                .frame(minHeight: 44).padding(.horizontal, 12).glassEffect(.regular, in: .capsule)
                .labelStyle(.titleAndIcon)
                .accessibilityLabel("Sonara Connect")
                .accessibilityIdentifier("player.connect")
                Spacer(minLength: 0)
                if local && store.player.sleepEnabled {
                    Button("Sleep Timer", systemImage: "moon.fill") { panel = .sleep }
                        .frame(width: 44, height: 44).glassEffect(.regular, in: .circle)
                }
                if local {
                    RoutePicker().frame(width: 44, height: 44).glassEffect(.regular, in: .circle)
                }
                Button("Playback Volume", systemImage: store.player.muted ? "speaker.slash" : "speaker.wave.2") {
                    panel = .volume
                }
                .frame(width: 44, height: 44).glassEffect(.regular, in: .circle)
                .accessibilityIdentifier("player.volumeButton")
                if local {
                    Button("Lyrics", systemImage: lyrics ? "quote.bubble.fill" : "quote.bubble") { toggleLyrics() }
                        .frame(width: 44, height: 44).glassEffect(.regular, in: .circle)
                        .accessibilityIdentifier("player.lyrics")
                        .accessibilityAddTraits(lyrics ? .isSelected : [])
                        .contextMenu { Button("Lyrics Options", systemImage: "slider.horizontal.3") { panel = .lyrics } }
                }
            }
            .labelStyle(.iconOnly).buttonStyle(.plain).font(.title3.weight(.medium))
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        }
    }

    private func toggleLyrics() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.26)) { page.wrappedValue.toggle() }
    }
}

private struct VinylCover: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var still
    let song: Song
    let side: CGFloat

    var body: some View {
        let moving = store.player.playing && !still && store.sceneActive
        ZStack {
            Circle().fill(AngularGradient(colors: [.black, .white.opacity(0.17), .black, .black,
                                                    .white.opacity(0.16), .black], center: .center))
                .background(.black, in: .circle)
            ForEach(0..<16, id: \.self) { i in
                Circle().strokeBorder(.white.opacity(0.1), lineWidth: 0.6).padding(side * (0.02 + CGFloat(i) * 0.013))
            }
            // Anchor rotation to the media clock. Seeking, pausing and Reduce Motion
            // never leave an orphaned infinite animation running offscreen.
            Artwork(cover: song.cover, size: side * 0.51, radius: side * 0.255, seed: song.album + song.artist)
                .clipShape(Circle())
                .rotationEffect(.degrees(still ? 0 : store.playhead.position * 30))
                .animation(moving ? .linear(duration: 0.12) : nil, value: store.playhead.position)
            Circle().fill(.black).frame(width: side * 0.052, height: side * 0.052)
        }
        .frame(width: side, height: side)
    }
}

private struct PlayerBackground: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var still
    let song: Song
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var artwork: UIImage?
    @State private var tone: CoverTone?
    private var backdropCover: String {
        guard !style.hasPlayerBackdrop, !style.reducedBlur, !reduceTransparency,
              style.background == nil, (style.gradient ?? []).count < 2 else { return "" }
        return song.cover
    }
    private var style: Appearance { store.appearance }

    var body: some View {
        ZStack {
            Color(argb: style.background ?? tone?.deep ?? 0xff272431)
            if let gradient = style.gradient, gradient.count >= 2 {
                LinearGradient(colors: gradient.map(Color.init(argb:)),
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            if style.hasPlayerBackdrop {
                ThemedBackground(lyrics: true)
            } else if !backdropCover.isEmpty, let artwork {
                GeometryReader { proxy in
                    let size = proxy.size
                    Image(uiImage: artwork)
                        .resizable().scaledToFill()
                        .frame(width: size.width, height: size.height)
                        .clipped().scaleEffect(1.2)
                        .blur(radius: min(115, max(24, min(size.width, size.height) * 115 / 1080)))
                        .overlay(Color.black.opacity(0.48))
                        .clipped()
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .ignoresSafeArea()
        .animation(still ? nil : .easeInOut(duration: 0.45), value: tone?.deep)
        .task(id: backdropCover) {
            let cover = backdropCover
            artwork = nil
            guard !cover.isEmpty else { return }
            let image = await ArtworkCache.shared.load(cover, width: 200, store: store)
            guard !Task.isCancelled else { return }
            withAnimation(still ? nil : .easeInOut(duration: 0.35)) { artwork = image }
        }
        .task(id: song.cover) {
            let value = try? await store.fetch(CoverTone.self, "coverTone", ["id": song.cover])
            if !Task.isCancelled { tone = value }
        }
    }
}

private struct LyricPreview: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.colorSchemeContrast) private var contrast
    let height: CGFloat
    let foreground: Color
    let visible: Bool

    var body: some View {
        let current = max(0, store.playhead.lyricAnchor)
        VStack(spacing: height > 92 ? 9 : 6) {
            ForEach(height < 64 ? 0...0 : -1...1, id: \.self) { offset in
                let index = current + offset
                let line = store.lyrics.indices.contains(index) ? store.lyrics[index] : nil
                let primary = offset == 0
                let active = primary && store.playhead.line == index
                let text = line?.displayedText(store.player.lyricMode) ?? ""
                VStack(spacing: 2) {
                    TimedLyricText(text.isEmpty ? " " : text, cues: active && visible ? line?.cues ?? [] : [],
                                   color: foreground, playhead: store.playhead)
                        .font(.sonara(primary ? 16 : 13, primary ? .heading : .body, relativeTo: .subheadline))
                        .lineLimit(1).minimumScaleFactor(0.8)
                    if primary && height > 87 && store.player.lyricMode == "both", let line, line.hasTranslation {
                        Text(verbatim: line.translation).font(.sonara(12, .body, relativeTo: .caption1))
                            .opacity(0.83).lineLimit(1)
                    }
                }
                .opacity(active ? 1 : contrast == .increased ? 0.82 : 0.57)
                .contentTransition(.opacity)
            }
        }
        .animation(still ? nil : .easeOut(duration: 0.24), value: current)
        .frame(height: height)
        .multilineTextAlignment(.center)
    }
}

struct TimeSlider: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.layoutDirection) private var direction
    let song: Song
    let targetPeer: String
    private var current: Bool {
        store.sceneActive && targetPeer == (store.connect.controlling ? store.connect.active : "") &&
            store.player.track?.id == song.id
    }
    @State private var drag: Double?
    @GestureState private var tracking = false
    @State private var remaining = false

    var body: some View {
        let length = store.playhead.duration > 0 ? store.playhead.duration : song.duration
        let time = max(0, min(drag ?? store.playhead.position, length))
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(.primary.opacity(tracking ? 0.26 : 0.17))
                    .frame(width: geo.size.width * (length > 0 ? time / length : 0))
                    .allowsHitTesting(false)
                Color.clear.contentShape(Rectangle())
                    .gesture(scrubGesture(width: geo.size.width, length: length))
                    .accessibilityRepresentation {
                        Slider(value: Binding(get: { time }, set: seek), in: 0...max(1, length)) {
                            Text("Playback Position")
                        }
                        .disabled(length <= 0 || !current)
                        .accessibilityValue(Text(verbatim: "\(time.clockText) / \(length.clockText)"))
                        .accessibilityIdentifier("player.seek")
                    }
                HStack(spacing: 6) {
                    Text(verbatim: time.clockText)
                        .accessibilityIdentifier("player.time").allowsHitTesting(false)
                    Spacer(minLength: 0)
                    Button { remaining.toggle() } label: {
                        Text(verbatim: remaining ? "−" + (length - time).clockText : length.clockText)
                            .opacity(0.7)
                    }.buttonStyle(.plain)
                }
                .font(.sonara(14, .bold, relativeTo: .subheadline))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
                .padding(.horizontal, 18)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
        }
        .frame(height: 52)
        .clipShape(Capsule())
        .glassEffect(.regular, in: .capsule)
        .onChange(of: tracking) { _, active in if !active { cancelDrag() } }
        .onChange(of: current) { _, valid in if !valid { cancelDrag() } }
        .onDisappear { cancelDrag() }
    }

    private func scrubGesture(width: CGFloat, length: Double) -> some Gesture {
        func fraction(_ touch: DragGesture.Value) -> Double {
            let x = min(1, max(0, touch.location.x / max(1, width)))
            return direction == .rightToLeft ? 1 - x : x
        }

        return DragGesture(minimumDistance: 0)
            .updating($tracking) { _, active, _ in active = true }
            .onChanged { touch in
                guard current, length > 0 else { return }
                let progress = fraction(touch)
                drag = progress * length
                if targetPeer.isEmpty {
                    store.command("scrub", ["value": progress, "targetTrack": song.id])
                }
            }
            .onEnded { touch in
                guard drag != nil else { return }
                seek(fraction(touch) * length)
            }
    }

    private func seek(_ value: Double) {
        guard current else { cancelDrag(); return }
        drag = nil
        store.playhead.position = value
        store.command("seek", ["value": value, "targetPeer": targetPeer, "targetTrack": song.id])
    }

    private func cancelDrag() {
        guard drag != nil else { return }
        if targetPeer.isEmpty { store.command("scrub") }
        drag = nil
    }
}

private struct VolumeControl: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.layoutDirection) private var direction
    let targetPeer: String
    @GestureState private var tracking = false
    @State private var drag: Double?
    @State private var lastChange = Date.distantPast
    private var current: Bool {
        store.sceneActive && targetPeer == (store.connect.controlling ? store.connect.active : "") &&
            targetPeer.isEmpty == store.player.remote.isEmpty
    }

    var body: some View {
        let ceiling = targetPeer.isEmpty ? max(0.01, store.audio.ceiling) : 1
        let value = min(ceiling, max(0, drag ?? store.player.volume))
        HStack(spacing: 12) {
            Button("Mute", systemImage: store.player.muted ? "speaker.slash.fill" : "speaker.fill") {
                if current { store.command("mute", ["targetPeer": targetPeer]) }
            }
            .accessibilityAddTraits(store.player.muted ? .isSelected : [])
            .accessibilityIdentifier("player.mute")
            Slider(value: Binding(get: { value }, set: send), in: 0...ceiling) {
                Text("Playback Volume")
            }
            .frame(minHeight: 44)
            .overlay {
                GeometryReader { geo in
                    Color.clear.contentShape(Rectangle())
                        .gesture(volumeGesture(width: geo.size.width, ceiling: ceiling))
                        .accessibilityHidden(true)
                }
            }
            .tint(.secondary).accessibilityIdentifier("player.volume")
            Image(systemName: "speaker.wave.3.fill")
        }
        .labelStyle(.iconOnly).buttonStyle(.plain).font(.footnote.weight(.semibold))
        .foregroundStyle(.secondary)
        .disabled(!current)
        .onChange(of: tracking) { _, active in if !active { drag = nil } }
        .onChange(of: current) { _, valid in if !valid { drag = nil } }
        .onDisappear { drag = nil }
    }

    private func volumeGesture(width: CGFloat, ceiling: Double) -> some Gesture {
        func volume(_ touch: DragGesture.Value) -> Double {
            let x = min(1, max(0, touch.location.x / max(1, width)))
            return (direction == .rightToLeft ? 1 - x : x) * ceiling
        }
        return DragGesture(minimumDistance: 0)
            .updating($tracking) { _, active, _ in active = true }
            .onChanged { touch in
                guard current else { return }
                let value = volume(touch)
                drag = value
                // Preview remote changes here and send only on release.
                if targetPeer.isEmpty && -lastChange.timeIntervalSinceNow > 0.08 {
                    send(value)
                    lastChange = Date()
                }
            }
            .onEnded { touch in
                guard drag != nil else { return }
                drag = nil
                send(volume(touch))
            }
    }

    private func send(_ value: Double) {
        guard current else { return }
        store.command("volume", ["value": value, "targetPeer": targetPeer])
    }
}

private struct SystemVolumeControl: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView()
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

struct VolumeView: View {
    @Environment(SonaraStore.self) private var store
    var body: some View {
        let peer = store.connect.controlling ? store.connect.active : ""
        let local = !store.connect.controlling && store.player.remote.isEmpty
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: local ? "Sonara" : store.player.remote)
                VolumeControl(targetPeer: peer).id(peer)
                if local {
                    Divider().padding(.vertical, 4)
                    Text("This Device").accessibilityIdentifier("player.systemVolumeLabel")
                    HStack(spacing: 12) {
                        SystemVolumeControl().frame(height: 32)
                            .accessibilityIdentifier("player.systemVolume")
                        RoutePicker().frame(width: 50, height: 44)
                    }
                }
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 28).padding(.vertical, 12)
        }
        .scrollBounceBehavior(.basedOnSize)
        .navigationTitle("Playback Volume").navigationBarTitleDisplayMode(.inline)
    }
}

struct QueueView: View {
    @Environment(SonaraStore.self) private var store
    @State private var clear = false
    @State private var create = false
    @State private var edit = EditMode.inactive
    private var remote: Bool { !store.player.remote.isEmpty }

    var body: some View {
        ScrollViewReader { proxy in
            List {
                ForEach(Array(store.queue.enumerated()), id: \.offset) { index, song in
                    SongRow(song: song, current: store.player.index == index,
                            inQueue: true, remove: remote ? nil : { store.set("removeQueue", index) }) {
                        store.set("queueAt", index)
                    }.id(index)
                }
                .onMove(perform: remote ? nil : move)
            }
            .listStyle(.plain)
            .onAppear { proxy.scrollTo(store.player.index, anchor: .center) }
            .overlay { if store.queue.isEmpty { ContentUnavailableView("Empty Queue", systemImage: "list.bullet") } }
        }
        .navigationTitle("Playing Queue")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !remote {
                ToolbarItem(placement: .topBarTrailing) {
                    if edit.isEditing {
                        Button(role: .confirm) { withAnimation { edit = .inactive } }
                    } else {
                        Menu {
                            if store.collection.ops.contains("createPlaylist") {
                                Button("Save as Playlist", systemImage: "text.badge.plus") { create = true }
                            }
                            Button("Reorder", systemImage: "arrow.up.arrow.down") {
                                withAnimation { edit = .active }
                            }
                            Button("Clear Queue", systemImage: "trash", role: .destructive) { clear = true }
                        } label: { Label("More Options", systemImage: "ellipsis") }
                            .accessibilityIdentifier("queue.menu")
                    }
                }
            }
        }
        .environment(\.editMode, $edit)
        .confirmationDialog("Clear Queue?", isPresented: $clear, titleVisibility: .visible) {
            Button("Clear Queue", role: .destructive) { store.command("clearQueue") }
        }
        .playlistName(isPresented: $create, source: store.collection.source, saveQueue: true)
    }

    private func move(_ indices: IndexSet, to target: Int) {
        guard let from = indices.first else { return }
        let to = target > from ? target - 1 : target
        if from != to { store.command("moveQueue", ["from": from, "to": to]) }
    }
}
