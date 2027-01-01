// SPDX-License-Identifier: GPL-3.0-or-later
import Combine
import CryptoKit
import Foundation

struct PairedSource: Identifiable, Equatable {
    let id: String
    let name: String
    let address: String
}

struct PluginRow: Identifiable {
    let id: String
    let title: String
    let artist: String
    let searchable: Bool

    init?(_ data: ConnectJSON) {
        guard let id = data["id"] as? String, id.utf8.count == 32, id.allSatisfy(\.isHexDigit),
              let title = data["title"] as? String, !title.isEmpty else { return nil }
        self.id = id
        self.title = String(title.prefix(120))
        artist = String((data["artist"] as? String ?? "").prefix(120))
        searchable = data["search"] as? Bool == true
    }
}

@MainActor
final class ConnectClient: ObservableObject {
    @Published private var peers: [ConnectPeer] = []
    @Published private(set) var pairingRevision = 0
    private var peer: ConnectPeer? { peers.first }
    var activeDeviceID: String? { peer?.id }
    var deviceName: String? { peer?.name }
    var devices: [PairedSource] {
        peers.map { peer in
            let host = peer.address.host
            let address = (host.contains(":") ? "[\(host)]" : host) + ":\(peer.address.port)"
            return PairedSource(id: peer.id, name: peer.name, address: address)
        }
    }
    @Published private(set) var isConnected = false
    @Published private(set) var supportsPluginRelay = false
    @Published private(set) var isBusy = false
    @Published private(set) var awaitingCode = false
    @Published private(set) var pairingDeviceName: String?
    @Published private(set) var status = "尚未配对"
    @Published private(set) var fingerprint = ""
    @Published private(set) var pluginSources: [PluginRow] = []
    @Published private(set) var pluginSongs: [PluginRow] = []
    @Published private(set) var catalogStatus = ""
    @Published private(set) var catalogBusy = false
    private enum Request: String { case pluginList, pluginSearch, pluginPlay }
    private var catalogRequest: (id: String, kind: Request)?
    private var catalogTimer: Task<Void, Never>?

    var onHandoff: ((ConnectQueue) -> Void)?
    var onCommand: ((ConnectCommand) -> Void)?
    var onSourceChange: (() -> Void)?

    private var storeError: Error?
    private let initialClientID = "tv-" + UUID().uuidString.lowercased()
    private var clientID: String { peer?.clientID ?? initialClientID }
    private var pairingAttempt = UUID()
    private var pending: (transport: ConnectTransport, id: String)?
    private var transport: ConnectTransport?
    private var socket: URLSessionWebSocketTask?
    private var sessionID = UUID()
    private var pullTimer: Task<Void, Never>?
    // The player owns the files. Keep only weak references for source changes.
    struct PluginOffer: Identifiable {
        let id: String
        let plugin: TVPlugin
        let sender: String
    }
    @Published var pluginOffer: PluginOffer?
    @Published private(set) var installedPlugins = [TVPlugin]()
    private final class Link {
        let peer: ConnectPeer
        let origin: ConnectTransport
        let ws: URLSessionWebSocketTask
        var waiting = false
        var sleepUntil: ContinuousClock.Instant?
        var relay = false
        var raw = false
        var revision = 0
        init(_ peer: ConnectPeer) throws {
            self.peer = peer
            origin = ConnectTransport(peer.address, pin:peer.pin)
            ws = try origin.socket(token:peer.token)
        }
        func close() { ws.cancel(with:.goingAway,reason:nil); origin.close() }
        deinit { close() }
    }
    private var links: [String:Link] = [:]
    @Published private(set) var online = Set<String>()
    @Published private(set) var sleeping = Set<String>()
    private var autoActive = false
    private var paused = Set<String>()
    private var retry: Task<Void,Never>?

    private let invitations = ConnectDiscovery()
    private var recentInvites = [String:Date]()

    // A request can only reopen its own paired source. Existing playback and
    // other connections are left alone. Never take a URL from a datagram.
    private func receiveInvite(_ packet: Data, host: String) {
        guard autoActive, packet.count < 1500,
              let parts = try? JSONDecoder().decode([String].self,from:packet), parts.count == 2,
              let signature = Data(base64Encoded:parts[1]),
              let body = try? JSONSerialization.jsonObject(with: Data(parts[0].utf8)) as? ConnectJSON,
              body["kind"] as? String == "sonara.tv.connect.v1",
              let id = body["source"] as? String,
              let source = peers.first(where: { $0.id == id }),
              body["tv"] as? String == source.clientID,
              let time = body["time"] as? Double, abs(time/1000 - Date().timeIntervalSince1970) < 30,
              let port = body["port"] as? Int, (1024...65535).contains(port),
              let nonce = body["nonce"] as? String, nonce.count == 24,
              HMAC<SHA256>.isValidAuthenticationCode(signature,authenticating:Data(parts[0].utf8),
                  using:SymmetricKey(data:Data(source.token.utf8))) else { return }
        let address = ConnectAddress(host:host,port:port)
        recentInvites = recentInvites.filter { $0.value.timeIntervalSinceNow > -65 }
        guard address.valid, recentInvites.count < 256, recentInvites[nonce] == nil else { return }
        recentInvites[nonce] = Date()
        guard !online.contains(id) else { return }
        if let old = links[id] { drop(old) }
        paused.remove(id)
        let updated = ConnectPeer(address:address,id:id,name:source.name,pin:source.pin,
                                  token:source.token,clientID:source.clientID)
        Task { [weak self] in
            guard let self, self.autoActive, self.links[id] == nil, !self.paused.contains(id),
                  self.peers.contains(where: { $0.id == id && $0.token == source.token }) else { return }
            do {
                try await self.establish(updated)
                guard self.links[id]?.peer.token == source.token,
                      let i = self.peers.firstIndex(where: { $0.id == id && $0.token == source.token }),
                      address.host != source.address.host || address.port != source.address.port else { return }
                var next = self.peers
                next[i] = updated
                try next[0].save(others:Array(next.dropFirst()))
                self.peers = next
            } catch { return }
        }
    }

