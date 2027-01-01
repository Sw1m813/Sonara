// SPDX-License-Identifier: GPL-3.0-or-later
import CryptoKit
import CommonCrypto
import Foundation
import Darwin

struct TVHostFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// Host services for one plugin call. The C runtime enters this object
/// synchronously through `TVPluginGate.callback`; network and file calls block
/// the calling background thread until they finish.
final class TVLoginPrompt: @unchecked Sendable {
    private let lock = NSLock()
    static func failureMessage(_ error: Error) -> String {
        let detail = error.localizedDescription
        if detail.contains("安全验证") { return "请先在官方客户端完成安全验证，再重试扫码登录。" }
        if detail.contains("网络") || detail.contains("network") { return "无法连接登录服务，请检查电视网络后重试。" }
        if detail.contains("超时") { return "登录超时，请重新获取二维码。" }
        if detail.contains("未返回登录二维码") { return "登录服务未返回二维码，请稍后重试。" }
        if detail.contains("Sign-in windows") { return "此插件需要网页登录，请在来源设备登录并同步。" }
        if detail.contains("无法确认") { return "未能确认登录账号，请重新扫码。" }
        if detail.contains("请求失败") || detail.contains("服务暂时不可用") { return "登录服务拒绝了请求，请稍后重试。" }
        return "插件未完成登录，请检查插件版本后重试。"
    }
    private var cancelled = false
    private var text = "正在等待插件登录…"
    private var qr = ""
    var active: Bool { lock.withLock { !cancelled } }
    func cancel() { lock.withLock { cancelled = true; qr = "" } }
    func update(_ args: ConnectJSON) {
        lock.withLock {
            if let value = args["text"] as? String { text = String(value.prefix(200)) }
            let value = args["qr"] as? String ?? ""
            qr = value.utf8.count <= 2000 ? value : ""
        }
    }
    var value: (String,String) { lock.withLock { (text,qr) } }
}

