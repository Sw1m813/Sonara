import SwiftUI
import UIKit

struct LyricsView: View {
    var visible = true
    @Environment(SonaraStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @AppStorage("lyrics.size") private var scale = 1.0
    @AppStorage("lyrics.align") private var align = "theme"
    @AppStorage("lyrics.soft") private var blur = true
    @AppStorage("lyrics.spacing") private var spacing = 1.0
    @State private var browsing = false
    @State private var recenter = 0
    private let defaultSize: CGFloat = 29
    private var style: Appearance { store.appearance }
    private var active: Int { store.playhead.line }
    private var anchor: Int { store.playhead.lyricAnchor }
    private var alignment: TextAlignment {
        switch align == "theme" ? style.alignment : align {
        case "center": .center
        case "right": .trailing
        default: .leading
        }
    }
    private var fontSize: CGFloat { min(63, max(17, defaultSize * (style.size ?? 40) / 40 * scale)) }
    private var softness: CGFloat {
        guard blur, !style.reducedBlur, !reduceTransparency, contrast == .standard else { return 0 }
        return min(3, max(0, style.blur ?? 1.2))
    }
    private var hasColors: Bool {
        !style.hasPlayerBackdrop && style.text != nil && (style.background != nil || !(style.gradient ?? []).isEmpty)
    }

    var body: some View {
        Group {
            if store.player.loadingLyrics && store.lyrics.isEmpty {
                ProgressView("Loading Lyrics…")
            } else if store.lyrics.isEmpty {
                VStack(spacing: 13) {
                    Image(systemName: "quote.bubble").font(.largeTitle).foregroundStyle(.secondary)
                    Text("No Lyrics").font(.title3.bold())
                    CurrentLRCButton().buttonStyle(.glass)
                    Button("Reload Lyrics") { store.command("reloadLyrics") }.font(.subheadline)
                }
            } else {
                lines
            }
        }
        .accessibilityIdentifier("lyrics.content")
    }

    private var lines: some View {
        GeometryReader { geo in
            // Adapt to the lyric pane itself, including split views and folds.
            let fit = max(0.8, min(1, geo.size.width / 300, geo.size.height / 260))
            let size = max(17, fontSize * fit)
            let lineSpacing = max(6, min(64, size * ((style.spacing ?? 1.4) - 0.75) * spacing))
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: lineSpacing) {
                        ForEach(store.lyrics.indices, id: \.self) { i in
                            let line = store.lyrics[i]
                            let timed = line.start >= 0 && line.start < 1 << 30
                            let highlighted = active == i || !timed || browsing
                            Button {
                                guard timed else { return }
                                browsing = false
                                let seconds = max(0, Double(line.start - store.player.offset) / 1000)
                                store.set("seek", seconds)
                                center(reader, at: i, animate: true)
                            } label: {
                                LyricLineView(line: line, mode: store.player.lyricMode, size: !timed || active == i ? size : max(15, size * 0.63),
                                              alignment: alignment, active: active == i,
                                              color: hasColors ? Color(argb: style.text!) : .primary,
                                              accent: hasColors ? style.highlight.map(Color.init(argb:)) : nil,
                                              animate: visible)
                                    .opacity(highlighted ? 1 : contrast == .increased ? 0.78 : 0.55)
                                    .blur(radius: highlighted ? 0 : softness)
                                    .frame(maxWidth: .infinity, alignment: alignment == .leading ? .leading :
                                            alignment == .trailing ? .trailing : .center)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(!timed)
                            .accessibilityIdentifier("lyrics.line.\(i)")
                            .accessibilityAddTraits(active == i ? .isSelected : [])
                            .id(i)
                        }
                    }
                    .padding(.horizontal, hasColors ? 17 : 1)
                    .padding(.vertical, geo.size.height * 0.33)
                }
                .scrollIndicators(.hidden)
                .mask {
                    LinearGradient(stops: [
                        .init(color: .clear, location: 0), .init(color: .black, location: 0.14),
                        .init(color: .black, location: 0.87), .init(color: .clear, location: 1)
                    ], startPoint: .top, endPoint: .bottom)
                }
                .onScrollPhaseChange { _, phase in
                    if phase == .interacting { browsing = true; recenter += 1 }
                    if phase == .idle && browsing { recenter += 1 }
                }
                .onChange(of: anchor, initial: true) { previous, current in
                    if visible && !browsing && current >= 0 { center(reader, at: current, animate: previous != current) }
                }
                .onChange(of: geo.size) { _, _ in
                    if visible && !browsing { center(reader, at: store.playhead.lyricAnchor, animate: false) }
                }
                .onChange(of: [size, lineSpacing]) { _, _ in
                    if visible && !browsing { center(reader, at: anchor, animate: false) }
                }
                .onChange(of: store.player.lyricMode) { _, _ in
                    if visible && !browsing { center(reader, at: anchor, animate: false) }
                }
                .onChange(of: visible) { _, shown in
                    if shown { center(reader, at: store.playhead.lyricAnchor, animate: false) }
                    else { browsing = false }
                }
                .onChange(of: store.player.track?.id) { _, _ in
                    browsing = false
                    if !store.lyrics.isEmpty { reader.scrollTo(0, anchor: .top) }
                }
                .task(id: recenter) {
                    guard browsing else { return }
                    try? await Task.sleep(for: .seconds(4))
                    if !Task.isCancelled {
                        browsing = false
                        if visible && anchor >= 0 { center(reader, at: anchor, animate: true) }
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if browsing && anchor >= 0 {
                        Button("Follow Lyrics", systemImage: "waveform") {
                            browsing = false
                            center(reader, at: anchor, animate: true)
                        }.buttonStyle(.glass).controlSize(.small).padding(10)
                    }
                }
            }
        }
        .background {
            if hasColors {
                let colors = (style.gradient ?? []).map(Color.init(argb:))
                if !colors.isEmpty {
                    LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                } else if let value = style.background {
                    Color(argb: value)
                }
            }
        }
        .clipShape(.rect(cornerRadius: hasColors ? 23 : 0))
        .padding(.vertical, 8)
    }

