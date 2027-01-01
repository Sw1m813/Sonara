import SwiftUI
import UniformTypeIdentifiers

extension ConnectState.Peer {
    var deviceSymbol: String {
        // tvPlugin can also be negotiated by a Mac. Prefer the TV client ID.
        let words = name.lowercased().split { !$0.isLetter && !$0.isNumber }
        if name.localizedCaseInsensitiveContains("Android TV") { return "tv" }
        if id.hasPrefix("tv-") || words.contains("appletv") ||
            zip(words, words.dropFirst()).contains(where: { $0 == "apple" && $1 == "tv" }) {
            return "appletv"
        }
        if words.contains("macbook") || words.contains("mac") || words.contains("macos") {
            return "laptopcomputer"
        }
        return "hifispeaker.2"
    }
}

struct ConnectView: View {
    @Environment(SonaraStore.self) private var store
    @State private var changing = false
    @State private var rename = false
    @State private var newName = ""
    @State private var showCode = false
    @State private var showPair = false
    @State private var target: ConnectState.Peer?
    @State private var remove: ConnectState.Peer?
    @State private var confirmRemove = false
    @State private var result: Bool?
    @State private var checking = false

    private var state: ConnectState { store.connect }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                SonaraSection("Connect") {
                    Toggle("Sonara Connect", isOn: Binding(get: { state.enabled }, set: enable))
                        .accessibilityIdentifier("connect.enabled")
                        .disabled(changing || !state.ready)
                        .frame(minHeight: 55)
                    if !state.ready || changing {
                        HStack { ProgressView(); Text(verbatim: state.status) }
                    }
                    Text("Pair players on the same local network to control playback or move a queue to another device.")
                        .font(.sonara(13, .body, relativeTo: .footnote))
                        .foregroundStyle(.sonaraMuted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 13)
                }
                if state.enabled && state.ready {
                    local
                    devices
                    pairing
                    status
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 26)
            .frame(maxWidth: 760)
        }
        .navigationTitle("Sonara Connect")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Device Name", isPresented: $rename) {
            TextField("Device Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Save") { store.choose("connect.name", String(newName.trimmed.prefix(64))) }
                .disabled(newName.trimmed.isEmpty)
        }
        .confirmationDialog("Forget Device?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Forget Device", role: .destructive) {
                if let remove { store.choose("connect.revoke", remove.id) }
            }
        } message: { Text(verbatim: remove?.name ?? "") }
        .sheet(isPresented: $showCode) { ModalNavigation { MyPairingCode() } }
        .sheet(isPresented: $showPair) { PairDevice(peer: nil) }
        .sheet(item: $target) { peer in PairDevice(peer: peer) }
        .refreshable { if state.running { _ = try? await store.request("connect.scan") } }
    }

    private var local: some View {
        SonaraSection("This Device") {
            OptionLine(title: "Device Name") {
                Button { newName = state.name; rename = true } label: {
                    HStack(spacing: 7) {
                        Text(verbatim: state.name).lineLimit(1)
                        Image(systemName: "pencil")
                    }
                }
                .buttonStyle(.glass)
            }
            Divider()
            Button {
                store.command("connect.local")
            } label: {
                HStack {
                    Label("Play Here", systemImage: "iphone")
                    Spacer()
                    if !state.controlling { Image(systemName: "checkmark").foregroundStyle(.tint) }
                }
                .frame(minHeight: 56).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(state.controlling ? [] : .isSelected)
            if !state.active.isEmpty {
                Divider()
                ViewThatFits(in: .horizontal) {
                    HStack { connectionActions }
                    VStack(alignment: .leading) { connectionActions }
                }
                .padding(.vertical, 11)
            }
        }
    }

    @ViewBuilder private var connectionActions: some View {
        if state.controlling {
            Button("Bring Playback Here", systemImage: "arrow.down.to.line") { store.command("connect.pull") }
                .buttonStyle(.glassProminent)
        }
        Button("Disconnect", systemImage: "xmark.circle") { store.command("connect.disconnect") }
            .buttonStyle(.glass)
    }

    private var devices: some View {
        SonaraSection("Nearby Devices") {
            if state.peers.isEmpty {
                Text("No devices found").foregroundStyle(.sonaraMuted).frame(minHeight: 54)
            }
            ForEach(state.peers) { peer in
                HStack(spacing: 12) {
                    Image(systemName: peer.deviceSymbol)
                        .symbolVariant(peer.id == state.active && state.controlling ? .fill : .none)
                        .frame(width: 32)
                        .font(.title2).foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: peer.name).font(.sonara(15, .heading)).lineLimit(2)
                        Text(!peer.paired ? "Not Paired" : peer.online ? "Online" : "Offline")
                            .font(.sonara(13, .body, relativeTo: .footnote)).foregroundStyle(.sonaraMuted)
                    }
                    Spacer()
                    if peer.paired {
                        Menu {
                            if state.active.isEmpty || (peer.deviceSymbol == "appletv" && !peer.online) {
                                Button("Reconnect", systemImage: "link") {
                                    store.choose("connect.reconnect", peer.id)
                                }
                            }
                            Button("Play on This Device", systemImage: "play") { store.choose("connect.switch", peer.id) }
                            if store.hasPlayer && store.player.remote.isEmpty {
                                Button("Transfer Playback", systemImage: "arrow.right.to.line") {
                                    store.choose("connect.handoff", peer.id)
                                }
                            }
                            Button("Forget Device", systemImage: "trash", role: .destructive) {
                                remove = peer; confirmRemove = true
                            }
                        } label: { Label("More Options", systemImage: "ellipsis").labelStyle(.iconOnly) }
                        .buttonStyle(.glass).buttonBorderShape(.circle)
                    } else {
                        Button("Pair") { target = peer }.buttonStyle(.glass)
                    }
                }
                .frame(minHeight: 65)
                if peer.tvPlugin == true { SendTVPlugin(peer: peer) }
                Divider()
            }
            Button("Find Devices", systemImage: "arrow.clockwise") { store.command("connect.scan") }
                .buttonStyle(.glass)
                .disabled(!state.running)
                .padding(.vertical, 10)
            Text("If a device does not appear, scan its QR code or paste its pairing link.")
                .font(.sonara(13, .body, relativeTo: .footnote)).foregroundStyle(.sonaraMuted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 9)
        }
    }

    private var pairing: some View {
        SonaraSection("Pairing") {
            if let device = state.prompt {
                Label(device, systemImage: "person.crop.circle.badge.questionmark")
                Button("Decline", role: .destructive) { store.set("connect.dismiss", true) }
                    .buttonStyle(.glass)
            }
            ViewThatFits(in: .horizontal) {
                HStack { pairingActions }
                VStack(alignment: .leading) { pairingActions }
            }
            .buttonStyle(.glass)
            .disabled(!state.running)
            .padding(.vertical, 9)
        }
    }

    @ViewBuilder private var pairingActions: some View {
        Button("Show My Code", systemImage: "qrcode") { showCode = true }
        Button("Pair a Device", systemImage: "qrcode.viewfinder") { showPair = true }
    }

    private var status: some View {
        SonaraSection("Connection Details") {
            VStack(alignment: .leading, spacing: 18) {
                LabeledContent("Status", value: state.running ? "Running".localized : state.status)
                if !state.device.isEmpty { LabeledContent("Connected Device", value: state.device) }
                if state.rtt > 0 { LabeledContent("Latency", value: "\(state.rtt) ms") }
                if !state.tier.isEmpty { LabeledContent("Transfer", value: state.tier) }
                if !state.hosts.isEmpty {
                    LabeledContent("Addresses", value: state.hosts.joined(separator: "\n"))
                        .textSelection(.enabled).privacySensitive()
                }
                if state.port > 0 { LabeledContent("Port", value: String(state.port)) }
                LabeledContent("Fingerprint", value: state.fingerprint).textSelection(.enabled).privacySensitive()
                if state.running {
                    Button {
                        checking = true
                        Task {
                            defer { checking = false }
                            do { result = try await store.fetch(Bool.self, "connect.check") }
                            catch { store.report(error) }
                        }
                    } label: {
                        HStack {
                            Text("Test Local Connection")
                            if checking { ProgressView() }
                            else if let result { Text(result ? "Passed" : "Failed").foregroundStyle(.secondary) }
                        }
                    }
                    .buttonStyle(.glass)
                    .disabled(checking)
                } else {
                    Button("Try Again") { enable(true) }.buttonStyle(.glass)
                }
            }
            .padding(.vertical, 14)
        }
    }

    private func enable(_ on: Bool) {
        changing = true
        result = nil
        Task {
            defer { changing = false }
            do { try await store.request("connect.enable", ["value": on]) }
            catch { store.report(error) }
        }
    }
}

