import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

struct SettingsView: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type
    @State private var section = "general"

    private let choices: [SonaraTabs.Choice] = [
        .init(id: "general", label: "General", icon: "gearshape"),
        .init(id: "appearance", label: "Appearance", icon: "paintpalette"),
        .init(id: "audio", label: "Playback & Audio", icon: "headphones"),
        .init(id: "lyrics", label: "Lyrics", icon: "music.note"),
        .init(id: "connect", label: "Connect", icon: "hifispeaker.2"),
        .init(id: "plugins", label: "Plugins", icon: "puzzlepiece.extension"),
        .init(id: "about", label: "About", icon: "info.circle")
    ]

    var body: some View {
        GeometryReader { geo in
            let book = SonaraDivision.book(in: geo)
            let layout = SettingsLayout(size: geo.size, type: type, division: book)
            VStack(alignment: .leading, spacing: layout.largeHeading ? 22 : 4) {
                SonaraHeading(title: "Settings", wide: layout.largeHeading)
                    .frame(maxWidth: book?.first, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, layout.largeHeading ? 14 : layout.rail == nil ? 0 : 6)
                    .accessibilityIdentifier("settings.heading")
                    .padding(.top, layout.largeHeading ? 16 : 0)
                if layout.rail == nil {
                    SonaraTabs(items: choices, selected: $section, prefix: "settings", pills: true)
                }
                HStack(alignment: .top, spacing: layout.spacing) {
                    if let width = layout.rail {
                        sideMenu.frame(width: width).padding(.leading, layout.inset)
                    }
                    page(columns: layout.columns)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .modifier(SonaraPageInsets())
        .background { LibraryBackdrop() }
        .tint(store.appearance.brand(scheme))
        .toolbar(.hidden, for: .navigationBar)
    }

    private var sideMenu: some View {
        ScrollView {
            GlassEffectContainer(spacing: 5) {
                VStack(spacing: 9) {
                    ForEach(choices) { choice in
                        Button {
                            section = choice.id
                        } label: {
                            Label(choice.label, systemImage: choice.icon ?? "gearshape")
                                .font(.sonara(15, .bold)).foregroundStyle(.sonaraInk)
                                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                                .padding(.vertical, 6)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .padding(.horizontal, 15)
                                .glassEffect(.regular.tint(Color.sonaraRaised.opacity(section == choice.id ? 0.85 : 0.05)).interactive(), in: .capsule)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(section == choice.id ? .isSelected : [])
                        .accessibilityIdentifier("settings." + choice.id)
                    }
                }
            }.padding(.vertical, 5)
        }.scrollIndicators(.hidden).scrollClipDisabled()
    }

    @ViewBuilder private func page(columns: Int) -> some View {
        if section == "connect" {
            ConnectView().scrollContentBackground(.hidden)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    switch section {
                    case "appearance":
                        AppearancePreferences(wide: columns == 2)
                    case "audio":
                        AudioPreferences(wide: columns == 2)
                    case "lyrics":
                        LyricsPreferences(wide: columns == 2)
                    case "plugins":
                        PluginCenter(embedded: true)
                    case "about":
                        AboutView()
                    default:
                        GeneralPreferences(wide: columns == 2)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 28)
                .frame(maxWidth: 1090, alignment: .leading)
            }
            .frame(maxWidth: .infinity)
            .id(section)
        }
    }
}

private struct GeneralPreferences: View {
    @Environment(SonaraStore.self) private var store
    @AppStorage("language") private var language = "system"
    @AppStorage("notifySong") private var notifySong = false
    @State private var permissionDenied = false
    @State private var changing = false
    let wide: Bool

    private var languages: [(String, String)] {
        [("system", "Follow System".localized), ("zh-Hans", "简体中文"),
         ("zh-Hant", "繁體中文"), ("en", "English"), ("ja", "日本語"),
         ("ko", "한국어"), ("fr", "Français"), ("de", "Deutsch"),
         ("es", "Español"), ("ru", "Русский"), ("pt", "Português"),
         ("id", "Bahasa Indonesia"), ("it", "Italiano"), ("tr", "Türkçe"),
         ("vi", "Tiếng Việt"), ("th", "ไทย"), ("pl", "Polski"), ("nl", "Nederlands")]
    }
    private var pages: [(String, String)] {
        [("songs", "Songs".localized), ("albums", "Albums".localized), ("playlists", "Playlists".localized)]
    }

    var body: some View {
        let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 24)) :
            AnyLayout(VStackLayout(alignment: .leading, spacing: 28))
        layout {
            VStack(alignment: .leading, spacing: 28) {
                SonaraSection("General") {
                    OptionLine(title: "Language") {
                        SonaraChoice(title: "Language", value: languages.first { $0.0 == language }?.1 ?? "Follow System".localized) {
                            Picker("Language", selection: $language) {
                                ForEach(languages, id: \.0) { tag, title in Text(verbatim: title).tag(tag) }
                            }.pickerStyle(.inline)
                        }.accessibilityIdentifier("general.language")
                    }
                    Divider()
                    OptionLine(title: "Default Library Page") {
                        let tab = store.collection.defaultTab
                        SonaraChoice(title: "Default Library Page", value: pages.first { $0.0 == tab }?.1 ?? "Albums".localized) {
                            Picker("Default Library Page", selection: Binding(get: { tab }, set: { store.choose("defaultTab", $0) })) {
                                ForEach(pages, id: \.0) { id, title in Text(verbatim: title).tag(id) }
                            }.pickerStyle(.inline)
                        }.accessibilityIdentifier("general.start")
                    }
                    Divider()
                    Toggle("Notify on Track Change", isOn: Binding(get: { notifySong }, set: setNotifications))
                        .frame(minHeight: 62)
                        .disabled(changing)
                        .accessibilityIdentifier("general.notifications")
                }
                if wide { library }
            }.frame(maxWidth: .infinity)
            CachePreferences().frame(maxWidth: .infinity)
        }
        if !wide { library }
    }

    private var library: some View {
        SonaraSection("Library") {
            OptionLine(title: "Music Source") {
                Button {
                    store.modal = .chooseSource
                } label: {
                    Text(verbatim: store.collection.local ? "On This Device".localized : store.collection.sourceName)
                }.buttonStyle(.glass).accessibilityIdentifier("settings.source")
            }
            Divider()
            NavigationLink { StorageView() } label: {
                HStack {
                    Text("Storage & Library")
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.sonaraFaint)
                }.frame(minHeight: 58).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settings.storage")
        }
        .alert("Notifications Are Off", isPresented: $permissionDenied) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func setNotifications(_ on: Bool) {
        if !on { notifySong = false; return }
        changing = true
        Task {
            defer { changing = false }
            do {
                let allowed = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
                notifySong = allowed
                permissionDenied = !allowed
            } catch { store.report(error) }
        }
    }
}

private struct CachePreferences: View {
    @Environment(SonaraStore.self) private var store
    @State private var sizes: [String: Int] = [:]
    @State private var busy = true
    @State private var confirm = false
    private let limits = [512 << 20, 1 << 30, 2 << 30, 5 << 30, 10 << 30, 20 << 30, 0]
    private var total: Int { sizes.values.reduce(0, +) }
    private var limit: Int { store.audio.cacheLimit }
    private var segments: [(LocalizedStringKey, Int, Color)] {
        [("API", sizes["api", default: 0], Color(argb: 0xff3683de)),
         ("Audio", sizes["audio", default: 0], Color(argb: 0xffdf8d26)),
         ("Artwork", sizes["images", default: 0] + sizes["coverColors", default: 0], Color(argb: 0xff7357cf))]
    }
    var body: some View {
        SonaraSection("Storage") {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(verbatim: busy && sizes.isEmpty ? "—" : size(total, compact: true))
                        .font(.sonara(30, .title, relativeTo: .title1))
                        .minimumScaleFactor(0.65)
                    Text(verbatim: "/ \(limitTitle(limit)) " + "Cache Limit".localized)
                        .font(.sonara(12, .bold, relativeTo: .footnote))
                        .foregroundStyle(.sonaraFaint)
                }.lineLimit(1).minimumScaleFactor(0.76)
                GeometryReader { geo in
                    HStack(spacing: 0) {
                        ForEach(segments.indices, id: \.self) { i in
                            let part = segments[i]
                            part.2.frame(width: geo.size.width * CGFloat(part.1) / CGFloat(max(1, total, limit)))
                        }
                    }
                }
                .frame(height: 10).background(.sonaraRaised).clipShape(.capsule)
                .accessibilityHidden(true)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { legend }.fixedSize()
                    VStack(alignment: .leading, spacing: 9) { legend }
                }
                Button("Clear Cache") { confirm = true }
                    .buttonStyle(.glass).controlSize(.regular)
                    .disabled(busy || total == 0)
                    .accessibilityIdentifier("cache.clear")
            }.padding(.vertical, 16)
            Divider()
            OptionLine(title: "Cache Limit") {
                SonaraChoice(title: "Cache Limit", value: limitTitle(limit)) {
                    Picker("Cache Limit", selection: Binding(get: { limit }, set: { value in
                        Task { await load("cacheLimit", ["value": value]) }
                    })) {
                        ForEach(limits, id: \.self) { value in Text(verbatim: limitTitle(value)).tag(value) }
                    }.pickerStyle(.inline)
                }
                .disabled(busy)
                .accessibilityIdentifier("cache.limit")
            }
        }
        .task { await load() }
        .confirmationDialog("Clear All Caches", isPresented: $confirm, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { Task { await load("clearCache", ["id": ""]) } }
        } message: { Text("Clearing caches keeps your music files, playlists and settings.") }
    }

    private var legend: some View {
        ForEach(segments.indices, id: \.self) { i in
            let part = segments[i]
            HStack(spacing: 4) {
                Circle().fill(part.2).frame(width: 9, height: 9)
                Text(part.0)
                Text(verbatim: size(part.1))
            }.font(.sonara(11, .bold, relativeTo: .caption1))
                .foregroundStyle(.sonaraMuted)
                .accessibilityElement(children: .combine)
        }
    }

    private func size(_ bytes: Int, compact: Bool = false) -> String {
        let value = Double(bytes)
        let unit = value >= 1_073_741_824 ? 1_073_741_824.0 : 1_048_576.0
        let amount = (value / unit).formatted(.number.precision(.fractionLength(compact && unit < 1_073_741_824 && bytes >= 1_048_576 ? 0 : 1)))
        return amount + (unit == 1_048_576 ? " MB" : " GB")
    }
    private func limitTitle(_ limit: Int) -> String {
        if limit == 0 { return "Unlimited".localized }
        return limit < 1 << 30 ? "\(limit >> 20) MB" : "\(limit >> 30) GB"
    }
    private func load(_ operation: String? = nil, _ args: [String: Any] = [:]) async {
        busy = true
        defer { busy = false }
        do {
            if let operation { try await store.request(operation, args) }
            if operation == "clearCache" { ArtworkCache.shared.clear() }
            sizes = try await store.fetch([String: Int].self, "cacheSizes")
        } catch { store.report(error) }
    }
}