    private func center(_ reader: ScrollViewProxy, at line: Int, animate: Bool) {
        guard store.lyrics.indices.contains(line) else { return }
        withAnimation(reduceMotion || !animate ? nil : .easeInOut(duration: 0.34)) {
            reader.scrollTo(line, anchor: UnitPoint(x: 0.5, y: 0.38))
        }
    }
}

private struct LyricLineView: View {
    @Environment(SonaraStore.self) private var store
    let line: Lyric
    let mode: String
    let size: CGFloat
    let alignment: TextAlignment
    let active: Bool
    let color: Color
    let accent: Color?
    let animate: Bool

    var body: some View {
        let text = line.displayedText(mode)
        VStack(alignment: alignment == .leading ? .leading : alignment == .trailing ? .trailing : .center,
               spacing: 5) {
            if text.trimmed.isEmpty {
                Image(systemName: "ellipsis").foregroundStyle(color).accessibilityLabel("Instrumental")
            } else {
                TimedLyricText(text, cues: active && animate ? line.cues : [], color: active ? accent ?? color : color,
                               playhead: store.playhead)
                    .font(.sonara(size, active ? .title : .semi, relativeTo: .title2))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if mode == "both" && line.hasTranslation {
                Text(verbatim: line.translation)
                    .font(.sonara(max(13, size * 0.63), .bold))
                    .foregroundStyle(color.opacity(0.86))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .multilineTextAlignment(alignment)
        .accessibilityElement(children: .combine)
    }
}

/// Only the active row observes audio samples. Scrolling, layout and the
/// secondary translation stay off the per-frame rendering path.
struct TimedLyricText: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    private let text: String
    private let phrase: LyricPhrase?
    private let color: Color
    private let playhead: Playhead

    init(_ text: String, cues: [[Int]], color: Color, playhead: Playhead) {
        self.text = text
        self.phrase = LyricPhrase(text, cues: cues)
        self.color = color
        self.playhead = playhead
    }

    var body: some View {
        if let phrase {
            let clock = playhead.lyricClock
            LyricInk(text: phrase.text, color: color, clock: clock,
                     deadline: phrase.animationDeadline(for: clock),
                     pendingOpacity: contrast == .increased ? 0.74 : 0.46, reduceMotion: reduceMotion)
                .accessibilityLabel(Text(verbatim: text))
        } else {
            Text(verbatim: text).foregroundStyle(color)
        }
    }
}

/// Keep frame invalidations below the view that reads the audio samples.
/// The shaped Text and the deadline are unchanged between two audio samples.
private struct LyricInk: View {
    let text: Text
    let color: Color
    let clock: LyricClock
    let deadline: TimeInterval?
    let pendingOpacity: Double
    let reduceMotion: Bool
    @State private var presentationTime: TimeInterval = 0

    var body: some View {
        text.foregroundStyle(color)
            .textRenderer(LyricSweep(milliseconds: clock.position(at: presentationTime),
                                      active: color, pendingOpacity: pendingOpacity, reduceMotion: reduceMotion))
            .background {
                LyricDisplayLink(deadline: deadline) { presentationTime = $0 }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }
}

/// A persistent link follows this window's screen, including while scrolling.
/// Pausing it rather than recreating it preserves the display's refresh phase.
private struct LyricDisplayLink: UIViewRepresentable {
    let deadline: TimeInterval?
    let present: (TimeInterval) -> Void

    func makeUIView(context: Context) -> Driver { Driver() }

    func updateUIView(_ view: Driver, context: Context) {
        view.present = present
        view.update(until: deadline)
    }

    static func dismantleUIView(_ view: Driver, coordinator: ()) {
        view.invalidate()
    }

    final class Driver: UIView {
        private var link: CADisplayLink?
        private var deadline: TimeInterval?
        var present: ((TimeInterval) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            disconnect()
            guard let scene = window?.windowScene else { return }
            // UIHostingController is owned by a UIKit scene. Follow that
            // particular window even when a different scene is active.
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(startIfNeeded),
                               name: UIScene.didActivateNotification, object: scene)
            center.addObserver(self, selector: #selector(pause),
                               name: UIScene.willDeactivateNotification, object: scene)
            startIfNeeded()
        }

        private func disconnect() {
            NotificationCenter.default.removeObserver(self, name: UIScene.didActivateNotification, object: nil)
            NotificationCenter.default.removeObserver(self, name: UIScene.willDeactivateNotification, object: nil)
            link?.invalidate()
            link = nil
        }

        func invalidate() {
            disconnect()
            present = nil
            deadline = nil
        }

        func update(until next: TimeInterval?) {
            guard next != deadline else { return }
            deadline = next
            startIfNeeded()
        }

        @objc private func pause() {
            link?.isPaused = true
        }

        @objc private func startIfNeeded() {
            guard let deadline, deadline > CACurrentMediaTime(),
                  let scene = window?.windowScene, scene.activationState == .foregroundActive else {
                pause()
                return
            }
            if let link {
                link.isPaused = false
                return
            }
            let selector = #selector(advanceLyricFrame(_:))
            let display: CADisplayLink?
            #if compiler(>=6.4)
            if #available(iOS 27, *) {
                display = scene.displayLink(target: self, selector: selector)
            } else {
                display = scene.screen.displayLink(withTarget: self, selector: selector)
            }
            #else
            display = scene.screen.displayLink(withTarget: self, selector: selector)
            #endif
            let link = display ?? CADisplayLink(target: self, selector: selector)
            let maximum = Float(min(120, scene.screen.maximumFramesPerSecond))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, maximum),
                                                            maximum: maximum, preferred: maximum)
            self.link = link
            link.add(to: .main, forMode: .common)
        }

