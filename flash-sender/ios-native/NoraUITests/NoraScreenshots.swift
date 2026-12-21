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
        let asset = app.buttons["asset-picker"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "Shasta test token"), object: asset)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed)
    }

    private func fill(_ app: XCUIApplication) {
        let scan = app.buttons["Scan"]
        if !scan.isHittable { app.swipeUp() }
        scan.tap()
        app.buttons["Use fixture QR address"].tap()
        XCTAssertNotNil(app.textFields["recipient"].firstMatch.value)
        let amount = app.textFields["amount"]
        if !amount.isHittable { app.swipeUp() }
        amount.tap()
        amount.typeText("12.5")
        app.swipeDown()
    }

    private func review(_ app: XCUIApplication) {
        let button = app.buttons["review"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: button)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed)
        button.tap()
    }

    private func row(_ status: String, app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "history-" + status).firstMatch
    }

    private func screenPair(_ mode: String, arguments: [String]) {
        let app = launch(arguments + ["--nora-populated", "-nora.welcomed", "YES"])
        enterSend(app)
        XCTAssertTrue(app.buttons["review"].waitForExistence(timeout: 5))
        capture("Send-\(mode)", app: app)
        review(app)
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
        review(app)
        XCTAssertTrue(app.buttons["confirm"].waitForExistence(timeout: 5))
        capture("Review-dark", app: app)
        app.buttons["confirm"].tap()
        let pending = row("PENDING", app: app)
        XCTAssertTrue(pending.waitForExistence(timeout: 6))
        capture("Pending-dark", app: app)
        let confirmed = row("CONFIRMED", app: app)
        XCTAssertTrue(confirmed.waitForExistence(timeout: 15))
        capture("History-dark", app: app)
        confirmed.tap()
        XCTAssertTrue(app.navigationBars["Nora receipt"].waitForExistence(timeout: 5))
        capture("Receipt-dark", app: app)
        app.tabBars.buttons["Settings"].tap()
        capture("Settings-dark", app: app)
        if !app.staticTexts["About Nora"].isHittable { app.swipeUp() }
        app.staticTexts["About Nora"].tap()
        capture("About-dark", app: app)
    }

    func testFailed() {
        let app = launch(["--nora-populated", "--nora-fixture-failed", "-nora.welcomed", "YES"])
        enterSend(app)
        review(app)
        let confirm = app.buttons["confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        let failed = row("FAILED", app: app)
        XCTAssertTrue(failed.waitForExistence(timeout: 15))
        failed.tap()
        XCTAssertTrue(app.navigationBars["Transfer details"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Share confirmed receipt"].exists)
        capture("Failed-dark", app: app)
    }

    func testLight() { screenPair("light", arguments: ["--nora-light"]) }

    func testLargeType() {
        screenPair("accessibility", arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
    }
}
