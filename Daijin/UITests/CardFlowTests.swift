import XCTest

/// The cards on Money and their pages on the sample ledger, and limits and bills
/// arriving from a pretend mailbox.
@MainActor
final class CardFlowTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.opensOnMoney()
        app.launchEnvironment["DAIJIN_TEST_LEDGER"] = UUID().uuidString
    }

    /// A card's page and the reminder, for looking at in light, dark and large text.
    func testScreens() {
        openSample()
        let card = app.buttons.matching(identifier: "card").firstMatch
        scroll(to: card)
        capture("home-card")
        card.tap()
        XCTAssertTrue(app.buttons["limit"].waitForExistence(timeout: 90))
        for page in 1...3 {
            capture("card-page-\(page)")
            app.swipeUp()
        }
    }

    /// From the bill on Money to its card, paying it, and taking that back.
    func testABillIsPaidFromItsCard() {
        openSample()
        let bill = app.buttons["next-bill"]
        scroll(to: bill)
        XCTAssertTrue(bill.label.contains("HSBC Live bill") && bill.label.contains("₹6,420, due"), bill.label)
        capture("home-cards")
        app.swipeUp(velocity: .slow)
        capture("home-cards-lower")
        app.swipeDown(velocity: .slow)
        bill.tap()
        XCTAssertTrue(app.buttons["limit"].waitForExistence(timeout: 90))
        capture("card")
        let paid = app.buttons["mark-paid"]
        scroll(to: paid)
        capture("card-bill")
        // Undo is offered for a few seconds, so nothing slow comes before it.
        paid.tap()
        tap(app.buttons["Undo"])
        XCTAssertTrue(app.buttons["bill-payment"].waitForNonExistence(timeout: 90))
        XCTAssertTrue(paid.waitForExistence(timeout: 90))
        paid.tap()
        XCTAssertTrue(app.buttons["bill-payment"].waitForExistence(timeout: 90))
        XCTAssertFalse(paid.exists)
        capture("card-paid")
        app.swipeUp()
        capture("card-spending")
        app.navigationBars.buttons.firstMatch.tap()
        // A past month has no cards: what they say is about today.
        app.swipeDown()
        app.swipeDown()
        tap(app.buttons["earlier"])
        XCTAssertTrue(bill.waitForNonExistence(timeout: 90))
    }

    /// A limit and a bill typed by hand, with what makes no sense held back.
    func testLimitsAndBillsCanBeTyped() {
        openSample()
        let cards = app.buttons.matching(identifier: "card")
        scroll(to: cards.firstMatch)
        XCTAssertEqual(cards.count, 2)
        cards.firstMatch.tap()
        let limit = app.buttons["limit"]
        XCTAssertTrue(limit.waitForExistence(timeout: 90))
        XCTAssertTrue(limit.label.contains("₹2,00,000"), limit.label)
        limit.tap()
        replaceAmount(with: "250000")
        capture("limit-editor")
        tap(app.buttons["save-card-limit"])
        let changed = NSPredicate(format: "label CONTAINS '₹2,50,000'")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: changed, object: limit)], timeout: 90), .completed)

        let add = app.buttons["add-bill"]
        // Out from under the offer to undo.
        app.swipeUp(velocity: .slow)
        scroll(to: add)
        add.tap()
        let amount = app.textFields["amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 90))
        XCTAssertFalse(app.buttons["save-bill"].isEnabled)
        amount.typeText("4300")
        app.textFields["minimum"].tap()
        app.textFields["minimum"].typeText("5000")
        XCTAssertFalse(app.buttons["save-bill"].isEnabled)
        app.textFields["minimum"].typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4) + "215")
        // The statement can't be from tomorrow, or no payment would count for it.
        tap(app.buttons["add-statement-day"])
        capture("bill-editor")
        tap(app.buttons["save-bill"])
        XCTAssertTrue(app.buttons["mark-paid"].waitForExistence(timeout: 90))
        XCTAssertTrue(app.buttons["bill"].firstMatch.label.contains("₹4,300"), app.buttons["bill"].firstMatch.label)
        capture("card-new-bill")
    }

    /// Limits and bills in mail wait in Review, and only saving them shows them.
    /// The reminder about such a bill opens it on Money.
    func testBillsAndLimitsFromMailWaitForAYes() {
        app.launchEnvironment["DAIJIN_NUDGE_SOON"] = "1"
        importMail("cards", payments: 3, accounts: ["Axis Credit Card", "Axis Bank"]) {
            XCTAssertEqual(self.app.descendants(matching: .any).matching(identifier: "bill-row").count, 2)
            self.capture("mail-preview")
        }
        XCTAssertTrue(app.buttons["period-total"].waitForExistence(timeout: 90))
        XCTAssertFalse(app.buttons["next-bill"].exists)

        app.openReview()
        XCTAssertTrue(app.buttons["review-item"].firstMatch.waitForExistence(timeout: 90))
        capture("mail-review")
        tap(app.buttons.matching(NSPredicate(format: "identifier == 'review-item' AND label CONTAINS 'limit'")).firstMatch)
        XCTAssertTrue(app.buttons["refuse-limit"].waitForExistence(timeout: 90))
        XCTAssertEqual(app.textFields["amount"].value as? String, "2,00,000")
        capture("mail-limit")
        app.answerAndLeaveReview(app.buttons["save-card-limit"])
        tap(app.buttons.matching(NSPredicate(format: "identifier == 'review-item' AND label CONTAINS 'bill'")).firstMatch)
        XCTAssertTrue(app.buttons["Save 2 bills"].waitForExistence(timeout: 90))
        XCTAssertEqual(app.textFields["amount"].value as? String, "12,400.50")
        capture("mail-bill")
        tap(app.buttons["save-bill"])
        // The first bill ever saved on this iPhone comes with an offer to remind.
        let noReminder = app.alerts.buttons["Not now"]
        if noReminder.waitForExistence(timeout: 5) { noReminder.tap() }
        XCTAssertTrue(app.buttons["save-bill"].waitForNonExistence(timeout: 90))
        app.leaveReview()

        app.openMoney()
        let bill = app.buttons["next-bill"]
        scroll(to: bill)
        XCTAssertTrue(bill.label.contains("₹12,400.50, due"), bill.label)
        capture("mail-home")
        bill.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "identifier == 'used' AND label CONTAINS '₹38,000 of ₹2,00,000'")).firstMatch.waitForExistence(timeout: 90)
            || app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'used' AND label CONTAINS '₹38,000 of ₹2,00,000'")).firstMatch.exists)
        capture("mail-card")

        app.navigationBars.buttons.firstMatch.tap()
        app.openSettings()
        app.openSetting("bill-reminder")
        let toggle = app.switches["due-toggle"].firstMatch
        let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        turnOn(toggle, home)
        capture("bill-reminder")
        XCUIDevice.shared.press(.home)
        let reminder = home.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'NotificationShortLookView' AND label CONTAINS 'A card bill is due'")
        ).firstMatch
        XCTAssertTrue(reminder.waitForExistence(timeout: 90))
        XCTAssertFalse(reminder.label.contains("₹"), reminder.label)
        reminder.tap()
        XCTAssertTrue(app.buttons["period-total"].waitForExistence(timeout: 90))
        XCTAssertTrue(toggle.waitForNonExistence(timeout: 90))
        scroll(to: bill)
    }

    /// An overdue bill stands at Money's top until the user says it is paid or puts it
    /// away. Put away, its card still says that it is unpaid.
    func testAnOverdueBillIsPaidOrPutAway() {
        importMail("overdue", payments: 2, accounts: ["Axis Credit Card"])
        app.openReview()
        tap(app.buttons.matching(NSPredicate(format: "identifier == 'review-item' AND label CONTAINS 'bill'")).firstMatch)
        app.answerAndLeaveReview(app.buttons["save-bill"])
        app.openMoney()
        let bill = app.buttons["next-bill"]
        XCTAssertTrue(bill.waitForExistence(timeout: 90))
        XCTAssertTrue(bill.label.contains("₹8,150, was due"), bill.label)
        capture("overdue")
        for answer in ["bill-paid", "bill-put-away"] {
            tap(app.buttons[answer])
            XCTAssertTrue(bill.waitForNonExistence(timeout: 90), answer)
            tap(app.buttons["undo"])
            XCTAssertTrue(bill.waitForExistence(timeout: 90), answer)
        }
        tap(app.buttons["bill-put-away"])
        XCTAssertTrue(bill.waitForNonExistence(timeout: 90))
        let card = app.buttons.matching(identifier: "card").firstMatch
        scroll(to: card)
        card.tap()
        let paid = app.buttons["mark-paid"]
        scroll(to: paid)
        capture("overdue-card")
    }

    /// Payments to people are one list, answered for at once or one by one.
    func testPaymentsToPeopleAreOneQuestion() {
        importMail("people", payments: 5, accounts: ["Axis Bank"])
        XCTAssertTrue(app.buttons["undecided"].label.contains("₹6,630"), app.buttons["undecided"].label)
        app.openReview()
        tap(app.buttons["people"])
        XCTAssertTrue(app.buttons["person-row"].firstMatch.waitForExistence(timeout: 90))
        capture("people")
        // In the largest text the answers come after the list.
        scroll(to: app.buttons["Count 4 as spending"])
        XCTAssertFalse(app.buttons["people-spending"].isEnabled)
        capture("people-answers")
        let meera = app.buttons.matching(NSPredicate(format: "identifier == 'person-row' AND label CONTAINS 'MEERA IYER'")).firstMatch
        for _ in 0..<8 where !meera.exists || meera.isSelected {
            if meera.exists, meera.isHittable { meera.tap() }
            // It can still be half behind the title.
            if !meera.exists || meera.isSelected { app.swipeDown(velocity: .slow) }
        }
        scroll(to: app.buttons["people-category"])
        tap(app.buttons["people-category"])
        tap(app.category("Groceries"))
        scroll(to: app.buttons["Count 3 as spending"])
        capture("people-chosen")
        scroll(to: app.buttons["people-spending"])
        tap(app.buttons["people-spending"])
        scroll(to: app.buttons["Count 1 as spending"])
        capture("people-left")
        scroll(to: app.buttons["people-transfers"])
        tap(app.buttons["people-transfers"])
        XCTAssertTrue(app.buttons["people-transfers"].waitForNonExistence(timeout: 90))
        app.leaveReview()
        app.openMoney()
        let counted = NSPredicate(format: "label CONTAINS '₹1,726'")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: counted, object: app.buttons["period-total"])], timeout: 90), .completed)
        XCTAssertFalse(app.buttons["undecided"].exists)
    }

    // MARK: - Helpers

    /// From a first start to Money, with every number in the mail given an account.
    private func importMail(_ name: String, payments: Int, accounts: [String], preview: () -> Void = {}) {
        app.launchEnvironment["DAIJIN_FAKE_GMAIL"] = name
        app.launch()
        app.startOwn()
        app.openSettings()
        app.openSetting("sources")
        tap(app.buttons["gmail"])
        tap(app.buttons["connect-gmail"])
        XCTAssertTrue(app.buttons["Import \(payments) payments"].waitForExistence(timeout: 90))
        preview()
        for name in accounts {
            let hint = app.buttons.matching(NSPredicate(format: "identifier == 'account-hint' AND label CONTAINS 'Choose account'")).firstMatch
            tap(hint)
            tap(app.buttons["New account"])
            tap(app.buttons["save-account"])
            XCTAssertTrue(app.staticTexts[name].waitForExistence(timeout: 90))
        }
        tap(app.buttons["import-gmail"])
        XCTAssertTrue(app.staticTexts["Last check"].waitForExistence(timeout: 90))
        capture("\(name)-connected")
        app.navigationBars.buttons.firstMatch.tap()
        tap(app.navigationBars.buttons.firstMatch)
        tap(app.buttons["Done"])
        app.openMoney()
    }

    /// iOS may ask for permission first, and takes its time under load.
    private func turnOn(_ toggle: XCUIElement, _ home: XCUIApplication) {
        XCTAssertTrue(toggle.waitForExistence(timeout: 90))
        let allow = home.alerts.buttons["Allow"]
        for _ in 0..<3 where toggle.value as? String != "1" {
            // The row is one wide switch, but only its knob answers.
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
            let end = Date.now + 15
            while Date.now < end, toggle.value as? String != "1" {
                if allow.waitForExistence(timeout: 1) { allow.tap() }
            }
        }
        XCTAssertEqual(toggle.value as? String, "1")
    }

    private func openSample() {
        app.launchEnvironment["DAIJIN_OPEN_SAMPLE"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons["period-total"].waitForExistence(timeout: 90))
    }

    private func replaceAmount(with text: String) {
        let amount = app.textFields["amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 90))
        amount.tap()
        let old = amount.value as? String ?? ""
        amount.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count) + text)
    }

    private func scroll(to element: XCUIElement, line: UInt = #line) {
        _ = element.waitForExistence(timeout: 3)
        for _ in 0..<8 where !(element.exists && element.isHittable) { app.swipeUp(velocity: .slow) }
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
