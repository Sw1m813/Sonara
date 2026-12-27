import SwiftUI

private struct DirectoryEntry: Decodable, Identifiable {
    let id, name, url, detail: String
}

struct PluginCenter: View {
    var embedded = false
    @Environment(SonaraStore.self) private var store
    @State private var directory: [DirectoryEntry] = []
    @State private var address = ""
    @State private var showAddress = false
    @State private var confirmSafe = false

    @State private var section = "installed"
    @Environment(\.colorScheme) private var scheme
    private var brand: Color { store.appearance.brand(scheme) }
    private var available: [DirectoryEntry] {
        directory.filter { entry in !store.plugins.items.contains { $0.id == entry.id } }
    }

    var body: some View {
        Group {
            if embedded {
                content
            } else {
                ScrollView {
                    content.padding(.horizontal, 16).padding(.bottom, 24)
                }
                .navigationTitle("Plugins")
                .background { LibraryBackdrop() }
            }
        }
        .task {
            do { directory = try await store.fetch([DirectoryEntry].self, "plugin.directory") }
            catch { store.report(error) }
        }
        .alert("Install from URL", isPresented: $showAddress) {
            TextField("Repository or ZIP URL", text: $address)
                .textInputAutocapitalization(.never).keyboardType(.URL).autocorrectionDisabled()
            Button("Cancel", role: .cancel) {}
            Button("Review") { stage(address.trimmed) }.disabled(address.trimmed.isEmpty)
        }
        .confirmationDialog("Change Safe Mode?", isPresented: $confirmSafe, titleVisibility: .visible) {
            Button(store.plugins.safe ? "Resume Plugins" : "Suspend Plugins") { store.set("plugin.safe", !store.plugins.safe) }
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 22) {
            SonaraSection {
                Toggle(isOn: Binding(get: { store.plugins.safe }, set: { _ in confirmSafe = true })) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Safe Mode")
                        Text("Safe Mode suspends all plugins and uses the local music library.")
                            .foregroundStyle(.sonaraMuted).font(.sonara(12, .book, relativeTo: .footnote))
                    }
                }
                .padding(.vertical, 11)
                .accessibilityIdentifier("plugins.safe")
            }
            VStack(alignment: .leading, spacing: 14) {
                if embedded { Text("Plugins").font(.sonara(21, .heading, relativeTo: .title2)) }
                Text("Music Source").font(.sonara(16, .strong))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 146), spacing: 10)], spacing: 10) {
                    source("local", "Local Music".localized)
                    ForEach(store.plugins.sources) { item in source(item.id, item.name) }
                }
            }
            SonaraTabs(items: [
                .init(id: "installed", label: "Installed", count: store.plugins.items.count + 1),
                .init(id: "directory", label: "Get Plugins", count: available.count)
            ], selected: $section, prefix: "plugins")
            .padding(.horizontal, -16)

            if section == "installed" {
                SonaraSection {
                    NavigationLink { StorageView() } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "music.note").font(.title3.bold())
                                .frame(width: 46, height: 46)
                                .background(.sonaraRaised, in: .rect(cornerRadius: 12))
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text("Local Music")
                                    if store.collection.local { Image(systemName: "checkmark.circle.fill").foregroundStyle(brand) }
                                }
                                Text(verbatim: "Sonara").foregroundStyle(.sonaraMuted).font(.sonara(12))
                            }
                            Spacer()
                            Image(systemName: "gearshape").accessibilityHidden(true)
                        }
                        .contentShape(Rectangle()).padding(.top, 14)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("plugin.local")
                    Text("Play audio files stored on this device.").font(.sonara(14, .book))
                        .padding(.vertical, 15)
                    Divider()
                    HStack {
                        if store.collection.local {
                            Label("\(store.library.songs.count) songs", systemImage: "folder").font(.sonara(13, .body))
                        } else {
                            Button("Use This Source") { store.choose("source", "local") }
                        }
                        Spacer()
                        ImportMenu().labelStyle(.iconOnly).buttonStyle(.glass)
                    }.padding(.vertical, 9)
                }
                ForEach(store.plugins.items) { item in
                    SonaraSection {
                        NavigationLink { PluginDetail(id: item.id) } label: {
                            HStack {
                                PluginLabel(id: item.id, name: item.name, detail: item.version)
                                    .opacity(item.enabled ? 1 : 0.6)
                                if item.id == store.collection.source { Image(systemName: "checkmark").foregroundStyle(brand) }
                                else if !item.enabled { Text("Off").font(.caption).foregroundStyle(.secondary) }
                                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                            }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("plugin.\(item.id)")
                        if !item.detail.isEmpty {
                            Text(verbatim: item.detail).font(.sonara(13, .book)).foregroundStyle(.sonaraMuted)
                                .lineLimit(4).padding(.vertical, 8)
                        }
                    }
                }
            }
            install
            if section == "directory" {
                ForEach(available) { entry in
                    SonaraSection {
                        Button { stage(entry.url) } label: {
                            HStack {
                                PluginLabel(id: entry.id, name: entry.name, detail: entry.detail)
                                Image(systemName: "arrow.down.circle").font(.title2).foregroundStyle(brand)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(entry.url.isEmpty || store.checkingPackage)
                    }
                }
            }
            if !store.plugins.errors.isEmpty {
                SonaraSection("Plugin Errors") {
                    ForEach(store.plugins.errors.keys.sorted(), id: \.self) { key in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(verbatim: key).font(.headline)
                            Text(verbatim: store.plugins.errors[key] ?? "").font(.footnote).textSelection(.enabled)
                        }.padding(.vertical, 11)
                    }
                }
            }
        }
    }

    private func source(_ id: String, _ name: String) -> some View {
        let on = store.collection.source == id
        return Button { store.choose("source", id) } label: {
            HStack(spacing: 6) {
                if let image = PluginLabel.icon(id) {
                    Image(uiImage: image).resizable().frame(width: 23, height: 23).clipShape(.rect(cornerRadius: 6))
                } else {
                    Image(systemName: id == "local" ? "music.note" : "puzzlepiece.extension")
                }
                Text(verbatim: name).font(.sonara(14, .bold)).lineLimit(1).minimumScaleFactor(0.82)
                Spacer(minLength: 0)
                if on { Image(systemName: "checkmark").font(.caption.bold()) }
            }
            .padding(.horizontal, 13).frame(minHeight: 55)
            .foregroundStyle(on ? (scheme == .dark ? Color.black : Color.white) : Color.sonaraInk)
            .glassEffect(.regular.tint(on ? brand.opacity(0.94) : .clear).interactive(), in: .rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("source." + id)
    }

    private var install: some View {
        VStack(alignment: .leading, spacing: 12) {
            if store.checkingPackage { ProgressView("Reading Plugin…") }
            ViewThatFits(in: .horizontal) {
                HStack { actions }.fixedSize()
                VStack(alignment: .leading) { actions }
            }
            Text("Review the source and requested permissions before installing a plugin. Only install plugins you trust.")
                .font(.sonara(12, .book, relativeTo: .footnote)).foregroundStyle(.sonaraMuted)
        }
        .buttonStyle(.glass)
        .font(.sonara(13, .bold))
        .disabled(store.checkingPackage)
    }

    @ViewBuilder private var actions: some View {
        ImportButton(.plugin, "Import Plugin ZIP", "archivebox")
        Button("Install from URL", systemImage: "link") { address = ""; showAddress = true }
    }
    private func stage(_ address: String) {
        Task {
            do { try await store.stagePlugin(address, local: false) }
            catch { store.report(error) }
        }
    }
}

private struct PluginLabel: View {
    let id, name, detail: String

    static func icon(_ id: String) -> UIImage? {
        guard id.hasPrefix("yesplaymusic."), id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." }) else { return nil }
        let url = Bundle.main.bundleURL.appending(path: "Frameworks/App.framework/flutter_assets/assets/plugins/\(id).png")
        return UIImage(contentsOfFile: url.path)
    }

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let bundled = Self.icon(id) {
                    Image(uiImage: bundled).resizable().scaledToFit()
                } else {
                    Image(systemName: "puzzlepiece.extension.fill").font(.title2)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).foregroundStyle(.white)
                        .background(.indigo.gradient)
                }
            }.frame(width: 44, height: 44).clipShape(.rect(cornerRadius: 11)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: name).font(.headline)
                if !detail.isEmpty {
                    Text(verbatim: detail).font(.footnote).lineLimit(3).foregroundStyle(.secondary)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.padding(.vertical, 3).contentShape(Rectangle())
    }
}

