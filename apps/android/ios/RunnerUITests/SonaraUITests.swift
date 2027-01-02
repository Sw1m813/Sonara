import XCTest
import UIKit

@MainActor
final class SonaraUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        // Never launch the user's paired player, even from a manual Xcode run.
        app = XCUIApplication(bundleIdentifier: "com.Fclosesource.sonara.qa")
        if app.state == .runningForeground { app.terminate() }
        if XCUIDevice.shared.orientation != .portrait { XCUIDevice.shared.orientation = .portrait }
    }

    private func start(_ language: String = "en", appearance: String = "system") {
        let region = ["zh-Hans": "zh_CN", "zh-Hant": "zh_TW", "de": "de_DE", "ja": "ja_JP"][language] ?? "en_US"
        app.launchArguments = ["-AppleLanguages", "(\(language))", "-AppleLocale", region, "-appearance", appearance]
        app.launch()
        // The native tab bar is a vertical toolbar on some display poses.
        let started = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier IN %@", ["library.songs", "import.music", "music.add"])).firstMatch
        XCTAssertTrue(started.waitForExistence(timeout: 25), "The library did not finish loading.")
    }

    private func control(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @discardableResult private func tap(_ id: String, timeout: TimeInterval = 7) -> XCUIElement {
        let button = control(id)
        XCTAssertTrue(button.waitForExistence(timeout: timeout), "Missing \(id)")
        button.tap()
        return button
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func wait(_ element: XCUIElement, _ format: String, timeout: TimeInterval = 7) {
        let condition = XCTNSPredicateExpectation(predicate: NSPredicate(format: format), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [condition], timeout: timeout), .completed, format)
    }

    // Fixtures are optional. Never start, edit or interrupt an arbitrary music library.
    private func fixtureSong(_ name: String = "Aurora 01") throws -> XCUIElement {
        let song = app.buttons.matching(NSPredicate(format: "identifier == 'song.play' AND label CONTAINS %@", name)).firstMatch
        guard song.waitForExistence(timeout: 5) else {
            if control("import.music").exists { throw XCTSkip("Install the silent fixtures to exercise playback.") }
            XCTFail("Missing silent test track \(name)")
            return song
        }
        return song
    }

    func testCurrentLRCMenu() throws {
        start()
        if !control("library.songs").isHittable { tab("Library", shows: "library.songs") }
        tap("library.songs")
        tap("sort.title")
        try fixtureSong().tap()
        wait(control("mini.open"), "label CONTAINS 'Aurora 01'")
        tap("mini.open")
        tap("player.menu")
        let action = app.buttons.matching(NSPredicate(
            format: "identifier == 'lyrics.importLRC' OR label == 'Import LRC Lyrics'")).firstMatch
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        action.tap()
        let cancel = app.buttons.matching(NSPredicate(
            format: "label IN %@", ["Cancel", "Close"])).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 10))
        cancel.tap()
        XCTAssertTrue(control("player.menu").waitForExistence(timeout: 7))
        tap("player.close")
        wait(control("mini.open"), "label CONTAINS 'Aurora 01'")
        if control("mini.toggle").label == "Pause" { tap("mini.toggle") }
    }

    func testPadTransport() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Requires iPadOS") }
        XCUIDevice.shared.orientation = .landscapeLeft
        start()
        tab("Library", shows: "library.songs")
        tap("library.songs")
        tap("sort.title")
        try fixtureSong().tap()
        let bar = control("pad.transport")
        XCTAssertTrue(bar.waitForExistence(timeout: 12))
        wait(control("mini.open"), "label CONTAINS 'Aurora 01'")
        XCTAssertEqual(bar.frame.midX, app.frame.midX, accuracy: 3)
        XCTAssertLessThanOrEqual(bar.frame.width, 692)
        let buttons = ["shuffle", "prev", "toggle", "next", "repeat", "open", "menu", "lyrics", "queue"]
        var edge = bar.frame.minX
        for id in buttons {
            let button = control("mini." + id)
            XCTAssertTrue(button.isHittable, id)
            XCTAssertGreaterThanOrEqual(button.frame.midX, edge, id)
            edge = button.frame.midX
        }
        shot("ipad-playing")
        tap("mini.toggle")
        wait(control("mini.toggle"), "label == 'Play'")
        tap("mini.next")
        wait(control("mini.open"), "label CONTAINS 'Aurora 02'")
        tap("mini.prev")
        wait(control("mini.open"), "label CONTAINS 'Aurora 01'")
        tap("mini.queue")
        XCTAssertTrue(app.navigationBars["Playing Queue"].waitForExistence(timeout: 6))
        tap("modal.close")
        tap("mini.lyrics")
        XCTAssertTrue(control("lyrics.line.1").waitForExistence(timeout: 6))
        shot("ipad-lyrics")
        tap("player.close")
        XCTAssertTrue(control("mini.open").waitForExistence(timeout: 6))
        XCUIDevice.shared.orientation = .portrait
        wait(control("mini.open"), "label CONTAINS 'Aurora 01'")
        XCTAssertTrue(control("mini.queue").isHittable)
        shot("ipad-portrait")
        if control("mini.toggle").label == "Pause" { tap("mini.toggle") }
    }

    func testMiniPlayerSwipeAndRememberLyrics() throws {
        start()
        tab("Library", shows: "library.songs")
        tap("library.songs")
        tap("sort.title")
        try fixtureSong().tap()
        let mini = control("mini.open")
        wait(mini, "label CONTAINS 'Aurora 01'")
        let right = mini.coordinate(withNormalizedOffset: .init(dx: 0.87, dy: 0.5))
        let left = mini.coordinate(withNormalizedOffset: .init(dx: 0.13, dy: 0.5))
        right.press(forDuration: 0.08, thenDragTo: left)
        wait(mini, "label CONTAINS 'Aurora 02'")
        XCTAssertFalse(control("player.seek").exists)
        mini.tap()
        let lyrics = control("player.lyrics")
        XCTAssertTrue(lyrics.waitForExistence(timeout: 8))
        if !lyrics.isSelected { lyrics.tap() }
        XCTAssertTrue(control("lyrics.content").waitForExistence(timeout: 6))
        let header = control("player.header")
        XCTAssertTrue(header.waitForExistence(timeout: 4))
        let origin = header.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5))
        origin.press(forDuration: 0.08, thenDragTo: origin.withOffset(.init(dx: 0, dy: 250)))
        XCTAssertTrue(mini.waitForExistence(timeout: 6))
        mini.tap()
        XCTAssertTrue(lyrics.waitForExistence(timeout: 7))
        XCTAssertTrue(lyrics.isSelected)
        lyrics.tap()
        if control("player.toggle").label == "Pause" { tap("player.toggle") }
        tap("player.close")
    }

    func testSeekByDragging() throws {
        start()
        tab("Library", shows: "library.songs")
        tap("library.songs")
        tap("sort.title")
        try fixtureSong().tap()
        wait(control("mini.open"), "label CONTAINS 'Aurora 01'")
        tap("mini.open")
        let slider = control("player.seek")
        let time = control("player.time")
        let toggle = control("player.toggle")
        XCTAssertTrue(slider.waitForExistence(timeout: 8))
        wait(toggle, "label == 'Pause'")
        XCTAssertTrue(slider.isEnabled)
        wait(time, "label != '0:00' AND label != ''", timeout: 12)

        func drag(from start: CGFloat, to end: CGFloat) {
            let origin = slider.coordinate(withNormalizedOffset: CGVector(dx: start, dy: 0.5))
            let target = slider.coordinate(withNormalizedOffset: CGVector(dx: end, dy: 0.5))
            origin.press(forDuration: 0.10, thenDragTo: target)
        }

        // Aurora 01 lasts 90 seconds. A preview alone cannot advance the clock.
        drag(from: 0.07, to: 0.72)
        wait(time, "label MATCHES '1:(0[4-9]|1[0-5])'", timeout: 4)
        let resumed = time.label
        wait(time, "label != '\(resumed)' AND label BEGINSWITH '1:'", timeout: 4)
        toggle.tap()
        wait(toggle, "label == 'Play'")

        // Start on the track, away from the thumb, and seek backwards while paused.
        drag(from: 0.50, to: 0.20)
        wait(time, "label MATCHES '0:1[7-9]'", timeout: 4)
        XCTAssertEqual(toggle.label, "Play")
        toggle.tap()
        wait(toggle, "label == 'Pause'")
        wait(time, "label BEGINSWITH '0:2'", timeout: 6)
        toggle.tap()
        wait(toggle, "label == 'Play'")
        slider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        wait(time, "label MATCHES '0:4[4-6]'", timeout: 4)
        XCTAssertEqual(toggle.label, "Play")
    }

    func testPlayback() throws {
        start()
        tab("Library", shows: "library.songs")
        tap("library.songs")
        tap("sort.title")
        let first = try fixtureSong()
        shot("songs")
        first.tap()
        let mini = control("mini.open")
        XCTAssertTrue(mini.waitForExistence(timeout: 12))
        wait(mini, "label CONTAINS 'Aurora 01'")
        shot("mini-player")
        mini.tap()
        let toggle = control("player.toggle")
        XCTAssertTrue(toggle.waitForExistence(timeout: 6))
        wait(toggle, "label == 'Pause'")
        wait(control("player.time"), "label != '0:00' AND label != ''", timeout: 12)
        shot("player")
        toggle.tap()
        wait(toggle, "label == 'Play'")
        tap("player.lyrics")
        XCTAssertTrue(control("lyrics.line.1").waitForExistence(timeout: 5))
        shot("lyrics")
        tap("lyrics.line.2")
        wait(control("player.time"), "label == '0:06' OR label == '0:05'")
        tap("player.lyrics")
        tap("player.next")
        wait(control("player.title"), "label CONTAINS 'Aurora 02'")
        control("player.prev").tap()
        wait(control("player.title"), "label CONTAINS 'Aurora 01'")
        tap("player.queue")
        XCTAssertTrue(app.navigationBars["Playing Queue"].waitForExistence(timeout: 5))
        shot("queue")
        app.navigationBars["Playing Queue"].buttons.firstMatch.tap()
        if toggle.label == "Pause" { toggle.tap() }
        tap("player.close")
        XCTAssertTrue(mini.waitForExistence(timeout: 4))
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    private func tab(_ name: String, shows id: String) {
        let button = app.tabBars.firstMatch.exists ? app.tabBars.firstMatch.buttons[name].firstMatch :
            app.buttons[name].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 7))
        if !button.isSelected { button.tap() }
        if !control(id).waitForExistence(timeout: 3), !button.isSelected { button.tap() }
        XCTAssertTrue(control(id).waitForExistence(timeout: 6), "Expected \(id) after selecting \(name)")
    }

    private func section(_ id: String, shows target: String) {
        let item = control("settings." + id)
        XCTAssertTrue(item.waitForExistence(timeout: 4))
        if !item.isHittable {
            let origin = app.coordinate(withNormalizedOffset: CGVector(dx: 0.77, dy: 0.15))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.14, dy: 0.15))
            origin.press(forDuration: 0.08, thenDragTo: end)
        }
        item.tap()
        XCTAssertTrue(control(target).waitForExistence(timeout: 6), "Expected \(target) in \(id)")
    }

    #if compiler(>=6.4.1) && targetEnvironment(simulator)
    private func waitForInteraction(_ item: XCUIElement) {
        // The accessibility hierarchy can already have its new frame while
        // the display transfer animation still intercepts input.
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { object, _ in
            guard let element = object as? XCUIElement else { return false }
            return element.exists && element.isHittable
        }, object: item)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed,
                       "Control did not become tappable after transferring displays.")
    }

    // The test runner manipulates the simulated hardware; production layout
    // deliberately has no dependency on a hinge angle or a device identifier.
    @available(iOS 27.1, *)
    private func pose(_ hinge: XCUIHinge, angle: CGFloat, shows id: String, shot name: String) {
        hinge.angle = angle
        // UIKit keeps the original accessibility frame briefly as it
        // transfers the scene to another display.
        let switched = XCTNSPredicateExpectation(predicate: NSPredicate { object, _ in
            guard let element = object as? XCUIElement else { return false }
            return angle == 0 ? element.frame.width < 600 : element.frame.width >= 600
        }, object: app)
        // A Simulator display transition can stall the accessibility server
        // for several seconds while Xcode is compiling other destinations.
        XCTAssertEqual(XCTWaiter.wait(for: [switched], timeout: 30), .completed,
                       "The app did not transfer to the expected display for \(name).")
        let control = control(id)
        XCTAssertTrue(control.waitForExistence(timeout: 10), "Expected \(id) after changing display")
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 8))
        waitForInteraction(control)
        print("Sonara pose \(name): \(app.frame.size), \(id) \(control.frame)")
        shot(name)
    }

    func testDuoCentering() throws {
        guard #available(iOS 27.1, *), let hinge = XCUIDevice.shared.hinge else {
            throw XCTSkip("Requires the iPhone Duo simulator.")
        }
        hinge.angle = 0
        start("zh-Hant", appearance: "light")
        XCTAssertTrue(control("sort.release").waitForExistence(timeout: 6))
        shot("duo-outer-albums")
        pose(hinge, angle: .pi, shows: "sort.release", shot: "duo-open-albums")
        // Validate the two text groups, excluding the trailing actions.
        let tabs = control("library.songs").frame.union(control("library.folders").frame)
        let sort = control("sort.title").frame.union(control("sort.release").frame)
        let more = control("library.options").frame
        let add = control("music.add").frame
        print("Sonara header tabs \(tabs), sort \(sort), more \(more), add \(add)")
        XCTAssertLessThan(abs(tabs.midX - sort.midX), 3)
        XCTAssertTrue(tabs.minX > 80 && tabs.minY >= 12)
        XCTAssertLessThan(sort.maxX, more.minX)
        XCTAssertTrue(control("music.add").isHittable)
        let covers = app.buttons.matching(identifier: "item.album")
        XCTAssertGreaterThanOrEqual(covers.count, 4)
        let first = covers.element(boundBy: 0).frame
        let last = covers.element(boundBy: 3).frame
        print("Sonara open album grid \(first), \(last)")
        XCTAssertEqual(first.minY, last.minY, accuracy: 2)
        XCTAssertEqual(first.union(last).midX, tabs.midX, accuracy: 3)
        tap("library.songs")
        XCTAssertTrue(control("sort.added").waitForExistence(timeout: 4))
        shot("duo-open-songs")
        tap("library.albums")
        pose(hinge, angle: .pi * 0.62, shows: "sort.release", shot: "duo-book-albums")
        XCTAssertGreaterThanOrEqual(covers.count, 4)
        let bookWidth = covers.element(boundBy: 0).frame.width
        for i in 0..<4 {
            XCTAssertTrue(covers.element(boundBy: i).isHittable)
            XCTAssertEqual(covers.element(boundBy: i).frame.width, bookWidth, accuracy: 2)
        }
        pose(hinge, angle: 0, shows: "sort.release", shot: "duo-refolded-albums")
    }

    func testDuoPlayback() throws {
        guard #available(iOS 27.1, *), let hinge = XCUIDevice.shared.hinge else {
            throw XCTSkip("Requires the iPhone Duo simulator.")
        }
        hinge.angle = 0
        start("zh-Hans", appearance: "dark")
        tap("library.songs")
        tap("sort.title")
        try fixtureSong().tap()
        wait(control("mini.open"), "label CONTAINS 'Aurora 01'")
        shot("duo-outer-library")
        tap("mini.open")
        let play = control("player.toggle")
        XCTAssertTrue(play.waitForExistence(timeout: 8))
        wait(control("player.time"), "label != '0:00' AND label != ''", timeout: 12)
        shot("duo-outer-player")
        pose(hinge, angle: .pi, shows: "player.toggle", shot: "duo-open-player")
        wait(play, "label == '暂停'")
        wait(control("player.title"), "label CONTAINS 'Aurora 01'")
        play.tap()
        wait(play, "label == '播放'")
        let elapsed = control("player.time").label
        tap("player.lyrics")
        XCTAssertTrue(control("lyrics.line.1").waitForExistence(timeout: 6))
        pose(hinge, angle: .pi * 0.60, shows: "player.toggle", shot: "duo-book-lyrics")
        XCTAssertTrue(control("lyrics.content").exists)
        XCTAssertTrue(play.isHittable)
        XCUIDevice.shared.orientation = .landscapeLeft
        pose(hinge, angle: .pi * 0.51, shows: "player.toggle", shot: "duo-tabletop-lyrics")
        XCTAssertTrue(control("lyrics.content").exists)
        XCTAssertTrue(play.isHittable)
        XCTAssertEqual(control("player.time").label, elapsed)
        XCUIDevice.shared.orientation = .portrait
        pose(hinge, angle: 0, shows: "player.toggle", shot: "duo-closed-lyrics")
        XCTAssertTrue(control("lyrics.content").exists)
        wait(control("player.title"), "label CONTAINS 'Aurora 01'")
        XCTAssertEqual(control("player.time").label, elapsed)
        tap("player.close")
        XCTAssertTrue(control("mini.open").waitForExistence(timeout: 6))
    }

    func testDuoSearch() throws {
        guard #available(iOS 27.1, *), let hinge = XCUIDevice.shared.hinge else {
            throw XCTSkip("Requires the iPhone Duo simulator.")
        }
        hinge.angle = 0
        start("zh-Hant", appearance: "light")
        tab("首頁", shows: "open.connect")
        shot("duo-outer-home")
        pose(hinge, angle: .pi, shows: "open.connect", shot: "duo-open-home")
        XCTAssertGreaterThanOrEqual(control("open.connect").frame.minY, 15)
        tap("open.connect")
        XCTAssertTrue(control("connect.enabled").waitForExistence(timeout: 6))
        tap("modal.close")
        XCTAssertTrue(control("connect.enabled").waitForNonExistence(timeout: 6))
        tab("搜尋", shows: "search.input")
        let field = tap("search.input")
        field.typeText("Aurora\n")
        let hit = try fixtureSong()
        shot("duo-open-search")
        pose(hinge, angle: .pi * 0.6, shows: "search.input", shot: "duo-book-search")
        XCTAssertTrue(hit.isHittable)
        XCTAssertLessThan(field.frame.maxX, hit.frame.minX)
        pose(hinge, angle: 0, shows: "search.input", shot: "duo-outer-search")
        XCTAssertTrue(hit.waitForExistence(timeout: 5))
        XCTAssertTrue(hit.isHittable)
    }

    func testDuoSettings() throws {
        guard #available(iOS 27.1, *), let hinge = XCUIDevice.shared.hinge else {
            throw XCTSkip("Requires the iPhone Duo simulator.")
        }
        hinge.angle = 0
        start("zh-Hant", appearance: "light")
        tab("設定", shows: "general.language")
        shot("duo-outer-settings")
        pose(hinge, angle: .pi, shows: "general.language", shot: "duo-open-settings")
        XCTAssertTrue(control("cache.limit").exists)
        let heading = control("settings.heading").frame
        let rail = control("settings.general").frame
        print("Sonara settings title \(heading), rail \(rail)")
        XCTAssertGreaterThanOrEqual(heading.minY, 15)
        XCTAssertLessThan(heading.maxY, rail.minY)
        section("audio", shows: "eq.power")
        shot("duo-open-audio")
        pose(hinge, angle: .pi * 0.6, shows: "eq.power", shot: "duo-book-audio")
        pose(hinge, angle: .pi, shows: "eq.power", shot: "duo-unfolded-audio")
        section("general", shows: "general.language")
        XCUIDevice.shared.orientation = .landscapeLeft
        // Wait for the vertical category rail to become a horizontal strip
        // before capturing the rotated layout.
        let railBecameStrip = XCTNSPredicateExpectation(predicate: NSPredicate { object, _ in
            guard let element = object as? XCUIElement else { return false }
            return element.frame.minX > 100 && element.frame.minY < 230
        }, object: control("settings.appearance"))
        XCTAssertEqual(XCTWaiter.wait(for: [railBecameStrip], timeout: 8), .completed)
        XCTAssertTrue(control("general.language").isHittable)
        shot("duo-rotated-settings")
        XCUIDevice.shared.orientation = .portrait
        pose(hinge, angle: 0, shows: "general.language", shot: "duo-closed-settings")
    }
    #endif

    func testLanguageLayout() throws {
        start("de")
        tab("Einstellungen", shows: "general.language")
        XCTAssertTrue(app.staticTexts["Sprache"].waitForExistence(timeout: 4))
        shot("de-settings")
        section("appearance", shows: "wallpaper.ui")
        shot("de-appearance")
        start("zh-Hant")
        tab("設定", shows: "general.language")
        XCTAssertTrue(app.staticTexts["語言"].waitForExistence(timeout: 4))
        shot("tw-settings")
    }

    func testImportMenu() throws {
        start()
        tab("Library", shows: "library.songs")
        for choice in ["Import Music", "Import Folder"] {
            tap("music.add")
            let item = app.buttons[choice].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5))
            item.tap()
            let cancel = app.buttons.matching(NSPredicate(format: "label IN %@",
                ["Cancel", "取消", "Annulla"])).firstMatch
            XCTAssertTrue(cancel.waitForExistence(timeout: 10))
            cancel.tap()
            XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))
            XCTAssertTrue(control("music.add").isHittable)
        }
    }

    func testExportLogsCanBeCancelledAndRetried() throws {
        start()
        tab("Settings", shows: "general.language")
        // iOS can expose a clipped tab before it has a valid activation point.
        // Scroll the visible category strip before interacting with its last tab.
        let about = control("settings.about")
        let row = control("settings.general").frame.midY / app.frame.height
        let from = app.coordinate(withNormalizedOffset: .init(dx: 0.88, dy: row))
        let to = app.coordinate(withNormalizedOffset: .init(dx: 0.10, dy: row))
        for _ in 0..<3 {
            if about.exists, !about.frame.isEmpty, app.frame.contains(about.frame) { break }
            from.press(forDuration: 0.08, thenDragTo: to)
        }
        tap("settings.about")
        let export = control("about.exportLogs")
        XCTAssertTrue(export.waitForExistence(timeout: 6))
        let cancel = app.buttons.matching(NSPredicate(format: "label IN %@",
            ["Cancel", "取消", "Annulla"])).firstMatch
        for _ in 0..<2 {
            XCTAssertTrue(export.isEnabled)
            export.tap()
            XCTAssertTrue(cancel.waitForExistence(timeout: 10))
            cancel.tap()
            XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))
            XCTAssertFalse(app.alerts.firstMatch.exists)
        }
    }

    func testSettings() throws {
        start()
        tab("Settings", shows: "general.language")
        shot("settings")
        section("audio", shows: "eq.power")
        shot("equalizer")
        tap("audio.eq")
        XCTAssertTrue(control("eq.toggle").waitForExistence(timeout: 4))
        shot("equalizer-detail")
        app.navigationBars.buttons.firstMatch.tap()
        tap("audio.signal")
        XCTAssertTrue(app.navigationBars["Signal Path"].waitForExistence(timeout: 5))
        shot("signal-path")
    }

    func testSearch() throws {
        start()
        tab("Search", shows: "search.input")
        let input = tap("search.input")
        input.typeText("Aurora")
        _ = try fixtureSong()
        shot("search-results")
        tap("search.scope.albums")
        let album = app.buttons.matching(NSPredicate(format: "identifier == 'item.album' AND label CONTAINS 'Aurora'")).firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: 7))
        album.tap()
        XCTAssertTrue(control("list.play").waitForExistence(timeout: 6))
        app.navigationBars.buttons.firstMatch.tap()
        tap("search.scope.tracks")
        let first = try fixtureSong()
        first.tap()
        wait(control("mini.open"), "label CONTAINS 'Aurora 01'")
        if control("mini.toggle").label == "Pause" { tap("mini.toggle") }
        tap("search.clear")
        XCTAssertTrue(control("search.term").waitForExistence(timeout: 6))
        XCTAssertTrue(control("search.hit.track").waitForExistence(timeout: 4))
        XCTAssertTrue(control("search.hit.album").waitForExistence(timeout: 4))
        shot("search-history")
        tap("search.term")
        _ = try fixtureSong()
        shot("search-again")
    }

    func testChinesePlayer() throws {
        start("zh-Hans")
        tab("音乐库", shows: "library.songs")
        tap("library.songs")
        tap("sort.title")
        let first = try fixtureSong()
        first.tap()
        wait(control("mini.open"), "label CONTAINS 'Aurora 01'")
        tap("mini.open")
        let toggle = control("player.toggle")
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        wait(control("player.time"), "label != '0:00' AND label != ''", timeout: 12)
        shot("zh-player")
        toggle.tap()
        tap("player.lyrics")
        XCTAssertTrue(control("lyrics.line.1").waitForExistence(timeout: 5))
        shot("zh-lyrics")
        tap("player.lyrics")
        XCTAssertTrue(control("player.signal").waitForExistence(timeout: 5))
        defer { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(control("player.toggle").waitForExistence(timeout: 6))
        shot("zh-landscape")
        XCUIDevice.shared.orientation = .portrait
        tap("player.queue")
        XCTAssertTrue(control("queue.menu").waitForExistence(timeout: 7))
        shot("zh-queue")
    }

    func testGlassBackground() throws {
        start("zh-Hans", appearance: "dark")
        tab("设置", shows: "general.language")
        XCTAssertTrue(control("cache.limit").waitForExistence(timeout: 5))
        shot("zh-glass")
        section("audio", shows: "eq.power")
        shot("zh-audio-dark")
        section("appearance", shows: "theme.mode")
        shot("zh-icons-dark")
        let item = control("wallpaper.ui")
        if !item.isHittable || item.frame.maxY > app.frame.height * 0.78 {
            let from = app.coordinate(withNormalizedOffset: .init(dx: 0.84, dy: 0.71))
            let to = app.coordinate(withNormalizedOffset: .init(dx: 0.84, dy: 0.34))
            from.press(forDuration: 0.12, thenDragTo: to)
        }
        tap("wallpaper.ui")
        XCTAssertTrue(control("wallpaper.photos").waitForExistence(timeout: 4))
        XCTAssertTrue(control("wallpaper.files").exists)
        XCTAssertFalse(control("wallpaper.aurora").exists)
        shot("zh-wallpaper")
    }

    func testBookmarkRelaunch() throws {
        func showAlbum() {
            start()
            tab("Library", shows: "library.albums")
            tap("library.albums")
            let field = app.buttons.matching(NSPredicate(format: "identifier == 'item.album' AND label CONTAINS 'Aurora'")).firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.tap()
            XCTAssertTrue(control("item.bookmark").waitForExistence(timeout: 6))
        }
        showAlbum()
        let previous = control("item.bookmark").isSelected
        tap("item.bookmark")
        wait(control("item.bookmark"), previous ? "selected == false" : "selected == true")
        app.terminate()
        showAlbum()
        XCTAssertNotEqual(control("item.bookmark").isSelected, previous)
        tap("item.bookmark")
        wait(control("item.bookmark"), previous ? "selected == true" : "selected == false")
        tap("album.artist")
        XCTAssertTrue(control("list.play").waitForExistence(timeout: 5))
        shot("artist-page")
    }

    func testLibrary() throws {
        start("zh-Hans")
        tab("音乐库", shows: "library.albums")
        tap("library.albums")
        let album = app.buttons.matching(NSPredicate(format: "identifier == 'item.album' AND label CONTAINS 'Aurora'")).firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: 7))
        shot("zh-albums")
        album.tap()
        XCTAssertTrue(control("list.play").waitForExistence(timeout: 5))
        shot("zh-album")
        app.navigationBars.buttons.firstMatch.tap()
        tap("library.songs")
        tap("sort.title")
        _ = try fixtureSong()
        shot("zh-songs")
        tap("library.playlists")
        XCTAssertTrue(control("playlist.create").waitForExistence(timeout: 4))
        shot("zh-playlists")
        tap("library.artists")
        XCTAssertTrue(control("item.artist").waitForExistence(timeout: 5))
        shot("zh-artists")
        tap("library.folders")
        XCTAssertTrue(app.staticTexts["Aurora"].firstMatch.waitForExistence(timeout: 5) ||
                      app.buttons.matching(NSPredicate(format: "label CONTAINS 'Aurora'")).firstMatch.exists)
        shot("zh-folders")
        tab("首页", shows: "open.connect")
        shot("zh-home")
    }

    func testChineseNavigation() throws {
        start("zh-Hans")
        tab("设置", shows: "general.language")
        XCTAssertTrue(control("cache.limit").waitForExistence(timeout: 7))
        shot("zh-settings")
        section("appearance", shows: "theme.mode")
        shot("zh-appearance")
        section("audio", shows: "eq.power")
        shot("zh-audio")
        section("lyrics", shows: "lyrics.karaoke")
        shot("zh-lyrics-options")
        section("connect", shows: "connect.enabled")
        shot("zh-connect")
        section("plugins", shows: "plugin.local")
        shot("zh-plugins")
        tap("plugins.directory")
        let plugin = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Jellyfin'")).firstMatch
        XCTAssertTrue(plugin.waitForExistence(timeout: 7) || app.staticTexts["Jellyfin"].exists)
        shot("zh-plugin-directory")
    }
}