private struct SendTVPlugin: View {
    @Environment(SonaraStore.self) private var store
    let peer: ConnectState.Peer
    @State private var choosing = false
    @State private var busy = false
    @State private var sent: Bool?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(peer.tvSources ?? []) { item in
                Button {
                    busy = true
                    sent = nil
                    Task {
                        defer { busy = false }
                        do {
                            let result = try await store.request("connect.tvInstalledPlugin", ["id":peer.id, "value":item.id])
                            sent = result == "sent"
                        } catch { sent = false; store.report(error) }
                    }
                } label: {
                    Label(item.name, systemImage: item.relay ? "airplayaudio" : "tv")
                    Spacer()
                    Text(item.relay ? "Relay via this device" : "Send to TV").font(.footnote)
                }.disabled(busy)
            }
            Button("Send Plugin ZIP to TV", systemImage: "shippingbox") { choosing = true }
                .buttonStyle(.glass)
                .disabled(busy)
                .accessibilityIdentifier("connect.sendTVPlugin")
            Text("TV session privacy").font(.footnote).foregroundStyle(.secondary)
            if busy { ProgressView() }
            else if sent == false { Text("Check the ZIP and TV connection.") }
            else if let result = peer.tvInstalled {
                Text(result ? "Plugin installed on TV" : "Plugin not installed on TV")
            } else if sent == true { Text("Confirm installation on the TV.") }
        }
        .padding(.bottom, 12)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.zip]) { result in
            do {
                let url = try result.get()
                busy = true
                sent = nil
                Task {
                    defer { busy = false }
                    do {
                        let staged = try await Task.detached { try Importer.stage(url) }.value
                        defer { try? FileManager.default.removeItem(at: staged.deletingLastPathComponent()) }
                        let response = try await store.request("connect.tvPlugin",
                            ["id": peer.id, "value": staged.path(percentEncoded: false)])
                        sent = response == "sent"
                    } catch { store.report(error) }
                }
            } catch { store.report(error) }
        }
    }
}

