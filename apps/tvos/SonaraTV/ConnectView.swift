import SwiftUI

// Wide symbols need more space than the default tvOS List icon column.
private struct ConnectionLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 18) {
            configuration.icon.frame(width: 52)
            configuration.title
        }
    }
}

struct ConnectView: View {
    @ObservedObject var player: TVPlayer
    @ObservedObject var client: ConnectClient
    @StateObject private var discovery = ConnectDiscovery()
    @Environment(\.scenePhase) private var scenePhase
    private enum Page: Hashable { case devices, add, qr, plugins, installed }
    @State private var path: [Page] = []
    @State private var host = ""
    @State private var port = "37421"
    @State private var code = ""
    @State private var link = ""
    @State private var forget = false
    @State private var pairingByLink = false
    @State private var pairingTask: Task<Void, Never>?
    @State private var addingRevision: Int?

    private var showingAddress: Bool {
        scenePhase == .active && player.tab == .connect && (path.last == .add || (path.isEmpty && client.devices.isEmpty))
            && !pairingByLink && !client.awaitingCode
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if client.devices.isEmpty {
                    pairing(adding: false)
                } else {
                    connection
                }
            }
            .onExitCommand {
                if client.awaitingCode || pairingByLink {
                    cancelPairing()
                    clearForm()
                } else {
                    player.backFromRoot()
                }
            }
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .installed: InstalledPlugins(player: player, client: client)
                case .devices: deviceList
                case .add: pairing(adding: true)
                case .qr: ScanToConnect(player: player, client: client)
                case .plugins: SharedPlugins(player: player, client: client)
                }
            }
        }
        // A socket can drop while adding another device. Only the plugin
        // catalogue belongs to the socket, not the pairing navigation.
        .onChange(of: client.isConnected) { _, connected in
            if !connected && path.first == .plugins { path.removeAll() }
        }
        .onChange(of: client.pairingRevision) { _, _ in
            addingRevision = nil
            clearForm()
            path.removeAll()
        }
        .onChange(of: path) { old, new in
            // The Siri Remote's Back button and Cancel use the same path.
            if old.contains(.add) && !new.contains(.add) {
                if addingRevision == client.pairingRevision { cancelPairing() }
                addingRevision = nil
                clearForm()
            }
        }
        .alert("将插件安装到电视？", isPresented: Binding(get: { client.pluginOffer != nil },
            set: { if !$0 { client.pluginOffer = nil } }), presenting: client.pluginOffer) { offer in
            Button("取消", role: .cancel) { client.review(offer, accept: false) }
            Button(client.installedPlugins.contains { $0.id == offer.plugin.id } ? "更新并保留电视账号" : "安装") {
                client.review(offer, accept: true)
            }
        } message: { offer in
            Text("\(offer.sender) 发来 \(offer.plugin.name) \(offer.plugin.version)\n\(offer.plugin.id)\n完整 ZIP · \(offer.plugin.archiveSize) 字节\n\(offer.plugin.relay == nil ? "保留完整 ZIP，断开清除同步账号。仅安装可信插件，同名 ID 更新可使用原电视账号。" : "保留完整 ZIP。接力功能需要来源设备在线。")")
        }
        .onAppear { if showingAddress { discovery.start() } }
        .onChange(of: showingAddress) { _, visible in
            if visible { discovery.start() } else { discovery.stop() }
        }
        .onDisappear { discovery.stop() }
    }

    private func clearForm() {
        host = ""
        port = "37421"
        pairingByLink = false
        code = ""
        link = ""
        pairingTask = nil
    }

    private func cancelPairing() {
        pairingTask?.cancel()
        pairingTask = nil
        client.cancelPairing()
        code = ""
        link = ""
    }

    private func request(_ action: @escaping @MainActor () async throws -> Void) {
        pairingTask = Task { @MainActor in
            guard !Task.isCancelled else { return }
            try? await action()
        }
    }

    private var connection: some View {
        HStack(spacing: 100) {
            VStack(alignment: .leading, spacing: 26) {
                Text("Sonara Connect").font(.largeTitle.bold())
                Label(client.deviceName ?? "连接设备", systemImage: "laptopcomputer.and.iphone")
                    .fixedSize(horizontal: false, vertical: true)
                Text(client.status).foregroundStyle(.secondary)
                Divider()
                Text("已连接 \(client.online.count) 台设备。可在「选择设备」切换当前播放来源。")
                if player.loading != nil {
                    ProgressView(player.loadingStatus)
                    Button("取消") { player.cancelLoad() }
                } else if client.isBusy { ProgressView() }
            }
            .frame(width: 620, alignment: .leading)
            List {
                NavigationLink(value: Page.devices) {
                    Label("选择设备", systemImage: "laptopcomputer.and.iphone")
                        .labelStyle(ConnectionLabelStyle())
                }
                .accessibilityIdentifier("chooseDevice")
                Section {
                    if client.isConnected && client.supportsPluginRelay {
                        NavigationLink(value: Page.plugins) {
                            Label("共享插件", systemImage: "puzzlepiece.extension")
                                .labelStyle(ConnectionLabelStyle())
                        }
                        .accessibilityIdentifier("sharedPlugins")
                    }
                    Button {
                        Task { try? await client.pull() }
                    } label: {
                        Label("接力播放队列", systemImage: "play.circle").labelStyle(ConnectionLabelStyle())
                    }
                    .disabled(player.loading != nil)
                    if client.isConnected {
                        Button("断开连接") { player.cancelLoad(); client.disconnect() }
                    } else {
                        Button("重新连接") { Task { try? await client.connect() } }
                    }
                } header: { PanelHeader("音乐") }
                NavigationLink(value: Page.installed) {
                    Label("电视插件", systemImage: "shippingbox").labelStyle(ConnectionLabelStyle())
                }
                .accessibilityIdentifier("tvPlugins")
                Button("忘记这台设备", role: .destructive) { forget = true }
            }
            .disabled(client.isBusy)
            .settingsPanel(width: 900, height: 740)
        }
        .confirmationDialog("忘记“\(client.deviceName ?? "当前设备")”并移除收到的队列？",
                            isPresented: $forget, titleVisibility: .visible) {
            Button("忘记", role: .destructive) { client.forget() }
            Button("取消", role: .cancel) {}
        }
    }

    private var deviceList: some View {
        HStack(spacing: 100) {
            VStack(alignment: .leading, spacing: 26) {
                Text("选择设备").font(.largeTitle.bold())
                Text("启动时自动连接所有已配对设备。选择当前播放来源，其他设备保持在线。")
                Text(client.status).foregroundStyle(.secondary)
                if client.isBusy { ProgressView() }
            }
            .frame(width: 550, alignment: .leading)
            List {
                Button {
                    clearForm()
                    addingRevision = client.pairingRevision
                    path.append(.add)
                } label: { Label("添加设备", systemImage: "plus.circle").labelStyle(ConnectionLabelStyle()) }
                .accessibilityIdentifier("addDevice")
                Section {
                    ForEach(client.devices, id: \.id) { device in
                        let selected = device.id == client.activeDeviceID
                        Button {
                            if selected && client.isConnected { path.removeAll(); return }
                            Task {
                                do {
                                    try await client.selectDevice(device.id)
                                    if path.last == .devices { path.removeAll() }
                                } catch {
                                    // The client publishes the error here so another device can be chosen.
                                }
                            }
                        } label: {
                            deviceLabel(device.name, address: (client.sleeping.contains(device.id) ? "后台 · " : client.online.contains(device.id) ? "在线 · " : "离线 · ") + device.address, selected: selected)
                        }
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                } header: { PanelHeader("已配对的设备") }
            }
            .disabled(client.isBusy)
            .settingsPanel(width: 980, height: 740)
        }
    }

    private func deviceLabel(_ name: String, address: String, selected: Bool = false) -> some View {
        HStack(spacing: 22) {
            VStack(alignment: .leading, spacing: 6) {
                Text(name)
                Text(address).font(.caption).foregroundStyle(.secondary)
            }
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
        }
    }

    private func pairing(adding: Bool) -> some View {
        HStack(spacing: 100) {
            VStack(alignment: .leading, spacing: 26) {
                Text(adding ? "添加设备" : "Sonara Connect").font(.largeTitle.bold())
                if client.awaitingCode {
                    if let name = client.pairingDeviceName {
                        Label(name, systemImage: "laptopcomputer.and.iphone").lineLimit(2)
                    }
                } else {
                    Text("在同一局域网内打开 Sonara Connect。用 iPhone 扫码，或选择附近设备、输入地址或粘贴配对链接。")
                }
                if !adding || pairingTask != nil || client.awaitingCode {
                    Text(client.status).foregroundStyle(.secondary)
                }
                if !client.fingerprint.isEmpty {
                    Text("设备指纹  " + client.fingerprint).font(.caption.monospaced())
                }
                if client.isBusy { ProgressView() }
                if adding {
                    Button("取消添加") { if path.last == .add { path.removeLast() } }
                        .accessibilityIdentifier("cancelAddDevice")
                }
            }
            .frame(width: 620, alignment: .leading)
            List {
                if client.awaitingCode {
                    Section {
                        SecureField("配对码", text: $code).keyboardType(.numberPad)
                        Button("确认配对") {
                            let pin = code
                            code = ""
                            request { try await client.pair(code: pin) }
                        }.disabled(!ConnectInvitation.validCode(code))
                        Button("重新输入地址") { cancelPairing() }
                    } header: { PanelHeader("来源设备上显示的 6 位配对码") }
                } else {
                    NavigationLink(value: Page.qr) {
                        Label("用 iPhone 扫码连接", systemImage: "qrcode.viewfinder")
                            .labelStyle(ConnectionLabelStyle())
                    }
                    .accessibilityIdentifier("scanToConnect")
                    if !adding {
                        NavigationLink("电视插件", value: Page.installed)
                            .accessibilityIdentifier("tvPlugins")
                    }
                    Section {
                        Picker("配对方式", selection: $pairingByLink) {
                            Text("设备地址").tag(false)
                            Text("配对链接").tag(true)
                        }
                        .pickerStyle(.segmented)
                    } header: { PanelHeader("配对方式") }
                    if pairingByLink {
                        Section {
                            SecureField("配对链接", text: $link)
                                .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                            Button("连接并配对") {
                                let invitation = link
                                link = ""
                                request { try await client.pair(link: invitation) }
                            }.disabled(link.isEmpty)
                        } header: { PanelHeader("粘贴完整的 ypmconnect 链接") }
                    } else {
                        Section {
                            TextField("IP 地址或主机名.local", text: $host)
                                .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                            TextField("端口", text: $port).keyboardType(.numberPad)
                            Button("获取配对码") {
                                request { try await client.requestCode(host: host, port: Int(port) ?? 0) }
                            }
                            .disabled(host.isEmpty || Int(port) == nil)
                        } header: { PanelHeader("局域网地址和端口") }
                        // Append discoveries after the stable manual fields so
                        // updates never insert rows above the editing focus.
                        if !discovery.sources.isEmpty {
                            Section {
                                ForEach(discovery.sources, id: \.id) { source in
                                    Button {
                                        request { try await client.requestCode(nearby: source) }
                                    } label: {
                                        let address = source.host.contains(":") ? "[\(source.host)]" : source.host
                                        deviceLabel(source.name, address: "\(address):\(source.port)")
                                    }
                                }
                            } header: { PanelHeader("附近设备") }
                        }
                    }
                }
            }
            .disabled(client.isBusy)
            .settingsPanel(width: 900, height: 790)
        }
    }
}

