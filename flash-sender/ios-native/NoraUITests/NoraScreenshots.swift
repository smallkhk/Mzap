import XCTest

final class NoraScreenshots: XCTestCase {
    private func launch(_ arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--nora-fixture"] + arguments
        app.launch()
        return app
    }

    private func capture(_ name: String, app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func enterSend(_ app: XCUIApplication) {
        let welcome = app.buttons["Continue to Send"]
        if welcome.exists { welcome.tap() }
        XCTAssertTrue(app.buttons["asset-picker"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Shasta test token"].waitForExistence(timeout: 5))
    }

    private func fill(_ app: XCUIApplication) {
        let address = app.textFields["recipient"].firstMatch
        if !address.isHittable { app.swipeUp() }
        address.tap()
        address.typeText("TNPeeaaFB7K9cmo4uQpcU32zGK8G1NYqeL")
        let amount = app.textFields["amount"]
        if !amount.isHittable { app.swipeUp() }
        amount.tap()
        amount.typeText("12.5")
        app.swipeDown()
    }

    private func screenPair(_ mode: String, arguments: [String]) {
        let app = launch(arguments + ["--nora-populated", "-nora.welcomed", "YES"])
        enterSend(app)
        XCTAssertTrue(app.buttons["review"].waitForExistence(timeout: 5))
        capture("Send-\(mode)", app: app)
        app.buttons["review"].tap()
        XCTAssertTrue(app.buttons["confirm"].waitForExistence(timeout: 5))
        capture("Review-\(mode)", app: app)
    }

    func testDarkTransfer() {
        let app = launch(["-nora.welcomed", "NO"])
        if app.buttons["Continue to Send"].exists { capture("Welcome-dark", app: app) }
        enterSend(app)
        capture("Send-empty-dark", app: app)
        app.buttons["asset-picker"].tap()
        capture("Picker-dark", app: app)
        app.buttons["Close"].tap()
        fill(app)
        capture("Send-dark", app: app)
        app.buttons["review"].tap()
        XCTAssertTrue(app.buttons["confirm"].waitForExistence(timeout: 5))
        capture("Review-dark", app: app)
        app.buttons["confirm"].tap()
        let pending = app.staticTexts["Submitted · Awaiting confirmation"]
        XCTAssertTrue(pending.waitForExistence(timeout: 6))
        capture("Pending-dark", app: app)
        XCTAssertTrue(app.staticTexts["Confirmed"].waitForExistence(timeout: 15))
        capture("History-dark", app: app)
        app.staticTexts["Confirmed"].tap()
        XCTAssertTrue(app.navigationBars["Nora receipt"].waitForExistence(timeout: 5))
        capture("Receipt-dark", app: app)
        app.tabBars.buttons["Settings"].tap()
        capture("Settings-dark", app: app)
        if !app.staticTexts["About Nora"].isHittable { app.swipeUp() }
        app.staticTexts["About Nora"].tap()
        capture("About-dark", app: app)
    }

    func testLight() { screenPair("light", arguments: ["--nora-light"]) }

    func testLargeType() {
        screenPair("accessibility", arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
    }
}
