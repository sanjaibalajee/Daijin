import XCTest

/// The map: its pins, the place sheet, search, the city, the week and the
/// profile, on the sample and on a fresh ledger.
@MainActor
final class MapFlowTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["DAIJIN_TEST_LEDGER"] = UUID().uuidString
    }

    /// Every pin is something VoiceOver can land on, and says the name, how
    /// often and where. Picking one opens its sheet.
    func testPinsCanBeReachedAndOpenTheirPlace() {
        opensSample()
        let cafe = pin("Kaapi Kadai")
        XCTAssertTrue(cafe.waitForExistence(timeout: 90))
        XCTAssertEqual(cafe.label, "Kaapi Kadai, 7 visits, Mylapore")
        // The sample's own places and the starter ones around them.
        XCTAssertGreaterThan(pins.count, 3)
        XCTAssertTrue(app.buttons["capture"].isHittable)
        XCTAssertTrue(app.buttons["map-locate"].isHittable)
        capture("map")

        cafe.tap()
        XCTAssertTrue(app.staticTexts["place-name"].waitForExistence(timeout: 90))
        XCTAssertEqual(app.staticTexts["place-name"].label, "Kaapi Kadai")
        XCTAssertEqual(app.staticTexts["place-where"].label, "Mylapore · Café")
        XCTAssertTrue(app.staticTexts["place-visits"].waitForExistence(timeout: 90))
        XCTAssertEqual(app.staticTexts["place-visits"].label, "7 visits")
        // The pin says it is the one picked, in words and not by its ring alone.
        let chosen = NSPredicate(format: "value == 'Selected'")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: chosen, object: pin("Kaapi Kadai"))], timeout: 90), .completed)
        // The sheet has the bottom of the screen to itself.
        XCTAssertFalse(app.buttons["capture"].exists)
        capture("place-low")

        tap(app.buttons["place-close"])
        XCTAssertTrue(app.staticTexts["place-name"].waitForNonExistence(timeout: 90))
        XCTAssertTrue(app.buttons["capture"].waitForExistence(timeout: 90))
        XCTAssertNotEqual(pin("Kaapi Kadai").value as? String, "Selected")
    }

    /// A map nobody has been on yet: starter places only, nothing about a week,
    /// and nothing of the sample.
    func testAFreshMapShowsStarterPlacesOnly() {
        app.launch()
        app.startOwn()
        XCTAssertTrue(map.waitForExistence(timeout: 90))
        XCTAssertEqual(map.label, "Map of Chennai")
        XCTAssertTrue(pins.firstMatch.waitForExistence(timeout: 90))
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'pin' AND label CONTAINS 'visit'")).firstMatch.exists)
        XCTAssertFalse(app.buttons["week-strip"].exists)
        XCTAssertEqual(app.buttons["map-city"].label, "City, Chennai")
        XCTAssertTrue(app.buttons["capture"].isHittable)

        tap(app.buttons["map-search"])
        // Nothing of the user's own yet, so the best known places stand there.
        XCTAssertTrue(app.staticTexts["Well known in Chennai"].waitForExistence(timeout: 90))
        XCTAssertFalse(app.staticTexts["Want to go"].exists)
        XCTAssertFalse(app.staticTexts["Visited"].exists)
        capture("search-fresh")
    }

    /// Search lists the sample's own places, and one of them opens with its
    /// visits, what was spent there, its photos and every visit.
    func testSearchFindsAPlaceAndOpensItsSheet() {
        app.launchArguments += ["-showsAmounts", "1"]
        opensSample()
        tap(app.buttons["map-search"])
        // Before anything is typed: where the user wants to go, then where they have been.
        XCTAssertTrue(result("Velachery Taproom").waitForExistence(timeout: 90))
        XCTAssertTrue(result("Kaapi Kadai").exists)
        capture("search")
        type("kaapi")
        XCTAssertTrue(result("Velachery Taproom").waitForNonExistence(timeout: 90))
        XCTAssertTrue(result("Kaapi Kadai").label.contains("Mylapore"), result("Kaapi Kadai").label)
        result("Kaapi Kadai").tap()

        let name = app.staticTexts["place-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 90))
        XCTAssertEqual(name.label, "Kaapi Kadai")
        XCTAssertTrue(app.staticTexts["place-visits"].waitForExistence(timeout: 90))
        XCTAssertEqual(app.staticTexts["place-visits"].label, "7 visits")
        XCTAssertEqual(app.staticTexts["place-spent"].label, "Spent here ₹575")
        // Seven visits make a regular, and there was a first one.
        XCTAssertTrue(app.descendants(matching: .any)["stamp-firstVisit"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["stamp-regular"].exists)
        XCTAssertTrue(app.searchFields.firstMatch.waitForNonExistence(timeout: 90))

        // Pulled up: the photos, the last visits and the two things to do.
        let rows = app.descendants(matching: .any).matching(identifier: "place-visit")
        let photo = app.buttons.matching(identifier: "place-photo").firstMatch
        name.press(forDuration: 0.1, thenDragTo: app.buttons["map-search"])
        XCTAssertTrue(photo.waitForExistence(timeout: 90))
        XCTAssertTrue(app.buttons["place-save"].isHittable)
        XCTAssertTrue(app.buttons["place-directions"].isHittable)
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 90))
        capture("place-up")
        let all = app.buttons["place-all-visits"]
        if all.exists {
            XCTAssertEqual(rows.count, 3)
            XCTAssertEqual(all.label, "All 7 visits")
            all.tap()
            XCTAssertTrue(all.waitForNonExistence(timeout: 90))
        }
        XCTAssertEqual(rows.count, 7)
        let newest = rows.element(boundBy: 0).label
        XCTAssertTrue(newest.contains("Chai") && newest.hasSuffix("paid ₹40"), newest)
        capture("place-full")

        // A photo opens on black with its two lines, and closes back to the sheet.
        photo.tap()
        // One page for each photo of the place, the one tapped in front.
        let lines = app.descendants(matching: .any).matching(identifier: "photo-lines").firstMatch
        XCTAssertTrue(lines.waitForExistence(timeout: 90))
        XCTAssertTrue(lines.label.contains("Kaapi Kadai"), lines.label)
        capture("photo")
        // Drawn down, it goes back to the sheet it came from.
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
            .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)))
        XCTAssertTrue(lines.waitForNonExistence(timeout: 30), "The photo stayed open")
        XCTAssertTrue(name.exists)
    }

    /// A starter place the user never went to: saved from its sheet, it is in
    /// their journal, on the map as theirs, and still there after a relaunch.
    func testSavingAStarterPlaceKeepsIt() {
        app.launch()
        app.startOwn()
        tap(app.buttons["map-search"])
        type("pumpkin")
        XCTAssertTrue(result("Pumpkin Tales").waitForExistence(timeout: 90))
        result("Pumpkin Tales").tap()

        XCTAssertTrue(app.staticTexts["place-name"].waitForExistence(timeout: 90))
        XCTAssertEqual(app.staticTexts["place-name"].label, "Pumpkin Tales")
        // Never been: no visits, nothing spent, only what can be done there.
        let save = app.buttons["place-save"]
        XCTAssertTrue(save.waitForExistence(timeout: 90))
        XCTAssertTrue(app.buttons["place-photograph"].exists)
        XCTAssertTrue(app.buttons["place-directions"].exists)
        XCTAssertFalse(app.staticTexts["place-visits"].exists)
        XCTAssertFalse(app.staticTexts["place-spent"].exists)
        XCTAssertEqual(save.value as? String, "Not saved")
        capture("starter-place")
        save.tap()
        let saved = NSPredicate(format: "value == 'Saved'")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: saved, object: save)], timeout: 90), .completed)
        tap(app.buttons["place-close"])
        XCTAssertTrue(app.staticTexts["place-name"].waitForNonExistence(timeout: 90))
        expectSaved()
        capture("saved-place")

        app.terminate()
        app.launch()
        XCTAssertTrue(map.waitForExistence(timeout: 90))
        expectSaved()

        // And off the list again.
        result("Pumpkin Tales").tap()
        tap(app.buttons["place-save"])
        let unsaved = NSPredicate(format: "value == 'Not saved'")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: unsaved, object: app.buttons["place-save"])], timeout: 90), .completed)
        tap(app.buttons["place-close"])
        tap(app.buttons["map-search"])
        XCTAssertTrue(app.staticTexts["Well known in Chennai"].waitForExistence(timeout: 90))
        XCTAssertFalse(app.staticTexts["Want to go"].exists)
    }

    /// One kind of pin at a time, and the same tap shows everything again.
    func testOneKindOfPinCanBeLookedFor() {
        opensSample()
        XCTAssertTrue(pin("Kaapi Kadai").waitForExistence(timeout: 90))
        let want = app.buttons["filter-want"]
        tap(want)
        XCTAssertTrue(pin("Kaapi Kadai").waitForNonExistence(timeout: 90))
        XCTAssertTrue(want.isSelected)
        capture("only-want-to-go")
        want.tap()
        XCTAssertTrue(pin("Kaapi Kadai").waitForExistence(timeout: 90))
        XCTAssertFalse(want.isSelected)
    }

    /// The camera opened from a place knows where it is, and asks nobody.
    func testAPhotoIsTakenForThePlaceOnScreen() {
        app.launchArguments += ["-mapPlace", "Kaapi Kadai"]
        opensSample()
        tap(app.buttons["place-photograph"])
        tap(app.buttons["shutter"])
        XCTAssertTrue(app.buttons["look-place"].waitForExistence(timeout: 90))
        XCTAssertEqual(app.buttons["look-place"].label, "Kaapi Kadai")
        capture("photo-at-place")
    }

    /// Search knows what people call a place, what kind it is, and towns to go to.
    func testSearchKnowsOtherNamesKindsAndTowns() {
        app.launch()
        app.startOwn()
        tap(app.buttons["map-search"])
        type("a2b")
        XCTAssertTrue(result("Adyar Ananda Bhavan").waitForExistence(timeout: 90))
        let field = app.searchFields.firstMatch
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3) + "madurai")
        let town = app.buttons.matching(identifier: "picker-town").firstMatch
        XCTAssertTrue(town.waitForExistence(timeout: 90))
        capture("search-town")
        for _ in 0..<4 where !town.isHittable { app.swipeUp() }
        town.tap()
        let there = NSPredicate(format: "label == 'City, Madurai'")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: there, object: app.buttons["map-city"])], timeout: 90), .completed)
    }

    /// The sample opens where its last visit was. The menu carries the map to
    /// the other city, with that city's places.
    func testTheCityMenuCarriesTheMapToTheOtherCity() {
        opensSample()
        let city = app.buttons["map-city"]
        XCTAssertTrue(city.waitForExistence(timeout: 90))
        XCTAssertEqual(city.label, "City, Chennai, sample data")
        XCTAssertEqual(map.label, "Map of Chennai")
        city.tap()
        tap(app.buttons["Bengaluru"])
        let there = NSPredicate(format: "label == 'City, Bengaluru, sample data'")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: there, object: city)], timeout: 90), .completed)
        XCTAssertEqual(map.label, "Map of Bengaluru")
        XCTAssertTrue(pin("Cubbon Park Café").waitForExistence(timeout: 90))
        XCTAssertFalse(pin("Kaapi Kadai").exists)
        capture("bengaluru")

        city.tap()
        tap(app.buttons["Chennai"])
        XCTAssertTrue(pin("Kaapi Kadai").waitForExistence(timeout: 90))
        XCTAssertEqual(city.label, "City, Chennai, sample data")
    }

    /// With nothing visited yet, the map opens on the city nearest to the user,
    /// and locate goes there without asking again.
    func testAFreshMapOpensOnTheCityNearestToTheUser() {
        app.launchEnvironment["DAIJIN_FAKE_LOCATION"] = "12.9716,77.5946"
        app.launch()
        app.startOwn()
        XCTAssertTrue(map.waitForExistence(timeout: 90))
        XCTAssertEqual(map.label, "Map of Bengaluru")
        XCTAssertEqual(app.buttons["map-city"].label, "City, Bengaluru")
        XCTAssertTrue(pins.firstMatch.waitForExistence(timeout: 90))
        tap(app.buttons["map-locate"])
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 3))
        XCTAssertEqual(map.label, "Map of Bengaluru")
        XCTAssertTrue(pins.firstMatch.waitForExistence(timeout: 90))
        capture("located")
    }

    /// Friends' new visits, then the cat's pick. Looked at once, the strip is gone for the day,
    /// though the sample has more new visits than one round takes.
    func testTodaysRoundGoesFromStopToStopAndIsOver() {
        opensSample()
        readsTheNote()
        let strip = app.buttons["round-strip"]
        XCTAssertTrue(strip.waitForExistence(timeout: 90))
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == '6 new from friends'"), object: strip)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 60), .completed, strip.label)
        strip.tap()
        let place = app.staticTexts["round-place"], next = app.buttons["round-next"]
        XCTAssertTrue(place.waitForExistence(timeout: 90))
        var seen: [String] = []
        while next.label == "Next", seen.count < 12 {
            seen.append(place.label)
            next.tap()
        }
        XCTAssertGreaterThanOrEqual(seen.count, 6)
        XCTAssertTrue(app.staticTexts["The cat’s pick"].waitForExistence(timeout: 90))
        XCTAssertTrue(app.buttons["round-save"].exists)
        capture("round-pick")
        next.tap()
        XCTAssertTrue(place.waitForNonExistence(timeout: 90))
        // The next card comes up in its place.
        XCTAssertTrue(app.buttons["week-strip"].waitForExistence(timeout: 90))
        XCTAssertTrue(strip.waitForNonExistence(timeout: 20))
    }

    /// A place only friends have been to has a pin of its own, which opens with
    /// their photos, and is gone once Friends is switched off.
    func testFriendsPlacesAreOnTheMapUntilTheyAreSwitchedOff() {
        app.launchArguments += ["-mapFriend", "1"]
        opensSample()
        let went = app.descendants(matching: .any).matching(identifier: "both-been-here").firstMatch
        XCTAssertTrue(went.waitForExistence(timeout: 90))
        XCTAssertTrue(went.label.contains("been here"), went.label)
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "friends-photo").firstMatch.waitForExistence(timeout: 90))
        XCTAssertFalse(app.staticTexts["place-visits"].exists)
        capture("friend-place")
        let name = app.staticTexts["place-name"].label
        tap(app.buttons["place-close"])
        XCTAssertTrue(pin(name).waitForExistence(timeout: 90))
        XCTAssertTrue(pin(name).label.contains("been here"), pin(name).label)
        capture("friend-pin")

        tap(app.buttons["map-city"])
        // A menu's item doesn't always carry its identifier. The tab of the same name isn't the one selected.
        tap(app.buttons.matching(NSPredicate(format: "label == 'Friends' AND selected == 1")).firstMatch)
        // The starter place under it comes back, and says nothing of friends.
        let friends = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'pin' AND label CONTAINS 'been here'")).firstMatch
        XCTAssertTrue(friends.waitForNonExistence(timeout: 90))
    }

    /// On the round, a friend's photo opens, and their name leads to their page.
    func testTheRoundsPhotoAndFriendOpen() {
        opensSample()
        readsTheNote()
        tap(app.buttons["round-strip"])
        tap(app.buttons["round-photo"])
        let lines = app.descendants(matching: .any).matching(identifier: "photo-lines").firstMatch
        XCTAssertTrue(lines.waitForExistence(timeout: 90))
        tap(app.buttons["photo-close"])
        XCTAssertTrue(lines.waitForNonExistence(timeout: 90))
        tap(app.buttons["round-friend"])
        XCTAssertTrue(app.staticTexts["person-name"].waitForExistence(timeout: 90))
        XCTAssertTrue(app.hasInFront("Friends"))
    }

    /// A place marked on the first launch is on the user's map as one they want to go to.
    func testTheFirstPlacesAreOnTheMap() {
        app.launch()
        tap(app.buttons["start-personal"])
        capture("first-town")
        tap(app.buttons.matching(NSPredicate(format: "identifier == 'start-city' AND label == 'Chennai'")).firstMatch)
        let wanted = app.buttons.matching(identifier: "start-want")
        XCTAssertTrue(wanted.firstMatch.waitForExistence(timeout: 90))
        wanted.element(boundBy: 0).tap()
        wanted.element(boundBy: 1).tap()
        XCTAssertTrue(wanted.element(boundBy: 1).isSelected)
        // A second tap takes it off again.
        wanted.element(boundBy: 2).tap()
        wanted.element(boundBy: 2).tap()
        XCTAssertFalse(wanted.element(boundBy: 2).isSelected)
        capture("first-places")
        tap(app.buttons["start-next"])
        XCTAssertTrue(app.buttons["start-remind"].waitForExistence(timeout: 90))
        capture("first-reminder")
        tap(app.buttons["start-open"])
        // How it starts comes first, and the cat's pick is the card behind it.
        let first = app.buttons["first-photo"], round = app.buttons["round-strip"]
        XCTAssertTrue(first.waitForExistence(timeout: 90))
        XCTAssertTrue(app.descendants(matching: .any)["now-dots"].waitForExistence(timeout: 90))
        XCTAssertTrue(first.exists)
        XCTAssertFalse(round.exists)
        capture("first-map")
        // Nobody asked for a reminder, so nothing is missing.
        first.swipeLeft()
        XCTAssertTrue(round.waitForExistence(timeout: 90))
        XCTAssertFalse(app.buttons["hearing-strip"].exists)
        tap(app.buttons["map-profile"])
        let saved = app.descendants(matching: .any)["profile-saved"].firstMatch
        let two = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == 'Want to go, 2'"), object: saved)
        XCTAssertEqual(XCTWaiter.wait(for: [two], timeout: 60), .completed, saved.label)
        XCTAssertTrue(app.descendants(matching: .any)["profile-header"].label.contains("No visits yet"))
    }

    /// The town is found by itself, without one to pick.
    func testTheFirstTownIsFound() {
        app.launchEnvironment["DAIJIN_FAKE_LOCATION"] = "13.033574,80.255295"
        app.launch()
        tap(app.buttons["start-personal"])
        tap(app.buttons["start-locate"])
        tap(app.buttons["start-next"])
        tap(app.buttons["start-open"])
        XCTAssertTrue(map.waitForExistence(timeout: 90))
        XCTAssertEqual(map.label, "Map of Chennai")
    }

    /// Any town in India can be picked first. It has no list of places, and the map opens there.
    func testTheFirstTownCanBeAnyInIndia() {
        app.launch()
        tap(app.buttons["start-personal"])
        tap(app.buttons["start-town"])
        let field = app.searchFields.firstMatch
        tap(field)
        field.typeText("Pune")
        capture("towns")
        tap(app.buttons.matching(NSPredicate(format: "identifier == 'town' AND label BEGINSWITH 'Pune'")).firstMatch)
        // Without a list there is one thing to do here, and a way past it.
        XCTAssertTrue(app.buttons["start-find"].waitForExistence(timeout: 90))
        XCTAssertFalse(app.buttons["start-want"].exists)
        capture("first-town-without-places")
        tap(app.buttons["start-next"])
        tap(app.buttons["start-open"])
        let pune = NSPredicate(format: "label == 'City, Pune'")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: pune, object: app.buttons["map-city"])], timeout: 90), .completed)
        XCTAssertFalse(app.buttons["round-strip"].exists)
        capture("pune")

        // The two cities are still a tap away, and a look there doesn't lose the way back.
        app.buttons["map-city"].tap()
        tap(app.buttons["Chennai"])
        let chennai = NSPredicate(format: "label == 'City, Chennai'")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: chennai, object: app.buttons["map-city"])], timeout: 90), .completed)
        XCTAssertTrue(pins.firstMatch.waitForExistence(timeout: 90))
        app.buttons["map-city"].tap()
        tap(app.buttons["Pune"])
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: pune, object: app.buttons["map-city"])], timeout: 90), .completed)
    }

    /// One card at a time: a finger drawn sideways goes from the note over the round to
    /// the week, which says how many places it had, never an amount, and leads to Journal.
    func testTheWeekStripOpensJournal() {
        opensSample()
        let note = app.buttons["note-strip"], round = app.buttons["round-strip"], week = app.buttons["week-strip"]
        XCTAssertTrue(note.waitForExistence(timeout: 90))
        XCTAssertTrue(app.descendants(matching: .any)["now-dots"].waitForExistence(timeout: 90))
        note.swipeLeft()
        XCTAssertTrue(round.waitForExistence(timeout: 90))
        XCTAssertTrue(note.waitForNonExistence(timeout: 20))
        capture("next-card")
        round.swipeLeft()
        XCTAssertTrue(week.waitForExistence(timeout: 90))
        XCTAssertTrue(week.label.hasPrefix("This week, 2 places"), week.label)
        XCTAssertFalse(week.label.contains("₹"), week.label)
        week.tap()
        XCTAssertTrue(app.hasInFront("Journal"))
        XCTAssertTrue(app.journalMonth.waitForExistence(timeout: 90))
    }

    /// The profile says where the user is at home and how much of it they have
    /// seen, and opens Settings. Money still has its own way there.
    func testTheProfileHoldsSettings() {
        opensSample()
        tap(app.buttons["map-profile"])
        let header = app.descendants(matching: .any)["profile-header"]
        XCTAssertTrue(header.waitForExistence(timeout: 90))
        let counted = NSPredicate(format: "label CONTAINS 'Chennai' AND label CONTAINS '15 places' AND label CONTAINS '48 visits'")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: counted, object: header)], timeout: 90), .completed, header.label)
        capture("profile")
        app.buttons["profile-settings"].tap()
        XCTAssertTrue(app.buttons["clear-demo"].waitForExistence(timeout: 90))
        app.openSetting("accounts")
        XCTAssertTrue(app.navigationBars.buttons.firstMatch.waitForExistence(timeout: 90))
        XCTAssertTrue(header.waitForNonExistence(timeout: 90))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Money"].waitForExistence(timeout: 90))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 90))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(header.waitForExistence(timeout: 90))
        tap(app.buttons["Done"])
        XCTAssertTrue(header.waitForNonExistence(timeout: 90))
        XCTAssertTrue(app.buttons["capture"].waitForExistence(timeout: 90))

        app.openMoney()
        app.openSettings()
        XCTAssertTrue(app.buttons["clear-demo"].waitForExistence(timeout: 90))
        XCTAssertFalse(header.exists)
    }

    // MARK: - Helpers

    private var map: XCUIElement { app.descendants(matching: .any)["map"] }

    private var pins: XCUIElementQuery { app.descendants(matching: .any).matching(identifier: "pin") }

    /// The pin of one place, by the name it is spoken with.
    private func pin(_ name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'pin' AND label BEGINSWITH %@", name)).firstMatch
    }

    private func result(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == 'picker-result' AND label BEGINSWITH %@", name)).firstMatch
    }

    /// A note that opened stands where the round does, until it is read.
    private func readsTheNote() {
        tap(app.buttons["note-strip"])
        XCTAssertTrue(app.descendants(matching: .any)["note-words"].firstMatch.waitForExistence(timeout: 90))
        tap(app.buttons["together-close"])
    }

    private func opensSample(line: UInt = #line) {
        app.launchEnvironment["DAIJIN_OPEN_SAMPLE"] = "1"
        app.launch()
        XCTAssertTrue(map.waitForExistence(timeout: 90), "No map", line: line)
    }

    /// Among the places the user wants to go, in search and on the map.
    private func expectSaved(line: UInt = #line) {
        XCTAssertTrue(pin("Pumpkin Tales").waitForExistence(timeout: 90), "No pin for the saved place", line: line)
        // The pin of a place nobody saved is still there for a moment.
        let isSaved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == 'Pumpkin Tales, Want to go, Alwarpet'"), object: pin("Pumpkin Tales"))
        XCTAssertEqual(XCTWaiter.wait(for: [isSaved], timeout: 90), .completed, pin("Pumpkin Tales").label, line: line)
        tap(app.buttons["map-search"], line: line)
        XCTAssertTrue(app.staticTexts["Want to go"].waitForExistence(timeout: 90), line: line)
        XCTAssertTrue(result("Pumpkin Tales").exists, "The saved place isn't listed", line: line)
    }

    private func type(_ text: String, line: UInt = #line) {
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 90), "No search field", line: line)
        if !app.keyboards.firstMatch.waitForExistence(timeout: 5) { field.tap() }
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 90), "No keyboard", line: line)
        field.typeText(text)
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