struct SharedPlugins: View {
    @ObservedObject var player: TVPlayer
    @ObservedObject var client: ConnectClient

    var body: some View {
        HStack(spacing: 100) {
            VStack(alignment: .leading, spacing: 26) {
                Text("共享插件").font(.largeTitle.bold())
                Label(client.deviceName ?? "来源设备", systemImage: "laptopcomputer.and.iphone")
                    .fixedSize(horizontal: false, vertical: true)
                Text("优先接收原始音频，由电视解码。关闭后可使用直连或来源设备解码。已开启的房间校正会在电视上生效。")
                    .foregroundStyle(.secondary)
                PluginStatus(player: player, client: client, showMessage: true)
            }
            .frame(width: 600, alignment: .leading)
            List {
                Section {
                    ForEach(client.pluginSources) { source in
                        if source.searchable {
                            NavigationLink {
                                PluginSearch(player: player, client: client, source: source)
                            } label: {
                                Label(source.title, systemImage: "magnifyingglass")
                                    .labelStyle(ConnectionLabelStyle()).lineLimit(1)
                            }
                        } else {
                            LabeledContent(source.title, value: "请在来源设备选歌").lineLimit(1)
                        }
                    }
                } header: { PanelHeader("可用插件") }
                Section {
                    Button { client.listPlugins() } label: {
                        Label("刷新插件", systemImage: "arrow.clockwise").labelStyle(ConnectionLabelStyle())
                    }
                    Button { Task { try? await client.pull() } } label: {
                        Label("接力播放队列", systemImage: "play.circle").labelStyle(ConnectionLabelStyle())
                    }
                }
            }
            .disabled(client.catalogBusy || player.loading != nil)
            .settingsPanel(width: 940, height: 740)
        }
        .onAppear {
            if client.pluginSources.isEmpty { client.listPlugins() }
            else { client.endSearch() }
        }
    }
}

