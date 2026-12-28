import XCTest

/// How the tests get around the three tabs. The app opens on the map; the money
/// flows live under Money, with Review and Activity as pages inside it.
@MainActor
extension XCUIApplication {
    /// Has the app open on Money instead of the map, where every money flow starts.
    /// A launch the test doesn't make itself, such as from a reminder, has no part in this.
    func opensOnMoney() {
        launchArguments += ["-startTab", "money"]
    }

    // The glass tab bar draws a button twice while its selection moves, so each
    // of these is the first one with that name.
    var mapTab: XCUIElement { tabBars.buttons["Map"].firstMatch }
    var journalTab: XCUIElement { tabBars.buttons["Journal"].firstMatch }
    /// Carries the number of things waiting in Review.
    var moneyTab: XCUIElement { tabBars.buttons["Money"].firstMatch }

    /// Whether the tab with that name is the one in front.
    func hasInFront(_ tab: String) -> Bool {
        tabBars.buttons.matching(NSPredicate(format: "label == %@ AND selected == true", tab)).firstMatch.waitForExistence(timeout: 30)
    }

    /// Money's first page, at its top, from wherever the app is.
    func openMoney(file: StaticString = #filePath, line: UInt = #line) {
        let settings = buttons["settings"]
        if !settings.exists {
            XCTAssertTrue(moneyTab.waitForExistence(timeout: 90), "No Money tab", file: file, line: line)
            // Tapping the tab in front again goes back to Money's first page.
            moneyTab.tap()
            // From a page inside Money, back to its first one.
            for _ in 0..<5 where !settings.waitForExistence(timeout: 2) { navigationBars.buttons.firstMatch.tap() }
        }
        XCTAssertTrue(settings.waitForExistence(timeout: 90), "Money didn't open", file: file, line: line)
        let total = buttons["period-total"]
        for _ in 0..<8 where total.exists && !total.isHittable { swipeDown() }
    }

    /// Review, from its row at the top of Money. The row is only there while something waits.
    func openReview(file: StaticString = #filePath, line: UInt = #line) {
        openMoney(file: file, line: line)
        let row = buttons["review"]
        XCTAssertTrue(row.waitForExistence(timeout: 90), "Nothing waits in Review", file: file, line: line)
        row.tap()
    }

    /// Activity, from "Latest" at the end of Money.
    func openActivity(file: StaticString = #filePath, line: UInt = #line) {
        openMoney(file: file, line: line)
        let all = buttons["activity"]
        XCTAssertTrue(all.waitForExistence(timeout: 90), "No way to Activity", file: file, line: line)
        for _ in 0..<12 where !all.isHittable { swipeUp() }
        XCTAssertTrue(all.isHittable, "Can't reach Activity", file: file, line: line)
        all.tap()
        XCTAssertTrue(navigationBars["Activity"].waitForExistence(timeout: 90), "Activity didn't open", file: file, line: line)
    }

    /// One row of Settings, which is already open. Most are further down than one screen.
    func openSetting(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(searchFields.firstMatch.waitForExistence(timeout: 90), "Settings isn't open", file: file, line: line)
        let row = buttons[identifier].firstMatch
        _ = row.waitForExistence(timeout: 5)
        for _ in 0..<14 where !(row.exists && row.isHittable) { swipeUp(velocity: .slow) }
        XCTAssertTrue(row.exists && row.isHittable, "Can't reach \(identifier)", file: file, line: line)
        row.tap()
    }
}
