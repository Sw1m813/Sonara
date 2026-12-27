import SwiftUI

/// The audio position is sampled, not a free-running animation. Never predict
/// more than 250 ms on a stalled or interrupted stream.
struct LyricClock: Equatable {
    let milliseconds: Double
    let running: Bool
    let sampledAt: TimeInterval
    private let correction: Double

    static let stopped = LyricClock(milliseconds: 0, running: false, sampledAt: 0)
    static let limit = 250.0

    init(milliseconds: Double, running: Bool, sampledAt: TimeInterval, continuing previous: Self? = nil) {
        self.milliseconds = milliseconds
        self.running = running
        self.sampledAt = sampledAt
        // Smooth small delivery jitter during continuous playback. Seeks,
        // pauses, line changes, and recovery after a stall take effect now.
        if running, let previous, previous.running, milliseconds > previous.milliseconds,
           sampledAt - previous.sampledAt < Self.limit / 1000 {
            let error = previous.position(at: sampledAt) - milliseconds
            correction = abs(error) <= 64 ? error : 0
        } else {
            correction = 0
        }
    }

    func position(at time: TimeInterval) -> Double {
        guard running else { return milliseconds }
        let elapsed = min(Self.limit, max(0, time - sampledAt) * 1000)
        return milliseconds + elapsed + correction * max(0, 1 - elapsed / 180)
    }
}

/// Tag the existing text, leaving shaping, line breaking, bidi and accessibility
/// to SwiftUI. The source offsets are UTF-16, not Swift Character counts.
struct LyricPhrase {
    struct Word: TextAttribute {
        let offset: Int
        let start, end: Double
    }

    let text: Text
    let words: [Word]

    init?(_ string: String, cues: [[Int]]) {
        guard !cues.isEmpty else { return nil }
        var cursor = string.startIndex
        var parts = [Text]()
        var words = [Word]()
        let length = string.utf16.count
        for cue in cues {
            guard cue.count == 4, cue[0] >= 0, cue[1] > cue[0], cue[1] <= length,
                  cue[2] < cue[3],
                  let range = Range(NSRange(location: cue[0], length: cue[1] - cue[0]), in: string),
                  range.lowerBound.samePosition(in: string) != nil,
                  range.upperBound.samePosition(in: string) != nil,
                  range.lowerBound >= cursor else { return nil }
            if cursor < range.lowerBound {
                parts.append(Text(verbatim: String(string[cursor..<range.lowerBound])))
            }
            let word = Word(offset: cue[0], start: Double(cue[2]), end: Double(cue[3]))
            parts.append(Text(verbatim: String(string[range])).customAttribute(word))
            words.append(word)
            cursor = range.upperBound
        }
        if cursor < string.endIndex { parts.append(Text(verbatim: String(string[cursor...]))) }
        // Keep the interpolation tree shallow on long, syllable-timed lines.
        func join(_ slice: ArraySlice<Text>) -> Text {
            if slice.count == 1 { return slice[slice.startIndex] }
            let mid = slice.count / 2
            return Text("\(join(slice.prefix(mid)))\(join(slice.dropFirst(mid)))")
        }
        text = join(parts[...])
        self.words = words
    }

    /// Renew the display link only if a glyph can move before this sample expires.
    func animationDeadline(for clock: LyricClock) -> TimeInterval? {
        guard clock.running else { return nil }
        let start = clock.position(at: clock.sampledAt)
        let end = clock.milliseconds + LyricClock.limit
        guard words.contains(where: { $0.start < end && $0.end > start }) else { return nil }
        return clock.sampledAt + LyricClock.limit / 1000
    }
}

/// Only draw the tagged glyph runs. A mask over the entire paragraph would
/// also paint the following row when fallback fonts have overlapping bounds.
struct LyricSweep: TextRenderer {
    let milliseconds: Double
    let active: Color
    let pendingOpacity: Double
    let reduceMotion: Bool

    var displayPadding: EdgeInsets { EdgeInsets(top: 10, leading: 8, bottom: 8, trailing: 8) }

    private struct Fragment {
        let row: Int
        let direction: LayoutDirection
        var runs: [Text.Layout.Run]
        var bounds: CGRect