private struct MyPairingCode: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Text(verbatim: store.connect.name).font(.title2.bold())
                if let link = store.connect.uri {
                    QRCode(text: link).frame(maxWidth: 276).aspectRatio(1, contentMode: .fit).privacySensitive()
                    Text(verbatim: store.connect.pin).font(.largeTitle.bold().monospacedDigit()).tracking(6)
                        .privacySensitive()
                    Button(copied ? "Copied" : "Copy Pairing Link", systemImage: "doc.on.doc") {
                        UIPasteboard.general.setItems([["public.utf8-plain-text": link]],
                                                     options: [.localOnly: true, .expirationDate: Date(timeIntervalSinceNow: 120)])
                        copied = true
                    }.buttonStyle(.glass)
                } else {
                    ContentUnavailableView("No Local Address", systemImage: "wifi.exclamationmark",
                                           description: Text("Connect to Wi-Fi and try again."))
                }
                Button("New Code", systemImage: "arrow.clockwise") { store.command("connect.rotate") }
                Text("Only show this code to someone you trust. A paired device can control playback.")
                    .multilineTextAlignment(.center).font(.footnote).foregroundStyle(.secondary)
            }.padding(24)
        }
        .navigationTitle("Pairing Code").navigationBarTitleDisplayMode(.inline)
        .onChange(of: store.connect.pin) { _, _ in copied = false }
        .onChange(of: store.connect.peers.filter(\.paired).count) { before, after in
            if after > before { dismiss() }
        }
        .onDisappear { if store.connect.prompt != nil { store.set("connect.dismiss", false) } }
        .task {
            while !Task.isCancelled {
                _ = try? await store.request("connect.scan")
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }
}

struct PairingLink {
    let name: String
    let hosts: String
    let fingerprint: String
    let code: String

    init?(_ raw: String) {
        guard raw.utf8.count <= 4096,
              let url = URLComponents(string: raw.trimmed), url.scheme == "ypmconnect", url.host == "v1",
              let items = url.queryItems else { return nil }
        var values: [String: String] = [:]
        for field in items {
            guard values[field.name] == nil else { return nil }
            values[field.name] = field.value
        }
        guard let address = values["hosts"], !address.isEmpty,
              let id = values["id"], !id.isEmpty,
              let port = Int(values["port"] ?? ""), (1...65535).contains(port),
              let code = values["code"], code.count == 6, code.allSatisfy(\.isNumber),
              let fp = values["fp"], fp.count == 64, fp.allSatisfy(\.isHexDigit) else { return nil }
        name = values["name"]?.replacingOccurrences(of: "+", with: " ").nilIfEmpty ?? id
        hosts = address
        fingerprint = fp
        self.code = code
    }
}

