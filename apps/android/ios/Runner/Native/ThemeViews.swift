import SwiftUI
import UniformTypeIdentifiers

struct AppearanceView: View {
    @Environment(SonaraStore.self) private var store
    @AppStorage("appearance") private var mode = "system"
    @State private var changing = false
    @State private var exporting = false
    @State private var document: ThemeFile?
    @State private var deleting: String?
    @State private var confirmDelete = false
    private var appearance: Appearance { store.appearance }
    private let colors: [(name: String, value: UInt32)] = [
        ("Blue", 0xff007aff), ("Indigo", 0xff5856d6), ("Purple", 0xffaf52de),
        ("Pink", 0xffff2d55), ("Orange", 0xffee7108), ("Teal", 0xff008c92)
    ]

    var body: some View {
        Form {
            Section {
                Picker("Appearance", selection: $mode) {
                    Text("System").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }.pickerStyle(.segmented).accessibilityIdentifier("theme.mode")
                colorOptions
            }
            if appearance.safe {
                Section {
                    Label("The last theme did not finish loading. Sonara restored the default appearance.",
                          systemImage: "exclamationmark.triangle")
                }
            }
            Section {
                ForEach(appearance.builtins.filter { !$0.hasPrefix("theme-lyrics-") }, id: \.self) { id in
                    themeRow(id)
                }
                if !appearance.ui.isEmpty || !appearance.lyrics.isEmpty || appearance.accent != nil {
                    Button("Restore Default Theme") { apply("", scope: "full") }
                        .accessibilityIdentifier("theme.reset")
                }
            } header: {
                HStack { Text("Themes"); Spacer(); if changing { ProgressView().controlSize(.small) } }
            } footer: {
                Text("Themes adjust colors, artwork and lyrics. Navigation and playback controls use the system appearance.")
            }
            Section("Lyrics Themes") {
                ForEach(appearance.builtins.filter { $0.hasPrefix("theme-lyrics-") }, id: \.self) { id in
                    themeRow(id, lyrics: true)
                }
                if !appearance.lyrics.isEmpty { Button("Use Default Lyrics Style") { apply("", scope: "lyrics") } }
                NavigationLink("Lyrics Options") { LyricsOptions() }
            }
            Section("Theme Files") {
                ForEach(appearance.installed, id: \.self) { id in
                    themeRow(id, installed: true)
                        .swipeActions {
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                deleting = id; confirmDelete = true
                            }
                        }
                }
                ImportButton(.theme, "Import Theme", "square.and.arrow.down")
                Menu {
                    Button("Full Theme") { export("full") }
                    Button("Interface Only") { export("ui") }
                    Button("Lyrics Only") { export("lyrics") }
                } label: { Label("Export Theme", systemImage: "square.and.arrow.up") }
            }
        }
        .navigationTitle("Appearance")
        .fileExporter(isPresented: $exporting, document: document, contentType: .sonaraTheme, defaultFilename: "Sonara") { result in
            if case .failure(let error) = result { store.report(error) }
            document = nil
        }
        .confirmationDialog("Delete Theme?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let deleting { store.choose("theme.delete", deleting) } }
        }
    }

    private var colorOptions: some View {
        VStack(alignment: .leading) {
            HStack {
                Text("Accent Color")
                Spacer()
                Button("Follow Theme") { store.command("theme.accent") }
                    .font(.subheadline).disabled(appearance.accent == nil)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 6), spacing: 5) {
                ForEach(colors, id: \.value) { color in
                    let selected = appearance.accent == color.value
                    Button { store.set("theme.accent", Int(color.value)) } label: {
                        Circle().fill(Color(argb: color.value).gradient).frame(width: 33, height: 33)
                            .overlay { if selected { Image(systemName: "checkmark").font(.body.bold()).foregroundStyle(.white) } }
                            .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: color.name.localized))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("theme.tint.\(color.name)")
                }
            }
        }.buttonStyle(.borderless)
    }

    private func themeRow(_ id: String, lyrics: Bool = false, installed: Bool = false) -> some View {
        let interfaceActive = appearance.ui == id
        let lyricsActive = appearance.lyrics == id
        let info = themeInfo(id)
        return Button {
            apply(id, scope: lyrics ? "lyrics" : nil)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: info.1).font(.title3.bold())
                    .foregroundStyle(info.3).frame(width: 50, height: 50)
                    .background(info.2.gradient, in: .rect(cornerRadius: 13))
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: info.0).foregroundStyle(.primary)
                    if !lyrics && interfaceActive != lyricsActive {
                        Text(interfaceActive ? "Interface Only" : "Lyrics Only")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if interfaceActive || lyricsActive { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(changing)
        .accessibilityAddTraits(interfaceActive || lyricsActive ? .isSelected : [])
        .accessibilityIdentifier("theme.\(id)")
        .contextMenu {
            if !lyrics && !installed {
                Button("Full Theme") { apply(id, scope: "full") }
                Button("Interface Only") { apply(id, scope: "ui") }
                Button("Lyrics Only") { apply(id, scope: "lyrics") }
            }
            if installed {
                Button("Delete", systemImage: "trash", role: .destructive) { deleting = id; confirmDelete = true }
            }
        }
    }

    private func themeInfo(_ id: String) -> (String, String, Color, Color) {
        switch id {
        case "theme-minimal-glass": ("Minimal Glass".localized, "circle.hexagongrid", Color(argb: 0xff15192d), Color(argb: 0xff8c7dff))
        case "theme-warm-paper": ("Warm Paper".localized, "book.pages", Color(argb: 0xfff7f3eb), Color(argb: 0xffb85c38))
        case "theme-vinyl-noir": ("Vinyl Noir".localized, "opticaldisc", Color(argb: 0xff161310), Color(argb: 0xfff2b84b))
        case "theme-editorial-sharp": ("Editorial Sharp".localized, "textformat", Color(argb: 0xff242426), Color(argb: 0xffff4d4d))
        case "theme-lyrics-vinyl-stage": ("Vinyl Stage".localized, "hifispeaker", Color(argb: 0xff1f160c), Color(argb: 0xfff2b84b))
        case "theme-lyrics-neon-immersive": ("Neon Immersive".localized, "waveform", Color(argb: 0xff150e2e), Color(argb: 0xff67e8f9))
        default: (id, "paintpalette.fill", .accentColor, .white)
        }
    }

    private func apply(_ id: String, scope: String?) {
        guard !changing else { return }
        changing = true
        var args: [String: Any] = ["id": id]
        if let scope { args["scope"] = scope }
        Task {
            defer { changing = false }
            do { try await store.request("theme.apply", args) } catch { store.report(error) }
        }
    }

    private func export(_ scope: String) {
        Task {
            do {
                let path = try await store.fetch(String.self, "theme.export", ["id": scope])
                let file = URL(fileURLWithPath: path)
                guard Importer.contained(file, in: .temporaryDirectory) else { throw CocoaError(.fileReadNoPermission) }
                defer { try? FileManager.default.removeItem(at: file) }
                document = ThemeFile(data: try Data(contentsOf: file))
                exporting = true
            } catch { store.report(error) }
        }
    }
}