struct StorageView: View {
    @Environment(SonaraStore.self) private var store
    @State private var sizes: [String: Int] = [:]
    @State private var category: String?
    @State private var busy = false
    @State private var confirm = false
    private var total: Int { sizes.values.reduce(0, +) }
    private let limits = [512 << 20, 1 << 30, 2 << 30, 5 << 30, 10 << 30, 20 << 30, 0]

    var body: some View {
        Form {
            Section {
                ImportButton(.music, "Import Music", "music.note")
                ImportButton(.folder, "Import Folder", "folder")
                if store.collection.scanning {
                    HStack { ProgressView(); Text("Scanning Music…"); Spacer(); Text(verbatim: String(store.collection.scanCount)) }
                    Button("Stop Scanning", role: .destructive) { store.command("stopScan") }
                } else {
                    Button("Refresh Library", systemImage: "arrow.clockwise") { store.set("rescan", "full") }
                }
            } footer: {
                Text("Imported files are copied to Sonara in Files. You can move or delete them there and refresh your library.")
            }
            Section {
                Picker("Cache Limit", selection: Binding(get: { store.audio.cacheLimit }, set: { change($0) })) {
                    ForEach(limits, id: \.self) { value in
                        Text(value == 0 ? "Unlimited".localized :
                             value < 1 << 30 ? "\(value >> 20) MB" : "\(value >> 30) GB").tag(value)
                    }
                }
                HStack {
                    Text("Cache Size")
                    Spacer()
                    if busy { ProgressView() } else { Text(size(total)).foregroundStyle(.secondary) }
                }
                ForEach(["audio", "images", "api", "coverColors"], id: \.self) { key in
                    let count = sizes[key, default: 0]
                    Button { askToClear(key) } label: {
                        HStack {
                            Text(title(key)).foregroundStyle(.primary)
                            Spacer()
                            Text(size(count)).foregroundStyle(.secondary)
                            if count > 0 { Image(systemName: "trash").foregroundStyle(.red).font(.subheadline) }
                        }
                    }.disabled(count == 0 || busy)
                }
                Button("Clear All Caches", role: .destructive) { askToClear("") }
                    .disabled(busy || total == 0)
            } footer: { Text("Clearing caches keeps your music files, playlists and settings.") }
            Section("History") {
                Button("Clear Recent Searches", role: .destructive) { askToClear("search") }
                    .disabled(store.collection.queries.isEmpty)
                Button("Clear Recently Played", role: .destructive) { askToClear("recents") }
                    .disabled(store.collection.recent.isEmpty)
            }
        }
        .navigationTitle("Storage & Library")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .confirmationDialog("Clear selected data?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { if let category { clear(category) } }
        }
    }

