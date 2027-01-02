import SwiftUI

struct SonaraRoot: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @AppStorage("appearance") private var mode = "system"
    @AppStorage("language") private var language = "system"
    @Environment(\.horizontalSizeClass) private var widthClass
    @Namespace private var transition
    @State private var showPairPrompt = false

    var body: some View {
        @Bindable var store = store
        Group {
            if let message = store.failure {
                ContentUnavailableView("Unable to start Sonara", systemImage: "exclamationmark.triangle",
                                       description: Text(verbatim: message))
            } else if store.ready {
                GeometryReader { geo in
                    let tablet = UIDevice.current.userInterfaceIdiom == .pad
                    // Keep the tab hierarchy alive across pose and Split View changes.
                    let dock = tablet && widthClass == .regular && geo.size.height >= 480
                    tabs(tablet: tablet, dock: dock)
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if dock {
                            PadPlayerBar(transition: transition)
                                .frame(maxWidth: 1110)
                                .padding(.horizontal, 20).padding(.bottom, 8)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
            } else {
                VStack(spacing: 24) {
                    Image("PulsePreview3").resizable().frame(width: 92, height: 92)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    ProgressView("Opening your library…")
                }
            }
        }
        #if DEBUG && targetEnvironment(simulator)
        .task(id: store.ready && store.player.track != nil) {
            guard CommandLine.arguments.contains("--sonara-open-player"),
                  store.ready, store.player.track != nil else { return }
            store.showingPlayer = true
        }
        #endif
        .tint(tint)
        .preferredColorScheme(mode == "system" ? nil : mode == "dark" ? .dark : .light)
        .overlay(alignment: .top) {
            if store.modal == nil, !store.showingPlayer, store.pendingPackage == nil { StatusBanner() }
        }
        // Sheets can move to a single pane when a fold becomes active. Keep
        // Now Playing across both panes and let its arrangement follow the fold.
        .fullScreenCover(isPresented: $store.showingPlayer, onDismiss: { store.startWithLyrics = false }) {
            PlayerView()
                .tint(tint)
                .navigationTransition(.zoom(sourceID: "playing", in: transition))
                .sheet(item: $store.pendingPackage) { package in
                    PackageReview(package: package)
                }
        }
        .sheet(item: $store.modal) { item in
            Group {
                switch item {
                case .connect: ModalNavigation { ConnectView() }
                case .plugins: ModalNavigation { PluginCenter() }
                case .appearance: ModalNavigation { AppearanceView() }
                case .audio: ModalNavigation { AudioSettings() }
                case .chooseSource: ModalNavigation { SourcePicker() }
                case .queue: ModalNavigation { QueueView() }
                }
            }
            .tint(tint)
            .overlay(alignment: .bottom) { if store.pendingPackage == nil { StatusBanner() } }
            .sheet(item: $store.pendingPackage) { package in
                PackageReview(package: package)
            }
        }
        .sheet(item: Binding(get: { store.modal == nil && !store.showingPlayer ? store.pendingPackage : nil },
                             set: { if store.modal == nil && !store.showingPlayer { store.pendingPackage = $0 } })) { package in
            PackageReview(package: package)
        }
        .onChange(of: store.connect.prompt) { _, device in
            showPairPrompt = device != nil && store.modal != .connect
        }
        .alert("Pair with nearby device?", isPresented: $showPairPrompt) {
            Button("View code") { store.modal = .connect }
            Button("Decline", role: .cancel) { store.set("connect.dismiss", true) }
        } message: { Text(verbatim: store.connect.prompt ?? "") }
        .environment(\.locale, language == "system" ? .autoupdatingCurrent : Locale(identifier: language))
        .onChange(of: language) { _, value in store.choose("language", value) }
    }

    private var tint: Color {
        if let custom = store.appearance.accent { return Color(argb: custom) }
        if let argb = scheme == .dark ? store.appearance.darkAccent : store.appearance.lightAccent {
            return Color(argb: argb)
        }
        return .blue
    }

    private func tabs(tablet: Bool, dock: Bool) -> some View {
        @Bindable var store = store
        return TabView(selection: $store.tab) {
            Tab("Home", systemImage: "house", value: SonaraTab.home) {
                NavigationStack { HomeView() }
            }
            Tab("Library", systemImage: "square.stack", value: SonaraTab.library) {
                NavigationStack { LibraryView() }
            }
            Tab("Settings", systemImage: "gearshape", value: SonaraTab.settings) {
                NavigationStack { SettingsView() }
            }
            Tab(value: SonaraTab.search, role: .search) {
                NavigationStack { SearchView() }
            } label: { Label("Search", systemImage: "magnifyingglass") }
        }
        .sonaraTabPlacement(tablet: tablet)
        .tabBarMinimizeBehavior(tablet ? .never : .onScrollDown)
        .playerAccessory(enabled: store.hasPlayer && !dock, transition: transition)
    }
}

private extension View {
    @ViewBuilder func sonaraTabPlacement(tablet: Bool) -> some View {
        #if compiler(>=6.4.1)
        if #available(iOS 27.1, *) {
            // The system resolves the physical edge and collapses the sidebar on compact screens.
            self.defaultTabBarPlacement(tablet ? .tabBar : .sidebar)
        } else {
            self
        }
        #else
        self
        #endif
    }

    @ViewBuilder func playerAccessory(enabled: Bool, transition: Namespace.ID) -> some View {
        if #available(iOS 26.1, *) {
            tabViewBottomAccessory(isEnabled: enabled) { MiniPlayer(transition: transition) }
        } else {
            tabViewBottomAccessory { if enabled { MiniPlayer(transition: transition) } }
        }
    }
}

