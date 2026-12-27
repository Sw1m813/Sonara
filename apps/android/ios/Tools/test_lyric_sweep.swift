// Run on macOS, without a simulator or media files:
// xcrun swiftc -parse-as-library Runner/Native/LyricSweep.swift Tools/test_lyric_sweep.swift -o /tmp/lyric-test && /tmp/lyric-test
import SwiftUI

@main
struct TestLyricSweep {
    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    struct Pixels {
        let width, height: Int
        let data: [UInt8]

        init(_ image: CGImage) throws {
            let w = image.width, h = image.height
            width = w
            height = h
            guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                          bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                throw Failure("Cannot create bitmap context")
            }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            let pixels = context.data!.bindMemory(to: UInt8.self, capacity: w * h * 4)
            data = stride(from: 0, to: w * h * 4, by: 4).map { pixels[$0] }
        }

        func changes(from other: Pixels, lower: Bool) throws -> Int {
            guard width == other.width, height == other.height else { throw Failure("Unstable text layout") }
            let split = (height / 2) * width
            let region = lower ? split..<data.count : 0..<split
            return region.reduce(into: 0) { count, i in
                if abs(Int(data[i]) - Int(other.data[i])) > 2 { count += 1 }
            }
        }
    }

    @MainActor static func main() {
        do {
            try check()
        } catch {
            print("FAIL: \(error)")
            exit(1)
        }
    }

    @MainActor static func check() throws {
        let playing = LyricClock(milliseconds: 100, running: true, sampledAt: 1)
        let paused = LyricClock(milliseconds: 100, running: false, sampledAt: 1)
        let sample = LyricPhrase("AB", cues: [[0, 1, 0, 500], [1, 2, 1000, 1500]])!
        let rest = LyricClock(milliseconds: 550, running: true, sampledAt: 1)
        let lead = LyricClock(milliseconds: 840, running: true, sampledAt: 1)
        guard sample.animationDeadline(for: playing) == 1.25, playing.position(at: 50) == 350,
              sample.animationDeadline(for: paused) == nil, paused.position(at: 50) == 100,
              sample.animationDeadline(for: rest) == nil, sample.animationDeadline(for: lead) == 1.25
        else { throw Failure("Unbounded or inactive clock") }
        let delayed = LyricClock(milliseconds: 200, running: true, sampledAt: 1.124, continuing: playing)
        let early = LyricClock(milliseconds: 300, running: true, sampledAt: 1.19, continuing: delayed)
        for (prior, next) in [(playing, delayed), (delayed, early)] {
            let t = next.sampledAt
            guard abs(prior.position(at: t) - next.position(at: t)) < 0.001,
                  next.position(at: t + 0.4) == next.milliseconds + 250 else { throw Failure("Audio jitter") }
            for rate in [60.0, 80.0, 90.0, 120.0] {
                for i in 1...Int(rate / 4) {
                    let now = t + Double(i) / rate
                    guard next.position(at: now) > next.position(at: now - 1 / rate) else {
                        throw Failure("Repeated or reversed frame at \(rate) Hz")
                    }
                }
            }
        }
        let seek = LyricClock(milliseconds: 195, running: true, sampledAt: 1.13, continuing: delayed)
        let jump = LyricClock(milliseconds: 1240, running: true, sampledAt: 1.15, continuing: delayed)
        let pause = LyricClock(milliseconds: 210, running: false, sampledAt: 1.14, continuing: delayed)
        guard seek.position(at: 1.13) == 195, jump.position(at: 1.15) == 1240, pause.position(at: 2) == 210
        else { throw Failure("Seek or pause lost precision") }
        guard LyricPhrase("👩‍🚀", cues: [[0, 1, 0, 1]]) == nil,
              LyricPhrase("👩‍🚀", cues: [[0, 5, 0, 1]]) != nil,
              LyricPhrase("AB", cues: [[0, 2, 0, 1], [1, 2, 2, 3]]) == nil,
              LyricPhrase("AB", cues: [[1, 2, 4, 4]]) == nil,
              LyricPhrase("AB", cues: []) == nil else { throw Failure("Invalid UTF-16 ranges") }

        // Six full-width glyphs fit per row. One phrase tests an actual
        // intra-word wrap, the other a long pause exactly at the wrap.
        let text = "画面表示確認次行開始確認"
        let both = LyricPhrase(text, cues: [[0, 12, 0, 2000]])!
        let separate = LyricPhrase(text, cues: [[0, 6, 0, 900], [6, 12, 1500, 2200]])!
        for scale: CGFloat in [2, 3] {
            for alignment: TextAlignment in [.leading, .center, .trailing] {
                func render(_ phrase: LyricPhrase, _ time: Double) throws -> Pixels {
                    let view = phrase.text.font(.system(size: 36, weight: .bold)).foregroundStyle(.white)
                        .textRenderer(LyricSweep(milliseconds: time, active: .white,
                                                  pendingOpacity: 0.46, reduceMotion: true))
                        .multilineTextAlignment(alignment)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: 232).padding(10).background(Color.black)
                    let renderer = ImageRenderer(content: view)
                    renderer.scale = scale
                    guard let image = renderer.cgImage else { throw Failure("Cannot render text") }
                    return try Pixels(image)
                }
                for (phrase, boundary, last) in [(both, 1000.0, 2000.0), (separate, 1500.0, 2200.0)] {
                    let dim = try render(phrase, 0)
                    let first = try render(phrase, 640)
                    let between = try render(phrase, boundary)
                    let second = try render(phrase, 1750)
                    let full = try render(phrase, last)
                    let early = try between.changes(from: dim, lower: true)
                    let missing = try between.changes(from: full, lower: false)
                    guard early == 0, missing == 0,
                          try first.changes(from: dim, lower: true) == 0,
                          try first.changes(from: dim, lower: false) > 200,
                          try first.changes(from: full, lower: false) > 200,
                          try second.changes(from: between, lower: false) == 0,
                          try second.changes(from: dim, lower: true) > 200,
                          try second.changes(from: full, lower: true) > 200 else {
                        throw Failure("\(alignment) @\(scale)x, \(boundary) ms: early \(early), missing \(missing)")
                    }
                }
            }
        }
        print("PASS: clock, UTF-16, 60 frames at 2x/3x, all alignments, wrapped cues and pauses")
    }
}
