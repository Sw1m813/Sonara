import SwiftUI

/// Floating desktop transport for wide windows and unfolded phones.
struct PadPlayerBar: View {
    let transition: Namespace.ID
    @Environment(SonaraStore.self) private var store
    @Environment(\.dynamicTypeSize) private var type
    @State private var showVolume = false
    @State private var sheet: SongSheet?

    private var player: PlayerState { store.player }
    private var local: Bool { player.remote.isEmpty }
    private var hasSong: Bool { player.track != nil }

    var body: some View {
        GeometryReader { proxy in
            let wide = proxy.size.width >= 600 && !type.isAccessibilitySize
            if UIDevice.current.userInterfaceIdiom == .pad && proxy.size.width >= 710 && wide {
                desktopDock(roomy: proxy.size.width >= 850)
            } else {
            HStack(spacing: 0) {
                if wide { nowPlaying.padding(.trailing, 16); modes(shuffle: true) }
                transport
                if wide { modes(shuffle: false) }
                if !wide { nowPlaying.padding(.horizontal, 8) }
                menu(wide: wide)
                if wide {
                    control("Lyrics", "quote.bubble", "lyrics", size: 18) {
                        store.startWithLyrics = true
                        store.showingPlayer = true
                    }.disabled(!local || !hasSong)
                }
                control("Playing Queue", "list.bullet", "queue", size: 18) { store.modal = .queue }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, wide ? 14 : 9)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .glassEffect(.regular, in: .capsule)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("pad.transport")
            }
        }
        .frame(height: type.isAccessibilitySize ? 76 : 64)
        .sheet(item: $sheet) { item in
            if let song = player.track {
                SongSheetView(sheet: item, song: song)
                    .overlay(alignment: .bottom) { StatusBanner() }
            }
        }
    }

    private var transport: some View {
        HStack(spacing: 0) {
            control("Previous", "backward.fill", "prev", size: 21) { store.command("prev") }
                .disabled(!hasSong)
            control(player.playing ? "Pause" : "Play", player.playing ? "pause.fill" : "play.fill",
                    "toggle", size: 28) {
                if hasSong { store.command("toggle") }
                else if let first = store.library.songs.firstIndex(where: { !$0.unavailable }) {
                    store.play(store.library.songs, at: first)
                } else { store.tab = .library }
            }
            control("Next", "forward.fill", "next", size: 21) { store.command("next") }
                .disabled(!hasSong)
        }
    }