struct ModalNavigation<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    @ViewBuilder let content: () -> Content

    var body: some View {
        NavigationStack {
            content()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .close) { dismiss() }
                            .accessibilityIdentifier("modal.close")
                    }
                }
        }
        .modifier(SonaraSinglePane())
    }
}

struct StatusBanner: View {
    @Environment(SonaraStore.self) private var store
    var body: some View {
        if let status = store.importProgress ?? store.notice {
            HStack(spacing: 10) {
                if store.importProgress != nil { ProgressView().controlSize(.small) }
                Text(verbatim: status).font(.subheadline.weight(.medium)).lineLimit(3)
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
            .glassEffect(in: .capsule)
            .padding()
            .allowsHitTesting(false)
            .accessibilityAddTraits(.isStaticText)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

/// Only the now-playing label handles swipes. Keep the adjacent transport
/// buttons independent, and make a tap and a completed drag mutually exclusive.
struct MiniPlayerSwipe: ViewModifier {
    @Environment(SonaraStore.self) private var store

    private struct Target: Hashable {
        let track: String?
        let title: String?
        let index: Int
        let peer: String?
    }

    private var target: Target {
        let player = store.player
        return Target(track: player.track?.id, title: player.track?.title, index: player.index,
                      peer: player.remote.isEmpty ? nil : store.connect.active)
    }

    func body(content: Content) -> some View {
        let original = target
        return content
            .buttonStyle(.plain)
            .highPriorityGesture(
                DragGesture(minimumDistance: 12, coordinateSpace: .global)
                    .onEnded { drag in
                        guard original.track != nil, target == original else { return }
                        let dx = drag.translation.width
                        let speed = drag.velocity.width
                        let flick = abs(speed) >= 480
                        guard abs(dx) > abs(drag.translation.height) * 1.3,
                              abs(dx) >= (flick ? 24 : 48), !flick || speed.sign == dx.sign else { return }
                        store.command(dx < 0 ? "next" : "prev")
                    }
            )
            .id(original)
            .id(store.sceneActive)
            .accessibilityActions {
                if original.track != nil {
                    Button("Previous") { store.command("prev") }
                    Button("Next") { store.command("next") }
                }
            }
    }
}

struct MiniPlayer: View {
    let transition: Namespace.ID
    @Environment(SonaraStore.self) private var store
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    private var compact: Bool { placement == .inline }
    @State private var accessoryWidth: CGFloat = 0

    var body: some View {
        if let track = store.player.track {
            let balanced = !compact && accessoryWidth >= 540
            HStack(spacing: compact ? 2 : 8) {
                Button { store.showingPlayer = true } label: {
                    HStack(spacing: 8) {
                        Artwork(cover: track.cover, size: 30, radius: 6, seed: track.album + track.artist)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: track.title).font(.subheadline.weight(.semibold))
                            if !compact {
                                Text(verbatim: store.player.remote.isEmpty ? track.subtitle : store.player.remote)
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .lineLimit(1).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, compact ? 12 : 16)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .frame(maxWidth: balanced ? .infinity : nil)
                .modifier(MiniPlayerSwipe())
                .matchedTransitionSource(id: "playing", in: transition)
                .accessibilityLabel(Text(verbatim: track.title + ", " + (store.player.remote.isEmpty ? track.subtitle : store.player.remote)))
                .accessibilityIdentifier("mini.open")
                .accessibilityHint("Show Now Playing")
                Button(store.player.playing ? "Pause" : "Play", systemImage: store.player.playing ? "pause.fill" : "play.fill") {
                    store.command("toggle")
                }
                .labelStyle(.iconOnly).frame(minWidth: 42, minHeight: 44)
                .accessibilityIdentifier("mini.toggle")
                if !compact {
                    Button("Next", systemImage: "forward.fill") { store.command("next") }
                        .labelStyle(.iconOnly).frame(minWidth: 42, minHeight: 44)
                        .accessibilityIdentifier("mini.next")
                        .frame(maxWidth: balanced ? .infinity : nil, alignment: .trailing)
                }
            }
            .font(.title3.weight(.semibold))
            .buttonStyle(.plain)
            .padding(.trailing, balanced ? 0 : compact ? 2 : 8)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { accessoryWidth = $0 }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
    }
}

extension Color {
    init(argb: UInt32) {
        self.init(.sRGB, red: Double((argb >> 16) & 255) / 255, green: Double((argb >> 8) & 255) / 255,
                  blue: Double(argb & 255) / 255, opacity: Double((argb >> 24) & 255) / 255)
    }
}