private struct ThemeFile: FileDocument {
    static var readableContentTypes: [UTType] { [.sonaraTheme] }
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let content = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = content
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct AppearancePreferences: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @AppStorage("appearance") private var mode = "system"
    @State private var reset = false
    private var theme: Appearance { store.appearance }
    private var modes: [(String, String)] {
        [("system", "Follow System".localized), ("light", "Light".localized), ("dark", "Dark".localized)]
    }
    private let colors: [(name: String, light: UInt32, dark: UInt32)] = [
        ("Purple", 0xff7c4fd6, 0xffd6b0fa), ("Blue", 0xff2f7de1, 0xff8ec5ff),
        ("Green", 0xff1f9e6e, 0xff8fe3c0), ("Gold", 0xffc88a0a, 0xfff6c453),
        ("Pink", 0xffd6406a, 0xffff9eb5), ("Orange", 0xffd9601e, 0xffff9a5c)
    ]

    var wide = false

    var body: some View {
        let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 24)) :
            AnyLayout(VStackLayout(alignment: .leading, spacing: 28))
        layout {
            firstPane.frame(maxWidth: .infinity)
            secondPane.frame(maxWidth: .infinity)
        }
    }

    private var firstPane: some View {
        VStack(alignment: .leading, spacing: 28) {
            SonaraSection("Appearance") {
                ViewThatFits(in: .horizontal) {
                    HStack { Text("Accent Color").fixedSize(); Spacer(minLength: 9); swatches }
                    VStack(alignment: .leading, spacing: 5) { Text("Accent Color"); swatches }
                }
                .padding(.vertical, 8).frame(minHeight: 62)
                Divider()
                OptionLine(title: "Theme") {
                    SonaraChoice(title: "Theme", value: modes.first { $0.0 == mode }?.1 ?? "Follow System".localized) {
                        Picker("Theme", selection: $mode) {
                            ForEach(modes, id: \.0) { id, title in Text(verbatim: title).tag(id) }
                        }.pickerStyle(.inline)
                    }.accessibilityIdentifier("theme.mode")
                }
            }
            AppIconGrid()
        }
    }

    private var secondPane: some View {
        VStack(alignment: .leading, spacing: 28) {
            SonaraSection("Personalization") {
                WallpaperPicker()
                Divider()
                DisplaySlider(title: "Background Blur", key: "blur", value: theme.blurRadius,
                              range: 0...24, step: 1, percent: false)
                Divider()
                DisplaySlider(title: "Background Dimming", key: "shade", value: theme.shade, range: 0...0.9)
                Divider()
                DisplaySlider(title: "Glass Opacity", key: "opacity", value: theme.glassOpacity, range: 0.35...1)
                Divider()
                Toggle("Reduce Blur", isOn: Binding(get: { theme.reducedBlur },
                    set: { store.command("theme.display", ["reducedBlur": $0]) }))
                    .frame(minHeight: 58)
                Divider()
                WallpaperPicker(lyrics: true)
            }
            SonaraSection("Themes") {
                NavigationLink { AppearanceView() } label: {
                    OptionLine(title: "Manage Themes") {
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.sonaraFaint)
                    }.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("themes.manage")
                Divider()
                OptionLine(title: "Theme Files") {
                    ImportButton(.theme, "Import Theme", "square.and.arrow.down").buttonStyle(.glass)
                }
                if theme.accent != nil {
                    Divider()
                    Button("Follow Theme") { store.command("theme.accent") }
                        .buttonStyle(.glass).padding(.vertical, 10)
                }
            }
        }
    }

    private var swatches: some View {
        HStack(spacing: 0) {
            ForEach(colors.indices, id: \.self) { i in
                let color = colors[i]
                let value = scheme == .dark ? color.dark : color.light
                let selected = theme.accent == nil ? (i == 0 && theme.ui.isEmpty) :
                    (theme.accent == color.light || theme.accent == color.dark)
                Button { store.set("theme.accent", Int(value)) } label: {
                    Circle().fill(Color(argb: value)).frame(width: 24, height: 24)
                        .padding(3)
                        .overlay { if selected { Circle().strokeBorder(.sonaraInk, lineWidth: 2) } }
                        .frame(width: 38, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: color.name.localized))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("theme.tint.\(color.name)")
            }
        }.fixedSize()
    }
}