private struct PairDevice: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let peer: ConnectState.Peer?
    @State private var input = ""
    @State private var scanner = false
    @State private var busy = false
    @State private var error: String?
    @State private var television: TVPairing?
    @State private var sending: Task<Void, Never>?
    @State private var delivered = false
    private var valid: Bool {
        if peer != nil { return input.count == 6 && input.allSatisfy(\.isNumber) }
        return television != nil || PairingLink(input) != nil
    }

    var body: some View {
        NavigationStack {
            Form {
                if delivered {
                    Section {
                        Label("Confirm pairing on Apple TV.", systemImage: "appletv")
                            .accessibilityIdentifier("connect.tv.delivered")
                    }
                } else if let peer {
                    Section {
                        Text(verbatim: peer.name).font(.headline)
                        Button("Request Code") { store.choose("connect.request", peer.id) }
                        TextField("Six-digit Code", text: $input).keyboardType(.numberPad)
                            .textContentType(.oneTimeCode)
                    }
                } else if let television {
                    Section {
                        LabeledContent("Device") { Label { Text(verbatim: "Apple TV") } icon: { Image(systemName: "appletv") } }
                        LabeledContent("Addresses", value: television.host).privacySensitive()
                            .accessibilityIdentifier("connect.tv.host")
                    } footer: { Text("Check these details on the other device before pairing.") }
                    Button("Scan Pairing Code", systemImage: "qrcode.viewfinder") { scanner = true }
                } else {
                    Section {
                        Button("Scan Pairing Code", systemImage: "qrcode.viewfinder") { scanner = true }
                        TextField("Pairing Link", text: Binding(get: { input }, set: readLink), axis: .vertical)
                            .textInputAutocapitalization(.never).autocorrectionDisabled().lineLimit(1...4)
                            .privacySensitive().accessibilityIdentifier("connect.link")
                    }
                    if let link = PairingLink(input) {
                        Section {
                            LabeledContent("Device", value: link.name)
                            LabeledContent("Addresses", value: link.hosts)
                            LabeledContent("Fingerprint", value: link.fingerprint).font(.caption.monospaced())
                        } footer: { Text("Check these details on the other device before pairing.") }
                    } else if !input.trimmed.isEmpty {
                        Text("Invalid pairing link").foregroundStyle(.red)
                    }
                }
                if let error { Text(verbatim: error).foregroundStyle(.red) }
                if busy { ProgressView() }
            }
            .disabled(busy)
            .navigationTitle("Pair a Device").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !delivered {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .cancel) { sending?.cancel(); dismiss() }
                            .disabled(busy && television == nil)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if delivered {
                        Button("Done") { dismiss() }
                    } else if television != nil {
                        Button("Confirm Pairing") { pair() }.disabled(busy)
                            .accessibilityIdentifier("connect.tv.confirm")
                    } else {
                        Button("Pair") { pair() }.disabled(!valid || busy)
                    }
                }
            }
            .sheet(isPresented: $scanner) {
                ModalNavigation { QRScanner(onScan: readLink) }
            }
        }
        .interactiveDismissDisabled(busy)
        .onDisappear { sending?.cancel() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { sending?.cancel() }
        }
    }

    private func readLink(_ value: String) {
        guard !busy else { return }
        error = nil
        television = TVPairing(value)
        // Never place TV secrets, including malformed QR payloads, in the
        // editable field, accessibility tree or ordinary Connect bridge.
        if television != nil || value.localizedCaseInsensitiveContains("ypmconnect://tv1") ||
            value.localizedCaseInsensitiveContains("key=") {
            input = ""
            if television == nil { error = "Invalid pairing link".localized }
        } else {
            input = value
        }
    }

    private func freshInvitation() async throws -> String {
        let previous = store.connect.pin
        try await store.request("connect.rotate")
        // Dart coalesces Connect state changes. Its method reply can arrive
        // before Swift sees a new URI, so never fall back to the old code.
        for _ in 0..<60 {
            try Task.checkCancellation()
            let state = store.connect
            guard state.enabled, state.running else { break }
            if state.pin != previous, let uri = state.uri, PairingLink(uri)?.code == state.pin {
                return uri
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw URLError(.notConnectedToInternet)
    }

    private func pair() {
        guard valid, !busy else { return }
        busy = true
        error = nil
        if let television {
            sending = Task {
                defer { busy = false; sending = nil }
                do {
                    let uri = try await freshInvitation()
                    try Task.checkCancellation()
                    try await television.send(uri: uri)
                    try Task.checkCancellation()
                    self.television = nil
                    delivered = true
                } catch {
                    if !Task.isCancelled {
                        self.error = "Check your Wi-Fi connection and scan the Apple TV code again.".localized
                    }
                }
            }
            return
        }
        Task {
            defer { busy = false }
            do {
                if let peer { try await store.request("connect.pin", ["id": peer.id, "value": input]) }
                else { try await store.request("connect.pair", ["id": input.trimmed]) }
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}
