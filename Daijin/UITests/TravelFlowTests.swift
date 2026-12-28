import XCTest

/// The journal of cities: the towns, a trip day by day, its name, its picture,
/// and the way to all of it from the profile, the Journal and the map.
@MainActor
final class TravelFlowTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["DAIJIN_TEST_LEDGER"] = UUID().uuidString
    }

    /// From the profile to a town, its trip, and a name of the user's own for it.
    func testATripIsReadAndNamed() {
        opensSample(tab: "map")
        tap(app.buttons["map-profile"])
        tap(element("profile-cities"))
        let pondicherry = city("Pondicherry")
        XCTAssertTrue(pondicherry.waitForExistence(timeout: 90))
        XCTAssertTrue(city("Goa").exists)
        capture("cities")
        pondicherry.tap()
        XCTAssertTrue(element("town-heading").waitForExistence(timeout: 90))
        XCTAssertTrue(element("travel-map").exists)
        capture("town")
        let trip = app.buttons.matching(identifier: "trip").firstMatch
        reach(trip)
        trip.tap()

        let heading = element("trip-heading")
        XCTAssertTrue(heading.waitForExistence(timeout: 90))
        XCTAssertTrue(heading.label.hasPrefix("Pondicherry"), heading.label)
        XCTAssertTrue(heading.label.contains("2 days"), heading.label)
        capture("trip")
        let day = element("trip-day")
        reach(day)
        XCTAssertTrue(day.label.hasPrefix("Day 1 · Pondicherry"), day.label)
        // What it cost, for the user alone.
        let cost = element("trip-cost")
        reach(cost)
        XCTAssertTrue(cost.label.contains("1,280"), cost.label)
        capture("trip-end")

        tap(app.buttons["trip-more"])
        tap(app.buttons["trip-edit"])
        let name = element("trip-name")
        XCTAssertTrue(name.waitForExistence(timeout: 90))
        name.tap()
        name.typeText("Crepes by the sea")
        capture("trip-editor")
        tap(app.buttons["trip-save"])
        for _ in 0..<8 where !(heading.exists && heading.isHittable) { app.swipeDown() }
        expect(heading) { $0.label.hasPrefix("Crepes by the sea") }
    }

    /// The picture holds no amount, and nobody's name until the user puts it there.
    func testATripIsSharedWithoutNamesOrAmounts() {
        app.launchArguments += ["-mapSheet", "profile", "-profilePage", "tripshare", "-travelTrip", "Goa"]
        opensSample(tab: "map", waitsForProfile: false)
        let picture = element("trip-picture")
        XCTAssertTrue(picture.waitForExistence(timeout: 90))
        XCTAssertTrue(picture.label.hasPrefix("Goa"), picture.label)
        XCTAssertFalse(picture.label.contains("₹") || picture.label.contains("With"), picture.label)
        XCTAssertTrue(app.buttons["trip-send"].exists)
        capture("trip-picture")
        // The switch itself is at the end of its row.
        let names = app.switches["trip-names"]
        for _ in 0..<3 where names.value as? String != "1" {
            names.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
            _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: names)], timeout: 5)
        }
        expect(picture) { $0.label.contains("With Divya") || $0.label.contains("With Karthik") }
        XCTAssertFalse(picture.label.contains("₹"), picture.label)
        capture("trip-picture-names")
    }

    /// The Journal leads to the profile, and that to all cities, and to trips by their own word.
    func testTheJournalLeadsToCitiesAndTrips() {
        opensSample(tab: "journal")
        tap(app.buttons["journal-profile"])
        tap(element("profile-cities"))
        tap(app.buttons["travel-trips"])
        XCTAssertTrue(app.buttons.matching(identifier: "trip").firstMatch.waitForExistence(timeout: 90))
        capture("trips")
    }

    /// The month of a trip has it as one line.
    func testAMonthHasItsTripAsALine() {
        opensSample(tab: "journal")
        let line = app.buttons["journal-trip"], earlier = app.buttons["journal-earlier"]
        for _ in 0..<12 where !line.exists {
            guard earlier.isEnabled else { break }
            earlier.tap()
            Thread.sleep(forTimeInterval: 1)
        }
        XCTAssertTrue(line.waitForExistence(timeout: 90))
        capture("trip-line")
        line.tap()
        XCTAssertTrue(element("trip-heading").waitForExistence(timeout: 90))
    }

    /// The map's menu has the towns, and goes there.
    func testTheMapGoesToATown() {
        opensSample(tab: "map")
        tap(app.buttons["map-city"])
        tap(app.buttons["Goa"])
        expect(app.buttons["map-city"]) { $0.label.hasPrefix("City, Goa") }
        capture("map-goa")
    }

    /// The town of the first launch is home without a visit, and one the user names takes its place for good.
    func testTheFirstTownIsHomeUntilAnotherIsNamed() {
        app.launchArguments += ["-startTab", "map"]
        app.launch()
        app.startOwn(in: "Bengaluru")
        tap(app.buttons["map-profile"])
        expect(element("profile-header")) { $0.label.contains("Bengaluru") }
        tap(element("profile-settings"))
        app.openSetting("home-towns")
        expect(home("Bengaluru")) { $0.isSelected }
        capture("home-first")

        let search = app.searchFields.firstMatch
        tap(search)
        search.typeText("Pune")
        tap(home("Pune"))
        expect(home("Pune")) { $0.isSelected }
        // Typing is over, and both are homes until one is let go.
        tap(home("Bengaluru"))
        expect(home("Pune")) { $0.isSelected && !$0.isEnabled }
        capture("home-named")

        app.terminate()
        app.launch()
        tap(app.buttons["map-profile"])
        expect(element("profile-header")) { $0.label.contains("Pune") }
    }

    // MARK: - Helpers

    private func home(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == 'home-town' AND label BEGINSWITH %@", name)).firstMatch
    }

    private func element(_ identifier: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: identifier).firstMatch }

    private func city(_ name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'city' AND label BEGINSWITH %@", name)).firstMatch
    }

    private func opensSample(tab: String, waitsForProfile: Bool = true, line: UInt = #line) {
        app.launchEnvironment["DAIJIN_OPEN_SAMPLE"] = "1"
        app.launchArguments += ["-startTab", tab, "-moneyPart", "on", "-showsAmounts", "1"]
        app.launch()
        guard waitsForProfile else { return }
        XCTAssertTrue((tab == "map" ? app.buttons["map-profile"] : app.journalMonth).waitForExistence(timeout: 90), "No sample", line: line)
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
