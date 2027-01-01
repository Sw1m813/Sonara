// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest

@MainActor
final class ScanTests: XCTestCase {
    // Requires an empty, disposable simulator and a local test sender.
    // Do not save an attachment of a live invitation.
    func testScanPhone() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip()
        #else
        guard ProcessInfo.processInfo.environment["SONARA_QR_FIXTURE"] == "1" else {
            throw XCTSkip("Only run with a test sender on a disposable simulator.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        let remote = XCUIRemote.shared
        app.launchArguments = ["-silentUITest", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let play = app.buttons["playPause"]
        XCTAssertTrue(play.waitForExistence(timeout: 12))
        if !play.hasFocus { remote.press(.down) }
        remote.press(.up)
        remote.press(.right)
        remote.press(.select)
        XCTAssertTrue(app.buttons["连接设备"].waitForExistence(timeout: 5))
        remote.press(.up)
        remote.press(.right)
        remote.press(.select)
        let scan = app.cells.containing(.button, identifier: "scanToConnect").firstMatch
        XCTAssertTrue(scan.waitForExistence(timeout: 5), app.debugDescription)
        if !scan.hasFocus { remote.press(.down) }
        XCTAssertTrue(scan.hasFocus, app.debugDescription)
        remote.press(.select)
        let refresh = app.buttons["refreshTVCode"]
        XCTAssertTrue(refresh.waitForExistence(timeout: 5), app.debugDescription)
        remote.press(.menu)
        XCTAssertTrue(scan.waitForExistence(timeout: 5))
        if !scan.hasFocus { remote.press(.down) }
        remote.press(.select)
        XCTAssertTrue(refresh.waitForExistence(timeout: 5))
        print("Awaiting local QR scan")
        let approve = app.buttons["approveTVSource"]
        XCTAssertTrue(approve.waitForExistence(timeout: 45), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Sonara iPhone Loopback"].exists)
        if !approve.hasFocus { remote.press(.up) }
        XCTAssertTrue(approve.hasFocus, app.debugDescription)
        remote.press(.select)
        XCTAssertTrue(app.buttons["sharedPlugins"].waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Sonara iPhone Loopback"].exists)
        #endif
    }
}
