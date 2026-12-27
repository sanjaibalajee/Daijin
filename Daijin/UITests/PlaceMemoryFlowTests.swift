import XCTest

/// What a place remembers: its first photo beside the newest, that it has
/// shut, the cat's picks, a guide to hand on, a photo's weight, and the paws
/// that came since the last look.
@MainActor
final class PlaceMemoryFlowTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["DAIJIN_TEST_LEDGER"] = UUID().uuidString
    }

    /// The first photo and the newest stand side by side, and a finger across
    /// them goes back through the visits in between.
    func testTheFirstPhotoStandsBesideTheNewest() {
        opensSample("-mapPlace", "Kaapi Kadai", "-mapDetent", "medium")
        let first = app.buttons.matching(NSPredicate(format: "identifier == 'place-photo' AND label == 'First photo'")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 90))
        let newest = app.buttons.matching(NSPredicate(format: "identifier == 'place-photo' AND label == 'Newest photo'")).firstMatch
        XCTAssertTrue(newest.waitForExistence(timeout: 90))
        capture("first-and-newest")
        newest.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.4))
            .press(forDuration: 0.05, thenDragTo: first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'place-photo' AND label BEGINSWITH 'Photo 2 of'")).firstMatch.waitForExistence(timeout: 30))
        capture("first-and-second")
    }

    /// Closed for good, a place has no way there and says when it was; open again, it is as before.
    func testAPlaceShutsAndOpensAgain() {
        opensSample("-mapPlace", "Kaapi Kadai", "-mapDetent", "medium")
        XCTAssertTrue(app.buttons["place-directions"].waitForExistence(timeout: 90))
        tap(app.buttons["place-more"])
        capture("place-menu")
        tap(app.buttons["Closed for good"])
        let line = app.staticTexts["place-closed"]
        XCTAssertTrue(line.waitForExistence(timeout: 90))
        XCTAssertNotNil(line.label.range(of: #"^Closed · \d+ visits · \d{4}(–\d{4})?$"#, options: .regularExpression), line.label)
        XCTAssertTrue(app.buttons["place-directions"].waitForNonExistence(timeout: 30))
        capture("place-closed")
        tap(app.buttons["place-more"])
        tap(app.buttons["Open again"])
        XCTAssertTrue(app.buttons["place-directions"].waitForExistence(timeout: 90))
        XCTAssertFalse(line.exists)
    }

    /// From "Want to go" the cat opens a place with its reason, and another is another.
    func testTheCatPicksAPlace() {
        // The sample wants one place in each city, and the cat stays in this one.
        opensSample("-mapPlace", "Pumpkin Tales")
        tap(app.buttons["place-save"])
        tap(app.buttons["place-close"])
        XCTAssertTrue(app.buttons["place-close"].waitForNonExistence(timeout: 30))
        tap(app.buttons["map-profile"])
        tap(element("profile-saved"))
        tap(app.buttons["saved-cat"])
        let why = element("cat-pick-why")
        XCTAssertTrue(why.waitForExistence(timeout: 90))
        XCTAssertFalse(why.label.isEmpty)
        let name = app.staticTexts["place-name"], before = name.label
        capture("cat-pick")
        tap(app.buttons["cat-pick-another"])
        expect(name) { $0.label != before }
        XCTAssertTrue(why.waitForExistence(timeout: 30))
    }

    /// The same from the map's search.
    func testTheCatPicksFromTheSearch() {
        opensSample()
        tap(app.buttons["map-search"])
        let cat = app.buttons["picker-cat"]
        XCTAssertTrue(cat.waitForExistence(timeout: 90))
        for _ in 0..<6 where !cat.isHittable { app.swipeUp() }
        cat.tap()
        XCTAssertTrue(element("cat-pick-why").waitForExistence(timeout: 90))
    }

    /// Places are ticked in order, and the picture says its title and never an amount.
    func testAGuideIsPickedTitledAndLookedAt() {
        opensSample()
        tap(app.buttons["map-profile"])
        tap(app.buttons["profile-share"])
        tap(app.buttons["Make a guide"])
        XCTAssertTrue(app.buttons.matching(identifier: "guide-place").firstMatch.waitForExistence(timeout: 90))
        capture("guide-places")
        tap(app.buttons["guide-next"])
        // The map comes from Apple, so there is none without a connection.
        let picture = element("guide-picture")
        XCTAssertTrue(picture.waitForExistence(timeout: 90))
        capture("guide-post")
        let title = app.textFields["guide-title"]
        title.tap()
        title.typeText("Sunday coffee\n")
        expect(picture) { $0.label.hasPrefix("Sunday coffee") }
        XCTAssertFalse(picture.label.contains("₹"), picture.label)
        app.buttons["Story"].tap()
        XCTAssertTrue(picture.waitForExistence(timeout: 90))
        XCTAssertTrue(app.buttons["guide-send"].isHittable)
        XCTAssertTrue(app.buttons["guide-text"].isHittable)
        capture("guide-story")
    }

    /// Nothing can be sent once every place is unticked.
    func testTheWantToGoListIsSentAsText() {
        opensSample()
        tap(app.buttons["map-profile"])
        tap(element("profile-saved"))
        tap(app.buttons["saved-send"])
        let send = app.buttons["send-text"], places = app.buttons.matching(identifier: "send-place")
        XCTAssertTrue(send.waitForExistence(timeout: 90))
        XCTAssertTrue(send.isEnabled)
        capture("send-wanted")
        for index in 0..<places.count { places.element(boundBy: index).tap() }
        expect(send) { !$0.isEnabled }
        tap(app.buttons["send-close"])
    }

    /// Weight doesn't get in the way of paging, tapping twice or closing.
    func testAPhotoStillPagesZoomsAndCloses() {
        opensSample("-mapPlace", "Kaapi Kadai", "-mapPhoto", "1")
        let lines = element("photo-lines")
        XCTAssertTrue(lines.waitForExistence(timeout: 90))
        let newest = lines.label
        app.swipeLeft()
        let next = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'photo-lines' AND label != %@", newest)).firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 30))
        // A swipe made while the photo still opens is lost. Off the screen, the
        // lines have no point to tap, and asking for one is a failure.
        let window = app.windows.firstMatch.frame
        for _ in 0..<3 where !window.contains(next.frame) {
            app.swipeLeft()
            Thread.sleep(forTimeInterval: 1.5)
        }
        expect(next) { window.contains($0.frame) }
        expect(next) { $0.isHittable }
        // Larger, only the photo is left; tapped twice again, its lines are back.
        let middle = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        middle.doubleTap()
        expect(app.buttons["photo-close"]) { _ in !next.isHittable }
        middle.doubleTap()
        expect(next) { $0.isHittable }
        // Down, held well off the middle, where the photo tilts the most.
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.4))
            .press(forDuration: 0.05, thenDragTo: app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.95)))
        XCTAssertTrue(app.buttons["photo-close"].waitForNonExistence(timeout: 30))
    }

    /// Who left a paw is there to read once the paws have crossed the page.
    func testPawsWalkInOnce() {
        app.launchEnvironment["DAIJIN_OPEN_SAMPLE"] = "1"
        app.launchArguments += ["-startTab", "journal"]
        app.launch()
        XCTAssertTrue(app.staticTexts["journal-month"].waitForExistence(timeout: 90))
        let visit = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'visit' AND label CONTAINS 'Cubbon Park Café'")).firstMatch
        for _ in 0..<12 where !(visit.exists && visit.isHittable) { app.swipeUp() }
        XCTAssertTrue(visit.exists, "No visit to the café Asha and Kabir left a paw on")
        visit.tap()
        expect(element("sharing")) { $0.label.hasSuffix("Asha and Kabir left a paw") && $0.isHittable }
        capture("paws")
    }

    /// A visit without a photo or a payment, on the user's own journal: added
    /// once, found again the second time, and gone with Undo.
    func testSayingIWasHere() {
        app.launchArguments += ["-mapPlace", "Pumpkin Tales", "-mapDetent", "medium"]
        app.launch()
        tap(app.buttons["start-personal"])
        tap(app.buttons["start-open"])
        XCTAssertTrue(app.staticTexts["place-name"].waitForExistence(timeout: 90))
        saysWasHere()
        XCTAssertTrue(app.staticTexts["Visit added"].waitForExistence(timeout: 90))
        // Undo first: it doesn't wait. The sheet is low, and says how many visits there are.
        tap(app.buttons["undo"])
        let count = element("place-visits"), row = element("place-visit")
        XCTAssertTrue(count.waitForNonExistence(timeout: 90))

        saysWasHere()
        expect(count) { $0.label == "1 visit" }
        pullsSheetUp()
        expect(row) { $0.label.contains("Was here") }
        capture("was-here-added")
        saysWasHere()
        XCTAssertTrue(app.staticTexts["Already in your journal"].waitForExistence(timeout: 90))
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "place-visit").count, 1)
    }

    private func saysWasHere(line: UInt = #line) {
        tap(app.buttons["place-more"], line: line)
        tap(app.buttons["place-was-here"], line: line)
        XCTAssertTrue(element("was-here-when").waitForExistence(timeout: 90), line: line)
        capture("was-here")
        tap(app.buttons["was-here-add"], line: line)
        XCTAssertTrue(app.buttons["was-here-add"].waitForNonExistence(timeout: 90), line: line)
    }

    /// The sheet comes up under a finger, stays up, and goes all the way.
    func testAPlacesSheetIsPulledUp() {
        opensSample("-mapPlace", "Kaapi Kadai")
        pullsSheetUp()
        XCTAssertTrue(element("place-visit").isHittable)
    }

    private func pullsSheetUp(line: UInt = #line) {
        let name = app.staticTexts["place-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 90), line: line)
        Thread.sleep(forTimeInterval: 2)
        let low = name.frame.minY
        name.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: -0.4))
            .press(forDuration: 0.1, thenDragTo: app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)))
        Thread.sleep(forTimeInterval: 2)
        XCTAssertLessThan(name.frame.minY, low - 150, line: line)
    }

    // MARK: - Helpers

    private func element(_ identifier: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: identifier).firstMatch }

    /// The sample, open on the map.
    private func opensSample(_ arguments: String..., line: UInt = #line) {
        app.launchEnvironment["DAIJIN_OPEN_SAMPLE"] = "1"
        app.launchArguments += ["-startTab", "map"] + arguments
        app.launch()
        if arguments.isEmpty { XCTAssertTrue(app.buttons["map-profile"].waitForExistence(timeout: 90), "No sample", line: line) }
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
