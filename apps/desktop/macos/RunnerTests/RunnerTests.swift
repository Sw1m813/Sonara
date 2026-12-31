import AVFoundation
import CoreAudio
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

struct RoomCaptureTests {
  private func audio(_ frames: [Float], rate: Double = 48000) throws -> CMSampleBuffer {
    let count = frames.count * MemoryLayout<Float>.size
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
    var raw: CMBlockBuffer?
    let created = CMBlockBufferCreateWithMemoryBlock(
      allocator: nil, memoryBlock: nil, blockLength: count, blockAllocator: nil,
      customBlockSource: nil, offsetToData: 0, dataLength: count, flags: 0, blockBufferOut: &raw)
    try #require(created == noErr)
    let block = try #require(raw)
    let copied = frames.withUnsafeBytes { bytes in
      CMBlockBufferReplaceDataBytes(
        with: bytes.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: count)
    }
    try #require(copied == noErr)
    var sample: CMSampleBuffer?
    let result = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
      allocator: nil, dataBuffer: block, formatDescription: format.formatDescription,
      sampleCount: frames.count, presentationTimeStamp: .zero, packetDescriptions: nil,
      sampleBufferOut: &sample)
    try #require(result == noErr)
    return try #require(sample)
  }

  @Test func captureTrimsToWholeDurationAndPreservesFloatBytes() throws {
    let frames = (0..<64).map { Float($0 - 32) / 32 }
    var pcm = RoomCapturePCM(milliseconds: 1)
    let first = try audio(Array(frames.prefix(21)))
    let last = try audio(Array(frames.dropFirst(21)))
    let appendedFirst = pcm.append(first)
    #expect(appendedFirst)
    #expect(!pcm.full)
    let appendedLast = pcm.append(last)
    #expect(appendedLast)
    #expect(pcm.full)
    let overflow = pcm.append(last)
    #expect(!overflow)
    let expected = Array(frames.prefix(48)).withUnsafeBytes { Data($0) }
    #expect(pcm.bytes == expected)
  }

  @Test func rejectUnconvertedMicrophoneFormat() throws {
    let wrongRate = try audio([0.125, -0.5], rate: 44100)
    var pcm = RoomCapturePCM(milliseconds: 1)
    let unconverted = pcm.append(wrongRate)
    #expect(!unconverted)
    #expect(pcm.bytes.isEmpty)
  }

  @Test func analogAndWirelessHeadphonesBypassSensing() {
    #expect(RoomOutput.isHeadphones(sources: [0x6864706E], terminals: [], name: ""))
    #expect(RoomOutput.isHeadphones(sources: [], terminals: [kAudioStreamTerminalTypeHeadphones], name: "USB"))
    #expect(RoomOutput.isHeadphones(sources: [], terminals: [], name: "AirPods Pro"))
    #expect(!RoomOutput.isHeadphones(sources: [], terminals: [], name: "Living Room Speakers"))
    #expect(!RoomOutput.isHeadphones(sources: [], terminals: [], name: ""))
  }

  @Test @MainActor func cancellationPreventsPendingStartupAndRepliesOnce() async {
    let queue = DispatchQueue(label: "sonara.test.room")
    queue.suspend()
    var replies: [String] = []
    let job = RoomCaptureMeasurement(
      id: 1, queue: queue, duration: 100, ready: { Issue.record("Unexpected readiness") }
    ) { result in
      let info = result as? [String: Any]
      replies.append(info?["error"] as? String ?? "ok")
    }
    job.start {
      Issue.record("Cancelled startup tried to resolve a microphone")
      return nil
    }
    job.finish(error: "cancelled")
    job.finish(samples: Data())
    queue.resume()
    await withCheckedContinuation { completed in
      queue.async { completed.resume() }
    }
    #expect(replies == ["cancelled"])
  }
}
