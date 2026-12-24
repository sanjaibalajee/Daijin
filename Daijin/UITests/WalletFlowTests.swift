import notify
import XCTest

/// Runs the real "Record Wallet tap" action with made-up taps against a
/// throwaway ledger. The app runs it when signalled (see `TapRehearsal`), so
/// this doesn't cover how Shortcuts itself starts the action.
@MainActor
final class WalletFlowTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["DAIJIN_TEST_LEDGER"] = UUID().uuidString
    }

    func testTapsArriveAndMissingAmountsWaitInReview() {
        openApplePay()
        capture("wallet-off")
        turnOn()
        expectStatus("Waiting for first tap")
        capture("wallet-waiting")

        // Below the fold at the largest text sizes.
        scroll(to: app.buttons["sample-tap"])
        capture("wallet-steps")
        tap(app.buttons["sample-tap"])
        XCTAssertTrue(app.buttons.matching(label("Works, nothing added")).firstMatch.waitForExistence(timeout: 90))
        scrollToTop()
        expectStatus("Waiting for first tap")

        send("full")
        expectStatus("First tap saved")
        capture("wallet-first-tap")

        send("no-amount")
        expectStatus("1 tap to check")
        capture("wallet-to-check")
        tap(app.buttons["Open Review"])
        tap(app.staticTexts["Blue Tokai"])
        let amount = app.textFields["amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 90))
        XCTAssertFalse(app.buttons["complete-draft"].isEnabled)
        capture("wallet-draft")
        tap(amount)
        amount.typeText("180")
        tap(app.buttons["complete-draft"])
        XCTAssertTrue(app.staticTexts["Blue Tokai"].waitForNonExistence(timeout: 90))

        app.tabBars.buttons.element(boundBy: 1).tap()
        XCTAssertTrue(app.staticTexts["Third Wave Coffee"].waitForExistence(timeout: 90))
        XCTAssertTrue(app.staticTexts["Blue Tokai"].exists)
        capture("wallet-activity")
    }

    /// The tap is safely saved, but the app is gone before the ledger opens.
    func testTapSavedWhileLockedArrivesOnceAtTheNextLaunch() {
        openApplePay()
        turnOn()
        expectStatus("Waiting for first tap")
        send("locked")
        app.terminate()
        for _ in 1...2 {
            app.launch()
            app.tabBars.buttons.element(boundBy: 1).tap()
            XCTAssertTrue(app.staticTexts["Third Wave Coffee"].waitForExistence(timeout: 90))
            XCTAssertEqual(app.staticTexts.matching(identifier: "Third Wave Coffee").count, 1)
            app.terminate()
        }
    }

    func testTurningOffKeepsOrRemovesAndThenRefusesTaps() {
        for (choice, remains) in [("Keep purchases", true), ("Remove what taps added", false)] {
            app.terminate()
            app.launchEnvironment["DAIJIN_TEST_LEDGER"] = UUID().uuidString
            openApplePay()
            turnOn()
            send("full")
            expectStatus("First tap saved")
            tap(app.buttons["turn-off-wallet"])
            XCTAssertTrue(app.buttons[choice].waitForExistence(timeout: 90))
            capture("wallet-turn-off")
            tap(app.buttons[choice])
            XCTAssertTrue(app.buttons["turn-on-wallet"].waitForExistence(timeout: 90))

            send("no-amount", expecting: "refused")

            app.navigationBars.buttons.firstMatch.tap()
            tap(app.navigationBars.buttons.firstMatch)
            tap(app.buttons["Done"])
            app.tabBars.buttons.element(boundBy: 1).tap()
            if remains {
                XCTAssertTrue(app.staticTexts["Third Wave Coffee"].waitForExistence(timeout: 90))
            } else {
                Thread.sleep(forTimeInterval: 1)
                XCTAssertFalse(app.staticTexts["Third Wave Coffee"].exists)
            }
            XCTAssertFalse(app.staticTexts["Blue Tokai"].exists)
        }
    }

    // MARK: - Helpers

    private func send(_ tap: String, expecting answer: String = "saved", line: UInt = #line) {
        let answered = XCTDarwinNotificationExpectation(notificationName: "dev.daijin.uitests.\(answer)")
        notify_post("dev.daijin.uitests.tap.\(tap)")
        XCTAssertEqual(XCTWaiter.wait(for: [answered], timeout: 90), .completed, "The tap wasn't \(answer)", line: line)
    }

    private func openApplePay() {
        app.launch()
        tap(app.buttons["start-personal"])
        tap(app.buttons["settings"])
        tap(app.buttons["sources"])
        tap(app.buttons["apple-pay"])
    }

    private func turnOn() {
        tap(app.buttons["new-account"])
        let name = app.textFields["account-name"]
        tap(name)
        name.typeText("Axis Card")
        tap(app.buttons["save-account"])
        let on = app.buttons["Turn on"]
        tap(on)
    }

    private func label(_ text: String) -> NSPredicate { NSPredicate(format: "label CONTAINS %@", text) }

    private func expectStatus(_ text: String, line: UInt = #line) {
        let status = app.staticTexts.matching(NSPredicate(format: "identifier == 'wallet-status' AND label == %@", text)).firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 90), "Expected \(text)", line: line)
    }

    private func scroll(to element: XCUIElement, line: UInt = #line) {
        for _ in 0..<6 where !(element.exists && element.isHittable) { app.swipeUp() }
        XCTAssertTrue(element.exists && element.isHittable, "Can't reach \(element)", line: line)
    }

    private func scrollToTop() {
        let status = app.staticTexts["wallet-status"]
        // From the middle, so the sheet itself isn't dragged away.
        for _ in 0..<6 where !(status.exists && status.isHittable) {
            app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.35)).press(
                forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.7))
            )
        }
    }

    private func tap(_ element: XCUIElement, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 90), "Missing \(element)", line: line)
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
