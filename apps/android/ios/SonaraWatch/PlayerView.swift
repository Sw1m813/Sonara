import SwiftUI

private enum Panel: String, Identifiable {
    case devices, options, seek, playlists
    var id: String { rawValue }
}

struct PlayerView: View {
    let remote: WatchRemote
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isLuminanceReduced) private var dimmed
    @State private var panel: Panel?

    private var accent: Color {
        guard let value = remote.selection.snapshot?.accent else { return .accentColor }
        let r = Double(value >> 16 & 255) / 255, g = Double(value >> 8 & 255) / 255, b = Double(value & 255) / 255
        return 0.21 * r + 0.72 * g + 0.07 * b < 0.58 ? .accentColor : Color(red: r, green: g, blue: b)
    }

    var body: some View {
        NavigationStack {
            Group {
                switch remote.status {
                case .connecting:
                    ProgressView("Connecting…")
                case .offline:
                    message("Device Offline", detail: "Open Sonara on your Mac or iPhone.",
                            icon: "wifi.slash", button: "Retry") { remote.refresh(includePhone: true) }
                case .live:
                    if let player = remote.player, player.hasTrack {
                        NowPlaying(remote: remote, player: player, accent: accent, panel: $panel)
                            .id(player.id)
                    } else if remote.player != nil {
                        message("Nothing Playing", detail: "Start a song on this device.",
                                icon: "music.note", button: "Library") { panel = .playlists }
                    } else {
                        message("Device Offline", detail: "Open Sonara on your Mac or iPhone.",
                                icon: "desktopcomputer", button: "Choose Device") { panel = .devices }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { backdrop }
            .toolbar {
                if remote.status == .live {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { panel = .devices } label: {
                            Image(systemName: remote.player?.local == true ? "iphone" : "desktopcomputer")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                        .buttonBorderShape(.circle)
                        .tint(.white.opacity(0.14))
                        .accessibilityLabel("Choose Device")
                        .accessibilityValue(Text(verbatim: remote.player?.name ?? ""))
                        .accessibilityIdentifier("watch.devices")
                    }
                }
            }
            .sheet(item: $panel) { item in
                NavigationStack {
                    switch item {
                    case .devices: Devices(remote: remote)
                    case .options: Options(remote: remote)
                    case .playlists:
                        if let player = remote.player {
                            WatchLibrary(remote: remote, device: player, close: { panel = nil })
                                .navigationTitle("Library")
                                .navigationDestination(for: WatchLibraryPage.Item.self) { list in
                                    WatchLibrary(remote: remote, device: player, playlist: list, close: { panel = nil })
                                        .navigationTitle("Songs")
                                }
                        }
                    case .seek:
                        if let player = remote.player {
                            SeekView(remote: remote, player: player)
                        }
                    }
                }
                .tint(accent)
            }
            .onChange(of: remote.player?.artworkKey) { _, _ in
                if panel == .seek || (panel == .playlists && remote.player == nil)
                    || (panel == .options && remote.player?.hasTrack != true) { panel = nil }
            }
            .onChange(of: remote.status) { _, status in
                if status != .live { panel = nil }
            }
            .alert(problemText, isPresented: Binding(get: { remote.problem != nil }, set: {
                if !$0 { remote.problem = nil }
            })) { Button("Done", role: .cancel) {} }
        }
        .tint(accent)
    }

    private var problemText: LocalizedStringKey {
        switch remote.problem {
        case "stale": "Track Changed"
        case "disconnected": "Device Offline"
        case "empty": "Nothing Playing"
        default: "Unable to control playback."
        }
    }

    private var backdrop: some View {
        // The artwork can be wider than the safe area after aspect fill. Clip
        // the blur and its scrim to the same full display, including the chin.
        Color.black.overlay {
            if !opaque && !dimmed && contrast == .standard {
                GeometryReader { proxy in
                    Group {
                        if let artwork = remote.artwork, remote.status == .live {
                            Image(uiImage: artwork).resizable().scaledToFill()
                                .frame(width: proxy.size.width, height: proxy.size.height)
                                .scaleEffect(1.35).blur(radius: 26).opacity(0.52)
                        } else {
                            RadialGradient(colors: [accent.opacity(0.29), .black], center: .topLeading,
                                           startRadius: 4, endRadius: 200)
                        }
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .overlay {
                        LinearGradient(colors: [.clear, .black.opacity(0.86)], startPoint: .top, endPoint: .bottom)
                    }
                    .clipped()
                }
            }
        }.ignoresSafeArea()
    }

    private func message(_ title: LocalizedStringKey, detail: LocalizedStringKey, icon: String,
                         button: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        ScrollView {
            VStack(spacing: 7) {
                Image(systemName: icon).font(.title2).foregroundStyle(accent).accessibilityHidden(true)
                Text(title).font(.headline)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
                Button(button, action: action).buttonStyle(.glass)
            }
            .multilineTextAlignment(.center).padding(.horizontal, 4)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollBounceBehavior(.basedOnSize)
    }
}

private struct NowPlaying: View {
    let remote: WatchRemote
    let player: WatchPlayer
    let accent: Color
    @Binding var panel: Panel?
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.isLuminanceReduced) private var dimmed
    @ScaledMetric(relativeTo: .headline) private var titleSize: CGFloat = 17
    @ScaledMetric(relativeTo: .caption) private var artistSize: CGFloat = 13
    private var level: Double { remote.pendingVolume ?? (player.muted ? 0 : player.volume) }
    private var volume: Binding<Double> {
        Binding(get: { level }, set: { remote.setVolume($0, for: player) })
    }

    private func togglePlayback() {
        guard panel == nil, !remote.busy, player.hasTrack else { return }
        remote.command(player.request(player.playing ? .pause : .play))
    }

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.height < 172
            if type.isAccessibilitySize {
                ScrollView { deck(compact: false) }
            } else {
                deck(compact: compact)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .focusable(player.supportsVolume && panel == nil)
                    .digitalCrownRotation(detent: volume, from: 0, through: max(0.01, player.volumeCeiling),
                                          by: 0.025, sensitivity: .low, isContinuous: false)
                    .scrollIndicators(.never, axes: .vertical)
            }
        }
    }

    private func deck(compact: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Group {
                    if let image = remote.artwork {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        LinearGradient(colors: [.indigo, .purple, .pink], startPoint: .topLeading,
                                       endPoint: .bottomTrailing)
                            .overlay { Image(systemName: "music.note").font(.title3.bold()) }
                    }
                }
                .frame(width: compact ? 37 : 46, height: compact ? 37 : 46)
                .clipShape(.rect(cornerRadius: 9))
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: player.title)
                        .font(.system(size: compact ? titleSize - 1 : titleSize, weight: .bold, design: .rounded))
                        .lineLimit(type.isAccessibilitySize ? 3 : 1)
                        .minimumScaleFactor(0.82)
                    Group {
                        if player.artist.isEmpty && player.album.isEmpty { Text("Unknown Artist") }
                        else { Text(verbatim: player.artist.isEmpty ? player.album : player.artist) }
                    }
                    .font(.system(size: artistSize, weight: .medium)).foregroundStyle(.white.opacity(0.77)).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .combine)
            .privacySensitive()
            .padding(.horizontal, 4)
            .padding(.top, 5)
            .contentShape(Rectangle())
            .onTapGesture(count: 2, perform: togglePlayback)
            .accessibilityIdentifier("watch.trackInfo")
            Spacer(minLength: 0)
            TimelineView(.periodic(from: .now, by: dimmed ? 60 : 1)) { context in
                let position = player.elapsed(since: remote.selection.timestamp, at: context.date)
                Button { panel = .seek } label: {
                    VStack(spacing: 3) {
                        Meter(fraction: player.duration > 0 ? position / player.duration : 0, color: .white)
                        HStack {
                            Text(timeString(position))
                            Spacer()
                            Text(timeString(player.duration))
                        }
                        .font(.system(size: 12, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.76))
                    }
                    .frame(height: compact ? 31 : 37)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 5)
                .disabled(player.duration <= 0)
                .accessibilityLabel("Playback Position")
                .accessibilityValue(Text(timeString(position)))
                .accessibilityIdentifier("watch.seek")
            }
            HStack(spacing: 0) {
                skip(.prev, title: "Previous", icon: "backward.fill")
                Spacer(minLength: 0)
                Button(action: togglePlayback) {
                    Image(systemName: player.playing ? "pause.fill" : "play.fill")
                        .font(.system(size: compact ? 21 : 24, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(width: compact ? 46 : 54, height: compact ? 46 : 54)
                }
                .buttonStyle(.glassProminent).buttonBorderShape(.circle).tint(.white)
                .handGestureShortcut(.primaryAction, isEnabled: panel == nil && player.hasTrack && !remote.busy)
                .controlSize(compact ? .regular : .large)
                .accessibilityLabel(player.playing ? Text("Pause") : Text("Play"))
                .accessibilityIdentifier("watch.transport")
                Spacer(minLength: 0)
                skip(.next, title: "Next", icon: "forward.fill")
            }
            .disabled(remote.busy)
            .padding(.horizontal, compact ? 1 : 6)
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                Button { panel = .playlists } label: {
                    Image(systemName: "music.note.list").font(.body.weight(.semibold))
                        .frame(width: 38, height: compact ? 32 : 38)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Library")
                .accessibilityIdentifier("watch.playlists")
                if player.supportsVolume {
                    Button { remote.command(player.request(.mute)) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: player.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .font(.caption.weight(.semibold))
                            Meter(fraction: level, color: accent)
                        }
                        .frame(height: compact ? 32 : 38)
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel(player.muted ? Text("Unmute") : Text("Mute"))
                    .accessibilityIdentifier("watch.volume")
                    .accessibilityValue(Text(level, format: .percent.precision(.fractionLength(0))))
                    .accessibilityAdjustableAction { direction in
                        remote.setVolume(level + (direction == .increment ? 0.05 : -0.05), for: player)
                    }
                } else {
                    Spacer()
                }
                Button { panel = .options } label: {
                    Image(systemName: "ellipsis").font(.headline.bold())
                        .frame(width: 38, height: compact ? 32 : 38)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("More Options")
                .accessibilityIdentifier("watch.options")
            }
            .buttonStyle(.plain)
            .padding(.horizontal, compact ? 4 : 9)
        }
        .padding(.horizontal, 4)
    }

    private func skip(_ action: WatchRequest.Action, title: LocalizedStringKey, icon: String) -> some View {
        Button { remote.command(player.request(action)) } label: {
            Image(systemName: icon).font(.system(size: 21, weight: .bold))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(title)
        .accessibilityIdentifier("watch." + action.rawValue)
    }
}

private struct Meter: View {
    let fraction: Double
    let color: Color
    var body: some View {
        GeometryReader { proxy in
            Capsule().fill(.white.opacity(0.24))
                .overlay(alignment: .leading) {
                    Capsule().fill(color).frame(width: proxy.size.width * min(1, max(0, fraction)))
                }
        }
        .frame(height: 4)
    }
}

private func timeString(_ seconds: Double) -> String {
    Duration.seconds(Int(max(0, min(seconds, 31_536_000))))
        .formatted(.time(pattern: seconds < 3600 ? .minuteSecond : .hourMinuteSecond))
}

private struct Devices: View {
    let remote: WatchRemote
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section {
                ForEach(remote.players) { player in
                    let selected = remote.selection.target == player.id
                    Button {
                        remote.select(player)
                        dismiss()
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: player.local ? "iphone" : "desktopcomputer")
                                .foregroundStyle(.tint)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: player.name).font(.headline).lineLimit(2)
                                Group {
                                    if player.hasTrack { Text(verbatim: player.title) }
                                    else { Text("Nothing Playing") }
                                }
                                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                if remote.directIDs.contains(player.id) {
                                    Label("Direct", systemImage: "wifi")
                                        .font(.caption2).foregroundStyle(.tint)
                                        .accessibilityIdentifier("watch.direct")
                                }
                            }
                            Spacer(minLength: 0)
                            if selected { Image(systemName: "checkmark").foregroundStyle(.tint) }
                        }
                    }
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            } footer: {
                if remote.players.allSatisfy(\.local) {
                    Text("Connect a computer in Settings → Connect on iPhone.")
                }
            }
            Button("Refresh", systemImage: "arrow.clockwise") { remote.refresh(includePhone: true) }
        }
        .navigationTitle("Devices")
        .onAppear { remote.refresh(includePhone: true) }
    }
}