    func startConnections() {
        guard !autoActive else { return }
        autoActive = true
        invitations.invite = { [weak self] packet,host in self?.receiveInvite(packet,host:host) }
        if !peers.isEmpty { invitations.start() }
        paused.removeAll()
        connectSaved()
        retry = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for:.seconds(20)) } catch { return }
                guard let self else { return }
                self.connectSaved()
            }
        }
    }

    private func connectSaved() {
        guard autoActive else { return }
        for item in peers where links[item.id] == nil && !paused.contains(item.id) {
            Task { [weak self] in
                guard let self, self.autoActive, !self.paused.contains(item.id),
                      self.peers.contains(where: { $0.id == item.id && $0.token == item.token }),
                      self.links[item.id] == nil else { return }
                try? await self.establish(item)
            }
        }
    }

    func stopConnections() {
        autoActive = false
        invitations.stop()
        retry?.cancel()
        retry = nil
        for link in links.values { link.close() }
        links.removeAll()
        online.removeAll()
        sleeping.removeAll()
        resetSelection()
    }

    private func drop(_ link: Link) {
        let id = link.peer.id
        guard links[id] === link else { return }
        links[id] = nil
        online.remove(id)
        sleeping.remove(id)
        link.close()
        if activeDeviceID == id { resetSelection(clearPairing: false) }
    }

    private func bind(_ link: Link) {
        socket = link.ws
        transport = link.origin
        supportsPluginRelay = link.relay
        supportsRawPush = link.raw
        revision = link.revision
        isConnected = true
        status = connectedStatus
    }
    private var installing: TVPlugin?
    private var transfer: TVArchiveTransfer?
    private var transferTimeout: Task<Void,Never>?
    private var inspecting = false
    var onPluginEnd: (() -> Void)?

    func review(_ offer: PluginOffer, accept: Bool) {
        guard isConnected, offer.plugin.valid else { return }
        pluginOffer = nil
        guard accept else {
            offer.plugin.revoke()
            send("tvPlugin", id: offer.id, payload: ["action":"result","installed":false])
            return
        }
        let session = sessionID
        installing = offer.plugin
        Task {
            defer {
                if installing === offer.plugin { installing = nil }
                if !installedPlugins.contains(where: { $0 === offer.plugin }) { offer.plugin.revoke() }
            }
            var success = false
            do {
                if offer.plugin.relay == nil {
                    let check = try await offer.plugin.invoke("check")
                    offer.plugin.supportsSignIn = check["signIn"] as? Bool == true
                    guard check["ok"] as? Bool == true else { throw ConnectFailure("无法识别插件入口") }
                }
                guard sessionID == session else { return }
                try activateSessionPlugin(offer.plugin)
                success = true
                status = "已安装 " + offer.plugin.name + "，请到「电视插件」中打开。"
            } catch {
                if sessionID == session { status = error.localizedDescription }
            }
            if sessionID == session {
                send("tvPlugin", id: offer.id, payload: ["action":"result","installed":success])
            }
        }
    }

    func activateSessionPlugin(_ plugin: TVPlugin) throws {
        guard plugin.sessionOnly, plugin.valid else { throw CancellationError() }
        let kept = installedPlugins.filter { $0.id != plugin.id }
        guard kept.reduce(plugin.archiveSize, { $0 + $1.archiveSize }) <= 96 << 20 else { throw ConnectFailure("插件占用过多，请先移除其他插件") }
        guard kept.count < 12 else { throw ConnectFailure("插件数量已达上限") }
        let saved = TVPlugin.loadInstalled().filter { $0.id != plugin.id }
        let local = plugin.localCopy()
        try TVPlugin.saveInstalled(saved + [local])
        if let old = installedPlugins.first(where: { $0.id == plugin.id }) {
            old.revoke(removeData: false)
            onPluginEnd?()
        }
        installedPlugins = kept + [plugin.needsSession ? plugin : local]
    }

    func useTVAccount(_ plugin: TVPlugin) {
        guard plugin.sessionOnly,
              let i = installedPlugins.firstIndex(where: { $0 === plugin }),
              let local = TVPlugin.loadInstalled().first(where: { $0.id == plugin.id }) else { return }
        plugin.revoke()
        installedPlugins[i] = local
        onPluginEnd?()
        status = "已切换到电视账号。请选择登录或打开插件。"
    }

    func removePlugin(_ plugin: TVPlugin) {
        guard installedPlugins.contains(where: { $0 === plugin }) else { return }
        let saved = TVPlugin.loadInstalled()
        do { try TVPlugin.saveInstalled(saved.filter { $0.id != plugin.id }) }
        catch { status = error.localizedDescription; return }
        if plugin.sessionOnly { saved.first { $0.id == plugin.id }?.revoke() }
        plugin.revoke()
        installedPlugins.removeAll { $0 === plugin }
        onPluginEnd?()
        status = "已移除 " + plugin.name
    }

    private var supportsRawPush = false
    private var pushes: [String: (writer: RelayWriter, timer: Task<Void, Never>)] = [:]
    private let audio = NSHashTable<RelayAsset>.weakObjects()
    private var revision = 0
    private var offeredID: String?
    private var activeID: String?
    private var activeTier: String?
    private var lastState: ConnectJSON?
    private var publishedTracks: [ConnectJSON] = []
    private var queueVersion = 0

    private static let cleanScratch: Void = {
        try? FileManager.default.removeItem(at: TVPlugin.scratch)
    }()

    init() {
        _ = Self.cleanScratch
        installedPlugins = TVPlugin.loadInstalled()
        do {
            peers = try ConnectPeer.loadAll()
            if peer != nil { status = "已配对" }
        } catch {
            // Never replace an unreadable saved list with a new pairing.
            storeError = error
            status = error.localizedDescription
        }
    }

    deinit {
        retry?.cancel()
        for link in links.values { link.close() }
        pullTimer?.cancel()
        catalogTimer?.cancel()
        for job in pushes.values { job.timer.cancel(); job.writer.cancel() }
        socket?.cancel(with: .goingAway, reason: nil)
    }

    private func run(_ message: String, action: () async throws -> Void) async throws {
        guard !isBusy else { throw ConnectFailure("正在连接，请稍候") }
        isBusy = true
        status = message
        defer { isBusy = false }
        do { try await action() }
        catch {
            if !Task.isCancelled { status = error.localizedDescription }
            throw error
        }
    }

    func requestCode(nearby source: NearbySource) async throws {
        try await requestCode(host: source.host, port: source.port, expected: source)
    }

    func requestCode(host: String, port: Int = 37421, expected: NearbySource? = nil) async throws {
        try await run("正在请求配对码") {
            if let storeError { throw storeError }
            clearPending()
            let address = ConnectAddress(host: host.trimmingCharacters(in: .whitespacesAndNewlines), port: port)
            let attempt = pairingAttempt
            let probe = ConnectTransport(address, pin: expected?.pin)
            let response = try await probe.pairRequest(client: clientID)
            try Task.checkCancellation()
            guard attempt == pairingAttempt else { throw CancellationError() }
            guard let pin = probe.fingerprint, let id = response["deviceId"] as? String,
                  (1...128).contains(id.utf8.count), expected == nil || expected?.id == id else {
                throw ConnectFailure("来源设备无法验证")
            }
            pending = (probe, id)
            pairingDeviceName = Self.displayName(response)
            fingerprint = stride(from: 0, to: 16, by: 4).map { String(pin.dropFirst($0).prefix(4)) }
                .joined(separator: ":").uppercased()
            awaitingCode = true
            status = "请先核对来源设备的指纹，再输入配对码"
        }
    }

    private func clearPending() {
        pairingAttempt = UUID()
        pending = nil
        pairingDeviceName = nil
        awaitingCode = false
        fingerprint = ""
    }

    func cancelPairing() {
        clearPending()
        status = isConnected ? connectedStatus : (peer == nil ? "尚未配对" : "已配对")
    }

    func pair(code: String) async throws {
        try await run("正在配对") {
            guard let pending else { throw ConnectFailure("请先请求配对码") }
            try await register(pending.transport, id: pending.id, code: code)
            try await open()
        }
    }

    func pair(link: String) async throws {
        try await run("正在配对") {
            if let storeError { throw storeError }
            clearPending()
            let attempt = pairingAttempt
            let invitation = try ConnectInvitation(link: link)
            for address in invitation.addresses.prefix(3) {
                let origin = ConnectTransport(address, pin: invitation.pin)
                do {
                    try await register(origin, id: invitation.id, code: invitation.code)
                } catch let error as URLError where [.cannotConnectToHost, .cannotFindHost, .notConnectedToInternet].contains(error.code) {
                    try Task.checkCancellation()
                    guard attempt == pairingAttempt else { throw CancellationError() }
                    continue
                }
                try await open()
                return
            }
            throw ConnectFailure("无法连接配对链接中的局域网地址")
        }
    }

    func pair(scanned source: QRSource) async throws {
        try await run("正在配对") {
            if let storeError { throw storeError }
            clearPending()
            let invitation = source.invitation
            let origin = ConnectTransport(source.address, pin: invitation.pin)
            try await register(origin, id: invitation.id, code: invitation.code)
            try await open()
        }
    }

    private static func displayName(_ response: ConnectJSON) -> String {
        let label = (response["deviceName"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return label.isEmpty ? "Sonara" : String(label.prefix(80))
    }

    private func register(_ origin: ConnectTransport, id: String, code: String) async throws {
        let attempt = pairingAttempt
        let response = try await origin.pairRequest(client: clientID, code: code)
        try Task.checkCancellation()
        guard attempt == pairingAttempt else { throw CancellationError() }
        guard let pin = origin.fingerprint, (response["fingerprintSha256"] as? String)?.lowercased() == pin,
              response["deviceId"] as? String == id,
              let token = response["token"] as? String, token.utf8.count == 64, token.allSatisfy(\.isHexDigit) else {
            throw ConnectFailure("设备信息已更改，请重新配对")
        }
        let name = Self.displayName(response)
        let newPeer = ConnectPeer(address: origin.address, id: id, name: name, pin: pin, token: token, clientID: clientID)
        try replaceSources([newPeer] + peers.filter { $0.id != id })
        pairingRevision += 1
    }

    // Persist first, so a failed update leaves the original socket and player intact.
    private func replaceSources(_ next: [ConnectPeer]) throws {
        if let storeError { throw storeError }
        if let selected = next.first {
            try selected.save(others: Array(next.dropFirst()))
        } else if !ConnectPeer.remove() {
            throw ConnectFailure("无法移除钥匙串中的配对")
        }
        if peer != nil { onSourceChange?() }
        for asset in audio.allObjects { asset.cancel() }
        audio.removeAllObjects()
        resetSelection()
        peers = next
        if peers.isEmpty { invitations.stop() } else if autoActive { invitations.start() }
        for link in Array(links.values) where !next.contains(where: {
            $0.id == link.peer.id && $0.token == link.peer.token && $0.pin == link.peer.pin
        }) { drop(link) }
        status = peer == nil ? "尚未配对" : "已配对"
        if let id = activeDeviceID, online.contains(id), let link = links[id] { bind(link) }
        connectSaved()
    }

    func selectDevice(_ id: String) async throws {
        try await run("正在连接") {
            guard let selected = peers.first(where: { $0.id == id }) else {
                throw ConnectFailure("找不到已配对的设备")
            }
            if id != activeDeviceID {
                try replaceSources([selected] + peers.filter { $0.id != id })
                status = "正在连接"
            }
            try await open()
        }
    }

    func connect() async throws {
        try await run("正在连接") { try await open() }
    }

    private func open() async throws {
        guard let peer else { throw ConnectFailure("请先配对 Sonara 设备") }
        if isConnected { status = connectedStatus; return }
        paused.remove(peer.id)
        if let existing = links[peer.id] {
            while links[peer.id] === existing && !online.contains(peer.id) {
                try await Task.sleep(for:.milliseconds(100))
            }
            guard isConnected, activeDeviceID == peer.id else { throw ConnectFailure("连接失败，请重试") }
            return
        }
        try await establish(peer)
    }

    private func establish(_ peer: ConnectPeer) async throws {
        let link = try Link(peer)
        links[peer.id] = link
        let ws = link.ws
        let timeout = Task {
            try await Task.sleep(for: .seconds(10))
            ws.cancel(with: .goingAway, reason: nil)
        }
        defer { timeout.cancel() }
        do {
            // Connect v1 sends a server-hello immediately on authenticated upgrade.
            let (kind, _, hello) = try await Self.receive(ws)
            guard links[peer.id] === link, kind == "helloAck", hello["deviceId"] as? String == peer.id else {
                throw ConnectFailure("请重新配对来源设备")
            }
            try Task.checkCancellation()
            link.revision = (hello["snapshot"] as? ConnectJSON)?["revision"] as? Int ?? 0
            // Write hello before the first pull. The host only creates
            // plugin stream routes for clients advertising this capability.
            let raw = UserDefaults.standard.object(forKey: "rawPush") as? Bool ?? false
            let payload: ConnectJSON = ["deviceId": peer.clientID, "deviceName": "Sonara · Apple TV",
                                        "protocolVersion": 1, "capabilities": ConnectHello.capabilities.filter { raw || $0 != "rawPush" }]
            try await ws.send(try Self.message("hello", id: UUID().uuidString, payload: payload))
            try Task.checkCancellation()
            guard links[peer.id] === link else { throw CancellationError() }
            link.relay = ConnectHello.canRelayPlugins(hello)
            link.raw = raw && (hello["capabilities"] as? [String])?.contains("rawPush") == true
            online.insert(peer.id)
            if activeDeviceID == peer.id { bind(link) }
        } catch {
            drop(link)
            throw error
        }
        Task { [weak self] in
            while self?.links[peer.id] === link {
                try? await Task.sleep(for:.seconds(10))
                guard let self, self.links[peer.id] === link else { return }
                if let until = link.sleepUntil, ContinuousClock.now < until { continue }
                if link.waiting { self.drop(link); return }
                link.waiting = true
                ws.sendPing { [weak self] error in
                    Task { @MainActor in
                        guard let self, self.links[peer.id] === link else { return }
                        if error != nil { self.drop(link) } else { link.waiting = false }
                    }
                }
            }
        }
        Task { [weak self] in
            do {
                while self?.links[peer.id] === link {
                    let (kind, id, payload) = try await Self.receive(ws)
                    guard let self, self.links[peer.id] === link else { return }
                    if kind == "tvPlugin", payload["action"] as? String == "scene",
                       let background = payload["background"] as? Bool {
                        if background {
                            link.sleepUntil = .now.advanced(by: .seconds(120))
                            self.sleeping.insert(peer.id)
                        } else {
                            link.sleepUntil = nil
                            self.sleeping.remove(peer.id)
                        }
                        continue
                    }
                    if kind == "helloAck" {
                        link.relay = ConnectHello.canRelayPlugins(payload)
                        if (payload["capabilities"] as? [String])?.contains("tvPlugin") == true {
                            try await ws.send(Self.message("tvPlugin", id:UUID().uuidString,
                                payload:["action":"ready","sessionOnly":true,"zipV1":true]))
                            guard self.links[peer.id] === link else { return }
                        }
                    }
                    if self.activeDeviceID != peer.id {
                        let handoff = kind == "handoffRequest"
                        let install = kind == "tvPlugin" && payload["offset"] as? Int == 0
                        guard handoff || install else { continue }
                        guard !self.isBusy, !self.awaitingCode, self.installing == nil,
                              self.transfer == nil, !self.inspecting, self.pluginOffer == nil,
                              !install || self.activeID == nil else {
                            let fields: ConnectJSON = install ? ["action":"result","installed":false] :
                                ["accepted":false,"error":"请在电视选择来源设备"]
                            try await ws.send(Self.message(install ? "tvPlugin" : "handoffAck", id:id, payload:fields))
                            continue
                        }
                        if handoff {
                            guard (try? ConnectQueue(payload:payload,sessionID:UUID(),
                                supportsPluginRelay:link.relay,supportsRawPush:link.raw)) != nil else { continue }
                        }
                        try self.replaceSources([peer] + self.peers.filter { $0.id != peer.id })
                    }
                    self.handle(kind, id:id, payload:payload)
                }
            } catch { self?.drop(link) }
        }
    }

    private var connectedStatus: String {
        supportsPluginRelay ? "已连接，可接力本地和插件歌曲" : "已连接，可接力本地歌曲。要共享插件，请更新来源设备上的 Sonara。"
    }

    func listPlugins() {
        guard !catalogBusy else { return }
        pluginSources = []
        pluginSongs = []
        request(.pluginList)
    }

    func search(source: String, query: String) {
        guard !catalogBusy, pluginSources.contains(where: { $0.id == source && $0.searchable }) || installedPlugins.contains(where: { $0.valid && $0.relay?.id == source }) else { return }
        pluginSongs = []
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf16.count <= 128 else { catalogStatus = "请输入较短的歌名或歌手名"; return }
        request(.pluginSearch, ["source": source, "query": text])
    }

    func playSharedSong(_ id: String) {
        guard !catalogBusy, pluginSongs.contains(where: { $0.id == id }) else { return }
        request(.pluginPlay, ["song": id])
    }

    // The host issues new, session-bound IDs for every search. Ignore late
    // replies when navigating back, changing source or reconnecting.
    func endSearch() {
        finishRequest()
        pluginSongs = []
    }

    private func request(_ kind: Request, _ fields: ConnectJSON = [:]) {
        guard isConnected, supportsPluginRelay else { catalogStatus = "请先连接来源设备"; return }
        let id = UUID().uuidString
        catalogRequest = (id, kind)
        catalogStatus = ""
        catalogBusy = true
        var payload = fields
        payload["scope"] = "pluginRelay"
        payload["action"] = kind.rawValue
        send("libraryRequest", id: id, payload: payload)
        catalogTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(16))
            guard !Task.isCancelled, self?.catalogRequest?.id == id else { return }
            self?.finishRequest("来源设备响应超时，请重试。")
        }
    }

    private func finishRequest(_ message: String = "") {
        catalogTimer?.cancel()
        catalogRequest = nil
        catalogBusy = false
        catalogStatus = message
    }

    private func receiveCatalog(_ payload: ConnectJSON, id: String) {
        guard let request = catalogRequest, request.id == id else { return }
        if let error = payload["error"] as? String {
            switch error {
            case "busy": finishRequest("来源设备正忙，请稍后重试。")
            case "expired": finishRequest("插件已变更，请返回并刷新插件。")
            case "query": finishRequest("请缩短搜索内容。")
            default: finishRequest("请检查来源设备上的插件和登录状态。")
            }
            return
        }
        if request.kind == .pluginPlay {
            finishRequest(payload["accepted"] as? Bool == true ? "" : "无法播放这首歌")
            return
        }
        let listing = request.kind == .pluginList
        guard let items = payload["items"] as? [ConnectJSON] else { finishRequest("无法读取列表"); return }
        var seen = Set<String>()
        let rows = items.prefix(listing ? 100 : 40).compactMap(PluginRow.init).filter { seen.insert($0.id).inserted }
        if listing { pluginSources = rows } else { pluginSongs = rows }
        finishRequest(rows.isEmpty ? (listing ? "请在来源设备上启用音乐插件。" : "未找到歌曲") : "")
    }

    func pull() async throws {
        try await run("正在获取播放队列") {
            try await open()
            status = "正在获取播放队列"
            send("command", payload: ["action": "requestHandoff"])
            pullTimer?.cancel()
            pullTimer = Task { [weak self] in
                try? await Task.sleep(for: .seconds(15))
                guard !Task.isCancelled, let self else { return }
                self.status = self.supportsPluginRelay
                    ? "未收到队列，请先在手机或电脑上播放一首可接力的歌曲。"
                    : "未收到队列，请先在来源设备上播放一首本地歌曲。"
            }
        }
    }

    func disconnect() {
        clearPending()
        if let id = activeDeviceID {
            paused.insert(id)
            if let link = links[id] { drop(link); return }
        }
        resetSelection()
    }

    private func resetSelection(clearPairing: Bool = true) {
        if clearPairing { clearPending() }
        endSearch()
        pluginSources = []
        pullTimer?.cancel()
        // A fully cached song can keep playing after a transient disconnect.
        for asset in audio.allObjects where !asset.complete { asset.cancel() }
        for job in pushes.values { job.timer.cancel(); job.writer.cancel() }
        pushes.removeAll()
        transferTimeout?.cancel()
        transfer = nil
        inspecting = false
        pluginOffer?.plugin.revoke()
        pluginOffer = nil
        installing?.revoke()
        installing = nil
        let temporary = installedPlugins.filter { $0.sessionOnly }
        if !temporary.isEmpty {
            temporary.forEach { $0.revoke() }
            installedPlugins.removeAll { $0.sessionOnly }
            let ids = Set(temporary.map { $0.id })
            installedPlugins += TVPlugin.loadInstalled().filter { ids.contains($0.id) }
            onPluginEnd?()
        }
        supportsRawPush = false
        socket = nil
        transport = nil
        isConnected = false
        supportsPluginRelay = false
        sessionID = UUID()
        revision = 0
        queueVersion = 0
        activeID = nil
        activeTier = nil
        offeredID = nil
        lastState = nil
        publishedTracks = []
        status = peer == nil ? "尚未配对" : "已断开连接"
    }

    func forget() {
        guard !isBusy, peer != nil else { return }
        do { try replaceSources(Array(peers.dropFirst())) }
        catch { status = error.localizedDescription }
    }

    func canFetch(_ queue: ConnectQueue) -> Bool {
        isConnected && queue.sessionID == sessionID && queue.id == activeID
    }

    func openAudio(_ track: ConnectTrack, prefetch: Bool) throws -> RelayAsset {
        guard isConnected, let transport, let peer, track.sessionID == sessionID else {
            throw ConnectFailure("请重新接力队列")
        }
        if track.rawPush, let stream = track.streamID, supportsRawPush {
            let id = UUID().uuidString
            let writer = RelayWriter(track)
            let asset = RelayAsset(writer: writer) { [weak self] in
                Task { @MainActor in self?.stopPush(id) }
            }
            audio.add(asset)
            let timer = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .seconds(120)) } catch { return }
                self?.stopPush(id)
            }
            pushes[id] = (writer, timer)
            send("rawAudio", id: id, payload: ["action": "start", "streamId": stream])
            return asset
        }
        let asset = try transport.openAudio(track, token: peer.token, prefetch: prefetch)
        audio.add(asset)
        return asset
    }

    func lyrics(_ track: ConnectTrack, localPlugin: Bool) async throws -> TVLyrics {
        if localPlugin {
            guard let plugin = installedPlugins.first(where: { $0.id == track.sourceID && $0.valid }),
                  let id = track.localSongID else { return TVLyrics("") }
            let result = try await plugin.invoke("lyrics", ["id":id])
            return TVLyrics(plugin: result)
        }
        guard track.hasLyrics, isConnected, let transport, let peer,
              track.sessionID == sessionID else { return TVLyrics("") }
        let text = try await transport.lyrics(track, token: peer.token)
        guard !Task.isCancelled, track.sessionID == sessionID else { throw CancellationError() }
        return TVLyrics(text)
    }

    func artwork(_ track: ConnectTrack) async throws -> Data? {
        guard track.hasArtwork else { return nil }
        guard isConnected, let transport, let peer, track.sessionID == sessionID else {
            throw ConnectFailure("请重新接力队列")
        }
        let data = try await transport.artwork(track, token: peer.token)
        guard !Task.isCancelled, track.sessionID == sessionID else { throw CancellationError() }
        return data
    }

    private nonisolated static func receive(_ ws: URLSessionWebSocketTask) async throws -> (String, String, ConnectJSON) {
        let packet = try await ws.receive()
        if case .data(let data) = packet {
            guard (41...262184).contains(data.count), let id = String(data: data.prefix(36), encoding: .ascii)
            else { throw URLError(.cannotParseResponse) }
            let offset = data.dropFirst(36).prefix(4).reduce(0) { ($0 << 8) | Int($1) }
            return ("rawFrame", id, ["bytes": Data(data.dropFirst(40)), "offset": offset])
        }
        guard case .string(let text) = packet,
              let message = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? ConnectJSON,
              let kind = message["type"] as? String else { throw URLError(.cannotParseResponse) }
        return (kind, message["id"] as? String ?? "", message["payload"] as? ConnectJSON ?? [:])
    }

    private static func message(_ kind: String, id: String, payload: ConnectJSON) throws -> URLSessionWebSocketTask.Message {
        let data = try JSONSerialization.data(withJSONObject: ["type": kind, "id": id, "payload": payload])
        return .string(String(decoding: data, as: UTF8.self))
    }

    private func send(_ kind: String, id: String = UUID().uuidString, payload: ConnectJSON) {
        guard let ws = socket, isConnected,
              let message = try? Self.message(kind, id: id, payload: payload) else { return }
        ws.send(message) { [weak self] error in
            if error != nil { Task { @MainActor in if let self, let link = self.links.values.first(where: { $0.ws === ws }) { self.drop(link) } } }
        }
    }

    private func syncRevision(_ payload: ConnectJSON) {
        if let snapshot = payload["snapshot"] as? ConnectJSON, let next = snapshot["revision"] as? Int,
           next > revision, next < Int.max / 2 { revision = next }
    }

    private func stopPush(_ id: String) {
        guard let job = pushes.removeValue(forKey: id) else { return }
        job.timer.cancel()
        job.writer.finish(ConnectFailure("原始音频传输中断，请重新接力。"))
        send("rawAudio", id: id, payload: ["action": "cancel"])
    }

    private func handle(_ kind: String, id: String, payload: ConnectJSON) {
        syncRevision(payload)
        switch kind {
        case "tvPlugin":
            guard isConnected, !id.isEmpty, id.utf8.count <= 64 else { return }
            func reject() {
                send("tvPlugin", id:id, payload:["action":"result","installed":false])
            }
            guard pluginOffer == nil, installing == nil, !inspecting else { reject(); return }
            if payload["action"] as? String == "zipPart" {
                if payload["offset"] as? Int == 0, let size = payload["length"] as? Int {
                    transfer = TVArchiveTransfer(id:id,size:size)
                    transferTimeout?.cancel()
                    transferTimeout = Task { [weak self] in
                        try? await Task.sleep(for:.seconds(90))
                        if !Task.isCancelled { self?.transfer = nil }
                    }
                }
                guard transfer?.id == id, transfer?.append(payload) == true else {
                    if transfer?.id == id { transfer = nil }
                    reject(); return
                }
                return
            }
            guard payload["action"] as? String == "offer", let received = transfer,
                  received.id == id else { reject(); return }
            transfer = nil
            transferTimeout?.cancel()
            inspecting = true
            let session = sessionID
            let packet = ArchivePacket(offer:payload, transfer:received)
            Task {
                let plugin = await Task.detached(priority:.userInitiated) { packet.decode() }.value
                guard sessionID == session, isConnected else { plugin?.revoke(); return }
                inspecting = false
                guard let plugin else {
                    status = "插件 ZIP 校验失败或格式不受支持"
                    reject(); return
                }
                pluginOffer = PluginOffer(id:id,plugin:plugin,sender:deviceName ?? "来源设备")
            }
        case "rawFrame":
            guard let job = pushes[id], let data = payload["bytes"] as? Data,
                  let offset = payload["offset"] as? Int else { return }
            guard job.writer.append(data, offset: offset) else { stopPush(id); return }
            send("rawAudio", id: id, payload: ["action": "ack", "offset": offset + data.count])
        case "rawAudio":
            guard let job = pushes[id] else { return }
            switch payload["action"] as? String {
            case "begin":
                if !job.writer.beginOriginal(size: payload["size"] as? Int ?? 0, mime: payload["mime"] as? String ?? "") {
                    stopPush(id)
                }
            case "end":
                pushes.removeValue(forKey: id)?.timer.cancel()
                job.writer.finish(nil, sha256: payload["sha256"] as? String)
            case "error":
                pushes.removeValue(forKey: id)?.timer.cancel()
                if payload["status"] as? Int == 415 {
                    job.writer.finish(RawFormatRejected())
                    return
                }
                let reason = switch payload["status"] as? Int {
                case 413: "原始音频超过 256 MB，请换一首歌曲。"
                case 504: "等待来源设备超时，请保持 Sonara 在前台。"
                default: "来源设备未能发送原始音频，请检查插件和网络。"
                }
                job.writer.finish(ConnectFailure(reason))
            default: stopPush(id)
            }
        case "helloAck":
            supportsPluginRelay = ConnectHello.canRelayPlugins(payload)
        case "libraryResponse":
            receiveCatalog(payload, id: id)
        case "handoffRequest":
            pullTimer?.cancel()
            do {
                let queue = try ConnectQueue(payload: payload, sessionID: sessionID,
                                             supportsPluginRelay: supportsPluginRelay, supportsRawPush: supportsRawPush)
                guard let onHandoff else { throw ConnectFailure("播放器尚未就绪") }
                if offeredID == queue.id { return }
                if activeID == queue.id {
                    reply(queue.id, accepted: true, error: "", tier: activeTier)
                    return
                }
                if let offeredID { reply(offeredID, accepted: false, error: "已由新队列替换") }
                offeredID = queue.id
                let selected = queue.tracks[queue.index]
                status = selected.rawPush ? "正在接收原始音频" : selected.direct != nil ? "正在连接电视直连音频"
                    : (selected.isLocal ? "正在接收本地歌曲" : "正在接收来源设备解码的音频")
                onHandoff(queue)
            } catch {
                status = error.localizedDescription
                reply(payload["handoffId"] as? String ?? id, accepted: false, error: status)
            }
        case "command":
            if activeID != nil, let command = ConnectCommand(payload) { onCommand?(command) }
        case "queueRequest":
            if var state = lastState {
                state["queue"] = publishedTracks
                send("queueResponse", id: id, payload: ["snapshot": state])
            }
        default: break
        }
    }

    private func reply(_ id: String, accepted: Bool, error: String, tier: String? = nil) {
        var payload: ConnectJSON = ["handoffId": id, "accepted": accepted,
            "startedAtMs": Int(Date.now.timeIntervalSince1970 * 1000), "error": String(error.prefix(160))]
        if accepted, let tier { payload["tier"] = tier }
        send("handoffAck", id: id, payload: payload)
    }

    func acknowledge(_ queue: ConnectQueue, accepted: Bool, error: String = "") {
        guard queue.sessionID == sessionID, queue.id == offeredID else { return }
        offeredID = nil
        reply(queue.id, accepted: accepted, error: error, tier: queue.handoffTier)
        if accepted {
            let count = queue.tracks.count
            if queue.omittedPlugins > 0 {
                let reason = supportsPluginRelay ? "首插件歌曲不可用。" : "首插件歌曲需要更新来源设备上的 Sonara。"
                status = "已接收 \(count) 首，另有 \(queue.omittedPlugins) " + reason
            } else if queue.pluginCount > 0 {
                let direct = queue.directCount > 0 ? "，\(queue.directCount) 首由电视直连播放" : ""
                status = "已接收 \(count) 首，其中 \(queue.pluginCount) 首来自插件" + direct
            } else if queue.directCount > 0 {
                status = "已接收 \(count) 首，其中 \(queue.directCount) 首由电视直连播放"
            } else {
                status = "已接收 \(count) 首本地歌曲"
            }
            if queue.handoffTier == "RAW" { status += " · 原始音频推送 · TV 解码" }
            activeID = queue.id
            activeTier = queue.handoffTier
            queueVersion += 1
            publishedTracks = queue.tracks.map(\.metadata)
            lastState = nil
        } else {
            status = error.isEmpty ? "接力失败" : error
        }
    }

    func publish(_ queue: ConnectQueue, index: Int, position: Double, playing: Bool, duration: Double? = nil) {
        guard queue.sessionID == sessionID, activeID == queue.id, publishedTracks.indices.contains(index),
              (0...864000).contains(position) else { return }
        let now = Int(Date.now.timeIntervalSince1970 * 1000)
        let elapsed = Int((position * 1000).rounded())
        // A plugin may not know the duration until AVAudioFile opens. Keep
        // queueResponse, currentTrack and the elapsed-time display consistent.
        var changed = false
        if let duration, duration > 0, duration <= 864000 {
            let ms = Int((duration * 1000).rounded())
            if publishedTracks[index]["durationMs"] as? Int != ms {
                publishedTracks[index]["durationMs"] = ms
                changed = true
                if lastState != nil { queueVersion += 1 }
            }
        }
        if !changed, let last = lastState, last["playing"] as? Bool == playing, last["queueIndex"] as? Int == index,
           let previous = last["positionMs"] as? Int, let timestamp = last["timestampMs"] as? Int,
           abs(now - timestamp) < 1500, abs(elapsed - previous) < 2000 { return }
        revision += 1
        let track = publishedTracks[index]
        var state: ConnectJSON = ["originDeviceId": clientID, "revision": revision, "timestampMs": now,
            "positionCapturedAtMs": now, "positionMs": elapsed, "durationMs": track["durationMs"] as? Int ?? 0,
            "playing": playing, "currentTrack": track, "queueVersion": queueVersion, "queueIndex": index,
            "queueTotal": publishedTracks.count, "volume": 1.0]
        if lastState == nil || changed { state["queue"] = publishedTracks }
        lastState = state
        send("stateUpdate", payload: ["snapshot": state])
    }
}


// JSONSerialization supplies immutable containers. Only the detached decoder reads them.
private struct ArchivePacket: @unchecked Sendable {
    let offer: ConnectJSON
    let transfer: TVArchiveTransfer
    func decode() -> TVPlugin? { TVPlugin(offer:offer,transfer:transfer) }
}
