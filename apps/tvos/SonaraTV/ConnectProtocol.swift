// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Darwin

// Mirrors packages/ypm_extensions_core/lib/connect/protocol.dart (Connect v1).
typealias ConnectJSON = [String: Any]

struct ConnectFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct RawFormatRejected: LocalizedError {
    var errorDescription: String? { "来源设备无法提供可独立解码的原始音频。" }
}

enum ConnectHello {
    // pluginDirect announces L1 handoff support: the television opens a URL
    // supplied by the source instead of receiving decoded PCM from it.
    static let capabilities = ["l3Stream", "artworkProxy", "lyricsProxy", "pluginRelay", "pluginDirect", "rawPush", "tvPlugin"]

    static func canRelayPlugins(_ hello: ConnectJSON) -> Bool {
        guard let features = hello["capabilities"] as? [String] else { return false }
        return features.contains("pluginRelay") && features.contains("l3Stream")
    }
}

// Mirrors discovery.dart. A beacon is a hint, never a trusted pairing record.
struct NearbySource: Identifiable, Equatable {
    let id: String
    let name: String
    let host: String
    let port: Int
    let pin: String

    static let packetLimit = 2048
    private struct Beacon: Decodable {
        let svc, id, name, fp: String
        let pv, port: Int
    }

    static func parse(_ packet: Data, sender: String) -> NearbySource? {
        // The sender uses IPv4 UDP. Ignore both host and hosts in the payload.
        let prefix = "YPMC1:".utf8
        var address = in_addr()
        guard packet.count <= packetLimit, packet.starts(with: prefix),
              inet_pton(AF_INET, sender, &address) == 1,
              !sender.hasPrefix("127."), !sender.hasPrefix("169.254."),
              let beacon = try? JSONDecoder().decode(Beacon.self, from: packet.dropFirst(prefix.count)),
              beacon.svc == "_ypmconnect._tcp", beacon.pv == 1,
              ConnectAddress(host: sender, port: beacon.port).valid,
              (1...128).contains(beacon.id.utf8.count),
              beacon.id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }),
              beacon.fp.utf8.count == 64, beacon.fp.allSatisfy({ $0.isASCII && $0.isHexDigit }),
              beacon.name.utf8.count <= 160,
              beacon.name.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil,
              !beacon.name.contains("/"), !beacon.name.contains("\\") else { return nil }
        let name = beacon.name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        return NearbySource(id: beacon.id, name: name, host: sender, port: beacon.port,
                            pin: beacon.fp.lowercased())
    }
}

struct ConnectAddress: Codable {
    let host: String
    let port: Int

    var valid: Bool {
        guard (1...65535).contains(port), (1...253).contains(host.utf8.count),
              !host.utf8.contains(0) else { return false }
        var ipv4 = in_addr()
        if inet_pton(AF_INET, host, &ipv4) == 1 {
            let ip = UInt32(bigEndian: ipv4.s_addr)
            return ip >> 24 == 10 || ip >> 20 == 0xac1 || ip >> 16 == 0xc0a8 ||
                ip >> 16 == 0xa9fe || ip == 0x7f000001
        }
        var ipv6 = in6_addr()
        if inet_pton(AF_INET6, host, &ipv6) == 1 {
            return withUnsafeBytes(of: ipv6) {
                $0[0] & 0xfe == 0xfc || ($0[0] == 0xfe && $0[1] & 0xc0 == 0x80)
            }
        }
        return host.lowercased().hasSuffix(".local") &&
            host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy {
                (1...63).contains($0.utf8.count) && $0.first != "-" && $0.last != "-" &&
                    $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
            }
    }

    func request(_ path: String, token: String? = nil) throws -> URLRequest {
        guard valid else { throw ConnectFailure("请输入局域网地址和有效端口") }
        var url = URLComponents()
        url.scheme = path == "/ws" ? "wss" : "https"
        url.host = host.contains(":") ? "[\(host)]" : host
        url.port = port
        url.path = path
        guard let address = url.url else { throw URLError(.badURL) }
        var request = URLRequest(url: address)
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        return request
    }
}

struct ConnectInvitation {
    let addresses: [ConnectAddress]
    let id: String
    let name: String
    let pin: String
    let code: String

    static func validCode(_ code: String) -> Bool {
        code.utf8.count == 6 && code.utf8.allSatisfy { (48...57).contains($0) }
    }

