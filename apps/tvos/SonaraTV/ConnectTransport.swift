// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Security
import CryptoKit

struct ConnectPeer: Codable {
    let address: ConnectAddress
    let id: String
    let name: String
    let pin: String
    let token: String
    let clientID: String

    private static var key: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "SonaraTV.Connect.v1",
         kSecAttrAccount: "peer", kSecAttrSynchronizable: false]
    }

    // Keep the selected peer at the top level, as in 0.1.1. One Keychain
    // update writes both the selection and credentials for the other hosts.
    private struct Store: Codable {
        let selected: ConnectPeer
        let others: [ConnectPeer]
        private enum Keys: String, CodingKey { case others }

        init(selected: ConnectPeer, others: [ConnectPeer]) {
            self.selected = selected
            self.others = others
        }

        init(from decoder: Decoder) throws {
            selected = try ConnectPeer(from: decoder)
            let fields = try decoder.container(keyedBy: Keys.self)
            others = try fields.decodeIfPresent([ConnectPeer].self, forKey: .others) ?? []
        }

        func encode(to encoder: Encoder) throws {
            try selected.encode(to: encoder)
            if !others.isEmpty {
                var fields = encoder.container(keyedBy: Keys.self)
                try fields.encode(others, forKey: .others)
            }
        }
    }

    static func load() -> Self? { try? loadAll().first }

    static func loadAll() throws -> [Self] {
        var query = key
        query[kSecReturnData] = true
        var item: CFTypeRef?
        let result = SecItemCopyMatching(query as CFDictionary, &item)
        if result == errSecItemNotFound { return [] }
        let failure = ConnectFailure("无法读取配对，请解锁设备后重新打开 Sonara")
        guard result == errSecSuccess, let data = item as? Data,
              let store = try? JSONDecoder().decode(Store.self, from: data) else { throw failure }
        let peers = [store.selected] + store.others
        var seen = Set<String>()
        for peer in peers {
            guard peer.address.valid, !peer.id.isEmpty, seen.insert(peer.id).inserted,
                  !peer.clientID.isEmpty, peer.pin.utf8.count == 64, peer.token.utf8.count == 64,
                  peer.pin.allSatisfy(\.isHexDigit), peer.token.allSatisfy(\.isHexDigit) else { throw failure }
        }
        return peers
    }

    func save(others: [Self] = []) throws {
        let attributes: [CFString: Any] = [
            kSecValueData: try JSONEncoder().encode(Store(selected: self, others: others)),
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        var result = SecItemUpdate(Self.key as CFDictionary, attributes as CFDictionary)
        if result == errSecItemNotFound {
            result = SecItemAdd(Self.key.merging(attributes) { $1 } as CFDictionary, nil)
        }
        guard result == errSecSuccess else { throw ConnectFailure("无法保存配对，请检查钥匙串") }
    }

    static func remove() -> Bool {
        let result = SecItemDelete(key as CFDictionary)
        return result == errSecSuccess || result == errSecItemNotFound
    }
}