private struct DisplaySlider: View {
    @Environment(SonaraStore.self) private var store
    let title: LocalizedStringKey
    let key: String
    let value: Double
    let range: ClosedRange<Double>
    var step: Double = 0.05
    var percent = true
    @State private var draft: Double?

    var body: some View {
        let v = min(range.upperBound, max(range.lowerBound, draft ?? value))
        VStack(spacing: 2) {
            LabeledContent { Text(verbatim: percent ? v.formatted(.percent.precision(.fractionLength(0))) :
                v.formatted(.number.precision(.fractionLength(0)))).foregroundStyle(.sonaraMuted) } label: { Text(title) }
            Slider(value: Binding(get: { v }, set: { draft = $0 }), in: range, step: step) {
                Text(title)
            } onEditingChanged: { editing in
                if !editing, let draft {
                    store.command("theme.display", [key: draft])
                    self.draft = nil
                }
            }.accessibilityIdentifier("theme." + key)
        }.padding(.vertical, 11)
    }
}

struct LyricsPreferences: View {
    @Environment(SonaraStore.self) private var store
    var wide = false

    var body: some View {
        let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 24)) :
            AnyLayout(VStackLayout(alignment: .leading, spacing: 28))
        layout {
            firstPane.frame(maxWidth: .infinity)
            secondPane.frame(maxWidth: .infinity)
        }
    }

    private var firstPane: some View {
        VStack(alignment: .leading, spacing: 28) {
            SonaraSection("In-App Lyrics") {
                Toggle(isOn: Binding(get: { store.player.karaoke }, set: { store.set("karaoke", $0) })) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Karaoke for LRC")
                        Text("Use word timing when available and animate plain LRC lines smoothly.")
                            .font(.sonara(12, .book, relativeTo: .footnote)).foregroundStyle(.sonaraMuted)
                    }
                }.padding(.vertical, 11).accessibilityIdentifier("lyrics.karaoke")
                Divider()
                OptionLine(title: "Lyrics Display") {
                    let mode = store.player.lyricMode
                    SonaraChoice(title: "Lyrics Display", value: mode == "original" ? "Original".localized :
                                 mode == "trans" ? "Translation".localized : "Bilingual".localized) {
                        Picker("Lyrics", selection: Binding(get: { mode }, set: { store.choose("lyricMode", $0) })) {
                            Text("Original").tag("original")
                            Text("Bilingual").tag("both")
                            Text("Translation").tag("trans")
                        }.pickerStyle(.inline)
                    }
                }
            }
        }
    }

    private var secondPane: some View {
        VStack(alignment: .leading, spacing: 28) {
            SonaraSection("Lyrics Options") {
                WallpaperPicker(lyrics: true)
                Divider()
                NavigationLink { LyricsOptions() } label: {
                    OptionLine(title: "Lyrics Options") { Image(systemName: "chevron.right").font(.caption.bold()) }
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }
}