    init(link: String) throws {
        let invalid = ConnectFailure("配对链接无效，请从 Sonara Connect 重新复制")
        guard link.utf8.count <= 4096,
              let url = URLComponents(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme == "ypmconnect", url.host == "v1", let fields = url.queryItems else { throw invalid }
        var values: [String: String] = [:]
        for field in fields {
            guard let value = field.value, values[field.name] == nil else { throw invalid }
            values[field.name] = value
        }
        guard let port = Int(values["port"] ?? ""), let hosts = values["hosts"],
              let fp = values["fp"], fp.utf8.count == 64, fp.allSatisfy(\.isHexDigit),
              let code = values["code"], Self.validCode(code),
              let id = values["id"], (1...128).contains(id.utf8.count) else { throw invalid }
        addresses = hosts.split(separator: ",").map { ConnectAddress(host: String($0), port: port) }
            .filter(\.valid)
        guard !addresses.isEmpty else { throw invalid }
        self.id = id
        let label = (values["name"] ?? "").replacingOccurrences(of: "+", with: " ")
            .components(separatedBy: .controlCharacters.union(.newlines)).joined()
            .trimmingCharacters(in: .whitespaces)
        name = label.isEmpty ? "iPhone" : String(label.prefix(64))
        pin = fp.lowercased()
        self.code = code
    }
}

enum ConnectCommand: Equatable {
    case play, pause, toggle, next, previous, seek(Double), select(Int)

    init?(_ payload: ConnectJSON) {
        switch payload["action"] as? String {
        case "play": self = .play
        case "pause": self = .pause
        case "toggle": self = .toggle
        case "next": self = .next
        case "prev": self = .previous
        case "seek":
            guard let seconds = (payload["value"] as? NSNumber)?.doubleValue,
                  (0...864000).contains(seconds) else { return nil }
            self = .seek(seconds)
        case "playQueueAt":
            guard let index = payload["index"] as? Int, index >= 0 else { return nil }
            self = .select(index)
        default: return nil
        }
    }
}

/// L1 direct playback route: an audio URL the source explicitly offers to the
/// television. The television loads it itself; the source never decodes it.
/// Only HTTPS is accepted so the URL cannot read local files or cleartext
/// loopback/link-local services. User info is rejected so credentials never
/// enter logs or the published queue.
struct DirectRoute: Hashable {
    let url: URL
    let mimeType: String
    let duration: Double

    static func parse(_ route: ConnectJSON, allowLocalFile: Bool = false) -> DirectRoute? {
        guard let raw = route["url"] as? String, raw.utf8.count <= 4096 else { return nil }
        let mime = ((route["mimeType"] as? String) ?? "").lowercased()
            .prefix { $0 != ";" }.trimmingCharacters(in: .whitespaces)
        let ms = (route["durationMs"] as? NSNumber)?.doubleValue ?? 0
        // Local plugin queues may point at files the plugin itself wrote into
        // its data directory (e.g. a decrypted Apple Music track). Only the
        // television creates these queues; they never arrive over Connect.
        if allowLocalFile, let url = URL(string: raw), url.isFileURL,
           url.host == nil || url.host?.isEmpty == true {
            return DirectRoute(url: url, mimeType: String(mime),
                               duration: min(864000, max(0, ms / 1000)))
        }
        guard let parts = URLComponents(string: raw), parts.scheme?.lowercased() == "https",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              (parts.port ?? 443) > 0, valid(host: host), let url = parts.url else { return nil }
        return DirectRoute(url: url, mimeType: String(mime),
                           duration: min(864000, max(0, ms / 1000)))
    }