    private func title(_ key: String) -> LocalizedStringKey {
        switch key {
        case "audio": "Audio"
        case "images": "Artwork"
        case "coverColors": "Artwork Colors"
        default: "Metadata"
        }
    }
    private func size(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
    private func askToClear(_ key: String) { category = key; confirm = true }

    private func change(_ bytes: Int) {
        Task {
            busy = true
            do { try await store.request("cacheLimit", ["value": bytes]) }
            catch { store.report(error) }
            await load()
        }
    }
    private func clear(_ key: String) {
        if key == "search" { store.command("clearQueries"); return }
        if key == "recents" { store.command("clearRecents"); return }
        Task {
            busy = true
            do {
                try await store.request("clearCache", ["id": key])
                if key == "images" || key.isEmpty { ArtworkCache.shared.clear() }
            } catch { store.report(error) }
            await load()
        }
    }
    private func load() async {
        busy = true
        defer { busy = false }
        do { sizes = try await store.fetch([String: Int].self, "cacheSizes") }
        catch { store.report(error) }
    }
}

@MainActor private func appIconNumber() -> Int {
    guard let name = UIApplication.shared.alternateIconName, name.hasPrefix("Pulse") else { return 3 }
    return Int(name.dropFirst(5)) ?? 3
}

private struct IconPreview: View {
    let number: Int
    let size: CGFloat
    var body: some View {
        Image("PulsePreview\(number)").resizable().frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct AppIconGrid: View {
    @Environment(SonaraStore.self) private var store
    @State private var current = appIconNumber()
    @State private var changing = false

    var body: some View {
        SonaraSection("App Icon") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 4), spacing: 15) {
                ForEach(1...12, id: \.self) { number in
                    let selected = current == number
                    Button { choose(number) } label: {
                        VStack(spacing: 5) {
                            IconPreview(number: number, size: 49)
                                .padding(5)
                                .overlay {
                                    if selected {
                                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                                            .strokeBorder(.tint, lineWidth: 2)
                                    }
                                }
                            HStack(spacing: 2) {
                                if selected { Image(systemName: "checkmark").font(.caption2.bold()) }
                                Text(verbatim: String(format: "%02d", number)).font(.sonara(12, .bold, relativeTo: .caption1))
                            }.foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.sonaraMuted))
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(changing || !UIApplication.shared.supportsAlternateIcons)
                    .accessibilityLabel(number == 3 ? Text("Default Icon") : Text("App Icon \(number)"))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("icon.\(number)")
                }
            }.frame(maxWidth: 375).padding(.vertical, 12).frame(maxWidth: .infinity)
            if !UIApplication.shared.supportsAlternateIcons {
                Text("This device does not support alternate app icons.").foregroundStyle(.secondary)
            }
        }
    }

