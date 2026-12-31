import SwiftUI

/// Controls for a regular-width iPad window. Keep the system accessory for
/// compact windows and phones, including expanded or rotated phones.
struct PadPlayerBar: View {
    let transition: Namespace.ID
    @Environment(SonaraStore.self) private var store
    @Environment(\.dynamicTypeSize) private var type
    @State private var sheet: SongSheet?

    private var player: PlayerState { store.player }
    private var local: Bool { player.remote.isEmpty }
    private var hasSong: Bool { player.track != nil }

    var body: some View {
        GeometryReader { proxy in
            let wide = proxy.size.width >= 600 && !type.isAccessibilitySize
            HStack(spacing: 0) {
                if wide { modes(shuffle: true) }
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
                if wide { modes(shuffle: false) }
                nowPlaying
                    .padding(.horizontal, wide ? 23 : 8)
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
        .frame(height: type.isAccessibilitySize ? 76 : 64)
        .sheet(item: $sheet) { item in
            if let song = player.track {
                SongSheetView(sheet: item, song: song)
                    .overlay(alignment: .bottom) { StatusBanner() }
            }
        }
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