final class TVPluginHost {
    var login: TVLoginPrompt?
    let plugin: TVPlugin
    let dataDir: URL
    let filesDir: URL
    private var storage: [String: Any] = [:]
    private let settings: [String: String]
    private var timers: [Int: TimerState] = [:]
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 120
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        return URLSession(configuration: config)
    }()

    private struct TimerState {
        var due: Double
        var interval: Double
        var repeats: Bool
    }

    init(plugin: TVPlugin) throws {
        self.plugin = plugin
        settings = plugin.mergedSettings()
        storage = try plugin.readStorage()
        dataDir = plugin.dataDirectory
        filesDir = dataDir.appendingPathComponent("files", isDirectory: true)
        try FileManager.default.createDirectory(at: filesDir, withIntermediateDirectories: true)
    }

    deinit {
        session.invalidateAndCancel()
    }

    // MARK: - JSON helpers

    private func encode(_ value: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])
        return String(decoding: data, as: UTF8.self)
    }

    private func arguments(_ json: String) -> [String: Any] {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object
    }

    // MARK: - Paths

    static func safeRelative(_ name: String) -> String? {
        guard !name.isEmpty, name.utf8.count <= 300, !name.hasPrefix("/"), !name.contains("\0") else { return nil }
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return nil }
        return parts.joined(separator: "/")
    }

    private func userFile(_ name: String) throws -> URL {
        guard let safe = Self.safeRelative(name) else { throw TVHostFailure("invalid plugin file name") }
        let url = filesDir.appendingPathComponent(safe).standardizedFileURL
        let base = filesDir.standardizedFileURL.path
        guard url.path == base || url.path.hasPrefix(base + "/") else {
            throw TVHostFailure("invalid plugin file name")
        }
        return url
    }

    // MARK: - Entry

    func handle(op: String, json: String) throws -> String {
        guard plugin.valid, login?.active != false else { throw CancellationError() }
        if op == "module" {
            // qjs_shim 把 import 的说明符原样作为 json 传入（不是 JSON）。
            let name = json
            guard !name.isEmpty, let source = plugin.moduleSource(named: name) else {
                throw TVHostFailure("module not found: \(name.prefix(80))")
            }
            return source
        }
        let args = arguments(json)
        switch op {
        case "signInPrompt":
            login?.update(args)
            return "null"
        case "info":
            return try encode(["platform": "tvos", "arch": "arm64",
                               "dir": dataDir.path, "dataDir": dataDir.path, "pid": Int(getpid())])
        case "log":
            // Session scripts may include login values in log messages.
            if !plugin.sessionOnly { NSLog("[TVPlugin %@] log", plugin.id) }
            return "null"
        case "poll":
            return poll()
        case "timer":
            guard let id = (args["id"] as? NSNumber)?.intValue else { throw TVHostFailure("timer id") }
            let ms = max(0, (args["ms"] as? NSNumber)?.doubleValue ?? 0)
            let repeatTimer = args["repeat"] as? Bool ?? false
            let now = ProcessInfo.processInfo.systemUptime
            timers[id] = TimerState(due: now + ms / 1000, interval: max(ms, 1) / 1000, repeats: repeatTimer)
            return "null"
        case "clearTimer":
            if let id = (args["id"] as? NSNumber)?.intValue { timers.removeValue(forKey: id) }
            return "null"
        case "storage.get":
            let key = args["key"] as? String ?? ""
            return try encode(storage[key] ?? NSNull())
        case "storage.set":
            let key = args["key"] as? String ?? ""
            storage[key] = args["value"] ?? NSNull()
            try plugin.update(storage)
            return "null"
        case "storage.remove":
            storage.removeValue(forKey: args["key"] as? String ?? "")
            try plugin.update(storage)
            return "null"
        case "files.write":
            let url = try userFile(args["name"] as? String ?? "")
            let data: Data
            if let text = args["text"] as? String {
                data = Data(text.utf8)
            } else if let b64 = args["base64"] as? String, let decoded = Data(base64Encoded: b64) {
                data = decoded
            } else {
                throw TVHostFailure("files.write needs text or base64 data")
            }
            guard data.count <= 32 << 20 else { throw TVHostFailure("plugin file is too large") }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try data.write(to: url, options: [])
            return try encode(url.absoluteString)
        case "files.read":
            let url = try userFile(args["name"] as? String ?? "")
            guard FileManager.default.fileExists(atPath: url.path) else { return "null" }
            guard let data = try? Data(contentsOf: url), data.count <= 64 << 20 else { return "null" }
            if args["as"] as? String == "text" {
                return try encode(String(decoding: data, as: UTF8.self))
            }
            return try encode(data.base64EncodedString())
        case "files.url":
            let url = try userFile(args["name"] as? String ?? "")
            guard FileManager.default.fileExists(atPath: url.path) else { return "null" }
            return try encode(url.absoluteString)
        case "files.remove":
            let url = try userFile(args["name"] as? String ?? "")
            try? FileManager.default.removeItem(at: url)
            return "null"
        case "setting":
            let key = args["key"] as? String ?? ""
            return try encode(settings[key] ?? "")
        case "language":
            return try encode("zh-CN")
        case "t":
            return try encode(args["text"] as? String ?? "")
        case "aesEcbEncrypt":
            guard let rawKey = args["key"] as? String, let text = args["text"] as? String else {
                throw TVHostFailure("Invalid encryption arguments")
            }
            let key = Array(rawKey.utf8), input = Array(text.utf8)
            guard [16,24,32].contains(key.count) else { throw TVHostFailure("Invalid AES key length") }
            let capacity = input.count + kCCBlockSizeAES128
            var bytes = [UInt8](repeating:0,count:capacity)
            var written = 0
            let result = CCCrypt(CCOperation(kCCEncrypt),CCAlgorithm(kCCAlgorithmAES),
                                 CCOptions(kCCOptionECBMode | kCCOptionPKCS7Padding),
                                 key,key.count,nil,input,input.count,&bytes,capacity,&written)
            guard result == kCCSuccess else { throw TVHostFailure("AES operation failed") }
            return try encode(bytes.prefix(written).map { String(format:"%02x",$0) }.joined())
        case "md5":
            let text = args["text"] as? String ?? ""
            let digest = Insecure.MD5.hash(data: Data(text.utf8))
            return try encode(digest.map { String(format: "%02x", $0) }.joined())
        case "fetch":
            return try fetch(args)
        case "player.current":
            return "null"
        case "player.queue":
            return "{\"items\":[]}"
        case "player.control":
            throw TVHostFailure("playback control is not available to television plugins")
        case "cache.invalidate", "openURL", "ui.toast":
            return "null"
        default:
            throw TVHostFailure("unsupported host operation: \(op.prefix(40))")
        }
    }

    // MARK: - Timers

    private func poll() -> String {
        let now = ProcessInfo.processInfo.systemUptime
        if let next = timers.min(by: { $0.value.due < $1.value.due }) {
            if next.value.due <= now {
                if next.value.repeats {
                    timers[next.key]?.due = now + next.value.interval
                } else {
                    timers.removeValue(forKey: next.key)
                }
                return "fire \(next.key)"
            }
            let wait = max(1, Int((next.value.due - now) * 1000))
            return "wait \(wait)"
        }
        return "none"
    }

    // MARK: - Network

    private func allowed(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(), !host.isEmpty,
              url.user == nil, url.password == nil else { return false }
        return plugin.networkHosts.contains { pattern in
            let p = pattern.lowercased()
            if p.hasPrefix("*.") { return host.hasSuffix(String(p.dropFirst(1))) }
            return host == p
        }
    }

    private func fetch(_ args: [String: Any]) throws -> String {
        guard let raw = args["url"] as? String, raw.utf8.count <= 8192,
              let url = URL(string: raw), allowed(url) else {
            throw TVHostFailure("network access is not allowed for this URL")
        }
        var request = URLRequest(url: url)
        request.httpMethod = args["method"] as? String ?? "GET"
        request.timeoutInterval = 30
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.httpShouldHandleCookies = false
        if let headers = args["headers"] as? [[String]] {
            for pair in headers where pair.count == 2 {
                request.setValue(pair[1], forHTTPHeaderField: pair[0])
            }
        }
        if let b64 = args["bodyBase64"] as? String {
            request.httpBody = Data(base64Encoded: b64)
        } else if let body = args["body"] as? String {
            request.httpBody = Data(body.utf8)
        }

        let semaphore = DispatchSemaphore(value: 0)
        var responseData: Data?
        var response: URLResponse?
        var failure: Error?
        let task = session.dataTask(with: request) { data, resp, err in
            responseData = data
            response = resp
            failure = err
            semaphore.signal()
        }
        try plugin.start(task)
        if semaphore.wait(timeout: .now() + 130) == .timedOut {
            task.cancel()
            throw TVHostFailure("network request timed out")
        }
        if let failure {
            throw TVHostFailure("network request failed: \(failure.localizedDescription)")
        }
        if let final = response?.url, !allowed(final) {
            throw TVHostFailure("network redirect is not allowed")
        }
        let http = response as? HTTPURLResponse
        var headers: [[String]] = []
        if let all = http?.allHeaderFields {
            for (key, value) in all {
                if let key = key as? String, let value = value as? String { headers.append([key, value]) }
            }
        }
        let body = (responseData ?? Data()).base64EncodedString()
        return try encode([
            "status": http?.statusCode ?? 0,
            "statusText": http.map { HTTPURLResponse.localizedString(forStatusCode: $0.statusCode) } ?? "",
            "url": response?.url?.absoluteString ?? url.absoluteString,
            "redirected": (response?.url?.absoluteString ?? url.absoluteString) != url.absoluteString,
            "headers": headers,
            "body": body,
        ])
    }
}

/// Serialises plugin calls: the C bridge reaches the host through a single
/// process-wide pointer, and only one QuickJS call runs at a time.
enum TVPluginGate {
    static let lock = NSLock()
    nonisolated(unsafe) static var current: TVPluginHost?

    nonisolated(unsafe) static let callback: sonara_tv_host_fn = { op, json, len, error, outLen in
        guard let op, let host = TVPluginGate.current else {
            if let error { error.pointee = 1 }
            return strdup("plugin host is unavailable")
        }
        let name = String(cString: op)
        var payload = ""
        if let json, len > 0 {
            payload = String(decoding: UnsafeRawBufferPointer(start: json, count: len), as: UTF8.self)
        }
        do {
            let reply = try host.handle(op: name, json: payload)
            if let outLen { outLen.pointee = 0 }
            return strdup(reply)
        } catch let failure {
            if let error { error.pointee = 1 }
            if let outLen { outLen.pointee = 0 }
            let message = (failure as? LocalizedError)?.errorDescription ?? failure.localizedDescription
            return strdup(message)
        }
    }
}