    private func choose(_ number: Int) {
        guard number != current && !changing else { return }
        changing = true
        Task {
            defer { changing = false }
            do {
                try await UIApplication.shared.setAlternateIconName(number == 3 ? nil : "Pulse\(number)")
                current = appIconNumber()
            } catch { store.report(error) }
        }
    }
}

private struct LogExportView: View {
    @Environment(SonaraStore.self) private var store
    @State private var preparing = false
    @State private var exporting = false
    @State private var snapshot: String?
    @State private var filename = ""

    var body: some View {
        SonaraSection {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Button("Export Logs", systemImage: "square.and.arrow.up", action: prepare)
                        .buttonStyle(.glass)
                        .disabled(preparing || snapshot != nil)
                        .accessibilityIdentifier("about.exportLogs")
                    if preparing { ProgressView().controlSize(.small) }
                }
                Text("Review the file before sharing. Logs may contain song titles and plugin messages.")
                    .font(.footnote).foregroundStyle(.sonaraMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 10)
        }
        .fileExporter(isPresented: $exporting, item: snapshot, contentTypes: [.utf8PlainText],
                      defaultFilename: filename) { result in
            snapshot = nil
            switch result {
            case .success: store.show("Logs saved".localized)
            case .failure: store.report(SonaraError("Unable to export logs".localized))
            }
        } onCancellation: {
            snapshot = nil
        }
    }

    private func prepare() {
        guard !preparing, snapshot == nil else { return }
        preparing = true
        Task {
            defer { preparing = false }
            do {
                var text = try await store.fetch(String.self, "logs.export")
                let end = text.firstIndex(where: \.isNewline) ?? text.endIndex
                text.insert(contentsOf: " (build \(SonaraAppInfo.build))", at: end)
                let stamp = Date().ISO8601Format().replacingOccurrences(of: ":", with: "-")
                filename = "Sonara-Logs-\(stamp).txt"
                snapshot = text
                exporting = true
            } catch {
                // A bridge error may include a private path or a raw log excerpt.
                store.report(SonaraError("Unable to export logs".localized))
            }
        }
    }
}