    private func desktopDock(roomy: Bool) -> some View {
        HStack(spacing: 7) {
            HStack(spacing: 4) {
                nowPlaying
                if roomy, local, let song = player.track {
                    let liked = store.collection.liked.contains(song.id)
                    control(liked ? "Remove from Favorites" : "Favorite",
                            liked ? "heart.fill" : "heart", "like", size: 17) {
                        store.choose("like", song.id)
                    }.foregroundStyle(liked ? Color.sonaraHeart : Color.primary)
                }
            }
            .padding(.horizontal, 10).frame(maxWidth: roomy ? 265 : 170, minHeight: 52)
            .glassEffect(.regular, in: .capsule)
            if let song = player.track {
                TimeSlider(song: song, targetPeer: player.peer ?? "")
                    .id(song.id).id(player.peer)
                    .frame(minWidth: 150, maxWidth: .infinity)
            }
            modes(shuffle: true).frame(width: 50, height: 50).glassEffect(.regular, in: .circle)
            transport.padding(.horizontal, 8).frame(height: 52).glassEffect(.regular, in: .capsule)
            modes(shuffle: false).frame(width: 50, height: 50).glassEffect(.regular, in: .circle)
            if roomy {
                control("Playback Volume", player.muted ? "speaker.slash" : "speaker.wave.2", "volume", size: 18) {
                    showVolume = true
                }
                .frame(width: 50, height: 50).glassEffect(.regular, in: .circle)
                .popover(isPresented: $showVolume) { VolumeView().frame(width: 320, height: 230) }
            }
            control("Playing Queue", "list.bullet", "queue", size: 18) { store.modal = .queue }
                .frame(width: 50, height: 50).glassEffect(.regular, in: .circle)
            if roomy {
                control("Sonara Connect", UIImage(systemName: "desktopcomputer.and.iphone") == nil ? "hifispeaker.2" : "desktopcomputer.and.iphone", "connect", size: 18) {
                    store.modal = .connect
                }.frame(width: 50, height: 50).glassEffect(.regular, in: .circle)
            }
            menu(wide: true).frame(width: 50, height: 50).glassEffect(.regular, in: .circle)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("pad.transport")
    }

    private func control(_ label: LocalizedStringKey, _ symbol: String, _ id: String,
                         size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 44, height: 48)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(label))
        .accessibilityIdentifier("mini." + id)
        .hoverEffect(.highlight)
    }

    private func modes(shuffle: Bool) -> some View {
        let active = hasSong && (shuffle ? player.shuffle : player.loop != "off")
        let name: LocalizedStringKey = !active ? "Off" : shuffle ? "Shuffle" :
            player.loop == "one" ? "Repeat One" : "Repeat All"
        let command = shuffle ? "shuffle" : "repeat"
        return control(shuffle ? "Shuffle" : "Repeat",
                       !shuffle && player.loop == "one" ? "repeat.1" : command,
                       command, size: 15) { store.command(command) }
            .foregroundStyle(active ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
            .accessibilityValue(Text(name))
            .accessibilityAddTraits(active ? .isSelected : [])
            .disabled(!hasSong)
    }

    private var nowPlaying: some View {
        Button {
            if hasSong { store.showingPlayer = true } else { store.tab = .library }
        } label: {
            HStack(spacing: 10) {
                if let song = player.track {
                    Artwork(cover: song.cover, size: 44, radius: 9, seed: song.album + song.artist)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: song.title).font(.subheadline.weight(.semibold))
                        Text(verbatim: local ? song.subtitle : player.remote)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    .multilineTextAlignment(.leading)
                } else {
                    Image(systemName: "music.note")
                        .font(.title3)
                        .frame(width: 44, height: 44)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 9))
                        .accessibilityHidden(true)
                    Text("Not Playing").font(.subheadline).lineLimit(1)
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .contentShape(Rectangle())
        }
        .modifier(MiniPlayerSwipe())
        .matchedTransitionSource(id: "playing", in: transition)
        .accessibilityLabel(player.track.map { Text(verbatim: $0.title + ", " + (local ? $0.subtitle : player.remote)) } ?? Text("Not Playing"))
        .accessibilityHint(hasSong ? Text("Show Now Playing") : Text("Library"))
        .accessibilityIdentifier("mini.open")
    }

    private func menu(wide: Bool) -> some View {
        Menu {
            if !wide, hasSong {
                Section {
                    Button("Shuffle", systemImage: "shuffle") { store.command("shuffle") }
                    Button("Repeat", systemImage: "repeat") { store.command("repeat") }
                    if local {
                        Button("Lyrics", systemImage: "quote.bubble") {
                            store.startWithLyrics = true
                            store.showingPlayer = true
                        }
                    }
                }
            }
            if wide && local && hasSong {
                Button("Lyrics", systemImage: "quote.bubble") {
                    store.startWithLyrics = true
                    store.showingPlayer = true
                }
            }
            if local, let song = player.track {
                SongActions(song: song, sheet: $sheet, inQueue: true)
            }
            Section {
                Button("Audio Settings", systemImage: "slider.horizontal.3") { store.modal = .audio }
                Button("Sonara Connect", systemImage: "hifispeaker.2") { store.modal = .connect }
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 18, weight: .bold))
                .frame(width: 44, height: 48).contentShape(Rectangle())
        }
        .accessibilityLabel("More Options")
        .accessibilityIdentifier("mini.menu")
        .hoverEffect(.highlight)
    }
}
