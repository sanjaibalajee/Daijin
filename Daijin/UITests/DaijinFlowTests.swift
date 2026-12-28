import XCTest

/// Drives the real app against a throwaway ledger folder.
@MainActor
final class DaijinFlowTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.opensOnMoney()
        app.launchEnvironment["DAIJIN_TEST_LEDGER"] = UUID().uuidString
    }

    /// Start manually, add offline, relaunch: the same total is still there.
    func testPersonalEntrySurvivesRelaunchAndClearingTheDemo() {
        app.launch()
        app.startOwn()
        capture("personal-empty")
        // Remembered, also by the next launch.
        tap(app.buttons["Week"])

        tap(app.buttons["add-entry"])
        let amount = app.textFields["amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 90))
        // The field takes focus by itself, a moment after it appears.
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 90))
        amount.typeText("123456.50")
        // Typing returns before a busy Mac has delivered every key.
        // Between two keys the field puts its commas in.
        let typed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1,23,456.50'"), object: amount)
        XCTAssertEqual(XCTWaiter.wait(for: [typed], timeout: 90), .completed, "Got \(amount.value ?? "nothing")")
        let merchant = app.textFields["merchant"]
        merchant.tap()
        merchant.typeText("Sharma Traders\n")
        capture("add-entry")
        tap(app.buttons["save-entry"])
        expectTotal("₹1,23,456.50")

        capture("personal-total")

        app.terminate()
        app.launch()
        expectTotal("₹1,23,456.50")

        openSettings()
        app.openSetting("open-demo")
        expectTotal("₹4,554.68")
        openSettings()
        app.openSetting("clear-demo")
        tap(app.buttons.matching(NSPredicate(format: "label == 'Clear sample data'")).allElementsBoundByIndex.last!)
        expectTotal("₹1,23,456.50")
    }

    func testReviewRemembersAndUndoes() {
        startDemo()
        app.openReview()
        let items = app.buttons.matching(identifier: "review-item")
        XCTAssertTrue(items.firstMatch.waitForExistence(timeout: 90))
        XCTAssertEqual(items.count, 4)
        capture("review")

        app.staticTexts["Lakshmi Stores"].firstMatch.tap()
        let place = app.staticTexts["review-place"]
        XCTAssertTrue(place.waitForExistence(timeout: 90))
        XCTAssertEqual(place.label, "1 of 4")
        capture("review-remember")
        // Below the fold at the largest text sizes.
        scroll(to: app.buttons["scope-merchant"])
        capture("review-scope")
        tap(app.buttons["apply-category"])
        // The next question comes by itself, and Undo brings this one back.
        expect(place, "2 of 4")
        capture("review-undo")
        tapUndo()
        expect(place, "1 of 4")
        app.leaveReview()
        XCTAssertTrue(app.staticTexts["Lakshmi Stores"].waitForExistence(timeout: 90))
        XCTAssertEqual(items.count, 4)
    }

    /// The first question is answered on the page itself. The next one then stands
    /// open, and Undo brings the first one back.
    func testTheFirstQuestionIsAnsweredOnThePage() {
        startDemo()
        app.openReview()
        let items = app.buttons.matching(identifier: "review-item")
        XCTAssertTrue(items.firstMatch.waitForExistence(timeout: 90))
        XCTAssertEqual(items.count, 4)
        let first = items.firstMatch.label
        tap(app.buttons["quick-own-transfer"])
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 3"), object: items)], timeout: 90), .completed)
        XCTAssertFalse(app.buttons["quick-own-transfer"].exists)
        XCTAssertTrue(app.buttons["quick-category"].firstMatch.exists)
        capture("review-next-open")
        tapUndo()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 4"), object: items)], timeout: 90), .completed)
        XCTAssertEqual(items.firstMatch.label, first)
    }

    /// One question after the other, until the cat says that was all.
    func testClearingReviewHidesTheBadge() {
        startDemo()
        // Review's count rides on the Money tab.
        let tab = app.moneyTab
        XCTAssertTrue((tab.value as? String ?? "").contains("4"), "The badge says \(tab.value ?? "nothing")")
        app.openReview()
        tap(app.buttons["review-start"])
        for number in 1...4 {
            expect(app.staticTexts["review-place"], "\(number) of 4")
            // Waits until the question has moved in.
            capture("review-\(number)")
            // A person's payment, one that is there twice, a shop with a guess, and one without.
            let known = ["own-transfer", "merge", "apply-category"].map { app.buttons[$0] }.first(where: \.exists)
            tap(known ?? app.category("Shopping"))
        }
        tap(app.buttons["review-done"])
        XCTAssertTrue(app.staticTexts["All sorted"].waitForExistence(timeout: 90))
        capture("review-empty")
        XCTAssertFalse((tab.value as? String ?? "").contains(where: \.isNumber))
        // And with nothing waiting, Money has no row for it.
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["period-total"].waitForExistence(timeout: 90))
        XCTAssertFalse(app.buttons["review"].exists)
    }

    func testActivityDetailDeleteAndUndo() {
        startDemo()
        capture("home-week")
        app.swipeUp()
        capture("home-week-lower")
        // The tab bar shrinks while reading down and returns on the way up.
        app.swipeDown()
        app.openActivity()
        XCTAssertTrue(app.staticTexts["Tea stall"].waitForExistence(timeout: 90))
        capture("activity")

        let search = app.searchFields.firstMatch
        if !search.isHittable { app.swipeDown() }
        search.tap()
        search.typeText("Third Wave")
        let row = app.staticTexts["Third Wave Coffee"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 90))
        XCTAssertTrue(app.staticTexts["Tea stall"].waitForNonExistence(timeout: 90))
        capture("activity-search")
        row.tap()
        XCTAssertTrue(app.descendants(matching: .any)["detail-amount"].waitForExistence(timeout: 90))
        capture("detail")
        let delete = app.buttons["delete-entry"]
        while !delete.isHittable { app.swipeUp() }
        delete.tap()
        tapUndo()
        XCTAssertTrue(app.staticTexts["Third Wave Coffee"].waitForExistence(timeout: 90))
    }

    func testCreditAndDebitCardsAreToldApart() {
        startDemo()
        app.openActivity()
        XCTAssertTrue(app.staticTexts["Tea stall"].waitForExistence(timeout: 90))
        choose("Credit card")
        XCTAssertTrue(app.staticTexts["Tea stall"].waitForNonExistence(timeout: 90))
        let row = app.staticTexts["Airtel"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 90))
        capture("filter-credit")
        choose("Debit card")
        XCTAssertTrue(row.waitForNonExistence(timeout: 90))
        choose("Credit card")
        tap(row)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Credit card'")).firstMatch.waitForExistence(timeout: 90))
        capture("detail-credit")
    }

    private func choose(_ way: String) {
        tap(app.buttons["filter"])
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Paid with'")).firstMatch)
        tap(app.buttons[way])
    }

    func testWeekNumbersOpenTheirPurchases() {
        startDemo()
        tap(app.buttons["awaiting"])
        XCTAssertTrue(app.staticTexts["Ananya Rao"].waitForExistence(timeout: 90))
        capture("awaiting")
        app.navigationBars.buttons.firstMatch.tap()
        app.openMore()
        tap(app.buttons["change-card"])
        XCTAssertTrue(app.staticTexts["₹2,016.50"].waitForExistence(timeout: 90))
        XCTAssertTrue(app.staticTexts["₹739"].exists)
        capture("change-evidence")
        app.navigationBars.buttons.firstMatch.tap()
        tap(app.buttons["limit-card"])
        XCTAssertTrue(app.staticTexts["Spending or transfer?"].waitForExistence(timeout: 90))
        capture("limit")
    }

    /// Something typed while looking around is offered a way home.
    func testKeepingAnEntryTypedInTheDemo() {
        startDemo()
        tap(app.buttons["add-entry"])
        tap(app.textFields["amount"])
        app.textFields["amount"].typeText("100")
        tap(app.buttons["save-entry"])
        expectTotal("₹4,654.68")
        openSettings()
        capture("settings-demo")
        app.openSetting("clear-demo")
        tap(app.buttons["Clear, but keep what I added"])
        expectTotal("₹100")
        XCTAssertFalse(app.staticTexts["sample-mark"].exists)
    }

    // MARK: - Helpers

    private func startDemo() {
        app.launch()
        XCTAssertTrue(app.buttons["start-demo"].waitForExistence(timeout: 90))
        capture("get-started")
        app.buttons["start-demo"].tap()
        tap(app.buttons["Week"])
        expectTotal("₹4,554.68")
    }

    /// Stacked screens each carry the undo message; use the visible one.
    private func tapUndo() {
        let buttons = app.buttons.matching(identifier: "undo")
        XCTAssertTrue(buttons.firstMatch.waitForExistence(timeout: 90))
        buttons.allElementsBoundByIndex.first(where: \.isHittable)?.tap()
    }

    private func openSettings() {
        app.openSettings()
    }

    private func expectTotal(_ text: String, line: UInt = #line) {
        let total = app.buttons.matching(
            NSPredicate(format: "identifier == 'period-total' AND label CONTAINS %@", text)
        ).firstMatch
        XCTAssertTrue(total.waitForExistence(timeout: 90), "Expected \(text)", line: line)
    }

    private func expect(_ element: XCUIElement, _ label: String, line: UInt = #line) {
        let isThere = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [isThere], timeout: 90), .completed, "Expected \(label)", line: line)
    }

    private func scroll(to element: XCUIElement, line: UInt = #line) {
        _ = element.waitForExistence(timeout: 3)
        for _ in 0..<6 where !(element.exists && element.isHittable) { app.swipeUp() }
        XCTAssertTrue(element.exists && element.isHittable, "Can't reach \(element)", line: line)
    }

    private func tap(_ element: XCUIElement, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 90), "Missing \(element)", line: line)
        element.tap()
    }

    private func capture(_ name: String) {
        // Let the tab, sheet or toast transition finish first.
        Thread.sleep(forTimeInterval: 0.6)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
