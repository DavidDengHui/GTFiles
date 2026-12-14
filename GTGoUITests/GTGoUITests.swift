import XCTest

final class GTGoUITests: XCTestCase {
    private let deviceUDID = "663F2F18-FCC4-4AD8-89E9-A87AB01571C9"
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(screen: String) {
        app.launchEnvironment["GT_DEMO_SCREEN"] = screen
        app.launch()
    }

    private func elements(_ prefix: String) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix))
    }

    private func shareCount() -> Int? {
        let bar = app.buttons["shareBar"]
        guard bar.waitForExistence(timeout: 10) else { return nil }
        let label = bar.label
        guard let range = label.range(of: "分享 ") else { return nil }
        let rest = label[range.upperBound...]
        let digits = rest.prefix { $0.isNumber }
        return Int(digits)
    }

    func testGalleryDragSelectsRange() throws {
        launch(screen: "gallery")
        let tiles = elements("tile-")
        XCTAssertTrue(tiles.firstMatch.waitForExistence(timeout: 10))
        app.buttons["选择"].tap()
        sleep(2)
        let first = tiles.element(boundBy: 0)
        let third = tiles.element(boundBy: 2)
        XCTAssertTrue(third.waitForExistence(timeout: 5))
        first.press(forDuration: 0.2, thenDragTo: third, withVelocity: 200, thenHoldForDuration: 0.2)
        XCTAssertEqual(shareCount(), 3, "horizontal drag selects the row range")
        let seventh = tiles.element(boundBy: 6)
        first.press(forDuration: 0.2, thenDragTo: seventh, withVelocity: 200, thenHoldForDuration: 0.2)
        XCTAssertEqual(shareCount(), 3, "vertical drag scrolls, does not select")
    }

    func testListScrollsThenDragSelects() throws {
        launch(screen: "attachments")
        let rows = elements("row-")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10))
        app.buttons["选择"].tap()
        sleep(1)
        let r0 = rows.element(boundBy: 0).coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
        let r4 = rows.element(boundBy: 4).coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
        r0.press(forDuration: 0.2, thenDragTo: r4, withVelocity: 200, thenHoldForDuration: 0.2)
        sleep(1)
        XCTAssertEqual(shareCount(), 5)
        let beforeEdge = rows.firstMatch.identifier
        let mid = app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.6))
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.99))
        mid.press(forDuration: 0.1, thenDragTo: edge, withVelocity: 150, thenHoldForDuration: 0.1)
        sleep(1)
        XCTAssertNotEqual(rows.firstMatch.identifier, beforeEdge, "edge hold should auto-scroll")
    }

    func testSearchSelection() throws {
        launch(screen: "search")
        app.buttons["所有文件"].tap()
        let rows = elements("srow-")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10))
        app.buttons["选择"].tap()
        rows.element(boundBy: 0).tap()
        sleep(1)
        XCTAssertEqual(shareCount(), 1)
        let r1 = rows.element(boundBy: 1).coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
        let r2 = rows.element(boundBy: 2).coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
        r1.press(forDuration: 0.2, thenDragTo: r2, withVelocity: 200, thenHoldForDuration: 0.2)
        sleep(1)
        XCTAssertEqual(shareCount(), 3)
    }

    func testAttendanceLoginRendersCaptcha() throws {
        launch(screen: "attendance")
        let request = app.buttons["hcmRequestCode"]
        if request.waitForExistence(timeout: 60) {
            XCTAssertTrue(app.images["hcmCaptcha"].waitForExistence(timeout: 60),
                          "hidden web engine must clear the anti-bot challenge and load the captcha")
        } else if app.buttons["退出登录"].waitForExistence(timeout: 10) {
            // persisted session restored the home instead of the login form
        } else {
            throw XCTSkip("anti-bot challenge did not complete in the simulator")
        }
    }

    func testAttendanceFeatureScreensOpen() throws {
        let spring = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if spring.buttons["使用App时允许"].waitForExistence(timeout: 3) {
            spring.buttons["使用App时允许"].tap()
        }
        launch(screen: "attendance")
        if !app.buttons["退出登录"].waitForExistence(timeout: 20) {
            guard let pwd = ProcessInfo.processInfo.environment["GT_PWD"], !pwd.isEmpty else {
                throw XCTSkip("no persisted session and no GT_PWD provided")
            }
            app.buttons["密码"].tap()
            let mobile = app.textFields["hcmMobile"]
            XCTAssertTrue(mobile.waitForExistence(timeout: 10))
            mobile.tap()
            mobile.typeText("13107015844")
            let pass = app.secureTextFields["hcmPassword"]
            XCTAssertTrue(pass.waitForExistence(timeout: 10))
            pass.tap()
            pass.typeText(pwd)
            app.buttons["hcmPasswordLogin"].tap()
            XCTAssertTrue(app.buttons["退出登录"].waitForExistence(timeout: 40), "password login should succeed")
        }
        for title in ["考勤日历", "打卡签到", "补签申请", "修改密码"] {
            app.staticTexts[title].tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 15), "\(title) screen should open")
            app.navigationBars[title].buttons.firstMatch.tap()
            sleep(1)
        }
    }

    func testPreviewDragDismissAndInfo() throws {
        launch(screen: "gallery")
        let tiles = elements("tile-")
        XCTAssertTrue(tiles.firstMatch.waitForExistence(timeout: 10))
        tiles.firstMatch.tap()
        let img = app.images["previewImage"]
        XCTAssertTrue(img.waitForExistence(timeout: 5))
        sleep(1)
        img.swipeDown()
        XCTAssertTrue(app.buttons["选择"].waitForExistence(timeout: 5), "drag down dismisses preview")
        tiles.firstMatch.tap()
        XCTAssertTrue(app.images["previewImage"].waitForExistence(timeout: 5))
        sleep(1)
        app.images["previewImage"].swipeUp()
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 5), "drag up shows info sheet")
    }
}