        func draw(in context: inout GraphicsContext, moving: Bool = false) {
            for run in runs {
                if moving {
                    context.draw(run, options: .disablesSubpixelQuantization)
                } else {
                    context.draw(run)
                }
            }
        }
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        var pending = context
        pending.opacity *= pendingOpacity
        var first: (LyricPhrase.Word, Int, Text.Layout.Run)?
        var moving = [LyricPhrase.Word: [Fragment]]()
        func collect(_ word: LyricPhrase.Word, _ row: Int, _ run: Text.Layout.Run) {
            let rect = run.typographicBounds.rect
            if let last = moving[word]?.last, last.row == row, last.direction == run.layoutDirection,
               abs(last.bounds.maxX - rect.minX) < 0.5 {
                let i = moving[word]!.count - 1
                moving[word]![i].runs.append(run)
                moving[word]![i].bounds = last.bounds.union(rect)
            } else {
                moving[word, default: []].append(Fragment(row: row, direction: run.layoutDirection,
                                                          runs: [run], bounds: rect))
            }
        }
        for (row, line) in layout.enumerated() {
            for run in line {
                guard let word = run[LyricPhrase.Word.self] else {
                    context.draw(run)
                    continue
                }
                if milliseconds >= word.end {
                    context.draw(run)
                } else if milliseconds <= word.start {
                    pending.draw(run)
                } else if first == nil && moving.isEmpty {
                    first = (word, row, run)
                } else {
                    if let (prior, index, fragment) = first {
                        collect(prior, index, fragment)
                        first = nil
                    }
                    collect(word, row, run)
                }
            }
        }
        // The usual case is one sung glyph run. Avoid building a dictionary,
        // sorting character indices and summing widths on every display frame.
        if let (word, row, run) = first {
            let duration = word.end - word.start
            let fragment = Fragment(row: row, direction: run.layoutDirection, runs: [run],
                                    bounds: run.typographicBounds.rect)
            if fragment.bounds.width > 0 {
                sweep(fragment, fraction: (milliseconds - word.start) / duration, duration: duration, in: context)
            }
            return
        }
        for (word, parts) in moving {
            // A word wrapping mid-syllable uses one clock. Allocate its time
            // by shaped width in reading order, not by character count.
            let width = parts.reduce(CGFloat.zero) { $0 + $1.bounds.width }
            guard width > 0 else { continue }
            let duration = word.end - word.start
            let distance = width * ((milliseconds - word.start) / duration)
            var consumed: CGFloat = 0
            let ordered = parts.sorted {
                if $0.row != $1.row { return $0.row < $1.row }
                guard let a = $0.runs.first?.characterIndices.min(),
                      let b = $1.runs.first?.characterIndices.min() else { return false }
                return a < b
            }
            for part in ordered where part.bounds.width > 0 {
                let fraction = (distance - consumed) / part.bounds.width
                consumed += part.bounds.width
                if fraction <= 0 {
                    part.draw(in: &pending)
                } else if fraction >= 1 {
                    part.draw(in: &context)
                } else {
                    sweep(part, fraction: fraction, duration: duration * part.bounds.width / width, in: context)
                }
            }
        }
    }

    private func sweep(_ part: Fragment, fraction: CGFloat, duration: Double, in context: GraphicsContext) {
        let rect = part.bounds
        let pulse = reduceMotion ? 0 : sin(.pi * fraction) * min(1, max(0.25, duration / 650))
        let feather = min(rect.width * 0.42, rect.height * 0.32)
        let delta = (rect.width + 2 * feather) * fraction - feather
        let rtl = part.direction == .rightToLeft
        let edge = rtl ? rect.maxX - delta : rect.minX + delta
        let dx = rtl ? -feather : feather
        // Extend beyond the advance for italic overhangs and descenders.
        // Each offscreen layer contains this row's glyphs exclusively.
        let ink = rect.insetBy(dx: -rect.height, dy: -rect.height)
        var paint = context
        paint.translateBy(x: 0, y: -rect.height * 0.065 * pulse)
        if pulse > 0.05 {
            var glow = paint
            let lit = ink.divided(atDistance: rtl ? ink.maxX - edge : edge - ink.minX,
                                  from: rtl ? .maxXEdge : .minXEdge).slice
            glow.addFilter(.shadow(color: active.opacity(0.46 * pulse), radius: rect.height * 0.13,
                                   options: .shadowOnly))
            glow.drawLayer { mask in
                mask.clip(to: Path(lit))
                part.draw(in: &mask, moving: true)
            }
        }
        paint.drawLayer { layer in
            part.draw(in: &layer, moving: pulse > 0)
            layer.blendMode = .sourceIn
            layer.fill(Path(ink), with: .linearGradient(Gradient(colors: [active, active.opacity(pendingOpacity)]),
                                                         startPoint: CGPoint(x: edge - dx, y: 0),
                                                         endPoint: CGPoint(x: edge + dx, y: 0)))
        }
    }
}