struct PackageReview: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let package: PluginPackage
    @State private var installing = false
    @State private var completed = false
    @State private var replace = false
    @State private var message: String?
    private var item: SourcePlugin { package.item }
    private var previous: SourcePlugin? { store.plugins.items.first { $0.id == item.id } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    PluginLabel(id: item.id, name: item.name, detail: item.version)
                    if !item.detail.isEmpty { Text(verbatim: item.detail) }
                    LabeledContent("Source", value: package.origin).textSelection(.enabled)
                    if let previous { LabeledContent("Installed Version", value: previous.version) }
                    if let blocked = package.blocked {
                        Label(blocked, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    }
                    if let conflict = package.conflict {
                        Text("Replacing a plugin from a different source clears its settings and sign-in information.")
                            .foregroundStyle(.red)
                        Text(verbatim: conflict).font(.footnote)
                    }
                }
                PluginInformation(item: item, operations: package.ops)
                if let message { Text(verbatim: message).foregroundStyle(.red) }
            }
            .navigationTitle("Review Plugin")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { dismiss() }.disabled(installing) }
                ToolbarItem(placement: .confirmationAction) {
                    if installing { ProgressView() }
                    else {
                        Button(previous == nil ? "Install" : "Update") {
                            if package.conflict != nil { replace = true } else { install() }
                        }
                        .disabled(package.blocked != nil || completed)
                        .accessibilityIdentifier("plugin.install")
                    }
                }
            }
            .confirmationDialog("Replace Plugin?", isPresented: $replace, titleVisibility: .visible) {
                Button("Replace", role: .destructive) { install() }
            }
        }
        .interactiveDismissDisabled(installing)
        .overlay(alignment: .bottom) { StatusBanner() }
        .onDisappear { if !completed { store.set("plugin.discard", package.token) } }
    }

    private func install() {
        guard package.blocked == nil, !installing else { return }
        installing = true
        Task {
            defer { installing = false; completed = true }
            do {
                try await store.request("plugin.confirm", ["value": package.token])
                dismiss()
            } catch {
                message = error.localizedDescription
                store.report(error)
            }
        }
    }
}

