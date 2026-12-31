import SwiftUI

struct AppearanceView: View {
    var body: some View {
        ScrollView { AppearancePreferences().padding() }
            .navigationTitle("Appearance")
    }
}

struct AppearancePreferences: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @AppStorage("appearance") private var mode = "system"
    @AppStorage("glassMode") private var glassMode = "standard"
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
                if theme.accent != nil {
                    Button("Reset") { store.command("theme.accent") }
                        .buttonStyle(.glass).padding(.bottom, 8)
                    Divider()
                }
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
                OptionLine(title: "Liquid Glass") {
                    let current = glassMode == "off" ? "Off" : glassMode == "ultra" ? "Ultra" : "Standard"
                    SonaraChoice(title: "Liquid Glass", value: current.localized) {
                        Picker("Liquid Glass", selection: $glassMode) {
                            Text("Off").tag("off")
                            Text("Standard").tag("standard")
                            Text("Ultra").tag("ultra")
                        }.pickerStyle(.inline)
                    }.accessibilityIdentifier("appearance.glassMode")
                }
                Divider()
                DisplaySlider(title: "Glass Opacity", key: "opacity", value: theme.glassOpacity, range: 0.35...1)
                Divider()
                Toggle("Reduce Blur", isOn: Binding(get: { theme.reducedBlur },
                    set: { store.command("theme.display", ["reducedBlur": $0]) }))
                    .frame(minHeight: 58)
                Divider()
                WallpaperPicker(lyrics: true)
            }
        }
    }

    private var swatches: some View {
        HStack(spacing: 0) {
            ForEach(colors.indices, id: \.self) { i in
                let color = colors[i]
                let value = scheme == .dark ? color.dark : color.light
                let selected = theme.accent == nil ? i == 0 :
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
