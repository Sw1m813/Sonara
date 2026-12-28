import Foundation
import CryptoKit
import ImageIO

/// Only opaque hashes and small JPEGs live in this app's purgeable cache.
/// Use index after a complete, successful scan, never for a partial page.
actor WatchCoverStore {
    private let root: URL?
    private let files = FileManager.default
    private let limit = 30 * 1024

    init(root: URL? = nil) {
        self.root = root ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
    }

    private func hash(_ value: String) -> String {
        let digits = Array("0123456789abcdef".utf8)
        return String(decoding: SHA256.hash(data: Data(value.utf8)).flatMap {
            [digits[Int($0 >> 4)], digits[Int($0 & 15)]]
        }, as: UTF8.self)
    }

    private func attributes(_ url: URL) -> [FileAttributeKey: Any]? {
        try? files.attributesOfItem(atPath: url.path)
    }

    private func folder(_ target: String, create: Bool = false) -> URL? {
        guard !target.isEmpty, var url = root, url.isFileURL else { return nil }
        if create { try? files.createDirectory(at: url, withIntermediateDirectories: true) }
        guard attributes(url)?[.type] as? FileAttributeType == .typeDirectory else { return nil }
        for part in ["SonaraAlbumCovers", "v1", hash(target)] {
            url.appendPathComponent(part, isDirectory: true)
            if create { try? files.createDirectory(at: url, withIntermediateDirectories: false) }
            // Never follow a link when looking up a cache directory.
            guard attributes(url)?[.type] as? FileAttributeType == .typeDirectory else { return nil }
        }
        return url
    }

    private func valid(_ image: Data) -> Bool {
        guard image.count <= limit, image.starts(with: [0xff, 0xd8, 0xff]),
              image.suffix(2) == Data([0xff, 0xd9]),
              let source = CGImageSourceCreateWithData(image as CFData, nil),
              CGImageSourceGetType(source) as String? == "public.jpeg",
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int,
              let height = info[kCGImagePropertyPixelHeight] as? Int else { return false }
        // The sender renders at 200px. Bound dimensions before any pixel decoding.
        return (1...1024).contains(width) && (1...1024).contains(height)
    }

    private func load(_ file: URL) -> Data? {
        guard let attrs = attributes(file), attrs[.type] as? FileAttributeType == .typeRegular,
              let size = attrs[.size] as? Int, (1...limit).contains(size),
              let data = try? Data(contentsOf: file), valid(data) else { return nil }
        return data
    }

    func index(target: String, ids: [String]) -> Set<String> {
        guard let dir = folder(target),
              let names = try? files.contentsOfDirectory(atPath: dir.path) else { return [] }
        var expected: [String: String] = [:]
        for id in ids where !id.isEmpty && id.utf8.count <= 128 { expected[hash(id) + ".jpg"] = id }
        var hits = Set<String>()
        for name in names {
            if Task.isCancelled { break }
            let file = dir.appendingPathComponent(name, isDirectory: false)
            if let id = expected[name] {
                if load(file) != nil { hits.insert(id) }
            } else if name.utf8.count == 68, name.hasSuffix(".jpg"),
                      name.dropLast(4).allSatisfy({ $0.isASCII && $0.isHexDigit && !$0.isUppercase }),
                      attributes(file)?[.type] as? FileAttributeType == .typeRegular {
                try? files.removeItem(at: file)
            }
        }
        return hits
    }

    func read(target: String, ids: [String]) -> [String: Data] {
        guard let dir = folder(target) else { return [:] }
        var images: [String: Data] = [:]
        for id in ids where !id.isEmpty && id.utf8.count <= 128 && images[id] == nil {
            if Task.isCancelled { break }
            images[id] = load(dir.appendingPathComponent(hash(id) + ".jpg", isDirectory: false))
        }
        return images
    }

    func stale(target: String, ids: [String]) -> Set<String> {
        guard let dir = folder(target) else { return [] }
        let cutoff = Date().addingTimeInterval(-7 * 86_400)
        return Set(ids.filter { id in
            guard !id.isEmpty, id.utf8.count <= 128,
                  let attrs = attributes(dir.appendingPathComponent(hash(id) + ".jpg", isDirectory: false)),
                  attrs[.type] as? FileAttributeType == .typeRegular,
                  let date = attrs[.modificationDate] as? Date else { return false }
            return date < cutoff
        })
    }

    func save(target: String, images: [String: Data]) -> Set<String> {
        guard !images.isEmpty, let dir = folder(target, create: true),
              var available = try? dir.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
        else { return [] }
        var saved = Set<String>()
        for (id, image) in images {
            if Task.isCancelled || available < 32 * 1024 * 1024 + limit { break }
            guard !id.isEmpty, id.utf8.count <= 128, valid(image) else { continue }
            let file = dir.appendingPathComponent(hash(id) + ".jpg", isDirectory: false)
            if let attrs = attributes(file), attrs[.type] as? FileAttributeType != .typeRegular { continue }
            do {
                try image.write(to: file, options: .atomic)
                available -= image.count
                saved.insert(id)
            } catch { continue }
        }
        return saved
    }
}