private struct Options: View {
    let remote: WatchRemote
    private var mode: LocalizedStringKey {
        switch remote.player?.loop {
        case "all": "Repeat All"
        case "one": "Repeat One"
        default: "Repeat Off"
        }
    }

    var body: some View {
        List {
            if let player = remote.player {
                if player.supportsVolume {
                    Section {
                        let volume = remote.pendingVolume ?? (player.muted ? 0 : player.volume)
                        HStack {
                            Button("Volume Down", systemImage: "minus") {
                                remote.setVolume(volume - 0.05, for: player)
                            }
                            Text(volume, format: .percent.precision(.fractionLength(0)))
                                .monospacedDigit().minimumScaleFactor(0.7).lineLimit(1)
                                .frame(maxWidth: .infinity)
                            Button("Volume Up", systemImage: "plus") {
                                remote.setVolume(volume + 0.05, for: player)
                            }
                        }
                        .buttonStyle(.borderless).labelStyle(.iconOnly)
                        .buttonBorderShape(.circle)
                    } header: {
                        Text("Playback Volume")
                    } footer: {
                        Text("Turn the Digital Crown to adjust the volume.")
                    }
                }
                Button {
                    remote.command(player.request(.shuffle))
                } label: {
                    HStack {
                        Label("Shuffle", systemImage: "shuffle")
                        Spacer()
                        if player.shuffle { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    }
                }
                .accessibilityValue(player.shuffle ? Text("On") : Text("Off"))
                Button { remote.command(player.request(.repeatMode)) } label: {
                    Label(mode, systemImage: player.loop == "one" ? "repeat.1" : "repeat")
                }
                if player.supportsVolume {
                    Button { remote.command(player.request(.mute)) } label: {
                        if player.muted { Label("Unmute", systemImage: "speaker.wave.2") }
                        else { Label("Mute", systemImage: "speaker.slash") }
                    }
                }
            }
            VStack(spacing: 2) {
                Text(verbatim: "Sonara \(SonaraAppInfo.version)").fontWeight(.medium)
                Text(verbatim: SonaraAppInfo.authors)
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("watch.about")
        }
        .disabled(remote.busy)
        .navigationTitle("Playback")
    }
}

private struct SeekView: View {
    let remote: WatchRemote
    let player: WatchPlayer
    @Environment(\.dismiss) private var dismiss
    @State private var position: Double

    init(remote: WatchRemote, player: WatchPlayer) {
        self.remote = remote
        self.player = player
        _position = State(initialValue: player.elapsed(since: remote.selection.timestamp, at: Date()))
    }

    var body: some View {
        VStack(spacing: 8) {
            Text(timeString(position)).font(.title2.monospacedDigit().bold()).lineLimit(1)
            Meter(fraction: position / max(1, player.duration), color: .accentColor)
            HStack {
                Button("Back 15 Seconds", systemImage: "gobackward.15") { position = max(0, position - 15) }
                Button("Forward 15 Seconds", systemImage: "goforward.15") {
                    position = min(player.duration, position + 15)
                }
            }
            .labelStyle(.iconOnly)
            .controlSize(.small)
            Button("Done") {
                remote.command(player.request(.seek, value: position))
                dismiss()
            }
            .buttonStyle(.glassProminent)
            .disabled(remote.busy)
        }
        .padding(.horizontal, 6)
        .focusable()
        .digitalCrownRotation(detent: $position, from: 0, through: max(1, player.duration), by: 1)
        .navigationTitle("Seek")
    }
}

// The list and the detail screen keep the device they were opened on.
// A selection is resolved by the owning player, never by a watch-side index.
struct WatchLibrary: View {
    typealias Item = WatchLibraryPage.Item
    let remote: WatchRemote
    let device: WatchPlayer
    var playlist: Item?
    var album = false
    let close: () -> Void
    @State private var items: [Item] = []
    @State private var loading = false
    @State private var starting = false
    @State private var more = false
    @State private var error: String?
    @State private var offset = 0

    var body: some View {
        List {
            Section {
                if playlist == nil && device.supportsPlaylists != false {
                    NavigationLink {
                        AlbumBrowser(remote: remote, device: device, close: close)
                    } label: {
                        Label("Albums", systemImage: "square.stack.fill")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.tint)
                    }
                    .accessibilityIdentifier("watch.albums")
                }
                if playlist != nil && !items.isEmpty {
                    Button("Play All", systemImage: "play.fill") { play(nil) }
                        .foregroundStyle(.tint)
                        .accessibilityIdentifier("watch.playAll")
                }
                ForEach(items) { item in
                    if playlist != nil {
                        Button { play(item) } label: { row(item) }
                            .accessibilityIdentifier("watch.song")
                    } else {
                        NavigationLink(value: item) { row(item) }
                            .accessibilityIdentifier("watch.list")
                    }
                }
                if loading || starting {
                    ProgressView().frame(maxWidth: .infinity)
                } else if let error {
                    Text(errorText(error)).font(.footnote).fixedSize(horizontal: false, vertical: true)
                    if error != "unsupported" {
                        Button("Retry", systemImage: "arrow.clockwise") { Task { await load(reset: true) } }
                    }
                } else if items.isEmpty {
                    if playlist == nil { Text("No Playlists") } else { Text("No Songs") }
                } else if more {
                    Button("Load More", systemImage: "chevron.down") { Task { await load(reset: false) } }
                }
            } header: {
                Text(verbatim: playlist?.title ?? device.name).lineLimit(2)
            }
        }
        .disabled(starting)
        .privacySensitive()
        .task {
            if items.isEmpty { await load(reset: true) }
        }
    }

    private func row(_ item: Item) -> some View {
        HStack(spacing: 6) {
            if playlist == nil {
                Image(systemName: "music.note.list").foregroundStyle(.tint)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: item.title).font(.body.weight(.semibold)).lineLimit(2)
                if !item.subtitle.isEmpty {
                    Text(verbatim: item.subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            if playlist == nil && item.count > 0 {
                Spacer(minLength: 0)
                Text(item.count, format: .number).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func load(reset: Bool) async {
        guard !loading && !starting else { return }
        guard device.supportsPlaylists != false else { error = "unsupported"; return }
        loading = true
        defer { loading = false }
        let start = reset ? 0 : offset
        let request = WatchRequest(action: playlist == nil ? .playlists : (album ? .albumTracks : .tracks),
                                   target: device.id, playlistID: playlist?.id, offset: start)
        let page = await remote.library(request)
        guard !Task.isCancelled else { return }
        error = page.error
        guard error == nil else { return }
        if reset { items = [] }
        var seen = Set(items.map(\.id))
        items.append(contentsOf: page.items.filter { seen.insert($0.id).inserted })
        more = page.more && !page.items.isEmpty
        offset = start + page.items.count
    }

    private func play(_ song: Item?) {
        guard let playlist, !starting && !loading else { return }
        starting = true
        Task {
            let request = WatchRequest(action: album ? .playAlbum : .playPlaylist, target: device.id,
                                       trackID: song?.id ?? "", playlistID: playlist.id)
            let result = await remote.library(request)
            starting = false
            if let failure = result.error { error = failure } else { close() }
        }
    }

    private func errorText(_ reason: String) -> LocalizedStringKey {
        switch reason {
        case "unsupported": "Update Sonara on the computer to browse playlists."
        case "stale": album ? "Album Changed" : "Playlist Changed"
        case "disconnected": "Device Offline"
        case "empty": "No Songs"
        default: album ? "Couldn’t load albums." : "Couldn’t load the playlist."
        }
    }
}