private struct PluginInformation: View {
    let item: SourcePlugin
    let operations: [String]
    var installed = false

    private var playback: [String] {
        item.player.map {
            switch $0 {
            case "state": return "Playback Status".localized
            case "queue": return "Playing Queue".localized
            case "control": return "Playback Controls".localized
            case "lyrics": return "Lyrics".localized
            default: return $0
            }
        }
    }
    var body: some View {
        Section("Permissions") {
            LabeledContent("Risk Level") {
                switch item.risk {
                case "high": Text("High").foregroundStyle(.red)
                case "medium": Text("Medium").foregroundStyle(.orange)
                default: Text("Low")
                }
            }
            row("Network", item.network)
            row("Playback", playback)
            row("Interface", item.ui)
            row("Themes", item.theme)
        }
        if !item.programs.isEmpty || !item.ipc.isEmpty {
            Section("Desktop Only") {
                row("External Programs", item.programs, fold: true)
                row("IPC", item.ipc, fold: true)
                Text("Desktop helpers cannot run on this device. Features that use them require the desktop app.")
                    .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if installed {
                    NavigationLink { ConnectView() } label: {
                        Label("Sonara Connect", systemImage: "hifispeaker.2")
                    }
                }
            }
        }
        Section("Details") {
            LabeledContent("Identifier", value: item.id).textSelection(.enabled)
            if !item.author.isEmpty { LabeledContent("Author", value: item.author) }
            if !operations.isEmpty {
                DisclosureGroup("Capabilities") {
                    Text(verbatim: operations.sorted().joined(separator: ", ")).font(.footnote).textSelection(.enabled)
                }
            }
        }
    }

