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

    private func scanAddress(_ app: XCUIApplication) {
        let scan = app.buttons["Scan"]
        if !scan.isHittable { app.swipeUp() }
        scan.tap()
        app.buttons["Use fixture QR address"].tap()
        let address = app.textFields["recipient"].firstMatch
        let filled = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "TNPeeaaFB7K9cmo4uQpcU32zGK8G1NYqeL"), object: address
        )
        XCTAssertEqual(XCTWaiter.wait(for: [filled], timeout: 8), .completed)
        XCTAssertFalse(app.buttons["review"].isEnabled)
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
        let app = launch(arguments + ["--nora-populated"])
        enterSend(app)
        XCTAssertTrue(app.buttons["review"].waitForExistence(timeout: 5))
        capture("Send-\(mode)", app: app)
        app.swipeUp()
        capture("Send-amount-\(mode)", app: app)
        review(app)
        XCTAssertTrue(app.buttons["confirm"].waitForExistence(timeout: 5))
        capture("Review-\(mode)", app: app)
    }

    func testDarkTransfer() {
        let app = launch(["--nora-welcome"])
        if app.buttons["Continue to Send"].exists { capture("Welcome-dark", app: app) }
        enterSend(app)
        capture("Send-empty-dark", app: app)
        app.buttons["asset-picker"].tap()
        capture("Picker-dark", app: app)
        app.buttons["Close"].tap()
        scanAddress(app)
        app.terminate()
        let populated = launch(["--nora-populated"])
        enterSend(populated)
        capture("Send-dark", app: populated)
        populated.swipeUp()
        capture("Send-amount-dark", app: populated)
        review(populated)
        XCTAssertTrue(populated.buttons["confirm"].waitForExistence(timeout: 5))
        capture("Review-dark", app: populated)
        populated.buttons["confirm"].tap()
        let pending = row("PENDING", app: populated)
        XCTAssertTrue(pending.waitForExistence(timeout: 6))
        capture("Pending-dark", app: populated)
        let confirmed = row("CONFIRMED", app: populated)
        XCTAssertTrue(confirmed.waitForExistence(timeout: 15))
        capture("History-dark", app: populated)
        confirmed.tap()
        XCTAssertTrue(populated.navigationBars["Nora receipt"].waitForExistence(timeout: 5))
        capture("Receipt-dark", app: populated)
        populated.tabBars.buttons["Settings"].tap()
        capture("Settings-dark", app: populated)
        let about = populated.staticTexts["About Nora"]
        for _ in 0..<3 where !about.isHittable { populated.swipeUp() }
        XCTAssertTrue(about.isHittable)
        about.tap()
        XCTAssertTrue(populated.navigationBars["About Nora"].waitForExistence(timeout: 5))
        capture("About-dark", app: populated)
    }

    func testFailed() {
        let app = launch(["--nora-populated", "--nora-fixture-failed"])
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

final class NoraThemeCaptures: XCTestCase {
    private func capture(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testLagoon() { captureTheme("lagoon") }
    func testEmber() { captureTheme("ember") }
    func testCircuit() { captureTheme("circuit") }

    func testThemeSelectionPersists() {
        let app = XCUIApplication()
        app.launchArguments = ["--nora-theme-fixture", "--nora-theme=lagoon"]
        app.launch()
        let menu = app.buttons["Nora navigation"]
        XCTAssertTrue(menu.waitForExistence(timeout: 12))
        menu.tap()
        app.buttons["Settings"].firstMatch.tap()
        let circuit = app.buttons["theme-circuit"]
        for _ in 0..<4 where !circuit.isHittable { app.swipeUp() }
        XCTAssertTrue(circuit.isHittable)
        circuit.tap()
        app.terminate()
        app.launchArguments = ["--nora-theme-fixture"]
        app.launch()
        XCTAssertTrue(app.buttons["Max"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.buttons["key-9"].exists)
    }

    private func captureTheme(_ name: String) {
        let app = XCUIApplication()
        app.launchArguments = ["--nora-theme-fixture", "--nora-theme=" + name]
        app.launch()
        let review = app.buttons["theme-review"]
        XCTAssertTrue(review.waitForExistence(timeout: 15))
        if name != "circuit" {
            let key = app.buttons["key-9"]
            XCTAssertTrue(key.exists)
            XCTAssertFalse(app.keyboards.firstMatch.exists)
        }
        capture(name + "-send", app)
        review.tap()
        XCTAssertTrue(app.staticTexts["Review transfer"].waitForExistence(timeout: 10))
        capture(name + "-review", app)
    }
}
