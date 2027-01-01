import XCTest

@MainActor
final class RemoteTests: XCTestCase {
    private let remote = XCUIRemote.shared

    func testRemoteAndRoom() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("This test changes experimental preferences on a disposable simulator.")
        #else
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-silentUITest", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let play = app.buttons["playPause"]
        XCTAssertTrue(play.waitForExistence(timeout: 12), app.debugDescription)
        capture("Player")
        if !play.hasFocus { remote.press(.down) }
        XCTAssertTrue(play.hasFocus, app.debugDescription)
        remote.press(.select)
        let pausedLabel = NSPredicate(format: "label == %@", "暂停")
        wait(for: [expectation(for: pausedLabel, evaluatedWith: play)], timeout: 8)
        let progress = app.staticTexts["elapsed"]
        wait(for: [expectation(for: NSPredicate(format: "label != %@", "0:00"), evaluatedWith: progress)], timeout: 5)
        remote.press(.playPause)
        wait(for: [expectation(for: NSPredicate(format: "label == %@", "播放"), evaluatedWith: play)], timeout: 5)
        XCTAssertFalse(app.buttons["quickRoom"].exists)
        remote.press(.up)
        remote.press(.right)
        remote.press(.select)
        XCTAssertTrue(app.buttons["连接设备"].waitForExistence(timeout: 5), app.debugDescription)
        capture("Queue")
        remote.press(.up)
        remote.press(.right)
        remote.press(.select)
        XCTAssertTrue(app.staticTexts["Sonara Connect"].waitForExistence(timeout: 5), app.debugDescription)
        capture("Connect")
        remote.press(.up)
        remote.press(.right)
        remote.press(.select)
        let settings = app.cells.containing(.button, identifier: "roomSettings").firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 5), app.debugDescription)
        capture("Settings")
        XCTAssertTrue(settings.hasFocus, app.debugDescription)
        remote.press(.down)
        let autoNext = app.switches["autoNext"].firstMatch
        XCTAssertTrue(autoNext.waitForExistence(timeout: 5))
        let original = autoNext.value as? String
        capture("AutoNext")
        remote.press(.select)
        XCTAssertNotEqual(autoNext.value as? String, original)
        remote.press(.select)
        XCTAssertEqual(autoNext.value as? String, original)
        remote.press(.down)
        capture("Skip")
        remote.press(.down)
        let preload = app.switches["preloadNext"].firstMatch
        XCTAssertTrue(preload.waitForExistence(timeout: 5))
        let previous = preload.value as? String
        remote.press(.select)
        XCTAssertNotEqual(preload.value as? String, previous)
        remote.press(.select)
        XCTAssertEqual(preload.value as? String, previous)
        remote.press(.up)
        remote.press(.up)
        remote.press(.up)
        XCTAssertTrue(settings.hasFocus)
        remote.press(.select)
        let roomSwitch = app.switches["roomSwitch"].firstMatch
        XCTAssertTrue(roomSwitch.waitForExistence(timeout: 5), app.debugDescription)
        let enabled = roomSwitch.value as? String == "1"
        if !enabled { remote.press(.select) }
        XCTAssertEqual(roomSwitch.value as? String, "1")
        let calibration = app.cells.containing(.button, identifier: "calibrate").firstMatch
        XCTAssertTrue(calibration.waitForExistence(timeout: 5), app.debugDescription)
        capture("Room")
        if !calibration.hasFocus { remote.press(.down) }
        XCTAssertTrue(calibration.hasFocus, app.debugDescription)
        remote.press(.select)
        XCTAssertTrue(app.staticTexts["扫频校准"].waitForExistence(timeout: 5), app.debugDescription)
        capture("Calibration")
        remote.press(.menu)
        XCTAssertTrue(calibration.waitForExistence(timeout: 5))
        remote.press(.up)
        if !enabled { remote.press(.select) }
        remote.press(.menu)
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        #endif
    }

    private func capture(_ name: String) {
        // Wait for the system focus scale and shadow animation to finish.
        Thread.sleep(forTimeInterval: 0.4)
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.lifetime = .keepAlways
        screenshot.name = name
        add(screenshot)
    }
}

extension RemoteTests {
    func testBackNavigation() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-silentUITest", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let play = app.buttons["playPause"]
        XCTAssertTrue(play.waitForExistence(timeout: 12))
        if !play.hasFocus { remote.press(.down) }
        remote.press(.up)
        remote.press(.right)
        remote.press(.select)
        let connect = app.buttons["连接设备"]
        XCTAssertTrue(connect.waitForExistence(timeout: 5))
        if !connect.hasFocus { remote.press(.left) }
        XCTAssertTrue(connect.hasFocus)
        remote.press(.select)
        let scan = app.cells.containing(.button, identifier: "scanToConnect").firstMatch
        XCTAssertTrue(scan.waitForExistence(timeout: 5))
        if !scan.hasFocus { remote.press(.down) }
        remote.press(.select)
        XCTAssertTrue(app.buttons["refreshTVCode"].waitForExistence(timeout: 5))
        remote.press(.menu)
        XCTAssertTrue(scan.waitForExistence(timeout: 5))
        remote.press(.menu)
        XCTAssertTrue(connect.waitForExistence(timeout: 5))
        remote.press(.menu)
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        XCTAssertEqual(app.state, .runningForeground)
    }
}

extension RemoteTests {
    func testLyricsButton() {
        let app = XCUIApplication()
        app.launchArguments = ["-silentUITest"]
        app.launch()
        let button = app.buttons["toggleLyrics"]
        XCTAssertTrue(button.waitForExistence(timeout:10))
        if !app.buttons["playPause"].hasFocus { remote.press(.down) }
        for _ in 0..<5 where !button.hasFocus { remote.press(.left) }
        XCTAssertTrue(button.hasFocus)
        let empty = app.staticTexts["lyricsEmpty"]
        if !empty.exists { remote.press(.select) }
        XCTAssertTrue(empty.waitForExistence(timeout:4), app.debugDescription)
        remote.press(.select)
        XCTAssertTrue(app.buttons["playPause"].exists)
        XCTAssertTrue(empty.waitForNonExistence(timeout:4))
    }
}
