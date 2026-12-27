import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

extension Appearance {
    var hasBackdrop: Bool {
        wallpaper != nil || lightImage != 0 || darkImage != 0 || !backGradient.isEmpty || !lightGradient.isEmpty
    }
    var hasPlayerBackdrop: Bool {
        lyricWallpaper != nil || lyricImage != 0
    }

    func backdropSource(lyrics: Bool, dark: Bool) -> String {
        if lyrics {
            if let lyricWallpaper { return lyricWallpaper }
            return lyricImage == 0 ? "" : "sonara-background:\(lyricImage):lyrics"
        }
        if let wallpaper { return wallpaper }
        guard lightImage != 0 || darkImage != 0 else { return "" }
        return "sonara-background:\(lightImage):\(darkImage):\(dark ? "dark" : "light")"
    }
}

struct ThemedBackground: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var bitmap: UIImage?
    @State private var loadedID = ""
    var lyrics = false

    var body: some View {
        let theme = store.appearance
        let dark = scheme == .dark || lyrics
        let source = theme.backdropSource(lyrics: lyrics, dark: dark)
        let overlay = lyrics ? theme.lyricShade : theme.shade
        let shade = opaque || contrast == .increased ? max(overlay, 0.72) : overlay
        let blur = theme.reducedBlur ? 0 : (lyrics ? theme.lyricBlurRadius : theme.blurRadius)
        let colors = (!dark && !theme.lightGradient.isEmpty ? theme.lightGradient : theme.backGradient)
        GeometryReader { geo in
            ZStack {
                if !lyrics && colors.count > 1 {
                    LinearGradient(colors: colors.map(Color.init(argb:)), startPoint: .topLeading, endPoint: .bottomTrailing)
                }
                if !source.isEmpty && source == loadedID, let bitmap {
                    Image(uiImage: bitmap)
                        .resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .blur(radius: blur, opaque: true)
                    (dark ? Color.black : Color.white).opacity(shade)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .task(id: source) {
            guard !source.isEmpty else { bitmap = nil; loadedID = ""; return }
            let image = await ArtworkCache.shared.load(source, width: 2400, store: store)
            guard !Task.isCancelled else { return }
            bitmap = image
            loadedID = source
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

enum BackgroundFile {
    static var folder: URL {
        URL.documentsDirectory.deletingLastPathComponent()
            .appending(path: "Library/Application Support/SonaraBackgrounds", directoryHint: .isDirectory)
    }

    // Decode at display scale and drop camera metadata before saving in private
    // storage. The original file or Photos asset is never modified.
    static func save(_ data: Data) throws -> URL {
        guard data.count <= 64 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 3000,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let jpeg = UIImage(cgImage: image).jpegData(compressionQuality: 0.93) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(component: UUID().uuidString + ".jpg")
        try jpeg.write(to: file, options: .atomic)
        return file
    }

    static func saveFile(_ url: URL) throws -> URL {
        try Importer.coordinated(url) { file in
            let values = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else { throw CocoaError(.fileReadUnsupportedScheme) }
            guard (values.fileSize ?? 0) <= 64 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
            return try save(Data(contentsOf: file, options: .mappedIfSafe))
        }
    }

    static func discardPrivateCopy(_ file: URL) {
        let parent = file.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        guard parent.path == folder.resolvingSymlinksInPath().standardizedFileURL.path,
              file.pathExtension == "jpg", UUID(uuidString: file.deletingPathExtension().lastPathComponent) != nil else { return }
        try? FileManager.default.removeItem(at: file)
    }
}

struct WallpaperPicker: View {
    @Environment(SonaraStore.self) private var store
    @State private var files = false
    @State private var photo: PhotosPickerItem?
    @State private var choosingPhoto = false
    @State private var busy = false
    var lyrics = false
    private var current: String? { lyrics ? store.appearance.lyricWallpaper : store.appearance.wallpaper }

    var body: some View {
        OptionLine(title: lyrics ? "Now Playing Background" : "Background Image") {
            if busy { ProgressView() }
            Menu {
                Button("Photos", systemImage: "photo.on.rectangle") { choosingPhoto = true }
                    .accessibilityIdentifier("wallpaper.photos")
                Button("Files", systemImage: "folder") { files = true }
                    .accessibilityIdentifier("wallpaper.files")
                if current != nil {
                    Button("Remove Background", systemImage: "trash", role: .destructive) {
                        Task { await apply(nil) }
                    }.accessibilityIdentifier("wallpaper.remove")
                }
            } label: {
                Label(current == nil ? "Choose Image" : "Change Image", systemImage: "photo")
            }
            .buttonStyle(.glass)
            .disabled(busy)
            .accessibilityIdentifier(lyrics ? "wallpaper.player" : "wallpaper.ui")
        }
        .photosPicker(isPresented: $choosingPhoto, selection: $photo, matching: .images)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            busy = true
            Task {
                defer { photo = nil; busy = false }
                do {
                    guard let data = try await item.loadTransferable(type: Data.self) else { throw CocoaError(.fileReadCorruptFile) }
                    let file = try await Task.detached { try BackgroundFile.save(data) }.value
                    await apply(file)
                } catch { store.report(error) }
            }
        }
        .fileImporter(isPresented: $files, allowedContentTypes: [.image]) { result in
            busy = true
            Task {
                defer { busy = false }
                do {
                    let url = try result.get()
                    let file = try await Task.detached { try BackgroundFile.saveFile(url) }.value
                    await apply(file)
                } catch { store.report(error) }
            }
        }
    }

    private func apply(_ file: URL?) async {
        let previous = current
        do {
            try await store.request("theme.wallpaper", ["id": file?.path(percentEncoded: false) ?? "", "lyrics": lyrics])
            if let previous, previous != (lyrics ? store.appearance.wallpaper : store.appearance.lyricWallpaper) {
                BackgroundFile.discardPrivateCopy(URL(fileURLWithPath: previous))
            }
        } catch {
            if let file { BackgroundFile.discardPrivateCopy(file) }
            store.report(error)
        }
    }
}