private struct AboutView: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 11) {
            IconPreview(number: appIconNumber(), size: 96)
            Text(verbatim: "Sonara").font(.sonara(25, .title, relativeTo: .title1))
        }.frame(maxWidth: .infinity).padding(.bottom, 8)
        SonaraSection {
            OptionLine(title: "Version") {
                Text(verbatim: "\(SonaraAppInfo.version) (\(SonaraAppInfo.build))").font(.sonara(15, .semi))
            }
            Divider()
            OptionLine(title: "GitHub") {
                Button("Original Project") { openURL(URL(string: "https://github.com/Sw1m813/Sonara")!) }
                    .buttonStyle(.glass)
            }
            Divider()
            OptionLine(title: "Author") {
                Text(verbatim: SonaraAppInfo.authors).fixedSize(horizontal: false, vertical: true)
            }
        }
        LogExportView()
        SonaraSection("Open Source Licenses") {
            license("Notices", "Third-Party Notices")
            Divider()
            license("GPL-3", "GNU GPL v3")
            Divider()
            license("LGPL-2.1", "GNU LGPL v2.1")
            Divider()
            license("QuickJS", "QuickJS-ng")
            Divider()
            license("OFL", "Archivo")
        }
    }
    private func license(_ file: String, _ title: LocalizedStringKey) -> some View {
        NavigationLink {
            ScrollView {
                if let path = Bundle.main.url(forResource: file, withExtension: "txt"),
                   let text = try? String(contentsOf: path, encoding: .utf8) {
                    Text(verbatim: text).textSelection(.enabled).font(.footnote)
                        .frame(maxWidth: .infinity, alignment: .leading).padding()
                }
            }.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        } label: {
            HStack { Text(title); Spacer(); Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary) }
                .frame(minHeight: 52).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
