import XCTest

/// Where the money went, targets and the weekly reminder, on a throwaway ledger.
@MainActor
final class GuidanceFlowTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.opensOnMoney()
        app.launchEnvironment["DAIJIN_TEST_LEDGER"] = UUID().uuidString
    }

    /// Today, the breakdown and Activity's entries carry one total, and each
    /// figure opens what it is made of.
    func testTheWeekOpensAndEveryFigureHasItsPurchases() {
        startDemo()
        XCTAssertTrue(app.buttons["period-total"].label.contains("₹4,554.68"))
        capture("spending-week")
        tap(app.buttons["period-total"])
        XCTAssertTrue(app.staticTexts["₹4,554.68"].waitForExistence(timeout: 90))
        capture("spending-evidence")
        back()

        tap(app.buttons["gap-review"])
        XCTAssertTrue(app.staticTexts["Ananya Rao"].waitForExistence(timeout: 90))
        capture("undecided")
        back()

        let category = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'category-'")).firstMatch
        scroll(to: category)
        let figure = amounts(in: category.label).last!
        category.tap()
        XCTAssertTrue(app.sum(roundingTo: figure).waitForExistence(timeout: 90), "Expected \(figure)")
        back()

        app.openMore()
        tap(app.buttons["comparison"])
        XCTAssertTrue(app.staticTexts["₹4,554.68"].waitForExistence(timeout: 90))
        capture("comparison-evidence")
        back()

        scroll(to: app.buttons["merchants"])
        capture("spending-week-lower")
        app.buttons["merchants"].tap()
        XCTAssertTrue(app.navigationBars.matching(NSPredicate(format: "identifier BEGINSWITH 'Shops'")).firstMatch.waitForExistence(timeout: 90))
        let merchant = app.buttons.matching(identifier: "merchant-row").firstMatch
        XCTAssertTrue(merchant.waitForExistence(timeout: 90))
        capture("merchants")
        let total = amounts(in: merchant.label).first!
        merchant.tap()
        XCTAssertTrue(app.staticTexts[total].waitForExistence(timeout: 90), "Expected \(total)")
        capture("merchant-evidence")
    }

    /// A target shows only once the user sets one, next to what was spent.
    func testATargetIsSetByTheUserAndShownInTheWeek() {
        startDemo()
        app.openMore()
        tap(app.buttons["limit-card"])
        XCTAssertTrue(app.staticTexts["Spent"].waitForExistence(timeout: 90))
        capture("limit-form")
        dismissKeyboard()
        scroll(to: app.buttons["category-targets"])
        app.buttons["category-targets"].tap()
        let cafes = app.buttons["target-cafes"]
        XCTAssertTrue(cafes.waitForExistence(timeout: 90))
        XCTAssertTrue(cafes.label.contains("Off"))
        capture("targets-off")
        cafes.tap()
        XCTAssertTrue(app.staticTexts["Spent"].waitForExistence(timeout: 90))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 90))
        // The usual figure is beside the field and never in it.
        XCTAssertFalse(app.buttons["save-limit"].isEnabled)
        capture("target-form")
        app.textFields["amount"].typeText("1000")
        tap(app.buttons["save-limit"])
        XCTAssertTrue(app.buttons.matching(
            NSPredicate(format: "identifier == 'target-cafes' AND label CONTAINS '₹1,000'")
        ).firstMatch.waitForExistence(timeout: 90))
        capture("targets-on")
        app.navigationBars.buttons.firstMatch.tap()
        tap(app.buttons["Cancel"])
        back()
        let row = app.buttons["category-cafes"]
        // Money stands where it was left, at its end.
        for _ in 0..<6 where !(row.exists && row.isHittable) { app.swipeDown(velocity: .slow) }
        scroll(to: row)
        XCTAssertTrue(row.label.contains("of ₹1,000"), row.label)
        capture("spending-target")
    }

    /// Asked only when it is turned on, neutral on the lock screen, and a tap on
    /// it opens the week when the app was closed.
    func testTheWeeklyReminderStartsTheAppOnTheWeek() {
        // The reminder launches the app without a test's environment.
        app.launchEnvironment["DAIJIN_TEST_NEXT_LAUNCH"] = "1"
        turnOnReminder()
        app.terminate()
        tapReminder()
        XCTAssertTrue(app.buttons["period-total"].waitForExistence(timeout: 90))
        XCTAssertTrue(app.buttons["period-total"].label.contains("₹123"), app.buttons["period-total"].label)
        let isSelected = NSPredicate(format: "selected == true")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: isSelected, object: app.buttons["Week"])], timeout: 90), .completed)
        XCTAssertFalse(app.buttons["later"].isEnabled)
        capture("reminder-opened")
    }

    /// From another tab, and with the page left on an earlier week.
    func testTheWeeklyReminderAlwaysReturnsToThisWeek() {
        turnOnReminder()
        app.navigationBars.buttons.firstMatch.tap()
        tap(app.buttons["Done"])
        app.journalTab.tap()
        // The first may have come and gone by now. Each visit schedules another.
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(reminder.waitForNonExistence(timeout: 90))
        app.activate()
        XCTAssertTrue(app.staticTexts["No visits yet"].waitForExistence(timeout: 90))
        XCUIDevice.shared.press(.home)
        tapReminder()
        let total = app.buttons["period-total"]
        XCTAssertTrue(total.waitForExistence(timeout: 90))
        XCTAssertTrue(total.label.contains("₹123"), total.label)

        // Coming back scheduled the next one, which this time finds the page open.
        app.buttons["earlier"].tap()
        let isEmpty = NSPredicate(format: "label CONTAINS '₹0'")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: isEmpty, object: total)], timeout: 90), .completed)
        tapReminder()
        let isBack = NSPredicate(format: "label CONTAINS '₹123'")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: isBack, object: total)], timeout: 90), .completed)

        XCTAssertTrue(app.buttons["Week"].isSelected)
        app.openSettings()
        app.openSetting("weekly-reminder")
        XCTAssertTrue(toggle.waitForExistence(timeout: 90))
        setToggle(to: "0")
        // One from before may have come while the switch was being reached. A new
        // visit would schedule the next, and off means it doesn't.
        XCTAssertTrue(reminder.waitForNonExistence(timeout: 90))
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(toggle.waitForExistence(timeout: 90))
        XCTAssertFalse(reminder.waitForExistence(timeout: 12), "It came although it was off")
    }

    /// Opening the app is enough to schedule the ones after that. A tap while the
    /// sample is open is about the user's own week, not the sample's.
    func testTheWeeklyReminderGoesOnAndLeavesTheSample() {
        turnOnReminder()
        XCTAssertTrue(reminder.waitForExistence(timeout: 90))
        XCTAssertTrue(reminder.waitForNonExistence(timeout: 90))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["period-total"].waitForExistence(timeout: 90))
        XCTAssertTrue(reminder.waitForExistence(timeout: 90), "A launch scheduled nothing")
        XCTAssertTrue(reminder.waitForNonExistence(timeout: 90))

        app.openSettings()
        app.openSetting("open-demo")
        XCTAssertTrue(app.staticTexts["sample-mark"].waitForExistence(timeout: 90))
        tap(app.buttons["Week"])
        XCTAssertTrue(app.buttons.matching(
            NSPredicate(format: "identifier == 'period-total' AND label CONTAINS '₹4,554.68'")
        ).firstMatch.waitForExistence(timeout: 90))
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["period-total"].waitForExistence(timeout: 90))
        XCUIDevice.shared.press(.home)
        tapReminder()
        let total = app.buttons["period-total"]
        XCTAssertTrue(total.waitForExistence(timeout: 90))
        XCTAssertTrue(total.label.contains("₹123"), total.label)
    }

    private var home: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }
    private var toggle: XCUIElement { app.switches["nudge-toggle"].firstMatch }
    private var reminder: XCUIElement {
        home.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'NotificationShortLookView' AND label CONTAINS 'Time to look at your week'")
        ).firstMatch
    }

    /// The row is one wide switch, but only its knob answers. A busy Mac can lose a tap.
    private func setToggle(to value: String, line: UInt = #line) {
        let allow = home.alerts.buttons["Allow"]
        for _ in 0..<3 where toggle.value as? String != value {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
            let end = Date.now + 15
            while Date.now < end, toggle.value as? String != value {
                if allow.waitForExistence(timeout: 1) { allow.tap() }
            }
        }
        XCTAssertEqual(toggle.value as? String, value, line: line)
    }

    private func turnOnReminder() {
        app.launchEnvironment["DAIJIN_NUDGE_SOON"] = "1"
        app.launch()
        app.startOwn()
        tap(app.buttons["add-entry"])
        tap(app.textFields["amount"])
        app.textFields["amount"].typeText("123")
        tap(app.buttons["save-entry"])
        XCTAssertTrue(app.buttons["save-entry"].waitForNonExistence(timeout: 90))
        app.openSettings()
        app.openSetting("weekly-reminder")
        XCTAssertTrue(toggle.waitForExistence(timeout: 90))
        XCTAssertEqual(toggle.value as? String, "0")
        capture("reminder-off")
        setToggle(to: "1")
        capture("reminder-on")
    }

    private func tapReminder() {
        XCTAssertTrue(reminder.waitForExistence(timeout: 90))
        let shot = XCTAttachment(screenshot: home.screenshot())
        shot.name = "reminder"
        shot.lifetime = .keepAlways
        add(shot)
        reminder.tap()
    }

    // MARK: - Helpers

    private func startDemo() {
        app.launch()
        tap(app.buttons["start-demo"])
        tap(app.buttons["Week"])
        XCTAssertTrue(app.buttons.matching(
            NSPredicate(format: "identifier == 'period-total' AND label CONTAINS '₹4,554.68'")
        ).firstMatch.waitForExistence(timeout: 90))
    }

    private func amounts(in label: String) -> [String] {
        label.components(separatedBy: CharacterSet(charactersIn: " \n")).filter { $0.contains("₹") }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ",")) }
    }

    private func back() { app.navigationBars.buttons.firstMatch.tap() }

    private func dismissKeyboard() { app.swipeUp() }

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