/// The phone resolves these opaque album IDs against the current player.
/// The watch never names a URL or a file on the phone.
struct WatchCoverManifest: Codable, Sendable {
    let target: String
    let entries: [String: String]

    static func validRevision(_ value: String) -> Bool {
        value.isEmpty || (value.utf8.count == 12 && value.utf8.allSatisfy {
            (48...57).contains($0) || (97...102).contains($0)
        })
    }

    private var valid: Bool {
        (target == "local" || (target.hasPrefix("peer:") && target.count > 5 && target.utf8.count <= 256))
        && (1...200).contains(entries.count) && entries.allSatisfy { id, revision in
            (1...128).contains(id.utf8.count) && Self.validRevision(revision) &&
                id.utf8.allSatisfy { byte in
                    (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte) ||
                        byte == 45 || byte == 95
                }
        }
    }

    func encode() throws -> Data {
        guard valid else { throw CocoaError(.coderInvalidValue) }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let packet = try encoder.encode(self)
        guard packet.count < 45 * 1024 else { throw CocoaError(.coderInvalidValue) }
        return packet
    }

    static func decode(_ data: Data) -> Self? {
        guard data.count < 45 * 1024, data.starts(with: "bplist00".utf8),
              let request = try? PropertyListDecoder().decode(Self.self, from: data),
              request.valid else { return nil }
        return request
    }

    // Keep an older phone's existing cache keys. A revised cover gets a new
    // slot even when a delayed file from the previous sync arrives later.
    static func key(_ id: String, _ revision: String?) -> String {
        guard let revision, !revision.isEmpty else { return id }
        return "@" + SHA256.hash(data: Data((id + "/" + revision).utf8))
            .map { String(format: "%02x", $0) }.joined()
    }
}

struct WatchCoverParcel: Codable, Sendable {
    let target: String
    let entries: [String: String]
    let images: [String: Data]

    private var valid: Bool {
        images.count <= 32 && Set(images.keys) == Set(entries.keys) &&
            (try? WatchCoverManifest(target: target, entries: entries).encode()) != nil &&
            images.values.allSatisfy { (1...30 * 1024).contains($0.count) }
    }

    func encode() throws -> Data {
        guard valid else { throw CocoaError(.coderInvalidValue) }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let packet = try encoder.encode(self)
        guard packet.count <= 1024 * 1024 else { throw CocoaError(.coderInvalidValue) }
        return packet
    }

    static func decode(_ data: Data) -> Self? {
        guard data.count <= 1024 * 1024, data.starts(with: "bplist00".utf8),
              let file = try? PropertyListDecoder().decode(Self.self, from: data),
              file.valid else { return nil }
        return file
    }
}

extension WatchCoverStore {
    func receive(_ data: Data) -> (WatchCoverParcel, Set<String>)? {
        guard let parcel = WatchCoverParcel.decode(data) else { return nil }
        var images = [String: Data]()
        for (id, bytes) in parcel.images {
            images[WatchCoverManifest.key(id, parcel.entries[id])] = bytes
        }
        return (parcel, save(target: parcel.target, images: images))
    }
}
