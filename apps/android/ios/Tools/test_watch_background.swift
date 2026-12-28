// Run with unscaled XCUIScreen playback PNGs from testPlayerAndDevices.
import CoreGraphics
import Foundation
import ImageIO

// A square artwork layer used to end one screen width down the portrait
// display. Look for an abrupt change across an entire row. Ignore local
// transitions from icons and the volume slider, which can overlap that edge.
func checkPlaybackScreenshot(_ url: URL) throws {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
          image.width > 0, image.height > image.width,
          let context = CGContext(data: nil, width: image.width, height: image.height,
                                  bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let data = context.data else {
        throw CocoaError(.fileReadCorruptFile)
    }
    let width = image.width
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: image.height))
    let pixels = data.assumingMemoryBound(to: UInt8.self)
    for y in max(1, width - 2)...min(image.height - 1, width + 2) {
        var changed = 0
        for x in 0..<width {
            let offset = 4 * (y * width + x)
            let delta = (0..<3).reduce(0) { sum, channel in
                sum + abs(Int(pixels[offset + channel]) - Int(pixels[offset + channel - 4 * width]))
            }
            if delta > 3 * 8 { changed += 1 }
        }
        if changed * 10 >= 9 * width {
            print("\(url.lastPathComponent) has a horizontal seam at row \(y)")
            exit(1)
        }
    }
    print("\(url.lastPathComponent) passed")
}

guard CommandLine.arguments.count > 1 else {
    print("Usage: xcrun swift test_watch_background.swift <playback.png> [...]")
    exit(2)
}
for file in CommandLine.arguments.dropFirst() {
    try checkPlaybackScreenshot(URL(fileURLWithPath: file))
}
