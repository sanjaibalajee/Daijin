import XCTest

/// What the journal remembers: who was there, a return after a long time,
/// everything with one dish, the seasons, the week on one sheet, and what
/// Spotlight may know of it.
@MainActor
final class RememberFlowTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["DAIJIN_TEST_LEDGER"] = UUID().uuidString
        app.launchEnvironment["DAIJIN_OPEN_SAMPLE"] = "1"
    }

    /// Someone is named at a visit, gets a page from it, another name, and is forgotten.
    func testSomeoneIsNamedAndHasAPage() {
        launch(tab: "journal")
        let visit = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'visit' AND label CONTAINS 'Chai'")).firstMatch
        reach(visit)
        visit.tap()
        let add = app.buttons["company-add"]
        reach(add)
        add.tap()
        let name = app.textFields["company-name"]
        tap(name)
        name.typeText("meenakshi\n")
        let choice = app.buttons.matching(NSPredicate(format: "identifier == 'company-choice' AND label == 'Meenakshi'")).firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 90))
        XCTAssertTrue(choice.isSelected)
        capture("company")
        tap(app.buttons["company-done"])
        let chip = app.buttons.matching(NSPredicate(format: "identifier == 'company-chip' AND label == 'With Meenakshi'")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 90))
        XCTAssertTrue(chip.isSelected)

        app.navigationBars.buttons.firstMatch.tap()
        tap(app.mapTab)
        tap(app.buttons["map-profile"])
        tap(element("profile-with"))
        let person = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'companion' AND label == 'Meenakshi, 1 visit'")).firstMatch
        XCTAssertTrue(person.waitForExistence(timeout: 90))
        capture("with")
        reach(person)
        person.tap()
        XCTAssertTrue(element("companion-heading").waitForExistence(timeout: 90))
        XCTAssertTrue(element("companion-heading").label.hasPrefix("Meenakshi"), element("companion-heading").label)
        XCTAssertTrue(element("companion-place").exists)
        capture("someone")
        // A picture of the two of them, seen before it goes anywhere.
        if app.buttons["companion-share"].waitForExistence(timeout: 10) {
            app.buttons["companion-share"].tap()
            let picture = app.images["company-picture"]
            XCTAssertTrue(picture.waitForExistence(timeout: 90))
            XCTAssertTrue(picture.label.hasPrefix("Meenakshi and me"), picture.label)
            XCTAssertFalse(picture.label.contains("₹"), picture.label)
            capture("someone-and-me")
            tap(app.buttons["company-share-close"])
            XCTAssertTrue(picture.waitForNonExistence(timeout: 90))
        }

        tap(app.buttons["companion-more"])
        tap(app.buttons["Rename"])
        let field = app.alerts.textFields.firstMatch
        tap(field)
        field.typeText(" Akka")
        app.alerts.buttons["Save"].tap()
        expect(element("companion-heading")) { $0.label.hasPrefix("Meenakshi Akka") }

        tap(app.buttons["companion-more"])
        tap(app.buttons["Forget"])
        tap(app.sheets.buttons["Forget"].exists ? app.sheets.buttons["Forget"] : app.buttons.matching(identifier: "Forget").firstMatch)
        XCTAssertTrue(element("companion-heading").waitForNonExistence(timeout: 90))
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'companion' AND label BEGINSWITH 'Meenakshi'")).firstMatch.exists)
    }

    /// Before Keep, a return after months is one quiet line, and there is a row for company.
    func testComingBackIsSaidOnce() {
        app.launchArguments += ["-captureState", "look", "-capturePlace", "Kaapi Kadai", "-captureBack", "Back after 8 months"]
        app.launch()
        let back = app.staticTexts["look-back"]
        XCTAssertTrue(back.waitForExistence(timeout: 90))
        XCTAssertEqual(back.label, "Back after 8 months")
        tap(app.buttons["look-more"])
        let amma = app.buttons.matching(NSPredicate(format: "identifier == 'company-chip' AND label == 'With Amma'")).firstMatch
        XCTAssertTrue(amma.waitForExistence(timeout: 90))
        amma.tap()
        XCTAssertTrue(amma.isSelected)
        XCTAssertTrue(app.buttons["keep"].isHittable)
        capture("look-back")
    }

    /// The dishes written most are there before a word is typed, and one leads to all its visits.
    func testADishLeadsToEveryVisitWithIt() {
        app.launchArguments += ["-moneyPart", "on", "-showsAmounts", "1"]
        launch(tab: "journal")
        tap(app.buttons["journal-search"])
        let dish = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'search-dish' AND label BEGINSWITH 'Filter coffee, '")).firstMatch
        XCTAssertTrue(dish.waitForExistence(timeout: 90))
        capture("search-start")
        dish.tap()
        let found = element("search-found")
        XCTAssertTrue(found.waitForExistence(timeout: 90))
        XCTAssertNotNil(found.label.range(of: #"^Filter coffee, \d+ visits · \d+ places · ₹[\d,]+$"#, options: .regularExpression), found.label)
        XCTAssertTrue(app.buttons["journal-grid-photo"].firstMatch.exists)
        capture("search-found")
        let field = app.searchFields.firstMatch
        field.tap()
        field.typeText(" zzz")
        XCTAssertTrue(element("search-empty").waitForExistence(timeout: 90))
        capture("search-empty")
    }

    /// Seasons stand among the other stamps, and one opens the visit that earned it.
    func testASeasonIsAmongTheStamps() {
        app.launchArguments += ["-mapSheet", "profile", "-profilePage", "stamps"]
        launch(tab: "map")
        let season = app.buttons.matching(NSPredicate(format: "identifier == 'stamp-season' AND label CONTAINS 'stamp, '")).firstMatch
        reach(season)
        capture("seasons")
        season.tap()
        XCTAssertTrue(element("visit-place").waitForExistence(timeout: 90))
    }

    /// The week on one sheet, then as a picture that leaves "Only me" out until it is put back.
    func testTheWeekBecomesAPicture() {
        app.launchArguments += ["-journalSheet", "week"]
        launch(tab: "journal")
        XCTAssertTrue(element("week-heading").waitForExistence(timeout: 90))
        XCTAssertGreaterThanOrEqual(app.buttons.matching(identifier: "week-photo").count, 3)
        capture("week")
        tap(app.buttons["week-make"])
        let picture = element("week-picture")
        XCTAssertTrue(picture.waitForExistence(timeout: 90))
        XCTAssertFalse(picture.label.contains("₹"), picture.label)
        let before = picture.label
        capture("week-picture")
        let held = app.switches.matching(identifier: "held-photo").firstMatch
        reach(held)
        held.switches.firstMatch.exists ? held.switches.firstMatch.tap() : held.tap()
        expect(picture) { $0.label != before }
        XCTAssertTrue(app.buttons["week-share"].isHittable)
        XCTAssertTrue(app.buttons["week-save"].isHittable)
        capture("week-put-back")
    }

    /// What Spotlight knows can be switched off. A test's ledger never gets there either way.
    func testSpotlightHasASwitch() {
        app.launchArguments += ["-settingsScreen", "privacy"]
        app.launchArguments += ["-startTab", "money"]
        // Opens that page of Settings by itself.
        app.launch()
        let toggle = app.switches["privacy-spotlight"]
        reach(toggle)
        XCTAssertEqual(toggle.value as? String, "1")
        toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap()
        expect(toggle) { $0.value as? String == "0" }
        capture("spotlight")
    }

    /// The icons stand in a row. Choosing one is iOS's to confirm, so that isn't done here.
    func testTheIconsStandInARow() {
        app.launchArguments += ["-settingsScreen", "icon", "-startTab", "money"]
        // Opens that page of Settings by itself.
        app.launch()
        for name in ["usual", "awake", "asleep", "peeking"] { XCTAssertTrue(app.buttons["icon-\(name)"].waitForExistence(timeout: 90), name) }
        XCTAssertTrue(app.buttons["icon-usual"].isSelected)
        capture("icons")
    }

    // MARK: - Helpers

    private func element(_ identifier: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: identifier).firstMatch }

    private func launch(tab: String, line: UInt = #line) {
        app.launchArguments += ["-startTab", tab]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 90), "Not started", line: line)
    }

    /// Scrolls until the element can be tapped.
    private func reach(_ element: XCUIElement, line: UInt = #line) {
        _ = element.waitForExistence(timeout: 10)
        for _ in 0..<12 where !(element.exists && element.isHittable) { app.swipeUp() }
        XCTAssertTrue(element.exists && element.isHittable, "Can't reach \(element)", line: line)
    }

    private func expect(_ element: XCUIElement, line: UInt = #line, to matches: @escaping (XCUIElement) -> Bool) {
        let holds = NSPredicate { object, _ in (object as? XCUIElement).map { $0.exists && matches($0) } ?? false }
        let outcome = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: holds, object: element)], timeout: 90)
        XCTAssertEqual(outcome, .completed, "It says \(element.exists ? element.label : "nothing")", line: line)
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