struct PluginSearch: View {
    @ObservedObject var player: TVPlayer
    @ObservedObject var client: ConnectClient
    let source: PluginRow
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    private var busy: Bool { client.catalogBusy || player.loading != nil }

    private func search() {
        if !busy { client.search(source: source.id, query: query) }
    }

    var body: some View {
        HStack(spacing: 100) {
            VStack(alignment: .leading, spacing: 30) {
                Text(source.title).font(.largeTitle.bold()).lineLimit(2)
                TextField("歌曲或歌手", text: $query)
                    .autocorrectionDisabled().submitLabel(.done)
                    .onSubmit { searchFocused = !busy && !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                    .accessibilityIdentifier("pluginQuery")
                Button(action: search) { Label("搜索", systemImage: "magnifyingglass") }
                    .focused($searchFocused)
                    .accessibilityIdentifier("pluginSearch")
                    .disabled(busy || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                PluginStatus(player: player, client: client, showMessage: !client.pluginSongs.isEmpty)
            }
            .frame(width: 600, alignment: .leading)
            List {
                Section {
                    ForEach(client.pluginSongs) { song in
                        Button { client.playSharedSong(song.id) } label: {
                            HStack(spacing: 22) {
                                Image(systemName: "play.fill").accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(song.title)
                                    if !song.artist.isEmpty { Text(song.artist).font(.caption).foregroundStyle(.secondary) }
                                }
                                .lineLimit(1)
                            }
                        }
                    }
                } header: { PanelHeader("搜索结果") }
            }
            .disabled(busy)
            .settingsPanel(width: 940, height: 740)
            .overlay {
                if client.pluginSongs.isEmpty && !busy {
                    Text(client.catalogStatus.isEmpty ? "输入歌名或歌手名开始搜索" : client.catalogStatus)
                        .foregroundStyle(.secondary).padding(60).allowsHitTesting(false)
                }
            }
        }
    }
}

private struct PluginStatus: View {
    @ObservedObject var player: TVPlayer
    @ObservedObject var client: ConnectClient
    let showMessage: Bool

    var body: some View {
        if player.loading != nil {
            ProgressView(player.loadingStatus).lineLimit(2)
            Button("取消") { player.cancelLoad() }
        } else if client.catalogBusy {
            ProgressView()
        } else if showMessage && !client.catalogStatus.isEmpty {
            Text(client.catalogStatus).font(.callout)
        }
    }
}
