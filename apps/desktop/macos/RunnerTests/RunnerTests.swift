import Cocoa
import ImageIO
import Testing
@testable import Sonara

@MainActor
struct RunnerTests {
  @Test func systemArtworkPreservesSmallImagesAndAppliesOrientation() throws {
    func decode(_ width: Int, _ height: Int, orientation: Int) throws -> NSSize {
      let context = try #require(CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
      let source = try #require(context.makeImage())
      let bytes = NSMutableData()
      let destination = try #require(CGImageDestinationCreateWithData(
        bytes, "public.jpeg" as CFString, 1, nil))
      CGImageDestinationAddImage(destination, source, [
        kCGImagePropertyOrientation: orientation,
      ] as CFDictionary)
      try #require(CGImageDestinationFinalize(destination))
      let image = try #require(DockArt.decodeArtwork(bytes as Data))
      return image.size
    }

    let small = try decode(64, 32, orientation: 1)
    let rotated = try decode(2048, 1024, orientation: 6)
    #expect(small == NSSize(width: 64, height: 32))
    #expect(rotated == NSSize(width: 512, height: 1024))
    #expect(DockArt.decodeArtwork(Data([0, 1, 2])) == nil)
  }

  @Test func miniPlayerRestoresWindowAfterDraggingAndPinning() {
    let window = MainFlutterWindow(
      contentRect: NSRect(x: 40, y: 40, width: 1280, height: 800),
      styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
      backing: .buffered, defer: true)
    window.minSize = NSSize(width: 1280, height: 800)
    window.collectionBehavior.insert(.fullScreenPrimary)
    let original = window.frame
    let minimum = window.minSize
    let maximum = window.maxSize
    let behavior = window.collectionBehavior
    let size = NSSize(width: 380, height: 104)
    var replies = [Bool]()
    window.setMiniMode(enabled: true, pinned: true, size: size) { replies.append($0) }
    #expect(window.frame.size == size)
    #expect(window.minSize == size)
    #expect(window.maxSize == size)
    #expect(window.level == .floating)
    #expect(!window.collectionBehavior.contains(.fullScreenPrimary))
    window.setFrameOrigin(NSPoint(x: 160, y: 200))
    let moved = window.frame
    window.setMiniMode(enabled: true, pinned: false, size: size) { replies.append($0) }
    #expect(window.frame == moved)
    #expect(window.level == .normal)
    window.setMiniMode(enabled: false, pinned: false, size: size) { replies.append($0) }
    #expect(replies == [true, true, true])
    #expect(window.frame == original)
    #expect(window.minSize == minimum)
    #expect(window.maxSize == maximum)
    #expect(window.level == .normal)
    #expect(window.collectionBehavior == behavior)
  }
}
