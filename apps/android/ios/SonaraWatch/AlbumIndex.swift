import Foundation

enum AlbumOrder: String, CaseIterable {
    case title, decade, added
}

/// Sorting and coarse navigation share exactly the same group boundaries.
/// All three indices refer to the owning player's opaque album IDs.
struct AlbumIndex {
    typealias Album = WatchLibraryPage.Item
    struct Entry {
        let album: Album
        let group: String
        let title: String
        let date: Int64
    }

    let entries: [Entry]
    private let starts: [Int]
    private let groups: [Int]

    init(_ albums: [Album] = [], by order: AlbumOrder = .title) {
        let locale = Locale(identifier: "en_US_POSIX")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let unsorted = albums.map { album -> Entry in
            let title = album.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = (title.applyingTransform(.toLatin, reverse: false) ?? title)
                .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: locale)
                .uppercased(with: locale)
            let date: Int64
            let group: String
            switch order {
            case .title:
                date = 0
                group = key.first.map { $0.isLetter ? String($0) : "#" } ?? "#"
            case .decade:
                let year = album.year ?? 0
                date = Int64(year)
                group = year > 0 ? String(year / 10 * 10) + "s" : "—"
            case .added:
                date = album.added ?? 0
                let time = Date(timeIntervalSince1970: Double(date) / 1000)
                let parts = calendar.dateComponents([.year, .month], from: time)
                if date > 0, let y = parts.year, let m = parts.month {
                    group = String(format: "%04d.%02d", y, m)
                } else {
                    group = "—"
                }
            }
            return Entry(album: album, group: group, title: key, date: date)
        }
        let sorted = unsorted.sorted { a, b in
            if a.date != b.date { return a.date > b.date }
            if a.group != b.group {
                if a.group == "#" || b.group == "#" { return b.group == "#" }
                return a.group < b.group
            }
            if order == .added && a.date == 0 { return false } // retain the provider's order
            return a.title.compare(b.title, options: .numeric) == .orderedAscending
        }
        var offsets = [Int](), membership = [Int]()
        for (i, entry) in sorted.enumerated() {
            if i == 0 || sorted[i - 1].group != entry.group { offsets.append(i) }
            membership.append(offsets.count - 1)
        }
        entries = sorted
        starts = offsets
        groups = membership
    }

    // Give each fast-crown landing a cover before filling the intervening albums.
    var preloadOrder: [String] {
        let boundaries = Set(starts)
        return starts.map { entries[$0].album.id } +
            entries.indices.compactMap { boundaries.contains($0) ? nil : entries[$0].album.id }
    }

    // Centre first, then the visible sleeves in both directions. Use extra
    // slots to look ahead along the direction of travel, up to eight in all.
    func coverIDs(at index: Int, direction: Int) -> [String] {
        guard entries.indices.contains(index) else { return [] }
        let sign = direction < 0 ? -1 : 1
        let offsets = [0, 1, -1, 2, -2, 3, -3, 4, 5, 6, 7]
        return Array(offsets.compactMap { delta -> String? in
            let i = index + delta * sign
            return entries.indices.contains(i) ? entries[i].album.id : nil
        }.prefix(8))
    }

    func advance(from index: Int, by step: Int, jump: Bool) -> Int {
        guard entries.indices.contains(index), step != 0 else { return index }
        if jump && starts.count > 1 {
            let group = groups[index] + step.signum()
            if starts.indices.contains(group) { return starts[group] }
            return step < 0 ? 0 : entries.count - 1
        }
        return max(0, min(entries.count - 1, index + step))
    }
}

/// A single discrete tick always selects one album. Only a burst in the
/// same direction or coalesced detents activate group jumps. Shorter gaps
/// keep the gesture fast without making a direction reversal overshoot.
struct AlbumCrown {
    // Keep the system's haptic detent table small, independent of album count.
    // The dial wraps, the album selection still stops at the two ends.
    static let dial = 0...63

    static func delta(from old: Int, to new: Int) -> Int {
        let period = dial.count
        let difference = new % period - old % period
        if difference > period / 2 { return difference - period }
        if difference < -period / 2 { return difference + period }
        return difference
    }

    private var lastTime: TimeInterval?
    private var lastJump: TimeInterval?
    private var direction = 0
    private(set) var fast = false

    mutating func turn(_ delta: Int, at time: TimeInterval) -> Int {
        guard delta != 0 else { return 0 }
        let sign = delta.signum()
        let continuing = direction == sign
        let interval = time - (lastTime ?? -.infinity)
        fast = abs(delta) > 1 || (continuing && interval < (fast ? 0.145 : 0.087))
        lastTime = time
        direction = sign
        if !fast { lastJump = nil }
        if fast {
            if continuing, let lastJump, time - lastJump < 0.095 { return 0 }
            lastJump = time
        }
        return sign
    }
}
