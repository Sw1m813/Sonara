// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import CryptoKit
import zlib

/// One bounded, ordered ZIP transfer per connection. Discarded on disconnect.
struct TVArchiveTransfer {
    let id: String
    let size: Int
    private(set) var bytes = Data()

    mutating func append(_ payload: ConnectJSON) -> Bool {
        guard size > 0, size <= 50 << 20, payload["length"] as? Int == size,
              payload["offset"] as? Int == bytes.count,
              let text = payload["bytes"] as? String, text.utf8.count <= 256 << 10,
              let part = Data(base64Encoded: text), !part.isEmpty, part.count <= size - bytes.count else { return false }
        bytes.append(part)
        return true
    }

    func verified(_ offer: ConnectJSON) -> Bool {
        guard size == bytes.count, offer["zipLength"] as? Int == size else { return false }
        let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        return offer["zipSHA256"] as? String == hash
    }
}

/// Read ordinary single-volume ZIPs in memory. Never extract paths to the filesystem.
/// Retain the original bytes, including directory records, binary resources and comments.
struct TVArchive {
    let bytes: Data
    let root: String
    let manifest: String
    let modules: [String:String]

    init(_ data: Data, offer: ConnectJSON) throws {
        let invalid = ConnectFailure("ZIP 损坏、格式不受支持或内容超过限制。")
        guard (22...50 << 20).contains(data.count) else { throw invalid }
        func u16(_ i: Int) -> Int { Int(data[i]) | (Int(data[i+1]) << 8) }
        func u32(_ i: Int) -> Int { u16(i) | (u16(i+2) << 16) }
        guard let end = stride(from: data.count-22, through: max(0,data.count-65557), by: -1).first(where: {
            u32($0) == 0x06054b50 && $0 + 22 + u16($0+20) == data.count
        }), u32(end+4) == 0, u16(end+8) == u16(end+10), (1...5000).contains(u16(end+10)) else { throw invalid }
        let central = u32(end+16)
        guard central + u32(end+12) == end else { throw invalid }
        var cursor = central
        var total = 0
        var paths = Set<String>()
        var scripts = [String:String]()
        for _ in 0..<u16(end+10) {
            guard cursor+46 <= end, u32(cursor) == 0x02014b50, u16(cursor+8) & 1 == 0 else { throw invalid }
            let method = u16(cursor+10), crc = u32(cursor+16)
            let packed = u32(cursor+20), length = u32(cursor+24)
            let n = u16(cursor+28), local = u32(cursor+42)
            let nameStart = cursor+46
            cursor = nameStart + n + u16(cursor+30) + u16(cursor+32)
            total += length
            guard cursor <= end, total <= 200 << 20, local+30 <= central,
                  u32(local) == 0x04034b50, u16(local+8) == method, u16(local+26) == n,
                  let name = String(data:data[nameStart..<nameStart+n], encoding:.utf8),
                  !name.contains("\\"), !name.contains("\0"), paths.insert(name).inserted,
                  TVPlugin.safePath(name.hasSuffix("/") ? String(name.dropLast()) : name) else { throw invalid }
            let start = local + 30 + n + u16(local+28)
            guard start+packed <= central, data[(local+30)..<(local+30+n)] == data[nameStart..<(nameStart+n)] else { throw invalid }
            let input = data.subdata(in:start..<start+packed)
            let output: Data
            switch method {
            case 0:
                guard packed == length else { throw invalid }
                output = input
            case 8:
                var stream = z_stream()
                guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw invalid }
                defer { inflateEnd(&stream) }
                var buffer = Data(count:length+1)
                let result = input.withUnsafeBytes { src in
                    buffer.withUnsafeMutableBytes { dst in
                        stream.next_in = UnsafeMutablePointer(mutating:src.bindMemory(to:Bytef.self).baseAddress)
                        stream.avail_in = uInt(packed)
                        stream.next_out = dst.bindMemory(to:Bytef.self).baseAddress
                        stream.avail_out = uInt(length+1)
                        return inflate(&stream,Z_FINISH)
                    }
                }
                guard result == Z_STREAM_END, stream.total_out == length, stream.total_in == packed else { throw invalid }
                buffer.removeLast()
                output = buffer
            default: throw invalid
            }
            let actual = output.withUnsafeBytes { crc32(0,$0.bindMemory(to:Bytef.self).baseAddress,uInt(length)) }
            guard actual == crc else { throw invalid }
            if name.hasSuffix(".js") || name.hasSuffix(".mjs") || name.hasSuffix(".json") {
                if let text = String(data:output,encoding:.utf8) { scripts[name] = text }
            }
        }
        let candidates = scripts.keys.filter { $0 == "plugin.json" || $0.hasSuffix("/plugin.json") }
        guard cursor == end, let path = candidates.sorted(by: {
            ($0.split(separator:"/").count,$0) < ($1.split(separator:"/").count,$1)
        }).first, let manifest = scripts[path],
              let object = try JSONSerialization.jsonObject(with: Data(manifest.utf8)) as? ConnectJSON,
              let identifier = object["id"] as? String, identifier == offer["id"] as? String,
              (object["main"] as? String ?? "index.js") == offer["main"] as? String else { throw invalid }
        let prefix = String(path.dropLast("plugin.json".count))
        var modules = [String:String]()
        for (name,text) in scripts where name.hasPrefix(prefix) && name != path {
            modules[String(name.dropFirst(prefix.count))] = text
        }
        self.root = prefix
        self.bytes = data
        self.manifest = manifest
        self.modules = modules
    }
}