    private static func valid(host: String) -> Bool {
        guard host.unicodeScalars.allSatisfy({ $0.isASCII }) else { return false }
        let bare = host.hasPrefix("[") && host.hasSuffix("]")
            ? String(host.dropFirst().dropLast()) : host
        var ipv4 = in_addr()
        if inet_pton(AF_INET, bare, &ipv4) == 1 {
            return ipv4Allowed(UInt32(bigEndian: ipv4.s_addr))
        }
        var ipv6 = in6_addr()
        if inet_pton(AF_INET6, bare, &ipv6) == 1 {
            var bytes = [UInt8](repeating: 0, count: 16)
            withUnsafeBytes(of: &ipv6) { bytes = Array($0.prefix(16)) }
            if bytes[0] == 0xff { return false } // multicast
            if bytes[0] == 0xfe && bytes[1] & 0xc0 == 0x80 { return false } // link-local
            // ::, ::1, IPv4-compatible and IPv4-mapped forms all sit in ::/96
            // or ::ffff:0:0/96; validate the embedded IPv4 with IPv4 rules.
            if bytes[0..<10].allSatisfy({ $0 == 0 }) {
                let ip = UInt32(bytes[12]) << 24 | UInt32(bytes[13]) << 16 |
                    UInt32(bytes[14]) << 8 | UInt32(bytes[15])
                return ipv4Allowed(ip)
            }
            return true
        }
        let lower = bare.lowercased()
        if lower == "localhost" || lower.hasSuffix(".localhost") { return false }
        // Numeric-looking hosts that are not valid literals (127.1,
        // 2130706433) can still resolve to loopback. Reject them.
        if bare.unicodeScalars.allSatisfy({ "0123456789.:".unicodeScalars.contains($0) }) { return false }
        let labels = bare.split(separator: ".", omittingEmptySubsequences: false)
        return !labels.isEmpty && labels.allSatisfy { label in
            (1...63).contains(label.utf8.count) && label.first != "-" && label.last != "-" &&
                label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
    }

    private static func ipv4Allowed(_ ip: UInt32) -> Bool {
        let first = ip >> 24
        // Loopback, link-local, "this network", multicast and reserved.
        return first != 0 && first != 127 && ip >> 16 != 0xa9fe && first < 224
    }
}

struct ConnectTrack: Identifiable, Hashable {
    let id: String
    let isLocal: Bool
    let sourceID: String
    let trackID: String
    let title: String
    let artist: String
    let album: String
    let duration: Double
    let streamID: String?
    let direct: DirectRoute?
    let localSongID: String?
    let hasLyrics: Bool
    let hasArtwork: Bool
    let mimeType: String
    let sessionID: UUID

    private(set) var rawPush: Bool

    func pcmFallback(for error: Error) -> Self? {
        guard rawPush, !isLocal, streamID != nil, error is RawFormatRejected else { return nil }
        var copy = self
        copy.rawPush = false
        return copy
    }

    var sourceLabel: String {
        if rawPush { return "原始音频推送 · TV 解码" }
        return isLocal ? "本地歌曲" : (sourceID == "plugin" ? "插件歌曲" : "插件 · \(sourceID)")
    }

    var metadata: ConnectJSON {
        ["trackId": trackID, "title": title, "artist": artist, "album": album, "sourceId": sourceID,
         "isLocal": isLocal, "durationMs": Int((duration * 1000).rounded())]
    }

    static func local(_ info: ConnectJSON) -> Bool {
        let source = info["sourceId"] as? String ?? ""
        // Early L3 senders omitted both fields for local files.
        return source == "local" || (info["isLocal"] as? Bool ?? source.isEmpty)
    }

    // Relay routes, including plugin relays, use opaque IDs at the paired
    // HTTPS origin. Never follow URLs or forward a supplied stream token.
    // Direct routes carry the explicit HTTPS URL the source offers for the
    // television to load itself. A track can carry either route or both.
    static func streamID(from path: String) -> String? {
        guard path.hasPrefix("/stream/") else { return nil }
        let stream = String(path.dropFirst("/stream/".count))
        guard (1...128).contains(stream.utf8.count), stream.allSatisfy({
            $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_")
        }) else { return nil }
        return stream
    }

    init?(info: ConnectJSON, route: ConnectJSON, sessionID: UUID) {
        self.init(info: info, l3: route, direct: nil, sessionID: sessionID)
    }

