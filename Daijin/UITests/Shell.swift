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

    /// A category in the question in front. Review's page has the same names behind it.
    func category(_ name: String) -> XCUIElement {
        buttons.matching(NSPredicate(format: "label == %@ AND identifier != 'quick-category'", name)).firstMatch
    }

    /// A sum on Money is in whole rupees, and the page behind it has it to the
    /// paisa: this is that page's sum, which rounds to the one that was tapped.
    func sum(roundingTo figure: String) -> XCUIElement {
        let wanted = figure.replacingOccurrences(of: ",", with: "")
        return staticTexts.matching(NSPredicate { text, _ in
            guard let label = (text as? XCUIElementAttributes)?.label, label.hasPrefix("₹") else { return false }
            let plain = label.replacingOccurrences(of: ",", with: "")
            guard plain != wanted else { return true }
            guard var exact = Decimal(string: String(plain.dropFirst())) else { return false }
            var rounded = Decimal()
            NSDecimalRound(&rounded, &exact, 0, .plain)
            return "₹\(rounded)" == wanted
        }).firstMatch
    }

    // The glass tab bar draws a button twice while its selection moves, so each
    // of these is the first one with that name.
    var mapTab: XCUIElement { tabBars.buttons["Map"].firstMatch }
    /// The Map tab, also from a page that was scrolled, where the tabs are drawn together.
    func openMap(file: StaticString = #filePath, line: UInt = #line) {
        _ = mapTab.waitForExistence(timeout: 5)
        for _ in 0..<4 where !mapTab.exists { swipeDown() }
        XCTAssertTrue(mapTab.waitForExistence(timeout: 90), "No Map tab", file: file, line: line)
        mapTab.tap()
    }

    var journalTab: XCUIElement { tabBars.buttons["Journal"].firstMatch }
    /// The month's name, which is a menu once there is another month.
    var journalMonth: XCUIElement { descendants(matching: .any).matching(identifier: "journal-month").firstMatch }
    /// Carries the number of things waiting in Review.
    var moneyTab: XCUIElement { tabBars.buttons["Money"].firstMatch }

    /// Through the first launch, to a map of the user's own with nothing on it.
    func startOwn(in city: String = "Chennai", file: StaticString = #filePath, line: UInt = #line) {
        let steps = [
            buttons["start-personal"], buttons.matching(NSPredicate(format: "identifier == 'start-city' AND label == %@", city)).firstMatch,
            buttons["start-next"], buttons["start-open"],
        ]
        for step in steps {
            XCTAssertTrue(step.waitForExistence(timeout: 90), "Missing \(step)", file: file, line: line)
            step.tap()
        }
    }

    /// Whether the tab with that name is the one in front.
    func hasInFront(_ tab: String) -> Bool {
        // A place's sheet lies over the tabs.
        if tab == "Map" { return buttons["map-search"].waitForExistence(timeout: 30) }
        return tabBars.buttons.matching(NSPredicate(format: "label == %@ AND selected == true", tab)).firstMatch.waitForExistence(timeout: 30)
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

    /// "More about …", at the end of Money: how it was paid, what came in, shops and habits.
    func openMore(file: StaticString = #filePath, line: UInt = #line) {
        let more = buttons["more"]
        _ = more.waitForExistence(timeout: 90)
        for _ in 0..<12 where !(more.exists && more.isHittable) { swipeUp() }
        XCTAssertTrue(more.exists && more.isHittable, "Can't reach the rest of Money", file: file, line: line)
        more.tap()
        XCTAssertTrue(more.waitForNonExistence(timeout: 90), "The rest of Money didn't open", file: file, line: line)
    }

    /// Answers the question of Review in front, and closes Review once the answer is in.
    func answerAndLeaveReview(_ answer: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let place = staticTexts["review-place"]
        XCTAssertTrue(place.waitForExistence(timeout: 90), "No question of Review is open", file: file, line: line)
        let before = place.label
        XCTAssertTrue(answer.waitForExistence(timeout: 90), "Missing \(answer)", file: file, line: line)
        answer.tap()
        let isAnswered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", before), object: place)
        XCTAssertEqual(XCTWaiter.wait(for: [isAnswered], timeout: 90), .completed, "The answer didn't go through", file: file, line: line)
        leaveReview(file: file, line: line)
    }

    /// Ends going through Review, wherever it is.
    func leaveReview(file: StaticString = #filePath, line: UInt = #line) {
        let done = buttons["review-done"], close = buttons["review-close"]
        _ = close.waitForExistence(timeout: 5)
        (done.exists ? done : close).tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 90) && done.waitForNonExistence(timeout: 90), "Review didn't close", file: file, line: line)
    }

    /// Activity, from "Latest" on Money.
    func openActivity(file: StaticString = #filePath, line: UInt = #line) {
        openMoney(file: file, line: line)
        let all = buttons["activity"]
        XCTAssertTrue(all.waitForExistence(timeout: 90), "No way to Activity", file: file, line: line)
        for _ in 0..<12 where !all.isHittable { swipeUp() }
        XCTAssertTrue(all.isHittable, "Can't reach Activity", file: file, line: line)
        all.tap()
        XCTAssertTrue(navigationBars["Activity"].waitForExistence(timeout: 90), "Activity didn't open", file: file, line: line)
    }

    /// Settings at its first page. From Money it opens at Money's own settings, one step in.
    func openSettings(file: StaticString = #filePath, line: UInt = #line) {
        let gear = buttons["settings"]
        XCTAssertTrue(gear.waitForExistence(timeout: 90), "No way to Settings", file: file, line: line)
        gear.tap()
        toFirstSettings(file: file, line: line)
    }

    private func toFirstSettings(file: StaticString, line: UInt) {
        let search = searchFields.firstMatch
        if search.exists { return }
        // Not by its title: the page behind it has the same one.
        if buttons["accounts"].waitForExistence(timeout: 10), !search.exists { navigationBars.buttons.firstMatch.tap() }
        XCTAssertTrue(search.waitForExistence(timeout: 90), "Settings isn't open", file: file, line: line)
    }

    /// Something in an open menu. iOS keeps the identifiers of a menu's sections to itself, so it goes by its words.
    func menuItem(_ words: String) -> XCUIElement { buttons.matching(NSPredicate(format: "label MATCHES %@", words)).firstMatch }

    /// One setting, with Settings open at its first page: through the page it is on,
    /// where it isn't on the first. A switch on that page is then in sight.
    func openSetting(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        toFirstSettings(file: file, line: line)
        // Only a switch, no page of its own.
        let switches = ["photo-reminder", "pick-reminder", "weekly-reminder", "bill-reminder", "quiet-hours"]
        let pages = [
            "reminders": ["friend-notices", "quiet-shops"],
            "privacy": ["who-sees-what", "what-leaves"],
            "money": ["sources", "accounts", "budget", "merchants", "shops-without-visits"],
            "friends": ["close-friends", "muted"],
            "backup": ["restore", "export", "storage", "erase"],
            "help": ["report", "open-demo", "about"],
        ]
        if switches.contains(identifier) { return openRow("reminders", file: file, line: line) }
        if let page = pages.first(where: { $0.value.contains(identifier) })?.key { openRow(page, file: file, line: line) }
        openRow(identifier, file: file, line: line)
    }

    /// One way for payments to come in, with "Where payments come from" open. Some wait behind "More ways".
    func openSource(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = buttons[identifier].firstMatch, more = descendants(matching: .any)["more-ways"].firstMatch
        if !row.waitForExistence(timeout: 5), more.exists { more.tap() }
        openRow(identifier, file: file, line: line)
    }

    /// Most are further down than one screen.
    private func openRow(_ identifier: String, file: StaticString, line: UInt) {
        let row = buttons[identifier].firstMatch
        _ = row.waitForExistence(timeout: 5)
        for _ in 0..<14 where !(row.exists && row.isHittable) { swipeUp(velocity: .slow) }
        XCTAssertTrue(row.exists && row.isHittable, "Can't reach \(identifier)", file: file, line: line)
        row.tap()
    }
}