        @objc private func advanceLyricFrame(_ sender: CADisplayLink) {
            guard let deadline, window != nil else { sender.isPaused = true; return }
            present?(min(sender.targetTimestamp, deadline))
            if sender.targetTimestamp >= deadline { sender.isPaused = true }
        }
    }
}

struct LyricsOptions: View {
    @Environment(SonaraStore.self) private var store
    @State private var copied = false
    @State private var removalTarget: String?

    var body: some View {
        Form {
            if let key = store.player.lyricImportKey, let song = store.player.track {
                Section {
                    CurrentLRCButton()
                    if store.player.hasImportedLyrics {
                        Button("Remove Imported Lyrics", systemImage: "trash", role: .destructive) {
                            removalTarget = key
                        }
                        .disabled(store.importProgress != nil)
                        .accessibilityIdentifier("lyrics.removeLRC")
                    }
                } header: { Text(verbatim: song.title) }
            }
            Section {
                Picker("Lyrics", selection: Binding(get: { store.player.lyricMode }, set: { store.choose("lyricMode", $0) })) {
                    Text("Original").tag("original")
                    Text("Bilingual").tag("both")
                    Text("Translation").tag("trans")
                }
                Toggle("Karaoke for LRC", isOn: Binding(get: { store.player.karaoke }, set: { store.set("karaoke", $0) }))
                let plugins = store.plugins.items.filter { $0.enabled && !$0.ops.isDisjoint(with: ["lyrics", "lookupLyrics"]) }
                if !plugins.isEmpty || !store.collection.lyricsSource.isEmpty {
                    Picker("Lyrics Source", selection: Binding(get: { store.collection.lyricsSource },
                                                             set: { store.choose("lyricSource", $0) })) {
                        Text("Same as Music Source").tag("")
                        ForEach(plugins) { item in Text(verbatim: item.name).tag(item.id) }
                        if !store.collection.lyricsSource.isEmpty && !plugins.contains(where: { $0.id == store.collection.lyricsSource }) {
                            Text(verbatim: store.collection.lyricsSource).tag(store.collection.lyricsSource)
                        }
                    }
                }
            }
            if store.player.track != nil {
                Section {
                    Stepper(value: Binding(get: { store.player.offset }, set: { store.set("offset", $0) }),
                            in: -15000...15000, step: 100) {
                        LabeledContent("Timing", value: String(format: "%+.1f s", Double(store.player.offset) / 1000))
                            .monospacedDigit()
                    }
                    if store.player.offset != 0 { Button("Reset Timing") { store.set("offset", 0) } }
                } footer: { Text("Positive values show lyrics earlier. Timing is saved for each song.") }
                Section {
                    if let song = store.player.track, !song.file.isEmpty, store.player.lyricImportKey != nil {
                        ImportButton(.lyrics, "Save LRC Files Beside Audio", "folder.badge.plus")
                    }
                    Button("Reload Lyrics", systemImage: "arrow.clockwise") { store.command("reloadLyrics") }
                    Button(copied ? "Copied" : "Copy Lyrics", systemImage: copied ? "checkmark" : "doc.on.doc") {
                        Task {
                            do {
                                let text = try await store.fetch(String.self, "copyLyrics")
                                UIPasteboard.general.string = text
                                copied = true
                                try? await Task.sleep(for: .seconds(2))
                                copied = false
                            } catch { store.report(error) }
                        }
                    }.disabled(store.lyrics.isEmpty)
                }
            }
            LyricStyleSection()
        }.navigationTitle("Lyrics Options").navigationBarTitleDisplayMode(.inline)
        .modifier(CurrentLRCImporter())
        .confirmationDialog("Remove Imported Lyrics", isPresented: Binding(
            get: { removalTarget != nil }, set: { if !$0 { removalTarget = nil } }
        ), titleVisibility: .visible, presenting: removalTarget) { key in
            Button("Remove", role: .destructive) { store.updateCurrentLRC(key: key, file: nil) }
            Button("Cancel", role: .cancel) {}
        }
    }
}

struct LyricStyleSection: View {
    @AppStorage("lyrics.size") private var scale = 1.0
    @AppStorage("lyrics.align") private var align = "theme"
    @AppStorage("lyrics.soft") private var blur = true
    @AppStorage("lyrics.spacing") private var spacing = 1.0

    var body: some View {
        Section("Lyrics Display") {
            Picker("Alignment", selection: $align) {
                Text("Automatic").tag("theme")
                Text("Left").tag("left")
                Text("Center").tag("center")
                Text("Right").tag("right")
            }
            VStack {
                LabeledContent("Text Size", value: scale.formatted(.percent.precision(.fractionLength(0))))
                Slider(value: $scale, in: 0.7...1.5, step: 0.05) { Text("Text Size") }
            }
            VStack {
                LabeledContent("Line Spacing", value: spacing.formatted(.percent.precision(.fractionLength(0))))
                Slider(value: $spacing, in: 0.6...1.8, step: 0.1) { Text("Line Spacing") }
            }
            Toggle("Soften Inactive Lines", isOn: $blur)
            Button("Restore Defaults") { align = "theme"; scale = 1; spacing = 1; blur = true }
        }
    }
}
