import XCTest

/// The Journal, a visit's page, the recap, and the stamps and saved places in
/// the profile, on the sample and on a fresh ledger.
@MainActor
final class JournalFlowTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["DAIJIN_TEST_LEDGER"] = UUID().uuidString
    }

    // MARK: - The month

    /// The sample's month with its photos and amounts, then an earlier month
    /// and back to now.
    func testJournalShowsTheMonthAndStepsThroughEarlierOnes() {
        opensSampleJournal()
        let month = app.journalMonth
        let now = month.label
        XCTAssertTrue(app.images["visit-photo"].firstMatch.waitForExistence(timeout: 90))
        // The sample's own "today" always has this one: the place, what was had, where, and the amount last.
        let cafe = visit("Chai")
        XCTAssertTrue(cafe.waitForExistence(timeout: 90))
        XCTAssertTrue(cafe.label.hasPrefix("Kaapi Kadai"), cafe.label)
        XCTAssertTrue(cafe.label.contains("Mylapore"), cafe.label)
        XCTAssertTrue(cafe.label.hasSuffix("paid ₹40"), cafe.label)
        // How much of a month it was, which is also the way into its recap.
        let counts = app.buttons["journal-recap"]
        XCTAssertTrue(counts.exists)
        XCTAssertNotNil(counts.label.range(of: #"^\d+ visits · \d+ places( · ₹[\d,]+)?$"#, options: .regularExpression), counts.label)
        XCTAssertFalse(app.buttons["journal-now"].exists)
        XCTAssertFalse(app.buttons["journal-later"].isEnabled)
        capture("journal")

        tap(app.buttons["journal-earlier"])
        expect(month, toSay: { $0 != now })
        let earlier = month.label
        XCTAssertTrue(visits.firstMatch.waitForExistence(timeout: 90))
        XCTAssertFalse(visit("Chai").exists)
        XCTAssertTrue(app.buttons["journal-now"].exists)
        capture("journal-earlier")

        tap(app.buttons["journal-earlier"])
        expect(month, toSay: { $0 != now && $0 != earlier })
        tap(app.buttons["journal-later"])
        expect(month, toSay: { $0 == earlier })
        tap(app.buttons["journal-now"])
        expect(month, toSay: { $0 == now })
        XCTAssertTrue(visit("Chai").waitForExistence(timeout: 90))
        XCTAssertTrue(app.buttons["journal-now"].waitForNonExistence(timeout: 90))
    }

    /// The grid is photos only. A photo opens on black from the grid and from
    /// the feed, and the viewer pages through the month.
    func testTheGridAndAPhotoOpening() {
        opensSampleJournal()
        XCTAssertTrue(visits.firstMatch.waitForExistence(timeout: 90))
        // From the feed.
        let first = app.images["visit-photo"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 90))
        first.tap()
        let lines = app.descendants(matching: .any).matching(identifier: "photo-lines").firstMatch
        XCTAssertTrue(lines.waitForExistence(timeout: 90))
        let opened = lines.label
        tap(app.buttons["photo-close"])
        XCTAssertTrue(lines.waitForNonExistence(timeout: 90))

        tap(app.buttons["journal-more"])
        tap(app.buttons["journal-layout"])
        let cells = app.buttons.matching(identifier: "journal-grid-photo")
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 90))
        let count = cells.count
        capture("journal-grid")

        cells.firstMatch.tap()
        XCTAssertTrue(lines.waitForExistence(timeout: 90))
        XCTAssertEqual(lines.label, opened)
        capture("journal-photo")
        if count > 1 {
            // The next photo of the month is one swipe away.
            app.swipeLeft()
            let next = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'photo-lines' AND label != %@", opened)).firstMatch
            XCTAssertTrue(next.waitForExistence(timeout: 90))
        }
        tap(app.buttons["photo-close"])
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 90))

        tap(app.buttons["journal-more"])
        XCTAssertTrue(app.buttons["journal-layout"].waitForExistence(timeout: 90))
        XCTAssertEqual(app.buttons["journal-layout"].label, "Show as a feed")
        app.buttons["journal-layout"].tap()
        XCTAssertTrue(visits.firstMatch.waitForExistence(timeout: 90))
        XCTAssertFalse(cells.firstMatch.exists)
    }

    /// A photo drawn down closes, from the feed too. A little way is not enough,
    /// and sideways still brings the next one.
    func testAPhotoDrawnDownCloses() {
        opensSampleJournal()
        let photo = app.images["visit-photo"].firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 90))
        photo.tap()
        let lines = app.descendants(matching: .any).matching(identifier: "photo-lines").firstMatch
        XCTAssertTrue(lines.waitForExistence(timeout: 90))
        let window = app.windows.firstMatch, middle = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
        middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: 60)), withVelocity: .slow, thenHoldForDuration: 0.4)
        XCTAssertFalse(lines.waitForNonExistence(timeout: 2), "A little way down closed the photo")
        capture("photo-back")

        let opened = lines.label
        app.swipeLeft()
        let next = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'photo-lines' AND label != %@", opened)).firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 90))

        middle.press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)))
        XCTAssertTrue(app.buttons["photo-close"].waitForNonExistence(timeout: 30), "The photo stayed open")
        XCTAssertTrue(app.journalMonth.waitForExistence(timeout: 90))
    }

    /// A journal nobody has written in: the cat and one line, here and in the profile.
    func testAFreshJournalShowsTheCatAndOneLine() {
        app.launch()
        app.startOwn()
        tap(app.journalTab)
        XCTAssertTrue(app.staticTexts["No visits yet"].waitForExistence(timeout: 90))
        XCTAssertTrue(app.buttons["journal-capture"].isHittable)
        XCTAssertTrue(app.journalMonth.exists)
        XCTAssertFalse(visits.firstMatch.exists)
        XCTAssertFalse(app.buttons["journal-recap"].exists)
        XCTAssertFalse(app.buttons["journal-more"].exists)
        XCTAssertFalse(app.buttons["journal-earlier"].exists)
        capture("journal-fresh")

        tap(app.mapTab)
        tap(app.buttons["map-profile"])
        let stamps = app.descendants(matching: .any)["profile-stamps"]
        XCTAssertTrue(stamps.waitForExistence(timeout: 90))
        expect(stamps, toSay: { $0 == "Stamps, 0" })
        stamps.tap()
        XCTAssertTrue(app.staticTexts["No stamps yet"].waitForExistence(timeout: 90))
        XCTAssertTrue(app.buttons["stamps-capture"].isHittable)
        app.navigationBars.buttons.firstMatch.tap()
        tap(app.descendants(matching: .any)["profile-saved"])
        XCTAssertTrue(app.staticTexts["Nothing saved yet"].waitForExistence(timeout: 90))
        XCTAssertTrue(app.descendants(matching: .any)["saved-find"].isHittable)
    }

    // MARK: - A visit

    /// What you had is typed or picked from what was had there before, and is
    /// still there after the app was closed.
    func testWhatYouHadSurvivesARelaunch() {
        opensSampleJournal()
        open(visit("Chai"))
        XCTAssertTrue(note.waitForExistence(timeout: 90))
        XCTAssertEqual(note.value as? String, "Chai")
        XCTAssertEqual(app.descendants(matching: .any)["visit-place"].label.components(separatedBy: ", ").first, "Kaapi Kadai")
        capture("visit")

        // A regular's usual, one tap away.
        let chip = app.buttons.matching(NSPredicate(format: "identifier == 'visit-chip' AND label == 'Filter coffee'")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 90))
        chip.tap()
        expect(note, value: "Chai, Filter coffee")
        XCTAssertTrue(chip.waitForNonExistence(timeout: 90))

        // And typed over.
        note.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 90))
        note.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 30) + "Sulaimani chai and a bun\n")
        expect(note, value: "Sulaimani chai and a bun")
        back()
        XCTAssertTrue(visit("Sulaimani chai and a bun").waitForExistence(timeout: 90))

        app.terminate()
        app.launch()
        tap(app.journalTab)
        XCTAssertTrue(visit("Sulaimani chai and a bun").waitForExistence(timeout: 90))
        XCTAssertFalse(visit("Chai,").exists)
    }

    /// A café is shared unless the user says otherwise, a brewery is not, and
    /// the row keeps what was chosen.
    func testWhoSeesAVisitFollowsThePlaceUntilItIsChosen() {
        opensSampleJournal()
        open(visit("Chai"))
        let audience = app.buttons["visit-audience"]
        XCTAssertTrue(audience.waitForExistence(timeout: 90))
        XCTAssertEqual(audience.value as? String, "Friends")
        choose("Close friends", in: audience)
        expect(audience, value: "Close friends")
        capture("visit-audience")
        back()
        open(visit("Chai"))
        XCTAssertTrue(audience.waitForExistence(timeout: 90))
        expect(audience, value: "Close friends")
        choose("Only me", in: audience)
        expect(audience, value: "Only me")
        back()

        // A brewery starts as the user's own.
        open(find("Adyar Brew Works"))
        XCTAssertTrue(audience.waitForExistence(timeout: 90))
        XCTAssertEqual(audience.value as? String, "Only me")
        choose("Friends", in: audience)
        expect(audience, value: "Friends")
    }

    private func choose(_ name: String, in menu: XCUIElement) {
        reach(menu)
        menu.tap()
        // The tab bar has a "Friends" too. A menu's rows are a collection.
        tap(app.collectionViews.buttons[name].firstMatch)
    }

    /// A photo a friend paid for has no payment, and nothing was paid around
    /// then to offer. A photo's own payment is taken off and added again from
    /// the payments around its time, and shows with its check.
    func testRemovingAndAddingThePaymentBehindAPhoto() {
        opensSampleJournal()
        let pasta = find("Pasta")
        XCTAssertFalse(pasta.label.contains("₹"), pasta.label)
        XCTAssertFalse(pasta.label.contains("paid"), pasta.label)
        open(pasta)
        let add = app.buttons["visit-add-payment"]
        let paid = app.buttons["visit-payment"]
        XCTAssertTrue(add.waitForExistence(timeout: 90))
        XCTAssertFalse(paid.exists)
        reach(add)
        capture("visit-unpaid")
        add.tap()
        XCTAssertTrue(app.staticTexts["payment-empty"].waitForExistence(timeout: 90))
        XCTAssertFalse(app.buttons["payment-none"].exists)
        tap(app.buttons["payment-close"])
        back()
        if app.buttons["journal-now"].exists { app.buttons["journal-now"].tap() }

        open(visit("Chai"))
        XCTAssertTrue(paid.waitForExistence(timeout: 90))
        XCTAssertEqual(paid.label, "Paid, Tea stall, ₹40")
        reach(paid)
        paid.tap()
        // The one it has is marked, and there is a way to say there is none.
        let candidates = app.buttons.matching(identifier: "payment-candidate")
        let current = app.buttons.matching(NSPredicate(format: "identifier == 'payment-candidate' AND value == 'This visit’s payment'")).firstMatch
        XCTAssertTrue(current.waitForExistence(timeout: 90))
        XCTAssertTrue(current.label.contains("Tea stall") && current.label.contains("₹40"), current.label)
        capture("payment-picker")
        tap(app.buttons["payment-none"])
        XCTAssertTrue(add.waitForExistence(timeout: 90))
        XCTAssertFalse(paid.exists)

        // Now a photo and nothing behind it. The payment is still around its time.
        add.tap()
        XCTAssertTrue(candidates.firstMatch.waitForExistence(timeout: 90))
        XCTAssertFalse(current.exists)
        XCTAssertFalse(app.buttons["payment-none"].exists)
        let tea = app.buttons.matching(NSPredicate(format: "identifier == 'payment-candidate' AND label CONTAINS 'Tea stall'")).firstMatch
        XCTAssertTrue(tea.label.contains("₹40"), tea.label)
        tea.tap()
        XCTAssertTrue(paid.waitForExistence(timeout: 90))
        XCTAssertEqual(paid.label, "Paid, Tea stall, ₹40")
        XCTAssertFalse(add.exists)
        back()
        expect(visit("Chai"), toSay: { $0.hasSuffix("paid ₹40") })
    }

    /// Deleting takes the visit off the Journal and offers it back.
    func testDeletingAVisitCanBeUndone() {
        opensSampleJournal()
        let counts = app.buttons["journal-recap"]
        XCTAssertTrue(counts.waitForExistence(timeout: 90))
        let before = counts.label
        open(visit("Chai"))
        tap(app.buttons["visit-more"])
        tap(app.menuItem("Delete visit"))

        // Back in the Journal, without it. The offer stays for a few seconds only.
        let undo = app.buttons["undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 90))
        XCTAssertTrue(app.staticTexts["Visit deleted"].exists)
        XCTAssertTrue(visit("Chai").waitForNonExistence(timeout: 90))
        expect(counts, toSay: { $0 != before })
        capture("visit-deleted")
        undo.tap()
        XCTAssertTrue(visit("Chai").waitForExistence(timeout: 90))
        XCTAssertTrue(visit("Chai").label.hasSuffix("paid ₹40"), visit("Chai").label)
        expect(counts, toSay: { $0 == before })
        XCTAssertTrue(undo.waitForNonExistence(timeout: 90))
    }

    /// Long after Undo is gone, a deleted visit still comes back from "Recently deleted".
    func testADeletedVisitComesBackFromRecentlyDeleted() {
        opensSampleJournal()
        XCTAssertTrue(app.buttons["journal-recap"].waitForExistence(timeout: 90))
        open(visit("Chai"))
        tap(app.buttons["visit-more"])
        tap(app.menuItem("Delete visit"))
        XCTAssertTrue(visit("Chai").waitForNonExistence(timeout: 90))
        XCTAssertTrue(app.buttons["undo"].waitForNonExistence(timeout: 90))

        tap(app.buttons["journal-more"])
        tap(app.buttons["journal-deleted"])
        let restore = app.buttons["deleted-restore"].firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: 90))
        XCTAssertEqual(restore.label, "Restore Kaapi Kadai")
        capture("recently-deleted")
        restore.tap()
        XCTAssertTrue(app.descendants(matching: .any)["deleted-empty"].firstMatch.waitForExistence(timeout: 90))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(visit("Chai").waitForExistence(timeout: 90))
    }

    /// A payment that was no visit leaves the Journal, and Undo brings it back.
    func testAPaymentThatWasNoVisitIsPutAside() {
        opensSampleJournal()
        XCTAssertTrue(visits.firstMatch.waitForExistence(timeout: 90))
        let waiting = app.buttons.matching(NSPredicate(format: "identifier == 'unplaced' AND label CONTAINS '₹425'")).firstMatch
        for _ in 0..<12 where !(waiting.exists && waiting.isHittable) { app.swipeUp() }
        tap(app.buttons["More about Third Wave Coffee"].firstMatch)
        tap(app.buttons["unplaced-not"])
        XCTAssertTrue(waiting.waitForNonExistence(timeout: 90))
        tap(app.buttons["undo"].firstMatch)
        XCTAssertTrue(waiting.waitForExistence(timeout: 90))
    }

    /// The photo comes off a visit after a question, the visit stays, and Undo brings it back.
    func testRemovingAPhotoIsAskedFirstAndCanBeUndone() {
        opensSampleJournal()
        open(visit("Chai"))
        toTopOfPage()
        tap(app.buttons["visit-more"])
        // The sample's pictures belong to the app.
        XCTAssertTrue(app.menuItem("Remove photo").waitForExistence(timeout: 90))
        XCTAssertFalse(app.menuItem("Save to Photos").exists)
        XCTAssertTrue(app.menuItem("Retake photo").exists)
        capture("visit-photo-menu")
        app.menuItem("Remove photo").tap()
        XCTAssertTrue(app.staticTexts["Remove the photo?"].waitForExistence(timeout: 90))
        capture("remove-photo")
        let buttons = app.buttons.matching(NSPredicate(format: "label == 'Remove photo'"))
        buttons.element(boundBy: buttons.count - 1).tap()

        XCTAssertTrue(app.staticTexts["Photo removed"].waitForExistence(timeout: 90))
        let photo = app.descendants(matching: .any).matching(identifier: "visit-photo").firstMatch
        XCTAssertTrue(photo.waitForNonExistence(timeout: 90))
        XCTAssertTrue(note.exists)
        capture("photo-removed")
        tap(app.buttons["undo"])
        XCTAssertTrue(photo.waitForExistence(timeout: 90))
    }

    private func toTopOfPage() {
        for _ in 0..<4 where !app.buttons["visit-more"].isHittable { app.swipeDown() }
    }

    /// A visit's row in the place sheet opens the same page.
    func testAVisitOpensFromThePlaceSheet() {
        app.launchEnvironment["DAIJIN_OPEN_SAMPLE"] = "1"
        app.launchArguments += ["-mapPlace", "Kaapi Kadai", "-showsAmounts", "1"]
        app.launch()
        // The sheet opens low, with its visits below.
        let name = app.staticTexts["place-name"]
        XCTAssertTrue(app.staticTexts["place-visits"].waitForExistence(timeout: 90))
        name.press(forDuration: 0.1, thenDragTo: app.buttons["map-search"])
        let rows = app.descendants(matching: .any).matching(identifier: "place-visit")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 90))
        // One element to a row, as before it could be opened.
        if app.buttons["place-all-visits"].exists { XCTAssertEqual(rows.count, 3) }
        let newest = rows.element(boundBy: 0)
        XCTAssertTrue(newest.label.contains("Chai") && newest.label.hasSuffix("paid ₹40"), newest.label)
        for _ in 0..<4 where !newest.isHittable { app.swipeUp() }
        newest.tap()
        XCTAssertTrue(note.waitForExistence(timeout: 90))
        XCTAssertEqual(note.value as? String, "Chai")
        capture("visit-sheet")
        tap(app.buttons["visit-done"])
        XCTAssertTrue(note.waitForNonExistence(timeout: 90))
        XCTAssertTrue(name.exists)
    }

    /// A payment nobody placed is one tap from its place, and then a visit with
    /// that payment behind it. A visit at the wrong place is moved the same way.
    func testAPaymentGetsItsPlaceAndAVisitMoves() {
        opensSampleJournal()
        XCTAssertTrue(visits.firstMatch.waitForExistence(timeout: 90))
        let waiting = app.buttons.matching(NSPredicate(format: "identifier == 'unplaced' AND label CONTAINS '₹425'")).firstMatch
        for _ in 0..<12 where !(waiting.exists && waiting.isHittable) { app.swipeUp() }
        XCTAssertTrue(waiting.label.hasPrefix("Third Wave Coffee"), waiting.label)
        waiting.tap()
        // The shop's name finds its places on this iPhone and isn't typed for the user: Apple is asked what is typed.
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 90))
        XCTAssertNotEqual(search.value as? String, "Third Wave Coffee")
        XCTAssertTrue(app.staticTexts["Suggestions"].waitForExistence(timeout: 90))
        let found = app.buttons.matching(identifier: "picker-result").firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 90))
        XCTAssertTrue(found.label.contains("Third Wave"), found.label)
        capture("place-picker")
        found.tap()
        XCTAssertTrue(waiting.waitForNonExistence(timeout: 90))
        let placed = visit("Third Wave")
        for _ in 0..<12 where !(placed.exists && placed.isHittable) { app.swipeDown() }
        XCTAssertTrue(placed.label.hasSuffix("paid ₹425"), placed.label)

        // Its place was wrong after all.
        open(placed)
        tap(app.buttons["visit-more"])
        tap(app.menuItem("Change the place"))
        let own = app.buttons.matching(NSPredicate(format: "identifier == 'picker-result' AND label BEGINSWITH 'Poonga Café'")).firstMatch
        tap(own)
        expect(element("visit-place"), toSay: { $0.hasPrefix("Poonga Café") })
        // The payment stays with the visit.
        XCTAssertTrue(app.buttons["visit-payment"].label.hasSuffix("₹425"))
    }

    // MARK: - Recap

    /// The recap's pages in order, the one private figure, and a picture to
    /// share that says nothing about money.
    func testTheRecapPagesAndASharePageWithoutAnAmount() {
        opensSampleJournal()
        let counts = app.buttons["journal-recap"]
        XCTAssertTrue(counts.waitForExistence(timeout: 90))
        let month = app.journalMonth.label
        let said = counts.label.components(separatedBy: " · ")
        counts.tap()

        XCTAssertTrue(app.staticTexts["recap-title"].waitForExistence(timeout: 90))
        XCTAssertEqual(app.staticTexts["recap-title"].label, month)
        // The same counts as the Journal's heading.
        expect(element("recap-visits"), toSay: { $0 == said[0] })
        expect(element("recap-places"), toSay: { $0 == said[1] })
        capture("recap-opening")
        // It closes back to the month, and opens again.
        tap(app.buttons["recap-close"])
        XCTAssertTrue(app.staticTexts["recap-title"].waitForNonExistence(timeout: 90))
        counts.tap()
        XCTAssertTrue(app.staticTexts["recap-title"].waitForExistence(timeout: 90))

        // Every page is one swipe on, at the reader's pace.
        XCTAssertTrue(element("recap-top").exists)
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "recap-top-place").firstMatch.exists)
        XCTAssertTrue(element("recap-areas").label.hasSuffix("neighbourhoods") || element("recap-areas").label.hasSuffix("neighbourhood"))
        let cost = app.staticTexts["recap-cost"]
        XCTAssertTrue(cost.exists)
        XCTAssertTrue(cost.label.hasPrefix("₹"), cost.label)
        XCTAssertEqual(app.descendants(matching: .any)["recap-private"].label, "Only you")
        let share = app.buttons["recap-share"]
        XCTAssertTrue(share.waitForExistence(timeout: 90))
        XCTAssertFalse(share.isHittable)
        var swipes = 0
        while !share.isHittable, swipes < 8 {
            app.swipeUp()
            swipes += 1
            capture("recap-page-\(swipes)")
        }
        XCTAssertTrue(share.isHittable)
        XCTAssertGreaterThan(swipes, 2)
        XCTAssertFalse(cost.isHittable)

        // The picture: the month and its counts, and no rupee sign anywhere on the page.
        let poster = app.images["recap-poster"]
        XCTAssertTrue(poster.waitForExistence(timeout: 90))
        XCTAssertTrue(poster.label.contains(said[0]) && poster.label.contains(said[1]), poster.label)
        let page = app.descendants(matching: .any)["recap-page-share"]
        XCTAssertTrue(page.exists)
        let money = NSPredicate(format: "label CONTAINS '₹' OR value CONTAINS '₹' OR label CONTAINS[c] 'spent' OR label CONTAINS[c] 'rupee'")
        XCTAssertEqual(page.descendants(matching: .any).matching(money).count, 0)
        XCTAssertFalse(poster.label.contains("₹"), poster.label)

        // The system's own share sheet takes it from here.
        share.tap()
        let sheet = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'ActivityListView' OR identifier == 'UIActivityContentView'")).firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 90))
        capture("recap-shared")
    }

    // MARK: - Profile

    /// The stamps a regular holds and the places saved for later, each of
    /// which opens on the map.
    func testStampsAndWantToGoOpenTheirPlacesOnTheMap() {
        app.launchEnvironment["DAIJIN_OPEN_SAMPLE"] = "1"
        app.launch()
        tap(app.buttons["map-profile"])
        let header = app.descendants(matching: .any)["profile-header"]
        XCTAssertTrue(header.waitForExistence(timeout: 90))
        let stamps = app.descendants(matching: .any)["profile-stamps"]
        // As many as the page has: eleven places, and the towns and seasons beside them.
        expect(stamps, toSay: { $0.range(of: #"^Stamps, 1[2-9]$|^Stamps, 2\d$"#, options: .regularExpression) != nil })
        expect(app.descendants(matching: .any)["profile-saved"], toSay: { $0 == "Want to go, 2" })
        capture("profile")
        stamps.tap()

        let regular = app.buttons.matching(NSPredicate(format: "identifier == 'stamp-place' AND label BEGINSWITH 'Kaapi Kadai'")).firstMatch
        XCTAssertTrue(regular.waitForExistence(timeout: 90))
        XCTAssertEqual(regular.label, "Kaapi Kadai, first visit stamp, regular stamp, 7 visits")
        let once = app.buttons.matching(NSPredicate(format: "identifier == 'stamp-place' AND label BEGINSWITH 'Sakkarai'")).firstMatch
        XCTAssertEqual(once.label, "Sakkarai Ice Cream, first visit stamp, 1 visit")
        XCTAssertGreaterThanOrEqual(app.buttons.matching(identifier: "stamp-place").count, 11)
        capture("stamps")
        regular.tap()
        let name = app.staticTexts["place-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 90))
        XCTAssertEqual(name.label, "Kaapi Kadai")
        tap(app.buttons["place-close"])

        tap(app.buttons["map-profile"])
        tap(app.descendants(matching: .any)["profile-saved"])
        let saved = app.buttons.matching(identifier: "saved-place")
        XCTAssertTrue(saved.firstMatch.waitForExistence(timeout: 90))
        XCTAssertEqual(saved.count, 2)
        capture("want-to-go")
        let bar = app.buttons.matching(NSPredicate(format: "identifier == 'saved-place' AND label BEGINSWITH 'Velachery Taproom'")).firstMatch
        XCTAssertTrue(bar.label.contains("Velachery"), bar.label)
        bar.tap()
        XCTAssertTrue(name.waitForExistence(timeout: 90))
        XCTAssertEqual(name.label, "Velachery Taproom")
    }

    // MARK: - Export

    /// Exporting everything hands the system one folder to save, and saving it works.
    func testExportingEverythingSavesAFolder() {
        app.launchEnvironment["DAIJIN_OPEN_SAMPLE"] = "1"
        app.launchArguments += ["-startTab", "map", "-mapSheet", "profile"]
        app.launch()
        let settings = app.buttons["profile-settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 90))
        reach(settings)
        settings.tap()
        app.openSetting("export")
        tap(app.buttons["Export everything"])
        // The Files picker, which calls it Save or Move by the system's version.
        let save = app.buttons.matching(NSPredicate(format: "label IN {'Save', 'Move', 'Export'}")).firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 90))
        capture("export")
        save.tap()
        // A copy from an earlier run is replaced.
        let replace = app.buttons["Replace"].firstMatch
        if replace.waitForExistence(timeout: 5) { replace.tap() }
        XCTAssertTrue(save.waitForNonExistence(timeout: 60))
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Export spreadsheet"].exists)
    }

    // MARK: - Helpers

    private var visits: XCUIElementQuery { app.descendants(matching: .any).matching(identifier: "visit") }

    /// A visit in the month on screen whose lines say this.
    private func visit(_ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'visit' AND label CONTAINS %@", text)).firstMatch
    }

    private func element(_ identifier: String) -> XCUIElement { app.descendants(matching: .any)[identifier] }

    /// "What did you have?" It grows with its text, so it is a text view to the system.
    private var note: XCUIElement { app.descendants(matching: .any).matching(identifier: "visit-note").firstMatch }

    private func opensSampleJournal(line: UInt = #line) {
        app.launchEnvironment["DAIJIN_OPEN_SAMPLE"] = "1"
        app.launchArguments += ["-startTab", "journal", "-moneyPart", "on", "-showsAmounts", "1"]
        app.launch()
        XCTAssertTrue(app.journalMonth.waitForExistence(timeout: 90), "No Journal", line: line)
        XCTAssertTrue(app.staticTexts["sample-mark"].waitForExistence(timeout: 90), "Not the sample", line: line)
    }

    /// The visit that says this, in this month or one of the few before it.
    private func find(_ text: String, line: UInt = #line) -> XCUIElement {
        XCTAssertTrue(visits.firstMatch.waitForExistence(timeout: 90), "No visits", line: line)
        let wanted = visit(text)
        let month = app.journalMonth
        for _ in 0..<5 {
            // Further down the month it isn't there until it is scrolled to.
            for _ in 0..<8 where !wanted.waitForExistence(timeout: 1) { app.swipeUp() }
            if wanted.exists { return wanted }
            toTop()
            let shown = month.label
            tap(app.buttons["journal-earlier"], line: line)
            expect(month, toSay: { $0 != shown }, line: line)
        }
        XCTAssertTrue(wanted.waitForExistence(timeout: 90), "No visit says \(text)", line: line)
        return wanted
    }

    /// Opens a visit's page from its lines.
    private func open(_ visit: XCUIElement, line: UInt = #line) {
        XCTAssertTrue(visit.waitForExistence(timeout: 90), "Missing \(visit)", line: line)
        reach(visit)
        visit.tap()
        XCTAssertTrue(note.waitForExistence(timeout: 90), "The visit didn't open", line: line)
    }

    private func back() {
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(note.waitForNonExistence(timeout: 90))
        toTop()
    }

    /// Back up to the month's heading.
    private func toTop() {
        let month = app.journalMonth
        for _ in 0..<12 where !(month.exists && month.isHittable) { app.swipeDown() }
        XCTAssertTrue(month.waitForExistence(timeout: 90))
    }

    /// Scrolls until the element can be tapped.
    private func reach(_ element: XCUIElement) {
        for _ in 0..<12 where !element.isHittable { app.swipeUp() }
    }

    private func expect(_ element: XCUIElement, toSay matches: @escaping (String) -> Bool, line: UInt = #line) {
        let said = NSPredicate { object, _ in (object as? XCUIElement).map { $0.exists && matches($0.label) } ?? false }
        let outcome = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: said, object: element)], timeout: 90)
        XCTAssertEqual(outcome, .completed, "It says \(element.exists ? element.label : "nothing")", line: line)
    }

    private func expect(_ element: XCUIElement, value: String, line: UInt = #line) {
        let has = NSPredicate(format: "value == %@", value)
        let outcome = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: has, object: element)], timeout: 90)
        XCTAssertEqual(outcome, .completed, "Its value is \(String(describing: element.value))", line: line)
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
