import ImageIO
import SwiftUI

@MainActor
final class ArtworkCache {
    static let shared = ArtworkCache()
    private let memory = NSCache<NSString, UIImage>()
    private var work: [String: Task<UIImage?, Never>] = [:]

    init() { memory.totalCostLimit = 48 << 20 }

    func clear() { memory.removeAllObjects() }

    func load(_ cover: String, width: Int, store: SonaraStore) async -> UIImage? {
        guard !cover.isEmpty else { return nil }
        let dimension = width <= 200 ? 200 : width <= 520 ? 520 : width <= 1200 ? 1200 : 2400
        let key = "\(dimension)/\(cover)"
        if let cached = memory.object(forKey: key as NSString) { return cached }
        if let task = work[key] { return await task.value }
        let task = Task<UIImage?, Never> {
            let remote = cover.hasPrefix("https://") || cover.hasPrefix("http://")
            let background = cover.hasPrefix("sonara-background:")
            let bytes: Data?
            if background {
                let part = String(cover.split(separator: ":").last ?? "")
                bytes = await store.artworkData(part, width: dimension, wallpaper: true)
            } else {
                bytes = remote ? await store.artworkData(cover, width: dimension) : nil
            }
            let image = await Task.detached(priority: .userInitiated) { () -> UIImage? in
                let source: CGImageSource?
                if let bytes {
                    source = CGImageSourceCreateWithData(bytes as CFData, nil)
                } else if !remote && !background {
                    let url = cover.hasPrefix("file://") ? URL(string: cover) : URL(fileURLWithPath: cover)
                    guard let resolved = url?.resolvingSymlinksInPath(), resolved.isFileURL,
                          resolved.path.hasPrefix(URL.homeDirectory.resolvingSymlinksInPath().path + "/") else { return nil }
                    source = CGImageSourceCreateWithURL(resolved as CFURL, nil)
                } else {
                    return nil
                }
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: dimension,
                    kCGImageSourceShouldCacheImmediately: true
                ]
                guard let source, let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
                return UIImage(cgImage: cg)
            }.value
            if let image, let cg = image.cgImage {
                memory.setObject(image, forKey: key as NSString, cost: cg.bytesPerRow * cg.height)
            }
            return image
        }
        work[key] = task
        let result = await task.value
        work[key] = nil
        return result
    }
}

struct Artwork: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.displayScale) private var scale
    let cover: String
    var size: CGFloat
    var radius: CGFloat = 9
    var seed = ""
    var symbol = "music.note"
    @State private var artwork: UIImage?
    @State private var source = ""

    var body: some View {
        ZStack {
            if source == cover, let artwork {
                Image(uiImage: artwork).resizable().scaledToFill()
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(.primary.opacity(0.06), lineWidth: 0.5)
        }
        .task(id: cover) {
            let image = await ArtworkCache.shared.load(cover, width: Int(size * scale), store: store)
            guard !Task.isCancelled else { return }
            source = cover
            artwork = image
        }
        .accessibilityHidden(true)
    }

    private var placeholder: some View {
        let palettes: [(Color, Color)] = [
            (.indigo, .cyan), (.teal, .blue), (.purple, .pink), (.orange, .pink),
            (.cyan, .indigo), (.mint, .teal), (.pink, .indigo)
        ]
        let hash = seed.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) & 0x7fffffff }
        let colors = palettes[hash % palettes.count]
        return ZStack {
            LinearGradient(colors: [colors.0, colors.1], startPoint: .topLeading, endPoint: .bottomTrailing)
            if symbol == "music.note" && size >= 84 {
                ForEach(0..<6, id: \.self) { i in
                    Circle().stroke(.white.opacity(0.15), lineWidth: size * 0.003)
                        .padding(size * (0.054 + 0.027 * CGFloat(i)))
                }
            }
            Image(systemName: symbol).font(.system(size: max(10, size * 0.38), weight: .semibold))
                .foregroundStyle(.white.opacity(0.93))
        }
    }
}