    init?(info: ConnectJSON, l3: ConnectJSON?, direct: DirectRoute?, sessionID: UUID, rawPush: Bool = false, localPlugin: Bool = false) {
        localSongID = localPlugin ? info["trackId"] as? String : nil
        var stream: String?
        if let l3 {
            guard let path = l3["streamPath"] as? String, let parsed = Self.streamID(from: path) else { return nil }
            stream = parsed
        }
        guard stream != nil || direct != nil else { return nil }
        streamID = stream
        self.direct = direct
        self.rawPush = rawPush && stream != nil && direct == nil
        hasLyrics = stream.map { l3?["lyricsPath"] as? String == "/lyrics/" + $0 } ?? false
        hasArtwork = stream.map { l3?["artworkPath"] as? String == "/artwork/" + $0 } ?? false
        mimeType = l3?["mimeType"] as? String ?? direct?.mimeType ?? ""
        self.sessionID = sessionID

        // Keep queue identity distinct from provider identity. Some sources
        // put a file path or a temporary signed URL in trackId or coverUrl.
        func identifier(_ key: String) -> String? {
            guard let value = info[key] as? String, (1...128).contains(value.utf8.count),
                  value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || ".-_".contains($0)) })
            else { return nil }
            return value
        }
        func label(_ key: String) -> String {
            guard let value = (info[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.contains("://"), !value.hasPrefix("/"),
                  !value.hasPrefix("~/"), !value.contains("\\"), !value.hasPrefix("file:") else { return "" }
            return String(value.prefix(256))
        }
        id = "tv-" + UUID().uuidString.lowercased()
        isLocal = Self.local(info)
        sourceID = isLocal ? "local" : (identifier("sourceId") ?? "plugin")
        trackID = isLocal ? id : (identifier("trackId") ?? id)
        let name = label("title")
        title = name.isEmpty ? (isLocal ? "本地歌曲" : "插件歌曲") : name
        artist = label("artist")
        album = label("album")
        let ms = (info["durationMs"] as? NSNumber)?.doubleValue ?? 0
        let routeMS = (l3?["durationMs"] as? NSNumber)?.doubleValue ?? 0
        let directMS = (direct?.duration ?? 0) * 1000
        let known = ms > 0 ? ms : (routeMS > 0 ? routeMS : directMS)
        duration = min(864000, max(0, known / 1000))
    }

    // The legacy HTTP plugin route requires source-side decoding. Never fall back to a compressed
    // source or a format hint from the queue for a missing HTTP Content-Type.
    func audioExtension(contentType: String?) throws -> String {
        let type = (contentType ?? (isLocal ? mimeType : "")).lowercased().prefix { $0 != ";" }
            .trimmingCharacters(in: .whitespaces)
        if !isLocal && !rawPush, type != "audio/wav" && type != "audio/x-wav" { throw failure(status: 422) }
        switch type {
        case "audio/mpeg", "audio/mp3": return "mp3"
        case "audio/wav", "audio/x-wav": return "wav"
        case "audio/flac", "audio/x-flac": return "flac"
        case "audio/mp4", "audio/x-m4a", "audio/m4a": return "m4a"
        case "audio/aac", "audio/x-aac": return "aac"
        case "audio/aiff", "audio/x-aiff": return "aiff"
        default: return "audio"
        }
    }

    // Connect normalizes plugin audio to a 44-byte PCM header, with no
    // metadata chunks. Match all fields against the actual transfer length.
    static func validatePluginPCM(_ header: Data, size: Int) throws {
        let invalid = ConnectFailure("来源设备返回的 PCM 音频不完整或格式错误，请重新接力。")
        guard header.count == 44, size > 44, size <= 256 << 20 else { throw invalid }
        let bytes = [UInt8](header)
        func u16(_ i: Int) -> Int { Int(bytes[i]) | Int(bytes[i + 1]) << 8 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
        let channels = u16(22)
        guard bytes[0..<4].elementsEqual("RIFF".utf8), u32(4) == size - 8,
              bytes[8..<16].elementsEqual("WAVEfmt ".utf8), u32(16) == 16,
              u16(20) == 1, (1...2).contains(channels), u32(24) == 48_000,
              u32(28) == 96_000 * channels, u16(32) == 2 * channels, u16(34) == 16,
              bytes[36..<40].elementsEqual("data".utf8), u32(40) == size - 44,
              (size - 44).isMultiple(of: channels * 2) else { throw invalid }
    }

    func failure(status: Int, relayError: String? = nil) -> ConnectFailure {
        if status == 401 {
            return ConnectFailure(isLocal ? "连接授权已失效，请重新配对。"
                : "请检查来源设备上的插件是否已启用、配对是否有效，再重新接力。")
        }
        if status == 413 { return ConnectFailure("音频文件或解码后的 PCM 超过 256 MB，请选择较短的歌曲。") }
        guard !isLocal else { return ConnectFailure("文件不可用，请在来源设备上重新接力。") }
        switch status {
        case 403: return ConnectFailure("来源设备未允许访问插件的本机音频服务。请确认插件有运行辅助程序的权限，再重新加载插件。")
        case 404, 410: return ConnectFailure("插件歌曲的接力已过期，请在来源设备上重新接力。")
        case 415:
            // Only display our own text, including for old or unknown senders.
            if let code = relayError, code.hasPrefix("trackExtension-"),
               code.utf8.count == 23, code.suffix(8).allSatisfy({ $0.isASCII && $0.isHexDigit }),
               let value = UInt32(code.suffix(8), radix: 16) {
                let bytes = withUnsafeBytes(of: value.bigEndian) { Array($0) }
                let name = bytes.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) }
                    ? String(decoding: bytes, as: UTF8.self) : "0x" + String(code.suffix(8))
                return ConnectFailure("音轨片段（traf）不支持扩展「\(name)」，无法接力。")
            }
            switch relayError {
            case "source":
                return ConnectFailure("来源设备无法使用插件提供的地址或响应。请检查插件的音源设置。")
            case "file":
                return ConnectFailure("来源设备找不到可用的音频文件。请在来源设备上重新选曲。")
            case "playlist":
                return ConnectFailure("插件返回的是流媒体播放列表，当前接力需要完整音频文件。")
            case "protected":
                return ConnectFailure("插件报告音频受保护，无法转为 PCM 接力。请在获授权的播放器中播放。")
            case "segmentType":
                return ConnectFailure("分段类型标记（styp）缺少可用的初始化信息。请提供完整音频文件。")
            case "segmentIndex":
                return ConnectFailure("分段索引（sidx）的位置不受支持。")
            case "fragmentLayout":
                return ConnectFailure("分段音频的初始化信息和片段排列不匹配。")
            case "movieExtension":
                return ConnectFailure("初始化信息（mvex）含有暂不支持的扩展。")
            case "trackExtension":
                return ConnectFailure("音轨片段（traf）含有暂不支持的扩展。")
            case "sampleGroup":
                return ConnectFailure("音轨片段使用了暂不支持的采样分组（sgpd 或 sbgp）。")
            case "fragment":
                return ConnectFailure("分段音频包含不支持的扩展，无法接力。")
            case "unsupported":
                return ConnectFailure("电视没有可用的直连地址，来源设备也无法将这个音源转为 PCM。请尝试其他音质或音源。")
            case "container":
                return ConnectFailure("音频未通过格式检查，文件可能不完整或格式不受支持。请换用可播放的本地文件。")
            case "decoder":
                return ConnectFailure("来源设备的解码器无法读取这首歌。请在来源设备上检查文件或选择其他音质。")
            case "pcm":
                return ConnectFailure("来源设备输出的 PCM 音频不完整或格式错误。请更新来源设备上的 Sonara。")
            default:
                return ConnectFailure("此音源无法接力。请换用电视可直接播放的音源，或在来源设备上选择可解码的音频文件。")
            }
        case 422: return ConnectFailure("收到的音频格式不符。请更新来源设备上的 Sonara，使用支持 48 kHz、16 位 PCM 的版本。")
        case 429: return ConnectFailure("插件请求过多，请稍后重试。")
        case 504: return ConnectFailure("来源设备获取或解码歌曲超时，请稍后重试。")
        case 502:
            switch relayError {
            case "source": return ConnectFailure("插件未能解析歌曲。请在来源设备上确认此曲可以播放。")
            case "denied": return ConnectFailure("音源拒绝访问。请检查来源设备上的登录状态和播放权限。")
            case "fetch": return ConnectFailure("来源设备下载音频失败或只收到部分内容。")
            case "decoder", "pcm": return ConnectFailure("来源设备转换音频失败。请更换音质后重试。")
            default: return ConnectFailure("来源设备获取或处理歌曲失败。请在来源设备上检查播放情况。")
            }
        default: return ConnectFailure("来源设备未能提供歌曲（HTTP \(status)）。")
        }
    }
}

