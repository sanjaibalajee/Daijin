import XCTest

/// What the journal adds up to: neighbourhoods, the year, a picture to share,
/// and putting a visit or a place right.
@MainActor
final class JournalPagesFlowTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["DAIJIN_TEST_LEDGER"] = UUID().uuidString
    }

    /// From the profile to a neighbourhood, where a place left to try is one
    /// tap from "Want to go".
    func testANeighbourhoodShowsWhatIsLeftToTry() {
        opensSample(tab: "map")
        tap(app.buttons["map-profile"])
        tap(element("profile-cities"))
        tap(app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'city' AND label BEGINSWITH 'Chennai'")).firstMatch)
        let areas = element("town-areas")
        XCTAssertTrue(element("town-heading").waitForExistence(timeout: 90))
        reach(areas)
        areas.tap()
        XCTAssertTrue(element("areas-city").waitForExistence(timeout: 90))
        XCTAssertEqual(element("areas-city").label, "City, Chennai")
        let mylapore = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'area-seen' AND label BEGINSWITH 'Mylapore, '")).firstMatch
        XCTAssertTrue(mylapore.waitForExistence(timeout: 90))
        XCTAssertNotNil(mylapore.label.range(of: #"^Mylapore, \d+ of \d+ places$"#, options: .regularExpression), mylapore.label)
        capture("neighbourhoods")
        mylapore.tap()

        XCTAssertTrue(element("area-heading").waitForExistence(timeout: 90))
        XCTAssertTrue(app.buttons.matching(identifier: "area-photo").firstMatch.waitForExistence(timeout: 90))
        capture("neighbourhood")
        let save = app.buttons.matching(identifier: "area-save").firstMatch
        for _ in 0..<12 where !(save.exists && save.isHittable) { app.swipeUp() }
        XCTAssertEqual(save.value as? String, "Not saved")
        save.tap()
        expect(save) { $0.value as? String == "Saved" }
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(element("areas-city").waitForExistence(timeout: 90))
        // Past the town and all cities, back to the profile.
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(areas.waitForExistence(timeout: 90))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["travel-cities"].waitForExistence(timeout: 90))
        app.navigationBars.buttons.firstMatch.tap()
        expect(element("profile-saved")) { $0.label == "Want to go, 3" }
    }

    /// The year's recap from the Journal's menu, down to a picture without an amount.
    func testTheYearEndsInAPictureWithoutAnAmount() {
        opensSample(tab: "journal")
        tap(app.buttons["journal-more"])
        tap(app.buttons["journal-year-recap"])
        let title = app.staticTexts["recap-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 90))
        XCTAssertNotNil(title.label.range(of: #"^\d{4}$"#, options: .regularExpression), title.label)
        capture("year-opening")
        let share = app.buttons["recap-share"]
        XCTAssertTrue(share.waitForExistence(timeout: 90))
        var swipes = 0
        while !share.isHittable, swipes < 14 {
            app.swipeUp()
            swipes += 1
            capture("year-page-\(swipes)")
        }
        XCTAssertTrue(share.isHittable)
        let page = element("recap-page-share")
        XCTAssertEqual(page.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '₹' OR value CONTAINS '₹'")).count, 0)
        XCTAssertTrue(app.images["recap-poster"].label.contains(title.label), app.images["recap-poster"].label)
        tap(app.buttons["recap-close"])
        XCTAssertTrue(share.waitForNonExistence(timeout: 90))
    }

    /// A picture of one visit is looked at first, in either shape, and says no amount.
    func testAVisitBecomesAPictureToShare() {
        opensSample(tab: "journal")
        open("Chai")
        tap(app.buttons["visit-share"])
        let picture = element("share-picture")
        XCTAssertTrue(picture.waitForExistence(timeout: 90))
        XCTAssertTrue(picture.label.hasPrefix("Kaapi Kadai, Chai, Mylapore"), picture.label)
        XCTAssertFalse(picture.label.contains("₹"), picture.label)
        capture("share-post")
        app.buttons["Story"].tap()
        XCTAssertTrue(picture.waitForExistence(timeout: 90))
        XCTAssertTrue(app.buttons["share-send"].isHittable)
        capture("share-story")
        tap(app.buttons["share-close"])
        XCTAssertTrue(picture.waitForNonExistence(timeout: 90))
    }

    /// A place the user added gets another name, and removed it leaves its visit behind.
    func testAnAddedPlaceIsRenamedAndRemoved() {
        opensSample(tab: "journal")
        open("Chai")
        tap(app.buttons["visit-more"])
        tap(app.buttons["visit-edit-place"])
        let name = app.textFields["add-name"]
        tap(name)
        name.typeText(" Too\n")
        tap(app.buttons["add-place"])
        expect(element("visit-place")) { $0.label.hasPrefix("Kaapi Kadai Too") }

        tap(app.buttons["visit-more"])
        tap(app.buttons["visit-edit-place"])
        let remove = app.buttons["place-remove"]
        XCTAssertTrue(remove.waitForExistence(timeout: 90))
        reach(remove)
        remove.tap()
        capture("remove-place")
        tap(app.buttons.matching(NSPredicate(format: "label == 'Remove place' AND identifier != 'place-remove'")).firstMatch)
        expect(element("visit-place")) { $0.label.hasPrefix("Place not known") }
        // Its photos can be found again from the Journal.
        app.navigationBars.buttons.firstMatch.tap()
        let lost = app.buttons["journal-lost"]
        for _ in 0..<12 where !(lost.exists && lost.isHittable) { app.swipeDown() }
        XCTAssertTrue(lost.waitForExistence(timeout: 90))
        lost.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "visit").firstMatch.waitForExistence(timeout: 90))
        capture("lost-photos")
    }

    /// A swipe goes back a month, and forth again, but never past now.
    func testASwipeStepsThroughTheMonths() {
        opensSample(tab: "journal")
        let month = app.journalMonth, now = month.label
        XCTAssertTrue(app.buttons["journal-earlier"].waitForExistence(timeout: 90))
        app.swipeRight()
        expect(month) { $0.label != now }
        app.swipeLeft()
        expect(month) { $0.label == now }
        app.swipeLeft()
        XCTAssertEqual(month.label, now)
    }

    /// A place nobody lists, added from the map's search, is somewhere to go.
    func testAPlaceIsAddedFromTheMapsSearch() {
        app.launch()
        app.startOwn()
        tap(app.buttons["map-search"])
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 90))
        field.tap()
        field.typeText("Amma Kitchen")
        let add = app.buttons["picker-add"]
        XCTAssertTrue(add.waitForExistence(timeout: 90))
        for _ in 0..<6 where !add.isHittable { app.swipeUp() }
        add.tap()
        tap(app.buttons["add-place"])
        let name = app.staticTexts["place-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 90))
        XCTAssertEqual(name.label, "Amma Kitchen")
        XCTAssertEqual(app.buttons["place-save"].value as? String, "Saved")
        tap(app.buttons["place-close"])
        tap(app.buttons["map-profile"])
        expect(element("profile-saved")) { $0.label == "Want to go, 1" }
    }

    // MARK: - Helpers

    private func element(_ identifier: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: identifier).firstMatch }

    private func opensSample(tab: String, line: UInt = #line) {
        app.launchEnvironment["DAIJIN_OPEN_SAMPLE"] = "1"
        app.launchArguments += ["-startTab", tab]
        app.launch()
        XCTAssertTrue((tab == "map" ? app.buttons["map-profile"] : app.journalMonth).waitForExistence(timeout: 90), "No sample", line: line)
    }

    /// Opens the page of the visit whose lines say this.
    private func open(_ text: String, line: UInt = #line) {
        let visit = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'visit' AND label CONTAINS %@", text)).firstMatch
        XCTAssertTrue(visit.waitForExistence(timeout: 90), "No visit says \(text)", line: line)
        reach(visit)
        visit.tap()
        XCTAssertTrue(element("visit-place").waitForExistence(timeout: 90), "The visit didn't open", line: line)
    }

    /// Scrolls until the element can be tapped.
    private func reach(_ element: XCUIElement) {
        for _ in 0..<12 where !(element.exists && element.isHittable) { app.swipeUp() }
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