// Only /pair/request may start without a known pin. The UI shows the actual
// certificate digest for comparison before transmitting the six-digit code.
private final class ConnectTrust: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var expected: String?
    private var streams: [Int: RelayWriter] = [:]
    init(_ pin: String?) { expected = pin }
    var fingerprint: String? { lock.withLock { expected } }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge)
        async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        guard challenge.previousFailureCount == 0,
              challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first else {
            return (.cancelAuthenticationChallenge, nil)
        }
        let digest = SHA256.hash(data: SecCertificateCopyData(leaf) as Data).map { String(format: "%02x", $0) }.joined()
        let matches = lock.withLock {
            if expected == nil { expected = digest }
            return digest == expected
        }
        return matches ? (.useCredential, URLCredential(trust: trust)) : (.cancelAuthenticationChallenge, nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge)
        async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        await urlSession(session, didReceive: challenge)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }

    // Audio tasks use the same pinned session as the socket and artwork.
    // The delegate retains writers, never the player or its RelayAsset.
    func register(_ task: URLSessionDataTask, writer: RelayWriter) {
        lock.withLock { streams[task.taskIdentifier] = writer }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        let writer = lock.withLock { streams[dataTask.taskIdentifier] }
        completionHandler(writer?.begin(response) == false ? .cancel : .allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let writer = lock.withLock { streams[dataTask.taskIdentifier] }
        if writer?.append(data) == false { dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let writer = lock.withLock { streams.removeValue(forKey: task.taskIdentifier) }
        writer?.finish(error)
    }
}

final class ConnectTransport {
    let address: ConnectAddress
    private let trust: ConnectTrust
    private let session: URLSession
    var fingerprint: String? { trust.fingerprint }

    init(_ address: ConnectAddress, pin: String?) {
        self.address = address
        trust = ConnectTrust(pin)
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 120
        session = URLSession(configuration: config, delegate: trust, delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }
    func close() { session.invalidateAndCancel() }

    func pairRequest(client: String, code: String? = nil) async throws -> ConnectJSON {
        let path = code == nil ? "/pair/request" : "/pair"
        var request = try address.request(path)
        var body = ["deviceName": "Sonara · Apple TV", "deviceId": client]
        if let code {
            guard fingerprint != nil && ConnectInvitation.validCode(code) else {
                throw ConnectFailure("请输入六位配对码")
            }
            body["code"] = code
        }
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: break
        case 401: throw ConnectFailure("配对码错误或已过期")
        case 429: throw ConnectFailure("配对请求过多，请稍后重试")
        default: throw ConnectFailure("连接失败，请检查来源设备上的 Sonara Connect")
        }
        var result = Data()
        for try await byte in bytes {
            guard result.count < 32768 else { throw URLError(.dataLengthExceedsMaximum) }
            result.append(byte)
        }
        guard let json = try JSONSerialization.jsonObject(with: result) as? ConnectJSON else {
            throw URLError(.cannotParseResponse)
        }
        return json
    }

    func socket(token: String) throws -> URLSessionWebSocketTask {
        let ws = session.webSocketTask(with: try address.request("/ws", token: token))
        ws.maximumMessageSize = 8 * 1024 * 1024
        ws.resume()
        return ws
    }

    @MainActor
    func openAudio(_ track: ConnectTrack, token: String, prefetch: Bool) throws -> RelayAsset {
        guard fingerprint != nil else { throw ConnectFailure("请重新配对来源设备") }
        guard let streamID = track.streamID else { throw ConnectFailure("这首歌没有可接力的音频。") }
        var request = try address.request("/stream/" + streamID, token: token)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if track.isLocal {
            // The inclusive end asks for one extra byte to detect oversize files.
            request.setValue("bytes=0-\(RelayWriter.limit)", forHTTPHeaderField: "Range")
        } else {
            request.setValue("audio/wav", forHTTPHeaderField: "Accept")
            request.timeoutInterval = 24
        }
        let writer = RelayWriter(track)
        let task = session.dataTask(with: request)
        trust.register(task, writer: writer)
        return RelayAsset(writer: writer, task: task, prefetch: prefetch)
    }

    func lyrics(_ track: ConnectTrack, token: String) async throws -> String {
        guard track.hasLyrics, let id = track.streamID else { return "" }
        let request = try address.request("/lyrics/" + id, token: token)
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.expectedContentLength <= 1 << 20 else { return "" }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 1 << 20 else { return "" }
            data.append(byte)
        }
        return String(decoding: data, as: UTF8.self)
    }

    func artwork(_ track: ConnectTrack, token: String) async throws -> Data {
        guard let streamID = track.streamID else { throw ConnectFailure("这首歌没有可用的封面。") }
        let request = try address.request("/artwork/" + streamID, token: token)
        let (file, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: file) }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard http.statusCode == 200 else { throw track.failure(status: http.statusCode) }
        let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size > 0, size <= 8 << 20 else { throw ConnectFailure("封面为空或超过 8 MB") }
        return try Data(contentsOf: file, options: .mappedIfSafe)
    }
}

