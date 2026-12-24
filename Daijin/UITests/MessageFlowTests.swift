import notify
import UIKit
import XCTest

/// Runs the real "Add bank SMS" and "Add bank email" actions with made-up
/// messages against a throwaway ledger. The app runs them when signalled (see
/// `TapRehearsal`), so this doesn't cover how Shortcuts itself starts them.
@MainActor
final class MessageFlowTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["DAIJIN_TEST_LEDGER"] = UUID().uuidString
    }

    /// The account is asked once, a person's payment stays in Review, and the
    /// same purchase by email adds nothing.
    func testMessagesArriveAndWaitForTheirAnswers() {
        openSource("bank-sms")
        capture("sms-off")
        tap(app.buttons["turn-on-messages"])
        expectStatus("Waiting for first message")
        capture("sms-waiting")
        scroll(to: app.buttons["sample-message"])
        capture("sms-steps")
        tap(app.buttons["sample-message"])
        XCTAssertTrue(app.buttons.matching(label("Works, nothing added")).firstMatch.waitForExistence(timeout: 90))

        // A code leaves nothing behind, not even a sign that it came.
        send("sms-code")
        XCTAssertEqual(status.label, "Waiting for first message")

        send("sms")
        send("sms-refund")
        expectStatus("2 payments to check")
        back()
        tap(app.buttons["mail"])
        capture("mail-off")
        tap(app.buttons["turn-on-messages"])
        expectStatus("Waiting for first email")
        capture("mail-waiting")
        send("mail")
        expectStatus("1 payment to check")
        send("sms-person")
        send("sms-unread")
        back()
        capture("sources-on")
        back()
        tap(app.buttons["Done"])

        app.tabBars.buttons.element(boundBy: 2).tap()
        capture("sms-review")
        tap(app.staticTexts["Axis card ·· 4321"].firstMatch)
        capture("sms-account")
        addAccount("Axis Card", button: "add-held")
        // The email about the same card was filed by the same answer.
        XCTAssertTrue(app.staticTexts["Axis card ·· 4321"].waitForNonExistence(timeout: 90))
        tap(app.staticTexts["Axis account ·· 0043"].firstMatch)
        addAccount("Axis Savings", button: "add-held")

        tap(app.staticTexts["Unclear bank SMS"])
        capture("sms-unclear")
        tap(app.buttons["Not a payment"])
        tap(app.buttons["Leave out"])

        for _ in 1...3 where app.staticTexts.matching(label("Axis card")).firstMatch.waitForExistence(timeout: 3) {
            tap(app.staticTexts.matching(label("Axis card")).firstMatch)
            capture("sms-check")
            tap(app.buttons["accept-alerts"])
            XCTAssertTrue(app.buttons["accept-alerts"].waitForNonExistence(timeout: 90))
        }
        tap(app.staticTexts["Axis account SMS"])
        tap(app.buttons["accept-alerts"])
        XCTAssertTrue(app.staticTexts["Ananya Rao".uppercased()].waitForExistence(timeout: 90))
        capture("sms-person")

        app.tabBars.buttons.element(boundBy: 1).tap()
        // One purchase from SMS and email, its refund, and the person.
        XCTAssertTrue(app.staticTexts["THIRD WAVE COFFEE"].waitForExistence(timeout: 90))
        capture("sms-activity")
        app.tabBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.staticTexts.matching(label("₹325")).firstMatch.waitForExistence(timeout: 90))
        capture("sms-today")
    }

    /// Wallet, the bank's app and the bank's SMS all report one Apple Pay purchase
    /// in an app. It counts once, and taking one of them away leaves it there.
    func testNotificationsAndSMSAboutOnePurchaseCountOnce() {
        openSource("wallet-notifications")
        capture("notices-off")
        send("wallet-notice", expecting: "refused")
        tap(app.buttons["turn-on-messages"])
        expectStatus("Waiting for first notification")
        capture("notices-waiting")
        scroll(to: app.buttons["sample-message"])
        tap(app.buttons["sample-message"])
        XCTAssertTrue(app.buttons.matching(label("Works, nothing added")).firstMatch.waitForExistence(timeout: 90))
        // An offer leaves nothing behind.
        send("notice-offer")
        back()
        tap(app.buttons["wallet-notifications"])
        expectStatus("Waiting for first notification")
        send("bank-notice", expecting: "refused")

        for source in ["bank-notifications", "bank-sms"] {
            back()
            tap(app.buttons[source])
            tap(app.buttons["turn-on-messages"])
            XCTAssertTrue(app.buttons["turn-on-messages"].waitForNonExistence(timeout: 90))
            capture(source)
        }
        send("bank-notice")
        send("wallet-notice")
        send("sms-now")
        send("notice-unread")
        back()
        capture("notices-sources")
        back()
        tap(app.buttons["Done"])

        app.tabBars.buttons.element(boundBy: 2).tap()
        capture("notices-review")
        tap(app.staticTexts["Axis card ·· 4321"].firstMatch)
        addAccount("Axis Card", button: "add-held")
        XCTAssertTrue(app.staticTexts["Axis card ·· 4321"].waitForNonExistence(timeout: 90))
        capture("notices-review-after")
        let toCheck = app.buttons.matching(NSPredicate(format: "identifier == 'review-item' AND NOT label CONTAINS 'Unclear'")).firstMatch
        for _ in 1...3 where toCheck.waitForExistence(timeout: 3) {
            toCheck.tap()
            capture("notices-check")
            tap(app.buttons["accept-alerts"])
            XCTAssertTrue(app.buttons["accept-alerts"].waitForNonExistence(timeout: 90))
        }

        app.tabBars.buttons.element(boundBy: 1).tap()
        XCTAssertTrue(app.staticTexts.matching(label("₹425")).firstMatch.waitForExistence(timeout: 90))
        capture("notices-activity")
        expectOnePurchase()

        app.tabBars.buttons.element(boundBy: 0).tap()
        tap(app.buttons["settings"])
        tap(app.buttons["sources"])
        tap(app.buttons["wallet-notifications"])
        scroll(to: app.buttons["turn-off-messages"])
        tap(app.buttons["turn-off-messages"])
        tap(app.buttons["Remove what Wallet added"])
        XCTAssertTrue(app.buttons["turn-on-messages"].waitForExistence(timeout: 90))
        back()
        back()
        tap(app.buttons["Done"])
        expectOnePurchase()
    }

    private func expectOnePurchase(line: UInt = #line) {
        app.tabBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.staticTexts.matching(label("₹425")).firstMatch.waitForExistence(timeout: 90), line: line)
        XCTAssertFalse(app.staticTexts.matching(label("₹850")).firstMatch.exists, line: line)
        app.tabBars.buttons.element(boundBy: 1).tap()
        let purchases = app.staticTexts.matching(NSPredicate(format: "label ==[c] 'Third Wave Coffee'"))
        XCTAssertTrue(purchases.firstMatch.waitForExistence(timeout: 90), line: line)
        XCTAssertEqual(purchases.count, 1, line: line)
    }

    /// The message is safely saved, but the app is gone before the ledger opens.
    func testAMessageSavedWhileLockedArrivesOnceAtTheNextLaunch() {
        openSource("bank-sms")
        tap(app.buttons["turn-on-messages"])
        expectStatus("Waiting for first message")
        send("sms-locked")
        app.terminate()
        for _ in 1...2 {
            app.launch()
            app.tabBars.buttons.element(boundBy: 2).tap()
            XCTAssertTrue(app.staticTexts["Axis card ·· 4321"].waitForExistence(timeout: 90))
            XCTAssertEqual(app.buttons.matching(identifier: "review-item").count, 1)
            app.terminate()
        }
    }

    func testTurningOffRefusesMessagesAndLeavesMailAlone() {
        openSource("bank-sms")
        send("sms", expecting: "refused")
        tap(app.buttons["turn-on-messages"])
        expectStatus("Waiting for first message")
        send("sms")
        back()
        tap(app.buttons["mail"])
        tap(app.buttons["turn-on-messages"])
        expectStatus("Waiting for first email")
        back()
        tap(app.buttons["bank-sms"])
        tap(app.buttons["turn-off-messages"])
        XCTAssertTrue(app.buttons["Remove what SMS added"].waitForExistence(timeout: 90))
        capture("sms-turn-off")
        tap(app.buttons["Remove what SMS added"])
        XCTAssertTrue(app.buttons["turn-on-messages"].waitForExistence(timeout: 90))
        send("sms", expecting: "refused")
        back()
        tap(app.buttons["mail"])
        send("mail")
        expectStatus("1 payment to check")
    }

    /// Nothing is read before Paste and nothing is saved before Add.
    func testPastingAMessageShowsItBeforeAdding() {
        app.launch()
        tap(app.buttons["start-personal"])
        paste("123456 is your OTP for INR 425.00 at CAFE. Axis Bank")
        XCTAssertTrue(app.staticTexts["paste-problem"].waitForExistence(timeout: 90))
        capture("paste-code")
        app.buttons["Cancel"].firstMatch.tap()
        app.buttons["Cancel"].firstMatch.tap()

        let text = "INR 750.00 spent on Axis Bank Debit Card XX5544 at BIG MARKET on 01-12-26 18:20:11 IST."
        paste(text)
        XCTAssertTrue(app.staticTexts["Axis debit card ·· 5544"].waitForExistence(timeout: 90))
        capture("paste-read")
        addAccount("Axis Savings", button: "add-pasted")

        app.tabBars.buttons.element(boundBy: 1).tap()
        XCTAssertTrue(app.staticTexts["BIG MARKET"].waitForExistence(timeout: 90))
        // The same message again: the account is remembered. Added, it would be a
        // question in Review.
        paste(text)
        XCTAssertTrue(app.staticTexts.matching(label("Axis Savings")).firstMatch.waitForExistence(timeout: 90))
        XCTAssertFalse(app.buttons["new-account"].exists)
        capture("paste-again")
    }

    // MARK: - Helpers

    private func paste(_ text: String) {
        UIPasteboard.general.string = text
        tap(app.buttons["add-entry"])
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 90))
        scroll(to: app.buttons["open-paste"])
        tap(app.buttons["open-paste"])
        capture("paste-empty")
        tap(app.buttons["Paste"].firstMatch)
    }

    private func addAccount(_ text: String, button: String) {
        tap(app.buttons["new-account"])
        let name = app.textFields["account-name"]
        tap(name)
        name.press(forDuration: 1.2)
        if app.menuItems["Select All"].waitForExistence(timeout: 2) { app.menuItems["Select All"].tap() }
        name.typeText(text)
        tap(app.buttons["save-account"])
        tap(app.buttons[button])
        XCTAssertTrue(app.buttons[button].waitForNonExistence(timeout: 90))
    }

    private func send(_ message: String, expecting answer: String = "saved", line: UInt = #line) {
        let answered = XCTDarwinNotificationExpectation(notificationName: "dev.daijin.uitests.\(answer)")
        notify_post("dev.daijin.uitests.tap.\(message)")
        XCTAssertEqual(XCTWaiter.wait(for: [answered], timeout: 90), .completed, "\(message) wasn't \(answer)", line: line)
    }

    private func openSource(_ id: String) {
        app.launch()
        tap(app.buttons["start-personal"])
        tap(app.buttons["settings"])
        tap(app.buttons["sources"])
        tap(app.buttons[id])
    }

    private func back() { app.navigationBars.buttons.firstMatch.tap() }
    private func label(_ text: String) -> NSPredicate { NSPredicate(format: "label CONTAINS %@", text) }
    private var status: XCUIElement { app.staticTexts["messages-status"] }

    private func expectStatus(_ text: String, line: UInt = #line) {
        let status = app.staticTexts.matching(NSPredicate(format: "identifier == 'messages-status' AND label == %@", text)).firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 90), "Expected \(text)", line: line)
    }

    private func scroll(to element: XCUIElement, line: UInt = #line) {
        for _ in 0..<8 where !(element.exists && element.isHittable) { app.swipeUp() }
        XCTAssertTrue(element.exists && element.isHittable, "Can't reach \(element)", line: line)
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
