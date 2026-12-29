import XCTest

@MainActor
final class SonaraWatchUITests: XCTestCase {
    // UI fixtures are injected only into the QA watch simulator. No playback
    // commands ever reach a user's device or library from this test.
    func testPlayerAndDevices() throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.Fclosesource.sonara.qa.watchkitapp")
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launchEnvironment["SONARA_LAYOUT_FIXTURE"] = "1"
        app.launch()
        let controls = app.descendants(matching: .any)
        let device = controls["watch.devices"].firstMatch
        XCTAssertTrue(device.waitForExistence(timeout: 12))
        for id in ["watch.next", "watch.prev", "watch.transport", "watch.options", "watch.seek", "watch.playlists"] {
            XCTAssertTrue(controls[id].firstMatch.isHittable, "Inaccessible control: " + id)
        }
        attach("Phone")
        device.tap()
        let mac = app.buttons.matching(NSPredicate(format: "label CONTAINS 'MacBook'")).firstMatch
        XCTAssertTrue(mac.waitForExistence(timeout: 5))
        attach("Devices")
        mac.tap()
        XCTAssertTrue(controls.matching(NSPredicate(format: "label CONTAINS 'Moonrise'")).firstMatch.waitForExistence(timeout: 5))
        attach("Desktop")
        controls["watch.playlists"].firstMatch.tap()
        let list = controls["watch.list"].firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        attach("Playlists")
        list.tap()
        let song = controls["watch.song"].firstMatch
        XCTAssertTrue(song.waitForExistence(timeout: 5))
        XCTAssertTrue(controls["watch.playAll"].firstMatch.isHittable)
        attach("Songs")
        song.tap()
        let playing = controls.matching(NSPredicate(format: "label CONTAINS 'Nightfall'")).firstMatch
        XCTAssertTrue(controls["watch.transport"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(playing.exists)
        attach("Playing")
        controls["watch.options"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 5))
        attach("Options")
        let about = controls["watch.about"].firstMatch
        for _ in 0..<3 where !about.isHittable { app.swipeUp() }
        XCTAssertTrue(about.waitForExistence(timeout: 5))
        XCTAssertTrue(about.label.contains("Sonara "))
        XCTAssertTrue(about.label.contains("Sw1m813, Rhinemor & 9mb-Project"))
        attach("About")
    }

    func testVolumeAndDoubleTap() throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.Fclosesource.sonara.qa.watchkitapp")
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launchEnvironment["SONARA_LAYOUT_FIXTURE"] = "1"
        app.launch()
        let controls = app.descendants(matching: .any)
        let transport = controls["watch.transport"].firstMatch
        let track = controls["watch.trackInfo"].firstMatch
        let volume = controls["watch.volume"].firstMatch
        XCTAssertTrue(transport.waitForExistence(timeout: 12))
        let initialLabel = transport.label
        let initialLevel = try XCTUnwrap(volume.value as? String)
        attach("BeforeCrown")
        XCUIDevice.shared.rotateDigitalCrown(delta: 0.34, velocity: XCUIGestureVelocity(rawValue: 0.3))
        attach("VolumeAdjusted")
        XCTAssertNotEqual(volume.value as? String, initialLevel)
        XCTAssertEqual(transport.label, initialLabel)
        func waitForPlayback(_ initial: Bool) {
            let predicate = NSPredicate(format: initial ? "label == %@" : "label != %@", initialLabel)
            let ready = XCTNSPredicateExpectation(predicate: predicate, object: transport)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 3), .completed)
        }
        track.doubleTap()
        waitForPlayback(false)
        attach("DoubleTapPaused")
        track.doubleTap()
        waitForPlayback(true)
        track.tap()
        XCTAssertEqual(transport.label, initialLabel)
        transport.tap()
        waitForPlayback(false)
    }

    func testAlbumShelf() throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.Fclosesource.sonara.qa.watchkitapp")
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-albumOrder", "title"]
        app.launchEnvironment["SONARA_LAYOUT_FIXTURE"] = "1"
        app.launch()
        let controls = app.descendants(matching: .any)
        func button(_ key: String) -> XCUIElement { controls["watch." + key].firstMatch }
        XCTAssertTrue(button("playlists").waitForExistence(timeout: 12))
        button("playlists").tap()
        XCTAssertTrue(button("albums").waitForExistence(timeout: 6))
        button("albums").tap()
        let sleeve = button("albumCover")
        XCTAssertTrue(sleeve.waitForExistence(timeout: 8))
        let first = sleeve.label
        attach("AlbumStart")
        XCUIDevice.shared.rotateDigitalCrown(delta: 0.11, velocity: XCUIGestureVelocity(rawValue: 0.25))
        if sleeve.label == first {
            XCUIDevice.shared.rotateDigitalCrown(delta: -0.11, velocity: XCUIGestureVelocity(rawValue: 0.25))
        }
        XCTAssertNotEqual(first, sleeve.label)
        attach("Albums")
        for order in ["decade", "added", "title"] {
            button("albumSort").tap()
            let choice = button("order." + order)
            XCTAssertTrue(choice.waitForExistence(timeout: 4))
            if order == "decade" { attach("AlbumOrder") }
            choice.tap()
            XCTAssertTrue(sleeve.waitForExistence(timeout: 4))
            XCTAssertTrue(button("albumSort").isHittable)
            if order == "decade" {
                XCUIDevice.shared.rotateDigitalCrown(delta: 0.5, velocity: XCUIGestureVelocity(rawValue: 2.8))
                attach("AlbumDecade")
            }
        }
        sleeve.tap()
        let song = button("song")
        XCTAssertTrue(song.waitForExistence(timeout: 5))
        attach("AlbumSongs")
        song.tap()
        XCTAssertTrue(button("transport").waitForExistence(timeout: 5))
        XCTAssertTrue(controls.matching(NSPredicate(format: "label CONTAINS 'Nightfall'")).firstMatch.exists)
    }

    #if SONARA_PAIRED_TEST && targetEnvironment(simulator)
    // Opt in only on a paired simulator after watchCompanionPlayback has
    // seeded the QA phone with the silent Sonara Lab album.
    func testPairedPlayback() throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.Fclosesource.sonara.qa.watchkitapp")
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let controls = app.descendants(matching: .any)
        func named(_ name: String) -> XCUIElement {
            controls.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        }
        XCTAssertTrue(named("Aurora 03").waitForExistence(timeout: 20))
        attach("PairedPhone")
        controls["watch.playlists"].firstMatch.tap()
        let list = controls["watch.list"].firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        attach("PairedPlaylists")
        list.tap()
        let song = controls.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@",
                                                "watch.song", "Aurora 01")).firstMatch
        XCTAssertTrue(song.waitForExistence(timeout: 10))
        attach("PairedSongs")
        song.tap()
        let transport = controls["watch.transport"].firstMatch
        XCTAssertTrue(transport.waitForExistence(timeout: 10))
        XCTAssertTrue(named("Aurora 01").waitForExistence(timeout: 10))
        XCTAssertTrue(named("暂停").waitForExistence(timeout: 8))
        attach("PairedPlaying")
        let paused = NSPredicate(format: "label == %@", "播放")
        let info = controls["watch.trackInfo"].firstMatch
        info.doubleTap()
        XCTAssertTrue(controls.matching(paused).firstMatch.waitForExistence(timeout: 8))
        info.doubleTap()
        XCTAssertTrue(named("暂停").waitForExistence(timeout: 8))
        transport.tap()
        XCTAssertTrue(controls.matching(paused).firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(named("Aurora 01").exists)
        attach("PairedPaused")
    }
    #endif

    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
