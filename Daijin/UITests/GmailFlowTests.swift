import XCTest

/// Drives the Gmail screens against a pretend mailbox. Every alert is synthetic
/// and nothing reaches Google.
@MainActor
final class GmailFlowTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["DAIJIN_TEST_LEDGER"] = UUID().uuidString
    }

    /// Connect, look, import, check, sync again. The second sync adds nothing.
    func testForwardedAlertsBecomePurchasesOnce() {
        openGmail("alerts")
        capture("gmail-consent")
        tap(app.buttons["connect-gmail"])
        XCTAssertTrue(app.buttons["Import 7 payments"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["DECATHLON"].exists)
        capture("gmail-preview")

        // Give the Axis card an account now, and leave the HSBC one for Review.
        tap(app.buttons.matching(identifier: "account-hint").firstMatch)
        tap(app.buttons["New account"])
        XCTAssertTrue(app.textFields["account-name"].waitForExistence(timeout: 20))
        capture("gmail-new-account")
        tap(app.buttons["save-account"])
        XCTAssertTrue(app.staticTexts["Axis Credit Card"].waitForExistence(timeout: 20))
        tap(app.buttons["import-gmail"])
        expectStatus("7 payments to check")
        capture("gmail-needs-review")

        tap(app.buttons["Check now"])
        XCTAssertTrue(app.buttons["Check now"].waitForExistence(timeout: 20))
        expectStatus("7 payments to check")

        tap(app.buttons["Open Review"])
        let items = app.buttons.matching(identifier: "review-item")
        XCTAssertTrue(items.firstMatch.waitForExistence(timeout: 20))
        capture("gmail-review")
        tap(app.staticTexts["Axis card alerts"])
        XCTAssertTrue(app.buttons["All 4 look right"].waitForExistence(timeout: 20))
        capture("gmail-alerts")

        // An imported alert is an ordinary, editable purchase.
        tap(app.buttons.matching(identifier: "alert-row").firstMatch)
        XCTAssertTrue(app.textFields["amount"].waitForExistence(timeout: 20))
        XCTAssertEqual(app.textFields["amount"].value as? String, "480")
        tap(app.buttons["Cancel"])
        tap(app.buttons["accept-alerts"])
        XCTAssertTrue(app.staticTexts["Axis card alerts"].waitForNonExistence(timeout: 20))

        tap(app.staticTexts["HSBC card ·· 9876"])
        capture("gmail-unknown-card")
        tap(app.buttons["new-account"])
        tap(app.buttons["save-account"])
        tap(app.buttons["Add 1 payment"])
        XCTAssertTrue(app.staticTexts["HSBC card alerts"].waitForExistence(timeout: 20))

        app.tabBars.buttons.element(boundBy: 1).tap()
        XCTAssertTrue(app.staticTexts["DECATHLON"].waitForExistence(timeout: 20))
        XCTAssertEqual(app.staticTexts.matching(identifier: "DECATHLON").count, 1)
        capture("gmail-activity")
    }

    func testNoAlertsNoPaymentsAndExpiredAccessLookDifferent() {
        openGmail("empty")
        tap(app.buttons["connect-gmail"])
        expectStatus("No bank alerts yet")
        XCTAssertTrue(app.buttons["Check now"].exists)
        capture("gmail-waiting")

        relaunch("adverts")
        tap(app.buttons["connect-gmail"])
        expectStatus("Bank emails, but no payments")
        XCTAssertTrue(app.buttons["Look back 90 days"].exists)
        capture("gmail-no-matches")

        relaunch("expiring")
        tap(app.buttons["connect-gmail"])
        tap(app.buttons["import-gmail"])
        tap(app.buttons["Check now"])
        expectStatus("Google access ended")
        capture("gmail-expired")
        tap(app.buttons["Connect again"])
        expectStatus("7 payments to check")
    }

    func testOfflineAndRefusedAccess() {
        openGmail("offline")
        tap(app.buttons["connect-gmail"])
        expectStatus("Couldn’t reach Gmail")
        XCTAssertTrue(app.buttons["Try again"].exists)
        capture("gmail-offline")

        relaunch("refused")
        tap(app.buttons["connect-gmail"])
        XCTAssertTrue(app.buttons["Try again"].waitForExistence(timeout: 20))
        capture("gmail-refused")
    }

    func testStoppingLeavesTheLedgerAlone() {
        openGmail("slow")
        tap(app.buttons["connect-gmail"])
        capture("gmail-checking")
        tap(app.buttons["stop-gmail"])
        expectStatus("Connected")
        XCTAssertTrue(app.buttons["See the last 30 days"].exists)
    }

    func testDisconnectingKeepsOrRemovesPurchases() {
        for (choice, remains) in [("Keep purchases", true), ("Remove what Gmail added", false)] {
            relaunch("alerts")
            tap(app.buttons["connect-gmail"])
            tap(app.buttons.matching(identifier: "account-hint").firstMatch)
            tap(app.buttons["New account"])
            tap(app.buttons["save-account"])
            XCTAssertTrue(app.staticTexts["Axis Credit Card"].waitForExistence(timeout: 20))
            tap(app.buttons["import-gmail"])
            expectStatus("7 payments to check")
            tap(app.buttons["disconnect-gmail"])
            XCTAssertTrue(app.buttons[choice].waitForExistence(timeout: 20))
            capture("gmail-disconnect")
            tap(app.buttons[choice])
            XCTAssertTrue(app.buttons["connect-gmail"].waitForExistence(timeout: 20))
            app.navigationBars.buttons.firstMatch.tap()
            tap(app.navigationBars.buttons.firstMatch)
            tap(app.buttons["Done"])
            app.tabBars.buttons.element(boundBy: 1).tap()
            if remains {
                XCTAssertTrue(app.staticTexts["DECATHLON"].waitForExistence(timeout: 20))
            } else {
                Thread.sleep(forTimeInterval: 1)
                XCTAssertFalse(app.staticTexts["DECATHLON"].exists)
            }
        }
    }

    // MARK: - Helpers

    private func openGmail(_ scenario: String) {
        app.launchEnvironment["DAIJIN_FAKE_GMAIL"] = scenario
        app.launch()
        tap(app.buttons["start-personal"])
        tap(app.buttons["settings"])
        tap(app.buttons["sources"])
        tap(app.buttons["gmail"])
    }

    /// A fresh ledger with another pretend mailbox.
    private func relaunch(_ scenario: String) {
        app.terminate()
        app.launchEnvironment["DAIJIN_TEST_LEDGER"] = UUID().uuidString
        openGmail(scenario)
    }

    private func expectStatus(_ text: String, line: UInt = #line) {
        let status = app.staticTexts.matching(NSPredicate(format: "identifier == 'gmail-status' AND label == %@", text)).firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 20), "Expected \(text)", line: line)
    }

    private func tap(_ element: XCUIElement, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 20), "Missing \(element)", line: line)
        element.tap()
    }

    private func capture(_ name: String) {
        Thread.sleep(forTimeInterval: 0.6)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
