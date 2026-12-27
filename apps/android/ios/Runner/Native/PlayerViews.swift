import SwiftUI

private enum PlayerPanel: String, Identifiable {
    case queue, sleep, lyrics, audio, connect, volume, signal
    var id: String { rawValue }
}

struct PlayerView: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var type
    @State private var songSheet: SongSheet?
    @State private var panel: PlayerPanel?
    @State private var lyrics: Bool
    init(lyrics: Bool = false) { _lyrics = State(initialValue: lyrics) }
    private var local: Bool { store.player.remote.isEmpty }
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
                    }
                    .foregroundStyle(foreground)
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
        .tint(foreground)
        .preferredColorScheme(scheme)
        .overlay(alignment: .top) {
            if panel == nil, songSheet == nil, store.pendingPackage == nil { StatusBanner() }
        }
        .accessibilityAction(.escape) { dismiss() }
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
            .presentationDetents(item == .volume ? [.height(220), .medium] : item == .sleep ? [.medium, .large] : [.large])
            .overlay(alignment: .bottom) { if store.pendingPackage == nil { StatusBanner() } }
        }
        .onChange(of: local) { _, isLocal in if !isLocal { lyrics = false } }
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
        #if compiler(>=6.4.1)
        if #available(iOS 27.1, *), useArrangement(in: geo) {
            ArrangementView {
                GeometryReader { pane in
                    if lyrics, local {
                        LyricsView().padding(.horizontal, 22)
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
                            if roomy && !lyrics {
                                preview(height: min(150, height - 370))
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
        if let division = SonaraDivision.active(in: geo) {
            return division.axis == .vertical ? division.second >= 260 :
                min(division.first, division.second) >= 300
        }
        return geo.size.width >= 660 && geo.size.height >= 420 && geo.size.width > geo.size.height
    }

    // Keep the seek and transport controls at the same height when switching pages.
    @ViewBuilder private func layout(_ song: Song, size: CGSize) -> some View {
        let wide = size.width > 540 && size.width > size.height * 1.12
        if wide {
            HStack(spacing: 26) {
                if lyrics {
                    LyricsView().padding(.horizontal, 8)
                } else {
                    artwork(song, side: max(86, min(size.height - 30, (size.width - 90) * 0.46, 455)))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                ScrollView {
                    VStack(spacing: size.height > 405 ? 16 : 6) {
                        title(song, compact: size.height < 348)
                        if size.height > 450, !lyrics { preview(height: min(126, size.height - 336)) }
                        deck(song, compact: size.height < 405)
                    }
                    .frame(maxWidth: 500, minHeight: max(1, size.height - 5))
                    .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(width: min(size.width * 0.5, 550))
            }
            .padding(.horizontal, 23)
        } else {
            VStack(spacing: 0) {
                GeometryReader { geo in
                    TabView(selection: $lyrics) {
                        coverPage(song, size: geo.size).tag(false)
                        if local {
                            VStack(spacing: 5) {
                                HStack(spacing: 12) {
                                    artwork(song, side: 46)
                                    title(song, compact: true, leading: true)
                                    Spacer(minLength: 0)
                                    Button("Lyrics Options", systemImage: "textformat.size") { panel = .lyrics }
                                        .buttonStyle(.glass).buttonBorderShape(.circle).labelStyle(.iconOnly)
                                        .accessibilityIdentifier("player.lyricOptions")
                                }
                                .padding(.vertical, 9)
                                LyricsView(visible: lyrics)
                            }
                            .padding(.horizontal, 21)
                            .tag(true)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                }
                deck(song, compact: size.height < 585)
                    .padding(.horizontal, min(32, size.width * 0.053))
                    .padding(.bottom, 4)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 650)
            .frame(maxWidth: .infinity)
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

    private func coverPage(_ song: Song, size: CGSize) -> some View {
        let compact = size.height < 415 || type.isAccessibilitySize
        let showPreview = local && size.height > 330 && !store.lyrics.isEmpty && !type.isAccessibilitySize
        let previewHeight = showPreview ? min(122, max(66, size.height * 0.21)) : 0
        let reserved: CGFloat = (compact ? 116 : 151) + previewHeight
        let side = max(90, min(size.width * (style.layout == "immersive" ? 0.84 : 0.67), size.height - reserved, 402))
        return ScrollView {
            VStack(spacing: 0) {
                Spacer(minLength: 7)
                artwork(song, side: side).padding(.bottom, compact ? 12 : 20)
                title(song, compact: compact).padding(.horizontal, 22)
                if local {
                    signal.padding(.top, compact ? 7 : 12)
                }
                Spacer(minLength: 9)
                if showPreview { preview(height: previewHeight) }
            }
            .frame(maxWidth: .infinity, minHeight: max(0, size.height))
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
    }

    @ViewBuilder private func artwork(_ song: Song, side: CGFloat) -> some View {
        let cover = Group {
            if style.layout == "vinyl" && side > 70 {
                VinylCover(song: song, side: side)
            } else {
                Artwork(cover: song.cover, size: side, radius: min(side * 0.32, style.corner ?? side * 0.058),
                        seed: song.album + song.artist)
            }
        }
        .shadow(color: .black.opacity(0.26), radius: side * 0.073, y: side * 0.045)
        if local {
            Button(action: toggleLyrics) { cover }
                .buttonStyle(.plain)
                .accessibilityLabel(lyrics ? Text("Now Playing") : Text("Show Lyrics"))
                .accessibilityIdentifier("player.artwork")
        } else {
            cover
        }
    }

    @ViewBuilder private func preview(height: CGFloat) -> some View {
        if local && !store.lyrics.isEmpty {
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

    private func deck(_ song: Song, compact: Bool) -> some View {
        VStack(spacing: compact ? 3 : 7) {
            TimeSlider(song: song)
            TransportControls(compact: compact, foreground: foreground) { panel = .queue }
            HStack(spacing: 8) {
                Button { panel = .connect } label: {
                    Label {
                        Text(verbatim: local ? "This Device".localized : store.player.remote)
                            .lineLimit(1).minimumScaleFactor(0.78)
                    } icon: { Image(systemName: "hifispeaker.2") }
                }
                .font(.sonara(12, .semi, relativeTo: .footnote))
                .buttonStyle(.glass).buttonBorderShape(.capsule)
                .labelStyle(.titleAndIcon)
                .accessibilityIdentifier("player.connect")
                Spacer(minLength: 0)
                if local && store.player.sleepEnabled {
                    Button("Sleep Timer", systemImage: "moon.fill") { panel = .sleep }
                }
                if local {
                    RoutePicker().frame(width: 44, height: 44)
                }
                Button("Playback Volume", systemImage: store.player.muted ? "speaker.slash" : "speaker.wave.2") {
                    panel = .volume
                }
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityIdentifier("player.volumeButton")
                if local {
                    Button("Lyrics", systemImage: lyrics ? "quote.bubble.fill" : "quote.bubble") { toggleLyrics() }
                        .frame(minWidth: 44, minHeight: 44)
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
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.26)) { lyrics.toggle() }
    }
}

private struct VinylCover: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.scenePhase) private var phase
    let song: Song
    let side: CGFloat

    var body: some View {
        let moving = store.player.playing && !still && phase == .active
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
    @State private var tone: CoverTone?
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
            }
        }
        .ignoresSafeArea()
        .animation(still ? nil : .easeInOut(duration: 0.45), value: tone?.deep)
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
            ForEach(-1...1, id: \.self) { offset in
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

private struct TimeSlider: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.scenePhase) private var phase
    let song: Song
    @State private var drag: Double?
    @State private var remaining = false

    var body: some View {
        let length = store.playhead.duration > 0 ? store.playhead.duration : song.duration
        let time = max(0, min(drag ?? store.playhead.position, length))
        VStack(spacing: 0) {
            Slider(value: Binding(get: { time }, set: { value in
                drag = value
                if length > 0, store.player.remote.isEmpty {
                    store.set("scrub", value / length)
                }
            }), in: 0...max(1, length)) {
                Text("Playback Position")
            } onEditingChanged: { editing in
                if !editing, let value = drag {
                    store.playhead.position = value
                    store.set("seek", value)
                    drag = nil
                }
            }
            .disabled(length <= 0)
            .accessibilityValue(Text(verbatim: "\(time.clockText) / \(length.clockText)"))
            .accessibilityIdentifier("player.seek")
            HStack {
                Text(verbatim: time.clockText).accessibilityIdentifier("player.time")
                Spacer()
                Button { remaining.toggle() } label: {
                    Text(verbatim: remaining ? "−" + (length - time).clockText : length.clockText)
                }.buttonStyle(.plain)
            }.font(.sonara(12, .semi, relativeTo: .caption1)).monospacedDigit().opacity(0.83)
        }
        .onChange(of: song.id) { _, _ in cancelDrag() }
        .onChange(of: store.player.remote) { _, _ in cancelDrag() }
        .onChange(of: phase) { _, next in if next != .active { cancelDrag() } }
        .onDisappear { cancelDrag() }
    }

    private func cancelDrag() {
        guard drag != nil else { return }
        store.command("scrub")
        drag = nil
    }
}

private struct TransportControls: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    let compact: Bool
    let foreground: Color
    let queue: () -> Void
    private var mode: String {
        store.player.shuffle ? "shuffle" : store.player.loop == "one" ? "repeat.1" : "repeat"
    }
    private var modeName: LocalizedStringKey {
        store.player.shuffle ? "Shuffle" : store.player.loop == "one" ? "Repeat One" :
            store.player.loop == "off" ? "Off" : "Repeat All"
    }

    var body: some View {
        let enabled = store.player.shuffle || store.player.loop != "off"
        HStack(spacing: 3) {
            Button("Playback Mode", systemImage: mode) { store.command("cycleMode") }
                .font(.body.weight(.semibold))
                .foregroundStyle(enabled ? store.appearance.brand(scheme) : foreground.opacity(0.76))
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityValue(Text(modeName))
                .accessibilityIdentifier("player.mode")
                .contextMenu {
                    Button("Shuffle", systemImage: "shuffle") { store.command("shuffle") }
                    Button("Repeat", systemImage: "repeat") { store.command("repeat") }
                }
            Spacer(minLength: 0)
            Button("Previous", systemImage: "backward.fill") { store.command("prev") }
                .frame(minWidth: 46, minHeight: 44)
                .accessibilityIdentifier("player.prev")
            Spacer(minLength: 0)
            Button { store.command("toggle") } label: {
                Image(systemName: store.player.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: compact ? 19 : 23, weight: .semibold))
                    .foregroundStyle(scheme == .dark ? .black : .white)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: compact ? 35 : 47, height: compact ? 35 : 47)
                    .padding(.leading, store.player.playing ? 0 : 2)
            }
            .buttonStyle(.glassProminent).buttonBorderShape(.circle).tint(foreground)
            .accessibilityIdentifier("player.toggle")
            .accessibilityLabel(store.player.playing ? Text("Pause") : Text("Play"))
            Spacer(minLength: 0)
            Button("Next", systemImage: "forward.fill") { store.command("next") }
                .frame(minWidth: 46, minHeight: 44)
                .accessibilityIdentifier("player.next")
            Spacer(minLength: 0)
            Button("Playing Queue", systemImage: "list.bullet", action: queue)
                .font(.body.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityIdentifier("player.queue")
        }
        .labelStyle(.iconOnly).buttonStyle(.plain)
        .font((compact ? Font.title3 : .title2).weight(.medium))
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

private struct VolumeControl: View {
    @Environment(SonaraStore.self) private var store
    @State private var drag: Double?
    @State private var lastChange = Date.distantPast

    var body: some View {
        let ceiling = store.player.remote.isEmpty ? max(0.01, store.audio.ceiling) : 1
        let value = min(ceiling, max(0, drag ?? store.player.volume))
        HStack(spacing: 12) {
            Button("Mute", systemImage: store.player.muted ? "speaker.slash.fill" : "speaker.fill") {
                store.command("mute")
            }
            .accessibilityAddTraits(store.player.muted ? .isSelected : [])
            .accessibilityIdentifier("player.mute")
            Slider(value: Binding(get: { value }, set: { new in
                drag = new
                if -lastChange.timeIntervalSinceNow > 0.08 {
                    store.set("volume", new)
                    lastChange = Date()
                }
            }), in: 0...ceiling) {
                Text("Playback Volume")
            } onEditingChanged: { editing in
                if !editing, let drag { store.set("volume", drag); self.drag = nil }
            }.tint(.secondary).accessibilityIdentifier("player.volume")
            Image(systemName: "speaker.wave.3.fill")
        }
        .labelStyle(.iconOnly).buttonStyle(.plain).font(.footnote.weight(.semibold))
        .foregroundStyle(.secondary)
    }
}

private struct VolumeView: View {
    var body: some View {
        VStack(spacing: 16) {
            VolumeControl().padding(.horizontal)
            RoutePicker().frame(width: 50, height: 44)
        }.padding().navigationTitle("Playback Volume").navigationBarTitleDisplayMode(.inline)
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