    @ViewBuilder private func row(_ title: LocalizedStringKey, _ values: [String], fold: Bool = false) -> some View {
        if !values.isEmpty && (fold || values.count > 2) {
            DisclosureGroup {
                ForEach(Array(values.enumerated()), id: \.offset) { entry in
                    Text(verbatim: entry.element)
                        .font(.footnote.monospaced()).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } label: {
                LabeledContent(title) { Text(values.count, format: .number).monospacedDigit() }
            }
        } else if !values.isEmpty {
            LabeledContent(title, value: values.joined(separator: ", ")).textSelection(.enabled)
        }
    }
}

private struct PluginDetail: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var removing = false
    @State private var signingOut = false
    @State private var needsDesktop = false
    @AppStorage("musicKitService") private var savedMusicKitService = ""
    @State private var updating = false
    @State private var status = ""
    private var plugin: SourcePlugin? { store.plugins.items.first { $0.id == id } }

    var body: some View {
        Form {
            if let item = plugin {
                Section {
                    PluginLabel(id: item.id, name: item.name, detail: item.version)
                    if !item.detail.isEmpty { Text(verbatim: item.detail).font(.subheadline) }
                    Toggle("Enabled", isOn: Binding(get: { item.enabled },
                                                   set: { store.command("plugin.enable", ["id": id, "value": $0]) }))
                        .disabled(store.plugins.safe)
                    if item.enabled {
                        if item.settings {
                            NavigationLink("Plugin Settings") { PluginSettings(item: item) }
                                .accessibilityIdentifier("plugin.settings")
                        }
                        if store.plugins.sources.contains(where: { $0.id == id }) {
                            if store.collection.source == id { Label("Current Source", systemImage: "checkmark") }
                            else {
                                Button("Use as Music Source") { store.choose("source", id); dismiss() }
                                    .accessibilityIdentifier("plugin.use")
                            }
                        }
                    }
                }
                account(item)
                if item.enabled {
                    Section {
                        NavigationLink("Manage Permissions") { PluginPermissions(id: item.id) }
                    }
                }
                PluginInformation(item: item, operations: Array(item.ops), installed: true)
                Section {
                    if item.canUpdate {
                        Button("Check for Updates", systemImage: "arrow.clockwise") { update() }
                            .disabled(updating || store.checkingPackage)
                        if !status.isEmpty { Text(verbatim: status).font(.footnote) }
                    }
                    Button("Uninstall Plugin", systemImage: "trash", role: .destructive) { removing = true }
                }
            }
        }
        .navigationTitle(plugin?.name ?? id)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Uninstall Plugin?", isPresented: $removing, titleVisibility: .visible) {
            Button("Uninstall Plugin", role: .destructive) {
                Task {
                    do { try await store.request("plugin.uninstall", ["id": id]); dismiss() }
                    catch { store.report(error) }
                }
            }
        }
        .confirmationDialog("Sign Out?", isPresented: $signingOut, titleVisibility: .visible) {
            Button("Sign Out", role: .destructive) { store.choose("plugin.signOut", id) }
        }
        .onDisappear {
            if store.plugins.prompt?.source == id { store.command("plugin.cancel") }
        }
    }

    @ViewBuilder private func account(_ item: SourcePlugin) -> some View {
        if item.enabled && (item.ops.contains("signIn") || !item.account.isEmpty) {
            Section("Account") {
                if let prompt = store.plugins.prompt, prompt.source == id {
                    if !prompt.qr.isEmpty {
                        QRCode(text: prompt.qr).frame(maxWidth: 250).aspectRatio(1, contentMode: .fit)
                            .frame(maxWidth: .infinity).privacySensitive()
                    }
                    if !prompt.text.isEmpty { Text(verbatim: prompt.text).textSelection(.enabled) }
                    Button("Cancel", role: .cancel) { store.command("plugin.cancel") }
                } else if item.signingIn {
                    ProgressView("Signing In…")
                } else if !item.account.isEmpty {
                    Text(verbatim: item.account).privacySensitive()
                    if item.ops.contains("signOut") {
                        Button("Sign Out", role: .destructive) { signingOut = true }
                    }
                } else {
                    Button(item.musicKitVerified ? LocalizedStringKey("Sign In with MusicKit") : "Sign In") {
                        Task {
                            do {
                                needsDesktop = try await store.fetch(Bool.self, "plugin.signIn", ["id": id])
                                if needsDesktop, plugin?.appleWebsite == true { store.showAppleMusic() }
                            } catch { store.report(error) }
                        }
                    }
                    .accessibilityIdentifier("plugin.login")
                    .disabled(item.musicKitVerified && !item.appleWebsite)
                    if item.musicKitVerified {
                        VStack(alignment: .leading, spacing: 6) {
                            if savedMusicKitService.isEmpty {
                                Text("If MusicKit is enabled for this app, sign in directly. No service URL is needed.")
                                    .accessibilityIdentifier("musicKit.automatic")
                            }
                            Text("MusicKit shares a user token with this plugin to verify your storefront and read your Apple Music library.")
                        }
                            .font(.footnote).foregroundStyle(.secondary)
                        NavigationLink {
                            MusicKitServiceSettings()
                        } label: {
                            Label("Developer Token Service", systemImage: "key.horizontal")
                        }
                        .disabled(!item.appleWebsite)
                        .accessibilityIdentifier("plugin.musicKitService")
                    }
                    if needsDesktop {
                        Text("This plugin needs a desktop browser session to sign in.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
        if item.appleWebsite {
            Section {
                Button("Apple Music Web", systemImage: "safari") { store.showAppleMusic() }
                    .accessibilityIdentifier("plugin.musicWeb")
                Link(destination: AppleMusicLink.home) {
                    Label("Open in Apple Music", systemImage: "arrow.up.forward.app")
                }
            } footer: {
                Text("Web sign-in lasts until this window closes. The plugin cannot read website cookies.")
            }
        }
    }

    private func update() {
        updating = true
        Task {
            defer { updating = false }
            do {
                let info = try await store.fetch([String: String].self, "plugin.update", ["id": id])
                if let url = info["origin"], !url.isEmpty, let version = info["version"], !version.isEmpty {
                    status = version
                    try await store.stagePlugin(url, local: false)
                } else { status = "Up to Date".localized }
            } catch { store.report(error) }
        }
    }
}

private struct MusicKitServiceSettings: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage("musicKitService") private var saved = ""
    @State private var address = ""
    @State private var checking = false
    @State private var failure: String?
    @FocusState private var editing: Bool

    var body: some View {
        Form {
            Section {
                TextField(text: $address) { Text(verbatim: "https://") }
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .focused($editing)
                    .privacySensitive()
                    .accessibilityLabel("Developer Token Service")
                    .accessibilityIdentifier("musicKit.serviceURL")
                    .onChange(of: address) { _, _ in failure = nil }
                    .disabled(checking)
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if saved.isEmpty {
                        Text("If MusicKit is enabled for this app, sign in directly. No service URL is needed.")
                    }
                    Text("Enter your HTTPS service URL without parameters. Never paste a token or key. Sonara checks the developer token with Apple before saving the URL.")
                }
            }
            Section {
                Button { save(address.trimmed) } label: {
                    HStack {
                        Text("Verify and Save")
                        if checking { Spacer(); ProgressView() }
                    }
                }
                .disabled(checking || address.trimmed.isEmpty)
                .accessibilityIdentifier("musicKit.verify")
                if !saved.isEmpty {
                    Button("Reset", role: .destructive) { save("") }
                        .disabled(checking)
                        .accessibilityIdentifier("musicKit.reset")
                }
            } footer: {
                if let failure {
                    Text(verbatim: failure).foregroundStyle(.red).accessibilityIdentifier("musicKit.error")
                }
            }
        }
        .navigationTitle("Developer Token Service")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { address = saved }
    }

    private func save(_ url: String) {
        guard !checking else { return }
        editing = false
        failure = nil
        checking = true
        Task {
            defer { checking = false }
            let result = try? await store.fetch(String.self, "plugin.musicKitService", [
                "id": AppleMusicLink.portableID, "value": url
            ])
            switch result {
            case "ok":
                saved = url
                dismiss()
            case "address":
                failure = "Use an HTTPS URL without a username, password or query.".localized
            case "restrictedOrigin":
                failure = "This token is limited to websites. Use a developer token for native apps.".localized
            case "expired", "malformed", "appleRejected":
                failure = "Check the developer token format, signature and expiration date.".localized
            default:
                failure = "Could not verify the service. Check the URL and network connection.".localized
            }
        }
    }
}

private struct PluginPermissions: View {
    @Environment(SonaraStore.self) private var store
    let id: String
    var body: some View {
        Form {
            if let item = store.plugins.items.first(where: { $0.id == id }) {
                Section {
                    if !item.network.isEmpty { toggle(item, "allowNetwork", "Network") }
                    if !item.player.isEmpty {
                        if item.player.contains("state") { toggle(item, "allowPlayerState", "Playback Status") }
                        if item.player.contains("lyrics") { toggle(item, "allowPlayerLyrics", "Lyrics") }
                        if item.player.contains("control") { toggle(item, "allowPlayerControl", "Playback Controls") }
                        if item.player.contains("queue") { toggle(item, "allowPlayerQueue", "Playing Queue") }
                    }
                    if !item.ui.isEmpty { toggle(item, "allowUi", "Interface") }
                    if !item.theme.isEmpty {
                        toggle(item, "allowThemeRead", "Read Theme")
                        toggle(item, "allowThemeOverride", "Change Theme")
                    }
                    if item.network.isEmpty && item.player.isEmpty && item.ui.isEmpty && item.theme.isEmpty {
                        Text("No optional permissions").foregroundStyle(.secondary)
                    }
                } footer: { Text("Changes reload the plugin and apply only to permissions it requested.") }
            }
        }.navigationTitle("Manage Permissions").navigationBarTitleDisplayMode(.inline)
    }
    private func toggle(_ item: SourcePlugin, _ key: String, _ label: LocalizedStringKey) -> some View {
        Toggle(label, isOn: Binding(get: { item.policy[key] ?? false },
                                    set: { store.command("plugin.policy", ["id": id, "permission": key, "value": $0]) }))
    }
}

private struct PluginSettings: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let item: SourcePlugin
    @State private var fields: [PluginField] = []
    @State private var loading = true
    @State private var testing = false
    @State private var status: String?
    private var args: [String: Any] {
        let values = Dictionary(fields.map { ($0.key, $0.value) }, uniquingKeysWith: { first, _ in first })
        return ["id": item.id, "value": values]
    }

    var body: some View {
        Form {
            if loading { ProgressView() }
            ForEach($fields) { $field in
                Section {
                    if field.type == "boolean" {
                        Toggle(field.title, isOn: Binding(get: { field.value == "true" }, set: { field.value = $0 ? "true" : "" }))
                    } else if field.type == "select" && !field.options.isEmpty {
                        Picker(field.title, selection: $field.value) {
                            if !field.options.contains(where: { $0.value == field.value }) {
                                Text("Choose").tag(field.value)
                            }
                            ForEach(field.options, id: \.self) { option in Text(verbatim: option.label).tag(option.value) }
                        }
                    } else {
                        LabeledContent {
                            if field.type == "password" || field.key.lowercased().contains("token") {
                                SecureField(field.title, text: $field.value).privacySensitive()
                            } else {
                                TextField(field.title, text: $field.value)
                            }
                        } label: { Text(verbatim: field.title) }
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .multilineTextAlignment(.trailing)
                    }
                    if let url = URL(string: field.link), url.scheme?.lowercased() == "https" {
                        Link("Open in Browser", destination: url)
                    }
                } footer: {
                    if !field.help.isEmpty { Text(verbatim: field.help) }
                }
            }
            if item.ops.contains("testConnection") {
                Section {
                    Button("Test Connection") { test() }.disabled(testing || loading)
                    if testing { ProgressView() }
                    if let status { Text(verbatim: status).textSelection(.enabled) }
                }
            }
        }
        .navigationTitle("Plugin Settings")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            defer { loading = false }
            do { fields = try await store.fetch([PluginField].self, "plugin.settings", ["id": item.id]) }
            catch { store.report(error) }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    Task {
                        do { try await store.request("plugin.save", args); dismiss() }
                        catch { store.report(error) }
                    }
                }.disabled(loading || testing)
            }
        }
    }

    private func test() {
        testing = true
        status = nil
        Task {
            defer { testing = false }
            do {
                let response = try await store.fetch(String.self, "plugin.test", args)
                status = response.nilIfEmpty ?? "Passed".localized
            } catch { status = error.localizedDescription }
        }
    }
}