@MainActor
final class RelayAsset {
    private let writer: RelayWriter
    private let task: URLSessionDataTask?
    private var onCancel: (() -> Void)?

    init(writer: RelayWriter, onCancel: @escaping () -> Void) {
        self.writer = writer
        task = nil
        self.onCancel = onCancel
    }

    fileprivate init(writer: RelayWriter, task: URLSessionDataTask, prefetch: Bool) {
        self.writer = writer
        self.task = task
        task.priority = prefetch ? URLSessionTask.lowPriority : URLSessionTask.highPriority
        task.resume()
    }

    // The response chooses the file extension before the first playable frame.
    var progress: RelayWriter.Progress { writer.progress }
    var url: URL { writer.progress.url }
    var pcmChannels: Int? { writer.progress.pcmChannels }
    var totalFrames: Int { writer.progress.totalFrames }
    var availableFrames: Int { writer.progress.availableFrames }
    var fraction: Double { writer.progress.fraction }
    var complete: Bool { writer.progress.complete }
    var failure: Error? { writer.progress.failure }

    func promote() { task?.priority = URLSessionTask.highPriority }

    func cancel() {
        writer.cancel()
        task?.cancel()
        onCancel?()
        onCancel = nil
    }

    deinit { writer.cancel(); task?.cancel(); onCancel?() }
}

/// URLSession calls begin/append/finish on its background delegate queue.
/// Write synchronously there so pending disk operations never queue a whole
/// song in memory. Cancellation can arrive on the main actor during a write.
final class RelayWriter: @unchecked Sendable {
    static let limit = 256 << 20
    struct Progress {
        var url = FileManager.default.temporaryDirectory.appendingPathComponent("sonara-tv-\(UUID().uuidString)")
        var pcmChannels: Int?
        var totalFrames = 0
        var availableFrames = 0
        var fraction = 0.0
        var complete = false
        var failure: Error?
    }

    private let track: ConnectTrack
    private let lock = NSLock()
    private var published = Progress()
    var progress: Progress { lock.withLock { published } }

    // Only the serial I/O queue touches the handle and byte counters. Never
    // hold the lock polled by the player across a disk operation.
    private let io = DispatchQueue(label: "SonaraTV.relay.writer")
    private var file: FileHandle?
    private var created: URL?
    private var header = Data()
    private var received = 0
    private var expected: Int?
    private let incomplete = ConnectFailure("音频文件接收不完整，请重试")

    init(_ track: ConnectTrack) { self.track = track }

    private var hash = SHA256()

    func beginOriginal(size: Int, mime: String) -> Bool {
        write { state in
            guard track.rawPush, file == nil, (12...Self.limit).contains(size) else { throw incomplete }
            let ext = try track.audioExtension(contentType: mime)
            guard ext != "audio" else { throw incomplete }
            expected = size
            try prepare(&state, ext: ext)
        }
    }

    func begin(_ response: URLResponse) -> Bool {
        write { state in
            guard file == nil, let http = response as? HTTPURLResponse else { throw incomplete }
            guard http.statusCode == 200 || http.statusCode == 206 else {
                throw track.failure(status: http.statusCode,
                                    relayError: http.value(forHTTPHeaderField: "X-Sonara-Relay-Error"))
            }
            if let encoding = http.value(forHTTPHeaderField: "Content-Encoding"),
               encoding.lowercased() != "identity" { throw incomplete }
            if let raw = http.value(forHTTPHeaderField: "Content-Length") {
                guard let length = Int(raw), length > 0 else { throw incomplete }
                expected = length
            } else if http.expectedContentLength >= 0 {
                expected = Int(http.expectedContentLength)
            }
            let range = http.value(forHTTPHeaderField: "Content-Range")
            if http.statusCode == 206 {
                guard let range, let suffix = range.split(separator: "/").last,
                      let length = Int(suffix), length > 0 else { throw incomplete }
                guard length <= Self.limit else { throw track.failure(status: 413) }
                guard range == "bytes 0-\(length - 1)/\(length)",
                      expected == nil || expected == length else { throw incomplete }
                expected = length
            } else if range != nil { throw incomplete }
            if let expected, expected > Self.limit { throw track.failure(status: 413) }
            let ext = try track.audioExtension(contentType: http.mimeType)
            try prepare(&state, ext: ext)
        }
    }

