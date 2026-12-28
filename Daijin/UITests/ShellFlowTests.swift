import notify
import XCTest

/// The three tabs, what each shows in the sample and in a fresh ledger, and that
/// the sample's journal and the user's own never mix.
@MainActor
final class ShellFlowTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["DAIJIN_TEST_LEDGER"] = UUID().uuidString
    }

    /// Map, Journal, Money, Friends, in that order, and the map in front.
    func testTheSampleOpensOnTheMapWithFourTabs() {
        app.launchEnvironment["DAIJIN_OPEN_SAMPLE"] = "1"
        app.launch()
        XCTAssertTrue(app.mapTab.waitForExistence(timeout: 90))
        XCTAssertTrue(app.hasInFront("Map"))
        let tabs = [app.mapTab, app.journalTab, app.moneyTab, app.tabBars.buttons["Friends"].firstMatch]
        XCTAssertTrue(tabs.allSatisfy(\.exists))
        XCTAssertEqual(tabs.map(\.frame.minX), tabs.map(\.frame.minX).sorted())
        let others = NSPredicate(format: "NOT (label IN %@)", ["Map", "Journal", "Money", "Friends"])
        XCTAssertEqual(app.tabBars.buttons.matching(others).count, 0)
        XCTAssertTrue(app.descendants(matching: .any)["map"].waitForExistence(timeout: 90))
        // Nothing of Money shows until it is asked for.
        XCTAssertFalse(app.buttons["period-total"].exists)
        capture("map")

        app.moneyTab.tap()
        XCTAssertTrue(app.buttons["period-total"].waitForExistence(timeout: 90))
        XCTAssertTrue(app.hasInFront("Money"))
        app.journalTab.tap()
        XCTAssertTrue(app.journalMonth.waitForExistence(timeout: 90))
        XCTAssertTrue(app.hasInFront("Journal"))
        app.mapTab.tap()
        XCTAssertTrue(app.descendants(matching: .any)["map"].waitForExistence(timeout: 90))
    }

    /// A first start lands on the map too, and the debug argument still picks a tab.
    func testAFirstStartOpensOnTheMapAndTheArgumentPicksATab() {
        app.launch()
        app.startOwn()
        XCTAssertTrue(app.mapTab.waitForExistence(timeout: 90))
        XCTAssertTrue(app.hasInFront("Map"))

        app.terminate()
        app.launchArguments += ["-startTab", "journal"]
        app.launch()
        XCTAssertTrue(app.journalTab.waitForExistence(timeout: 90))
        XCTAssertTrue(app.hasInFront("Journal"))
    }

    /// The sample's visits for its month: photos that ship with the app, with
    /// the place above what was had, where, and what it cost.
    func testJournalShowsTheSampleVisitsWithTheirPhotos() {
        app.launchArguments += ["-moneyPart", "on", "-showsAmounts", "1"]
        app.launchEnvironment["DAIJIN_OPEN_SAMPLE"] = "1"
        app.launch()
        tap(app.journalTab)
        XCTAssertTrue(app.journalMonth.waitForExistence(timeout: 90))
        XCTAssertTrue(app.staticTexts["sample-mark"].exists)
        let visits = app.descendants(matching: .any).matching(identifier: "visit")
        XCTAssertTrue(visits.firstMatch.waitForExistence(timeout: 90))
        // The sample's own "today" always has this one, so it is in its month whatever the date.
        let cafe = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'visit' AND label CONTAINS 'Kaapi Kadai' AND label CONTAINS 'Chai'")
        ).firstMatch
        XCTAssertTrue(cafe.waitForExistence(timeout: 90))
        XCTAssertTrue(cafe.label.contains("Mylapore"), cafe.label)
        // Whole rupees, and last.
        XCTAssertTrue(cafe.label.hasSuffix("₹40"), cafe.label)
        // A photo is on screen once its file was found and read.
        XCTAssertTrue(app.images["visit-photo"].firstMatch.waitForExistence(timeout: 90))
        XCTAssertFalse(app.staticTexts["No visits yet"].exists)
        capture("journal-sample")
        app.swipeUp()
        capture("journal-sample-lower")
    }

    /// Nothing visited, nothing shown: the cat and one line.
    func testJournalIsEmptyInAFreshLedger() {
        app.launch()
        app.startOwn()
        tap(app.journalTab)
        XCTAssertTrue(app.staticTexts["No visits yet"].waitForExistence(timeout: 90))
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "visit").firstMatch.exists)
        XCTAssertFalse(app.images["visit-photo"].exists)
        XCTAssertFalse(app.staticTexts["sample-mark"].exists)
        capture("journal-empty")
    }

    /// Review is the first row of Money with its count, the tab carries the same
    /// number, and the tab in front leads back to Money's first page.
    func testReviewOpensFromMoneyWithItsCount() {
        app.launchEnvironment["DAIJIN_OPEN_SAMPLE"] = "1"
        app.launch()
        XCTAssertTrue(app.moneyTab.waitForExistence(timeout: 90))
        let badge = NSPredicate(format: "value CONTAINS '4'")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: badge, object: app.moneyTab)], timeout: 90), .completed)
        app.moneyTab.tap()
        let row = app.buttons["review"]
        XCTAssertTrue(row.waitForExistence(timeout: 90))
        XCTAssertEqual(row.label, "Review, 4 to look at")
        capture("money-review-row")
        row.tap()
        let items = app.buttons.matching(identifier: "review-item")
        XCTAssertTrue(items.firstMatch.waitForExistence(timeout: 90))
        XCTAssertEqual(items.count, 4)

        app.moneyTab.tap()
        XCTAssertTrue(app.buttons["period-total"].waitForExistence(timeout: 90))
        XCTAssertFalse(items.firstMatch.exists)

        // Activity is behind "Latest".
        app.openActivity()
        XCTAssertTrue(app.staticTexts["Tea stall"].waitForExistence(timeout: 90))
    }

    /// A payment at a known café becomes a visit in the user's own journal. The
    /// sample has its own journal, and clearing it leaves the user's as it was.
    func testClearingTheSampleLeavesAPersonalJournalUntouched() {
        app.opensOnMoney()
        app.launchArguments += ["-showsAmounts", "1"]
        app.launch()
        app.startOwn()
        tap(app.buttons["add-entry"])
        let amount = app.textFields["amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 90))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 90))
        amount.typeText("250")
        let merchant = app.textFields["merchant"]
        merchant.tap()
        // One of the starter places that ship with the app, and no chain.
        merchant.typeText("Pumpkin Tales\n")
        tap(app.buttons["all-categories"])
        let category = app.buttons["Cafés & eating out"]
        for _ in 0..<6 where !(category.exists && category.isHittable) { app.swipeUp() }
        // The shop's name may have picked it already.
        if !category.isSelected { category.tap() }
        tap(app.buttons["save-entry"])
        XCTAssertTrue(app.buttons["save-entry"].waitForNonExistence(timeout: 90))

        // The journal takes payments in when the app is opened or comes forward.
        app.terminate()
        app.launch()
        expectOwnVisit()
        capture("journal-own")

        app.openMoney()
        app.openSettings()
        app.openSetting("open-demo")
        XCTAssertTrue(app.staticTexts["sample-mark"].waitForExistence(timeout: 90))
        tap(app.journalTab)
        let visits = app.descendants(matching: .any).matching(identifier: "visit")
        XCTAssertTrue(visits.firstMatch.waitForExistence(timeout: 90))
        XCTAssertFalse(ownVisit.exists, "The user's visit shows in the sample")

        app.openMoney()
        app.openSettings()
        app.openSetting("clear-demo")
        tap(app.buttons.matching(NSPredicate(format: "label == 'Clear sample data'")).allElementsBoundByIndex.last!)
        XCTAssertTrue(app.staticTexts["sample-mark"].waitForNonExistence(timeout: 90))
        expectOwnVisit()
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "visit").count, 1)

        // The sample comes back whole when it is opened again, and still apart.
        app.openMoney()
        app.openSettings()
        app.openSetting("open-demo")
        XCTAssertTrue(app.staticTexts["sample-mark"].waitForExistence(timeout: 90))
        tap(app.journalTab)
        XCTAssertTrue(app.images["visit-photo"].firstMatch.waitForExistence(timeout: 90))
        XCTAssertFalse(ownVisit.exists)
    }

    /// A friend's link opens the app before the start is done: the start says from
    /// whom, also after the app was closed, and leads to Friends.
    func testAnInvitationIsRememberedThroughTheStart() {
        app.launchEnvironment["DAIJIN_FAKE_FRIENDS"] = "1"
        app.open(URL(string: "daijin://add/asha")!)
        let invited = app.staticTexts["start-invited"]
        XCTAssertTrue(invited.waitForExistence(timeout: 90))
        XCTAssertEqual(invited.label, "@asha invited you")
        capture("start-invited")
        app.terminate()
        app.launch()
        XCTAssertTrue(invited.waitForExistence(timeout: 90))
        app.startOwn()
        XCTAssertTrue(app.staticTexts["Sign in to add @asha"].waitForExistence(timeout: 90))
        XCTAssertTrue(app.hasInFront("Friends"))
    }

    /// Somebody invited who also wants the reminder sets that up first, over the map.
    func testTheReminderIsSetUpBeforeTheInvitation() {
        app.launchEnvironment["DAIJIN_FAKE_FRIENDS"] = "1"
        app.launchArguments += ["-startInvited", "asha", "-startScreen", "hearing"]
        app.launch()
        tap(app.buttons["hear-bank-sms"])
        allowNotifications()
        XCTAssertTrue(app.buttons["turn-on-messages"].waitForExistence(timeout: 90))
        tap(app.buttons["hearing-done"])
        XCTAssertTrue(app.staticTexts["Sign in to add @asha"].waitForExistence(timeout: 90))
    }

    /// From the setup to Review, and only then to Friends.
    func testAnInvitationWaitsUntilReviewIsDone() {
        app.launchEnvironment["DAIJIN_FAKE_FRIENDS"] = "1"
        app.launchArguments += ["-startInvited", "asha", "-startScreen", "hearing"]
        app.launch()
        tap(app.buttons["hear-bank-sms"])
        allowNotifications()
        tap(app.buttons["turn-on-messages"])
        XCTAssertTrue(app.staticTexts["messages-status"].waitForExistence(timeout: 90))
        let answered = XCTDarwinNotificationExpectation(notificationName: "dev.daijin.uitests.saved")
        notify_post("dev.daijin.uitests.tap.sms")
        XCTAssertEqual(XCTWaiter.wait(for: [answered], timeout: 90), .completed)
        tap(app.buttons["Open Review"])
        XCTAssertTrue(app.navigationBars["Review"].waitForExistence(timeout: 90))
        let signIn = app.staticTexts["Sign in to add @asha"]
        XCTAssertFalse(signIn.waitForExistence(timeout: 3), "Friends came over Review")
        app.navigationBars["Review"].buttons.firstMatch.tap()
        XCTAssertTrue(signIn.waitForExistence(timeout: 90))
    }

    /// At the largest text the cat makes way, and who invited stands at the top.
    func testTheInvitationIsReadableInLargeText() {
        app.launchEnvironment["DAIJIN_FAKE_FRIENDS"] = "1"
        app.launchArguments += ["-startInvited", "asha", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        let invited = app.staticTexts["start-invited"]
        XCTAssertTrue(invited.waitForExistence(timeout: 90))
        // The cat alone is 240 points tall.
        XCTAssertLessThan(invited.frame.minY, 240)
        capture("start-invited-large")
    }

    // MARK: - Helpers

    /// iOS asks once on each iPhone.
    private func allowNotifications() {
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Allow"]
        if allow.waitForExistence(timeout: 5) { allow.tap() }
    }

    private var ownVisit: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'visit' AND label CONTAINS 'Pumpkin Tales'")).firstMatch
    }

    private func expectOwnVisit(line: UInt = #line) {
        tap(app.journalTab, line: line)
        XCTAssertTrue(ownVisit.waitForExistence(timeout: 90), "The user's visit is gone", line: line)
        XCTAssertTrue(ownVisit.label.contains("₹250"), ownVisit.label, line: line)
        XCTAssertFalse(app.staticTexts["sample-mark"].exists, line: line)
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