struct ConnectQueue {
    let tracks: [ConnectTrack]
    let index: Int
    let position: Double
    let playing: Bool
    let id: String
    let sessionID: UUID
    let localPlugin: Bool
    let omittedPlugins: Int
    var pluginCount: Int { tracks.filter { !$0.isLocal }.count }
    /// Tracks whose URL the television loads itself (L1 direct playback).
    var directCount: Int { tracks.filter { $0.direct != nil }.count }
    // ACK describes the selected route, even when a mixed queue also offers L3.
    var handoffTier: String { tracks[index].rawPush ? "RAW" : (tracks[index].direct == nil ? "L3" : "L1") }
    private let received = ProcessInfo.processInfo.systemUptime
    private let initialAge: Double

    // The sender's HandoffGuard expires 30 s after creating its snapshot.
    // Leave time for starting I/O and returning the acknowledgment.
    var age: Double { initialAge + max(0, ProcessInfo.processInfo.systemUptime - received) }

    func startPosition(elapsed: Double, duration: Double) throws -> Double {
        guard elapsed < 25 else { throw ConnectFailure("接力超时，请检查网络和两台设备的时间后重试。") }
        // A fresh selection has not started on the host. Decoding and
        // transferring its PCM must not skip the opening of the song.
        let target = position + (playing && position > 0 ? elapsed : 0)
        guard target < duration else { throw ConnectFailure("歌曲已结束，请重新接力当前队列。") }
        return target
    }

