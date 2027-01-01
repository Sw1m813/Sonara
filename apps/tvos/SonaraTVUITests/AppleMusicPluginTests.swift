// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest

@MainActor
final class AppleMusicPluginTests: XCTestCase {
    private let remote = XCUIRemote.shared

    private func focus(_ element: XCUIElement, limit: Int = 14) {
        var n = 0
        while !element.hasFocus && n < limit {
            remote.press(.down)
            n += 1
        }
    }

    private func focused(_ app: XCUIApplication) -> String {
        app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).allElementsBoundByIndex
            .map { "\($0.elementType.rawValue):\($0.identifier):\($0.label)" }.joined(separator: " | ")
    }

    /// 连接已配对的 iPhone，让手机端 Connect 页面出现「向电视发送插件 ZIP」。
    func testConnectToPhone() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("simulator only")
        #else
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-silentUITest", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        XCTAssertTrue(app.buttons["playPause"].waitForExistence(timeout: 15), app.debugDescription)
        remote.press(.up)
        remote.press(.right)
        remote.press(.right)
        remote.press(.select)
        let choose = app.cells.containing(.button, identifier: "chooseDevice").firstMatch
        XCTAssertTrue(choose.waitForExistence(timeout: 8), "focus: \(focused(app))\n\(app.debugDescription)")
        focus(choose)
        if !choose.hasFocus { remote.press(.right) }
        focus(choose)
        XCTAssertTrue(choose.hasFocus, "focus: \(focused(app))")
        remote.press(.select)

        let phone = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'iOS'")).firstMatch
        XCTAssertTrue(phone.waitForExistence(timeout: 8), "focus: \(focused(app))\n\(app.debugDescription)")
        if !phone.hasFocus { focus(phone) }
        XCTAssertTrue(phone.hasFocus, "focus: \(focused(app))\n\(app.debugDescription)")
        remote.press(.select)
        print("TVHANDOFF-AFTER-CONNECT focus: \(focused(app))")
        let offer = app.alerts["安装电视插件？"]
        print("TVHANDOFF-WAITING-FOR-OFFER")
        var appeared = false
        let deadline = Date().addingTimeInterval(300)
        while Date() < deadline {
            if offer.exists { appeared = true; break }
            // 手机连接后会自动推送当前队列；Apple Music 歌曲接力失败会弹「好」提示，先关掉。
            let ok = app.buttons["好"].firstMatch
            if ok.exists {
                remote.press(.select)
                sleep(2)
                continue
            }
            sleep(1)
        }
        print("TVHANDOFF-OFFER: \(appeared) focus: \(focused(app))")
        if appeared {
            let install = offer.buttons.matching(NSPredicate(format: "label IN %@", ["安装", "替换安装"])).firstMatch
            var n = 0
            while !install.hasFocus && n < 8 { remote.press(.right); n += 1 }
            print("TVHANDOFF-INSTALL-FOCUS: \(install.hasFocus) focus: \(focused(app))")
            remote.press(.select)
            sleep(6)
            print("TVHANDOFF-AFTER-INSTALL focus: \(focused(app)) texts: " + app.staticTexts.allElementsBoundByIndex.prefix(20).map { $0.label }.joined(separator: " | "))
        }
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.lifetime = .keepAlways
        shot.name = "tv-after-offer"
        add(shot)
        sleep(30)
        #endif
    }
}
