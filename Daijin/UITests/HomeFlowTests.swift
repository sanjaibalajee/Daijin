import XCTest

/// Money by week and month, on the sample ledger.
@MainActor
final class HomeFlowTests: XCTestCase {
    private var app: XCUIApplication!
    private var total: XCUIElement { app.buttons["period-total"] }

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.opensOnMoney()
        app.launchEnvironment["DAIJIN_TEST_LEDGER"] = UUID().uuidString
        app.launchEnvironment["DAIJIN_OPEN_SAMPLE"] = "1"
    }

    /// Every screen of Money, for looking at in light, dark and large text.
    func testScreens() {
        app.launch()
        XCTAssertTrue(total.waitForExistence(timeout: 90))
        capture("month")
        for page in 1...4 {
            app.swipeUp()
            capture("month-\(page)")
        }
    }

    /// Steps through time by button and by swipe, returns to now, and remembers
    /// week or month.
    func testStepsThroughTime() {
        app.launch()
        XCTAssertTrue(total.waitForExistence(timeout: 90))
        XCTAssertTrue(app.buttons["Month"].isSelected)
        XCTAssertFalse(app.buttons["later"].isEnabled)
        let now = total.label
        tap(app.buttons["earlier"])
        waitForTotal { $0 != now }
        let before = total.label
        XCTAssertTrue(app.buttons["later"].isEnabled)
        capture("month-before")
        total.swipeRight()
        // One swipe is one month.
        waitForTotal { $0.contains("October") }
        total.swipeLeft()
        waitForTotal { $0 == before }
        tap(app.buttons["period"])
        waitForTotal { $0 == now }

        tap(app.buttons["Week"])
        waitForTotal { $0.contains("₹4,554.68") }
        // The bars take a swipe too, without opening the day under the finger.
        let days = app.buttons.matching(identifier: "day"), middle = CGVector(dx: 0.5, dy: 0.5)
        days.element(boundBy: 0).coordinate(withNormalizedOffset: middle)
            .press(forDuration: 0.05, thenDragTo: days.element(boundBy: 3).coordinate(withNormalizedOffset: middle))
        waitForTotal { !$0.contains("₹4,554.68") }
        tap(app.buttons["later"])
        waitForTotal { $0.contains("₹4,554.68") }
        XCTAssertFalse(app.buttons["later"].isEnabled)
        app.terminate()
        app.launch()
        waitForTotal { $0.contains("₹4,554.68") }
        XCTAssertTrue(app.buttons["Week"].isSelected)
    }

    func testTheBudgetIsTheUsersAndStaysWithItsMonth() {
        app.launch()
        let budget = app.buttons["budget"]
        XCTAssertTrue(budget.waitForExistence(timeout: 90))
        XCTAssertTrue(budget.label.contains("of ₹45,000"), budget.label)
        XCTAssertTrue(app.descendants(matching: .any)["budget-day"].label.contains(" a day until "), app.descendants(matching: .any)["budget-day"].label)
        budget.tap()
        XCTAssertTrue(app.buttons["earlier-month"].firstMatch.waitForExistence(timeout: 90))
        capture("budget")
        let amount = app.textFields["amount"]
        XCTAssertEqual(amount.value as? String, "45,000")
        amount.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6) + "60000")
        tap(app.buttons["save-budget"])
        let changed = NSPredicate(format: "label CONTAINS 'of ₹60,000'")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: changed, object: budget)], timeout: 90), .completed)
        // An earlier month keeps the one it had, and offers no change.
        tap(app.buttons["earlier"])
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'of ₹45,000'")).firstMatch.waitForExistence(timeout: 90))
        XCTAssertFalse(budget.exists)
    }

    /// Each figure behind Money opens a list with the same figure on top.
    func testFiguresOpenTheirPayments() {
        app.launch()
        XCTAssertTrue(total.waitForExistence(timeout: 90))
        tap(app.buttons["earlier"])
        waitForTotal { $0.contains("November") }
        app.openMore()
        for id in ["way-creditCard", "way-debitCard", "way-upi", "money-in", "bills-paid"] {
            let row = app.buttons[id]
            scroll(to: row)
            let figure = row.label.components(separatedBy: ", ").first { $0.hasPrefix("₹") }!
            row.tap()
            XCTAssertTrue(app.sum(roundingTo: figure).waitForExistence(timeout: 90), "\(id): expected \(figure)")
            app.navigationBars.buttons.firstMatch.tap()
        }
        scroll(to: app.buttons["history"])
        app.buttons["history"].tap()
        XCTAssertTrue(app.buttons["history-bar"].firstMatch.waitForExistence(timeout: 90))
        let bars = app.buttons.matching(identifier: "history-bar")
        bars.element(boundBy: 1).tap()
        XCTAssertTrue(bars.element(boundBy: 1).isSelected)
        // A finger sliding across picks the bar it ends on.
        let middle = CGVector(dx: 0.5, dy: 0.5)
        bars.element(boundBy: 1).coordinate(withNormalizedOffset: middle)
            .press(forDuration: 0.05, thenDragTo: bars.element(boundBy: 3).coordinate(withNormalizedOffset: middle))
        XCTAssertTrue(bars.element(boundBy: 3).isSelected)
        capture("history")
    }

    /// Before Money is wanted, its tab says what it would do. One tap turns it on, and
    /// the lock is offered once.
    func testMoneyIsAskedAboutOnceAndCanWait() {
        app.launchEnvironment["DAIJIN_OPEN_SAMPLE"] = nil
        app.launchArguments += ["-moneyPart", "undecided"]
        app.launch()
        app.startOwn()
        tap(app.buttons["money-on"])
        capture("money-lock")
        tap(app.buttons["money-lock-later"])
        XCTAssertTrue(app.buttons["add-entry"].waitForExistence(timeout: 90))
        XCTAssertTrue(app.buttons["first-source"].waitForExistence(timeout: 90))
        capture("money-first")

        // The argument puts the question back.
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["money-hide"].waitForExistence(timeout: 90))
        capture("money-intro")
        app.buttons["money-hide"].tap()
        XCTAssertTrue(app.moneyTab.waitForNonExistence(timeout: 90))
    }

    // MARK: - Helpers

    private func waitForTotal(line: UInt = #line, _ isRight: @escaping (String) -> Bool) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { total, _ in
            guard let total = total as? XCUIElement, total.exists else { return false }
            return isRight(total.label)
        }, object: total)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 90), .completed, "Got \(total.exists ? total.label : "nothing")", line: line)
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
