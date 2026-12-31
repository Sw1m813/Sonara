import Foundation
import Testing
@testable import Runner

struct CatalogPagingTests {
    private func song(_ id: String) -> Song {
        Song(id: id, title: id, artist: "", album: "", cover: "", source: "fixture",
             albumId: "", artistId: "", duration: 100, explicit: false, unavailable: false,
             added: 0, file: "", url: "")
    }

    @Test func searchOffsetsCountRawRowsOnlyInTheRequestedCategory() {
        var page = CatalogPage()
        var cursor = CatalogCursor()
        let album = MusicItem(kind: "album", id: "1", title: "Record", subtitle: "", cover: "")
        let artist = MusicItem(kind: "artist", id: "1", title: "Band", subtitle: "", cover: "")
        let first = CatalogPage(songs: [song("a"), song("a")], cards: [album, artist, album], more: true)
        cursor.append(first, scope: "albums", to: &page)
        #expect(cursor.offset == 2)
        #expect(page.cards == [album, artist])
        #expect(page.songs.map(\.id) == ["a"])
        cursor.append(CatalogPage(songs: [song("b")], cards: [album], more: true), scope: "albums", to: &page)
        #expect(cursor.offset == 3)
        #expect(cursor.stalled)
        #expect(!page.more)
        let next = MusicItem(kind: "album", id: "2", title: "Live", subtitle: "", cover: "")
        cursor.append(CatalogPage(cards: [next]), scope: "albums", to: &page)
        #expect(page.cards == [album, artist, next])
        #expect(!cursor.stalled)
        #expect(!page.more)
    }

    @Test func trackSearchKeepsOrderAndAdvancesPastOverlappingSongs() {
        var page = CatalogPage()
        var cursor = CatalogCursor()
        cursor.append(CatalogPage(songs: [song("a"), song("b")], more: true), scope: "tracks", to: &page)
        cursor.append(CatalogPage(songs: [song("b"), song("c")], more: true), scope: "tracks", to: &page)
        #expect(cursor.offset == 4)
        #expect(page.songs.map(\.id) == ["a", "b", "c"])
        #expect(page.more)
        cursor.append(CatalogPage(more: true), scope: "tracks", to: &page)
        #expect(cursor.offset == 4)
        #expect(cursor.stalled)
    }

    @Test func duplicateCommentsPreserveLikesAndAllowExplicitRetry() {
        var page = CommentsPage()
        var cursor = CatalogCursor()
        let first = CommentsPage.Comment(id: "1", author: "A", text: "One", avatar: "", reply: "",
                                         time: 0, likes: 1, liked: false)
        let last = CommentsPage.Comment(id: "2", author: "B", text: "Two", avatar: "", reply: "",
                                        time: 0, likes: 0, liked: false)
        cursor.append(CommentsPage(total: 2, more: true, comments: [first, first]), to: &page)
        page.comments[0].liked = true
        cursor.append(CommentsPage(total: 2, more: true, comments: [first]), to: &page)
        #expect(cursor.offset == 3)
        #expect(cursor.stalled)
        #expect(!page.more)
        #expect(page.comments.first?.liked == true)
        cursor.append(CommentsPage(total: 3, comments: [first, last]), to: &page)
        #expect(cursor.offset == 5)
        #expect(!cursor.stalled)
        #expect(page.total == 3)
        #expect(page.comments.map(\.id) == ["1", "2"])
    }

    @Test func oldResponseCannotReplaceARefreshOrAnIdenticalLaterQuery() {
        var requests = CatalogRequests<String>()
        let original = requests.begin("first")
        #expect(!requests.accepts(original, current: "second"))
        _ = requests.begin("second")
        let current = requests.begin("first")
        #expect(!requests.accepts(original, current: "first"))
        #expect(requests.accepts(current, current: "first"))
        let retry = requests.begin("first")
        #expect(!requests.accepts(current, current: "first"))
        requests.invalidate()
        #expect(!requests.accepts(retry, current: "first"))
    }
}