    private func prepare(_ state: inout Progress, ext: String) throws {
        state.url.appendPathExtension(ext)
        let fd = open(state.url.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { throw ConnectFailure("无法创建临时音频文件，请检查 Apple TV 可用空间。") }
        created = state.url
        file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    func append(_ data: Data, offset: Int? = nil) -> Bool {
        write { state in
            guard let file else { throw incomplete }
            if track.rawPush {
                guard offset == received, (1...262144).contains(data.count) else { throw incomplete }
                hash.update(data: data)
            }
            guard data.count <= Self.limit - received else { throw track.failure(status: 413) }
            if !track.rawPush && header.count < 44 {
                header.append(data.prefix(44 - header.count))
                if header.count == 44 { try inspectHeader(&state) }
            }
            let end = received + data.count
            if let expected, end > expected { throw incomplete }
            try file.write(contentsOf: data)
            received = end
            if let channels = state.pcmChannels {
                state.availableFrames = (received - 44) / (channels * 2)
            }
            if let expected { state.fraction = Double(received) / Double(expected) }
        }
    }

    private func inspectHeader(_ state: inout Progress) throws {
        // A chunked HTTP response can lack Content-Length. The PCM header
        // supplies a provisional length, checked against every write and EOF.
        let size = 44 + header.suffix(4).reversed().reduce(0) { ($0 << 8) | Int($1) }
        do {
            try ConnectTrack.validatePluginPCM(header, size: size)
        } catch {
            if track.isLocal { return } // Compressed or noncanonical local file.
            throw error
        }
        guard expected == nil || size == expected else { throw incomplete }
        expected = size
        let channels = Int(header[22])
        state.pcmChannels = channels
        state.totalFrames = (size - 44) / (channels * 2)
    }

    func finish(_ error: Error?, sha256: String? = nil) {
        _ = write { state in
            if let error { throw error }
            guard let file, received > 0, expected == nil || received == expected,
                  track.rawPush || track.isLocal || state.pcmChannels != nil else { throw incomplete }
            if track.rawPush {
                let actual = hash.finalize().map { String(format: "%02x", $0) }.joined()
                guard actual == sha256 else { throw ConnectFailure("音频校验失败，请重新接力。") }
            }
            try file.close()
            self.file = nil
            state.complete = true
            state.fraction = 1
        }
    }

    private func write(_ body: (inout Progress) throws -> Void) -> Bool {
        io.sync {
            var state = progress
            guard state.failure == nil, !state.complete else { return false }
            do {
                try body(&state)
                return lock.withLock {
                    guard published.failure == nil else { return false }
                    published = state
                    return true
                }
            } catch {
                fail(error)
                discard()
                return false
            }
        }
    }

    @discardableResult
    private func fail(_ error: Error) -> Bool {
        lock.withLock {
            guard published.failure == nil else { return false }
            published.failure = error
            published.complete = false
            published.pcmChannels = nil
            published.availableFrames = 0
            published.totalFrames = 0
            published.fraction = 0
            return true
        }
    }

    func cancel() {
        if fail(CancellationError()) {
            io.async { self.discard() }
        }
    }

    private func discard() {
        try? file?.close()
        file = nil
        if let created {
            try? FileManager.default.removeItem(at: created)
            self.created = nil
        }
    }
}
