// From ios/ use xcrun swiftc -parse-as-library WatchShared/*.swift
// SonaraWatch/AlbumIndex.swift Tools/test_album_index.swift -o /tmp/album-index
import Foundation

@main
struct TestAlbumIndex {
    static func main() {
        typealias Album = WatchLibraryPage.Item
        func row(_ title: String, _ year: Int, _ added: Int64) -> Album {
            Album(id: title, title: title, subtitle: "", count: 0, year: year, added: added)
        }
        let rows = [row("Ascend", 2021, 1_755_000_000_000), row("Aurore", 2023, 1_755_000_001_000),
                    row("Été", 1999, 1_695_000_000_000), row("星空", 0, 0), row("0", 1996, 0)]
        let abc = AlbumIndex(rows)
        precondition(abc.entries.map(\.group) == ["A", "A", "E", "X", "#"])
        precondition(abc.preloadOrder == ["Ascend", "Été", "星空", "0", "Aurore"])
        precondition(AlbumIndex([]).preloadOrder.isEmpty)
        precondition(abc.advance(from: 0, by: 1, jump: false) == 1)
        precondition(abc.advance(from: 0, by: 1, jump: true) == 2)
        precondition(abc.advance(from: 2, by: -1, jump: true) == 0)
        precondition(abc.advance(from: 4, by: 1, jump: false) == 4)
        let years = AlbumIndex(rows, by: .decade)
        precondition(years.entries.map(\.group) == ["2020s","2020s","1990s","1990s","—"])
        precondition(years.advance(from: 0, by: 1, jump: true) == 2)
        let dates = AlbumIndex(rows, by: .added)
        precondition(dates.entries.map(\.group) == ["2025.08","2025.08","2023.09","—","—"])
        precondition(dates.entries.map(\.album.id) == ["Aurore", "Ascend", "Été", "星空", "0"])
        precondition(dates.advance(from: 3, by: -1, jump: true) == 2)
        for index in [abc, years, dates] {
            precondition(index.preloadOrder.count == rows.count)
            precondition(Set(index.preloadOrder) == Set(rows.map(\.id)))
        }
        let many = AlbumIndex((0..<20).map { row("A" + String($0), 0, 0) })
        precondition(many.coverIDs(at: 0, direction: 1) == (0..<8).map { "A" + String($0) })
        precondition(many.coverIDs(at: 10, direction: -1) == ["A10", "A9", "A11", "A8", "A12", "A7", "A13", "A6"])
        precondition(many.coverIDs(at: 19, direction: 1) == ["A19", "A18", "A17", "A16"])
        var dial = AlbumCrown()
        precondition(dial.turn(1, at: 0) == 1 && !dial.fast)
        precondition(dial.turn(1, at: 0.3) == 1 && !dial.fast)
        precondition(dial.turn(1, at: 0.35) == 1 && dial.fast)
        precondition(dial.turn(1, at: 0.4) == 0 && dial.fast)
        precondition(dial.turn(1, at: 0.46) == 1 && dial.fast)
        precondition(dial.turn(-1, at: 0.49) == -1 && !dial.fast)
        precondition(dial.turn(-3, at: 0.75) == -1 && dial.fast)
        precondition(dial.turn(-1, at: 1.5) == -1 && !dial.fast)
        let period = AlbumCrown.dial.count
        precondition(period <= 64)
        for i in AlbumCrown.dial {
            for step in -6...6 {
                let j = (i + step + period) % period
                precondition(AlbumCrown.delta(from: i, to: j) == step)
            }
        }
        var stress = AlbumCrown()
        var position = 0
        let library = AlbumIndex((0..<405).map { row(String($0), 0, 0) })
        for step in 0..<20_000 {
            let forward = (step / 500).isMultiple(of: 2)
            let old = forward ? step % period : (period - step % period) % period
            let next = (old + period + (forward ? 1 : -1)) % period
            let shift = stress.turn(AlbumCrown.delta(from: old, to: next), at: Double(step) * 0.21)
            precondition(!stress.fast && shift == (forward ? 1 : -1))
            position = library.advance(from: position, by: shift, jump: stress.fast)
            precondition(library.entries.indices.contains(position))
        }
        precondition(position == 0)
        print("Album order, grouped jumps and detents passed")
    }
}