    init(payload: ConnectJSON, sessionID: UUID, supportsPluginRelay: Bool = false, supportsRawPush: Bool = false, localPlugin: Bool = false) throws {
        self.localPlugin = localPlugin
        let unplayable = ConnectFailure("当前歌曲没有可用的接力音频，请选择队列前 200 首中的可播放歌曲。")
        guard let handoff = payload["handoffId"] as? String, (1...128).contains(handoff.utf8.count),
              let snapshot = payload["snapshot"] as? ConnectJSON,
              let selected = snapshot["queueIndex"] as? Int, (0..<200).contains(selected) else { throw unplayable }
        // L3 relay routes (source decodes) and L1 direct routes (television
        // opens the URL itself) are both optional. A track may carry either
        // or both; the player prefers the direct route when it loads it.
        var routes: [Int: ConnectJSON] = [:]
        for route in (payload["l3Tracks"] as? [ConnectJSON] ?? []).prefix(200) {
            guard let i = route["queueIndex"] as? Int, (0..<200).contains(i),
                  let path = route["streamPath"] as? String,
                  ConnectTrack.streamID(from: path) != nil else { continue }
            routes[i] = route
        }
        if routes[selected] == nil, let path = payload["l3StreamPath"] as? String,
           ConnectTrack.streamID(from: path) != nil {
            routes[selected] = ["streamPath": path, "lyricsPath": payload["l3LyricsPath"] as? String ?? "", "artworkPath": payload["l3ArtworkPath"] as? String ?? ""]
        }
        var direct: [Int: DirectRoute] = [:]
        for route in (payload["l1Tracks"] as? [ConnectJSON] ?? []).prefix(200) {
            guard let i = route["queueIndex"] as? Int, (0..<200).contains(i),
                  let parsed = DirectRoute.parse(route, allowLocalFile: localPlugin) else { continue }
            direct[i] = parsed
        }
        let queue = snapshot["queue"] as? [ConnectJSON] ?? []
        var result: [ConnectTrack] = []
        var current: Int?
        for i in Set(routes.keys).union(direct.keys).sorted() where (0..<200).contains(i) {
            let info = queue.indices.contains(i) ? queue[i] : (i == selected ? snapshot["currentTrack"] as? ConnectJSON : nil)
            guard let info,
                  let track = ConnectTrack(info: info, l3: routes[i], direct: direct[i],
                                           sessionID: sessionID, rawPush: supportsRawPush && payload["rawPush"] as? Bool == true, localPlugin:localPlugin) else { continue }
            if i == selected { current = result.count }
            result.append(track)
        }
        guard let current else {
            let info = queue.indices.contains(selected) ? queue[selected] : snapshot["currentTrack"] as? ConnectJSON
            if let info, !ConnectTrack.local(info) {
                throw ConnectFailure(supportsPluginRelay
                    ? "此插件歌曲没有可用的接力音频，请在来源设备上检查播放权限或更换音源。"
                    : "请更新来源设备上的 Sonara 并确认解码器可用，或选择本地歌曲。")
            }
            throw unplayable
        }
        omittedPlugins = max(0, queue.prefix(200).filter { !ConnectTrack.local($0) }.count
                             - result.filter { !$0.isLocal }.count)
        self.id = handoff
        self.sessionID = sessionID
        tracks = result
        index = current
        playing = snapshot["playing"] as? Bool ?? true
        let captured = (snapshot["positionCapturedAtMs"] as? NSNumber)?.doubleValue ?? 0
        initialAge = captured > 0 ? max(0, Date().timeIntervalSince1970 - captured / 1000) : 0
        let elapsed = ((snapshot["positionMs"] as? NSNumber)?.doubleValue ?? 0) / 1000
        position = min(result[current].duration > 0 ? result[current].duration : 864000, max(0, elapsed))
    }
}
