import Cocoa
import Testing
@testable import Sonara

@MainActor
struct RunnerTests {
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
