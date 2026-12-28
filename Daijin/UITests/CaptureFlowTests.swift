import notify
import XCTest

/// Capture: the camera from the map's button and from a payment's strip, the
/// look before keeping, the place choices, the stamp and the reminder. The
/// camera is the scripted one, which hands back pictures the app ships, and the
/// iPhone pretends to stand at a starter place.
@MainActor
final class CaptureFlowTests: XCTestCase {
    private var app: XCUIApplication!

    /// At the door of a starter place in Alwarpet, with no other within 80 metres.
    private static let atPumpkinTales = "13.033574,80.255295"
    /// Between three starter places in Mylapore, none of them near enough to be sure.
    private static let betweenThree = "13.032812,80.2706455"
    /// At the door of a chain's outlet in Indiranagar.
    private static let atThirdWave = "12.970198,77.638662"

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["DAIJIN_TEST_LEDGER"] = UUID().uuidString
        // `TEST_RUNNER_DAIJIN_KEEP_MOTION=1 xcodebuild …` leaves the animations on, to record how the screens change.
        if ProcessInfo.processInfo.environment["DAIJIN_KEEP_MOTION"] != nil { app.launchEnvironment["DAIJIN_KEEP_MOTION"] = "1" }
        // A question another run left on the Home Screen would sit over this one.
        let left = home.alerts.buttons["Allow While Using App"]
        if left.waitForExistence(timeout: 1) { left.tap() }
    }

    /// Photo first, in a ledger nobody has used: the place is plain, the visit
    /// is kept with what was had, earns its first stamp, and is on the map and
    /// in the journal. Nothing is there before Keep.
    func testCaptureFromTheButtonKeepsAVisit() {
        start(at: Self.atPumpkinTales)
        tap(app.buttons["capture"])
        let shutter = app.buttons["shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 90))
        // No payment, so no time runs, and there is no way to the photo library.
        XCTAssertEqual(shutter.value as? String ?? "", "")
        XCTAssertTrue(app.buttons["capture-flash"].exists)
        XCTAssertTrue(app.buttons["capture-flip"].exists)
        XCTAssertEqual(app.buttons["capture-flash"].label, "Flash, Off")
        app.buttons["capture-flash"].tap()
        XCTAssertEqual(app.buttons["capture-flash"].label, "Flash, Auto")
        // The place is named on top once it is plain.
        let heading = app.descendants(matching: .any)["capture-heading"]
        XCTAssertTrue(heading.waitForExistence(timeout: 90))
        XCTAssertEqual(heading.label, "Pumpkin Tales")
        capture("camera")
        shutter.tap()

        let keep = app.buttons["keep"]
        XCTAssertTrue(keep.waitForExistence(timeout: 90))
        XCTAssertTrue(app.buttons["retake"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["captured-photo"].exists)
        let place = app.buttons["look-place"]
        XCTAssertTrue(place.waitForExistence(timeout: 90))
        XCTAssertEqual(place.label, "Pumpkin Tales")
        // Only for a photo that friends would see.
        XCTAssertFalse(app.staticTexts["bill-line"].exists)
        // No payment is known, so no amount stands here.
        XCTAssertFalse(label(of: "look-facts").contains("₹"))
        let note = app.textFields["look-note"]
        XCTAssertFalse(note.exists)
        capture("look")
        tap(app.buttons["look-more"])
        tap(note)
        note.typeText("Pumpkin soup\n")
        capture("look-more")
        keep.tap()

        let stamp = app.descendants(matching: .any)["stamp-earned"]
        XCTAssertTrue(stamp.waitForExistence(timeout: 90))
        XCTAssertEqual(stamp.label, "Pumpkin Tales, first visit stamp, First time in Alwarpet")
        // The first photo is the moment to offer the next one.
        XCTAssertTrue(app.buttons["offer-reminder"].exists)
        capture("stamp")
        tap(app.buttons["stamp-done"])

        // On the map, as the user's own place with one visit.
        XCTAssertTrue(app.buttons["capture"].waitForExistence(timeout: 90))
        XCTAssertFalse(app.buttons["keep"].exists)
        openFromSearch("Pumpkin Tales", under: "Visited")
        XCTAssertTrue(app.staticTexts["place-visits"].waitForExistence(timeout: 90))
        XCTAssertEqual(app.staticTexts["place-visits"].label, "1 visit")
        XCTAssertTrue(app.descendants(matching: .any)["stamp-firstVisit"].exists)
        // Nobody paid here as far as Daijin knows.
        XCTAssertFalse(app.staticTexts["place-spent"].exists)
        capture("place")
        tap(app.buttons["place-close"])

        // And in the journal, with what was had.
        app.journalTab.tap()
        XCTAssertTrue(app.hasInFront("Journal"))
        let visit = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Pumpkin soup'")).firstMatch
        XCTAssertTrue(visit.waitForExistence(timeout: 90))
        capture("journal")

        // The second photo there earns nothing.
        app.mapTab.tap()
        tap(app.buttons["capture"])
        tap(app.buttons["shutter"])
        XCTAssertTrue(app.buttons["keep"].waitForExistence(timeout: 90))
        // What was had here before is offered.
        tap(app.buttons["look-more"])
        let chip = app.buttons.matching(NSPredicate(format: "identifier == 'look-chip' AND label == 'Pumpkin soup'")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 90))
        chip.tap()
        XCTAssertEqual(app.textFields["look-note"].value as? String, "Pumpkin soup")
        app.buttons["keep"].tap()
        XCTAssertTrue(app.buttons["capture"].waitForExistence(timeout: 90))
        XCTAssertFalse(stamp.exists)
        openFromSearch("Pumpkin Tales", under: "Visited")
        let two = NSPredicate(format: "label == '2 visits'")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: two, object: app.staticTexts["place-visits"])], timeout: 90), .completed)
    }

    /// Retake asks nothing and the photo can be had back. Leaving from the camera then keeps nothing.
    func testRetakeAndLeavingKeepNothing() {
        start(at: Self.atPumpkinTales)
        tap(app.buttons["capture"])
        tap(app.buttons["shutter"])
        XCTAssertTrue(app.buttons["keep"].waitForExistence(timeout: 90))
        tap(app.buttons["retake"])
        XCTAssertTrue(app.buttons["shutter"].waitForExistence(timeout: 90))
        XCTAssertFalse(app.buttons["keep"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["captured-photo"].exists)
        capture("camera-last")
        tap(app.buttons["capture-last"])
        XCTAssertTrue(app.buttons["keep"].waitForExistence(timeout: 90))
        tap(app.buttons["retake"])
        // The other lens, and back.
        let flip = app.buttons["capture-flip"]
        XCTAssertEqual(flip.value as? String, "Back")
        flip.tap()
        let front = NSPredicate(format: "value == 'Front'")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: front, object: flip)], timeout: 90), .completed)
        XCTAssertFalse(app.buttons["capture-flash"].isEnabled)
        capture("camera-front")
        tap(app.buttons["capture-close"])
        XCTAssertTrue(app.buttons["capture"].waitForExistence(timeout: 90))
        XCTAssertFalse(app.buttons["shutter"].exists)

        // Nothing was saved: no place of the user's own, and no visit.
        app.journalTab.tap()
        XCTAssertTrue(app.descendants(matching: .any)["journal-empty"].waitForExistence(timeout: 90))
        app.mapTab.tap()
        tap(app.buttons["map-search"])
        XCTAssertTrue(app.buttons["picker-result"].firstMatch.waitForExistence(timeout: 90))
        XCTAssertFalse(app.staticTexts["Visited"].exists)
    }

    /// A photo that was left, or that Daijin was closed over, is still there.
    func testAPhotoNotKeptYetIsNotLost() {
        start(at: Self.atPumpkinTales)
        tap(app.buttons["capture"])
        tap(app.buttons["shutter"])
        XCTAssertTrue(app.buttons["look-place"].waitForExistence(timeout: 90))
        tap(app.buttons["look-close"])
        // Left on purpose: it waits at the camera.
        tap(app.buttons["capture"])
        tap(app.buttons["capture-last"])
        XCTAssertTrue(app.buttons["look-place"].waitForExistence(timeout: 90))
        Thread.sleep(forTimeInterval: 1)
        app.terminate()
        app.launch()
        // Closed over it: it is on screen again.
        XCTAssertTrue(app.buttons["keep"].waitForExistence(timeout: 90))
        capture("reopened")
        app.buttons["keep"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["stamp-earned"].waitForExistence(timeout: 90))
        tap(app.buttons["stamp-done"])
        // Kept, so it is offered nowhere any more.
        tap(app.buttons["capture"])
        XCTAssertTrue(app.buttons["shutter"].waitForExistence(timeout: 90))
        XCTAssertFalse(app.buttons["capture-last"].waitForExistence(timeout: 3))
    }

    /// Keep keeps at once. Where it was is asked after, and can be said later.
    func testAPhotoIsKeptWithoutItsPlace() {
        start(at: Self.betweenThree)
        tap(app.buttons["capture"])
        tap(app.buttons["shutter"])
        XCTAssertTrue(app.buttons["place-choice"].firstMatch.waitForExistence(timeout: 90))
        tap(app.buttons["keep"])
        XCTAssertTrue(app.staticTexts["kept-where"].waitForExistence(timeout: 90))
        XCTAssertTrue(app.buttons["place-choice"].firstMatch.exists)
        capture("kept-where")
        tap(app.buttons["place-later"])
        // Its page, from where the place can be said.
        XCTAssertTrue(app.staticTexts["Place not known"].waitForExistence(timeout: 90) || app.buttons["Choose the place"].exists)
    }

    /// Where the fix can't say which of three places it is, they are offered,
    /// and search finds every other one. The pick is the visit's place.
    func testAnUnclearPlaceOffersChoicesAndSearch() {
        start(at: Self.betweenThree)
        tap(app.buttons["capture"])
        let shutter = app.buttons["shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 90))
        // Nothing is named on top while it isn't plain.
        XCTAssertFalse(app.descendants(matching: .any)["capture-heading"].exists)
        shutter.tap()

        let choices = app.buttons.matching(identifier: "place-choice")
        XCTAssertTrue(choices.firstMatch.waitForExistence(timeout: 90))
        XCTAssertEqual(choices.count, 3)
        XCTAssertTrue(choices.element(boundBy: 0).label.hasPrefix("Bharathi Mess"), choices.element(boundBy: 0).label)
        XCTAssertTrue(app.staticTexts["Where is this?"].exists)
        XCTAssertFalse(app.buttons["look-place"].exists)
        capture("choices")

        // Search first: a place that is none of the three.
        tap(app.buttons["place-search"])
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 90))
        if !app.keyboards.firstMatch.waitForExistence(timeout: 5) { field.tap() }
        field.typeText("ratna")
        let found = app.buttons.matching(NSPredicate(format: "identifier == 'picker-result' AND label BEGINSWITH 'Ratna Cafe'")).firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 90))
        capture("place-search")
        found.tap()
        let place = app.buttons["look-place"]
        XCTAssertTrue(place.waitForExistence(timeout: 90))
        XCTAssertEqual(place.label, "Ratna Cafe")
        XCTAssertFalse(choices.firstMatch.exists)

        // Then back to the three, through Retake, and one of them.
        tap(app.buttons["retake"])
        tap(app.buttons["shutter"])
        XCTAssertTrue(app.buttons["keep"].waitForExistence(timeout: 90))
        // The user's word holds for this photo too.
        XCTAssertEqual(place.label, "Ratna Cafe")
        app.buttons["keep"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["stamp-earned"].waitForExistence(timeout: 90))
        tap(app.buttons["stamp-done"])
        XCTAssertTrue(app.buttons["capture"].waitForExistence(timeout: 90))

        tap(app.buttons["capture"])
        tap(app.buttons["shutter"])
        let jannal = app.buttons.matching(NSPredicate(format: "identifier == 'place-choice' AND label BEGINSWITH 'Jannal Kadai'")).firstMatch
        XCTAssertTrue(jannal.waitForExistence(timeout: 90))
        jannal.tap()
        XCTAssertTrue(place.waitForExistence(timeout: 90))
        XCTAssertEqual(place.label, "Jannal Kadai")
        XCTAssertTrue(label(of: "look-facts").contains("Mylapore"))
        app.buttons["keep"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["stamp-earned"].waitForExistence(timeout: 90))
        tap(app.buttons["stamp-done"])
        openFromSearch("Jannal Kadai", under: "Visited")
        XCTAssertTrue(app.staticTexts["place-visits"].waitForExistence(timeout: 90))
        XCTAssertEqual(app.staticTexts["place-visits"].label, "1 visit")
    }

    /// A place in no list is added where the photo was taken, under the name
    /// the user gives it and as the kind they say, and is on the map after.
    func testAPlaceNobodyListsIsAdded() {
        start(at: Self.betweenThree)
        tap(app.buttons["capture"])
        tap(app.buttons["shutter"])
        tap(app.buttons["place-search"])
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 90))
        if !app.keyboards.firstMatch.waitForExistence(timeout: 5) { field.tap() }
        field.typeText("Amma Kitchen")
        let add = app.buttons["picker-add"]
        XCTAssertTrue(add.waitForExistence(timeout: 90))
        XCTAssertEqual(add.label, "Add “Amma Kitchen”")
        add.tap()

        let name = app.textFields["add-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 90))
        XCTAssertEqual(name.value as? String, "Amma Kitchen")
        // The spot is the photo's, and says which part of town that is.
        XCTAssertEqual(app.staticTexts["add-area"].label, "Mylapore")
        tap(app.buttons["add-kind"])
        tap(app.buttons["Restaurant"])
        XCTAssertTrue(app.buttons["add-kind"].waitForExistence(timeout: 90))
        capture("add-place")
        tap(app.buttons["add-place"])

        let place = app.buttons["look-place"]
        XCTAssertTrue(place.waitForExistence(timeout: 90))
        XCTAssertEqual(place.label, "Amma Kitchen")
        tap(app.buttons["keep"])
        tap(app.buttons["stamp-done"])
        XCTAssertTrue(app.buttons["map-search"].waitForExistence(timeout: 90))
        openFromSearch("Amma Kitchen", under: "Visited")
        XCTAssertTrue(app.staticTexts["place-where"].waitForExistence(timeout: 90))
        XCTAssertEqual(app.staticTexts["place-where"].label, "Mylapore · Restaurant")
    }

    /// "Take your photo" opens the camera although a sheet was left open, and
    /// the sheet can be opened again afterwards.
    func testTheReminderOpensTheCameraOverASheet() {
        app.launchArguments += ["-mapSheet", "profile", "-captureState", "notice"]
        start(at: Self.atPumpkinTales)
        XCTAssertTrue(app.descendants(matching: .any)["profile-header"].waitForExistence(timeout: 90))
        XCTAssertTrue(app.buttons["shutter"].waitForExistence(timeout: 90))
        tap(app.buttons["capture-close"])
        tap(app.buttons["map-profile"])
        XCTAssertTrue(app.descendants(matching: .any)["profile-header"].waitForExistence(timeout: 90))
    }

    /// Pay, then shoot. A rehearsed Apple Pay tap opens the strip with its half
    /// hour. The photo taken from it is tied to the payment: the place shows
    /// what was spent, with the visit marked as paid. A second report of the
    /// same payment asks for nothing.
    func testATapOpensTheStripAndThePhotoIsPaidFor() {
        app.opensOnMoney()
        app.launchArguments += ["-showsAmounts", "1"]
        start(at: Self.atThirdWave)
        turnOnApplePay()
        XCTAssertFalse(app.buttons["capture-strip"].exists)
        send("full")
        leaveSettings()

        app.mapTab.tap()
        let strip = app.buttons["capture-strip"]
        XCTAssertTrue(strip.waitForExistence(timeout: 90))
        XCTAssertTrue(strip.label.hasPrefix("Take your photo, "), strip.label)
        XCTAssertTrue(strip.label.hasSuffix("minutes left"), strip.label)
        // It says nothing of what was paid, or where.
        XCTAssertFalse(strip.label.contains("425") || strip.label.contains("Third"), strip.label)
        XCTAssertTrue(app.buttons["capture-strip-dismiss"].exists)
        // The week has given way to it.
        XCTAssertFalse(app.buttons["week-strip"].exists)
        capture("strip")
        strip.tap()

        let shutter = app.buttons["shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 90))
        // The ring runs with the payment's half hour, and says so.
        XCTAssertTrue((shutter.value as? String ?? "").hasSuffix("minutes left"), shutter.value as? String ?? "")
        let heading = app.descendants(matching: .any)["capture-heading"]
        let named = NSPredicate(format: "label BEGINSWITH 'Third Wave Coffee, ' AND label ENDSWITH 'minutes left'")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: named, object: heading)], timeout: 90), .completed, heading.label)
        capture("camera-window")
        shutter.tap()

        XCTAssertTrue(app.buttons["keep"].waitForExistence(timeout: 90))
        XCTAssertEqual(app.buttons["look-place"].label, "Third Wave Coffee")
        // The amount is known, small and last, and says the bank has yet to confirm it.
        XCTAssertEqual(label(of: "look-facts"), "Indiranagar · ₹425 not counted yet")
        capture("look-paid")
        app.buttons["keep"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["stamp-earned"].waitForExistence(timeout: 90))
        tap(app.buttons["stamp-done"])

        // Used, so the strip is gone.
        XCTAssertTrue(app.buttons["capture"].waitForExistence(timeout: 90))
        XCTAssertTrue(strip.waitForNonExistence(timeout: 90))

        openFromSearch("Third Wave Coffee", under: "Visited")
        let spent = app.staticTexts["place-spent"]
        XCTAssertTrue(spent.waitForExistence(timeout: 90))
        // A tap by itself waits for the bank's word, as it does in Money.
        XCTAssertEqual(spent.label, "Spent here ₹0 · ₹425 awaiting")
        app.staticTexts["place-name"].press(forDuration: 0.1, thenDragTo: app.buttons["map-search"])
        let row = app.descendants(matching: .any).matching(identifier: "place-visit").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 90))
        // Paid, and like the line above it not counted yet. Someone who can't
        // see the gray word next to the amount has to hear it.
        XCTAssertTrue(row.label.contains("paid ₹425"), row.label)
        XCTAssertTrue(row.label.contains("not counted yet"), row.label)
        capture("place-paid")
        tap(app.buttons["place-close"])
        XCTAssertTrue(app.buttons["capture"].waitForExistence(timeout: 90))

        // The same payment, reported again a moment later.
        send("full")
        XCTAssertFalse(strip.waitForExistence(timeout: 5))
        app.terminate()
        app.launchArguments = []
        app.launch()
        XCTAssertTrue(app.buttons["capture"].waitForExistence(timeout: 90))
        XCTAssertFalse(strip.waitForExistence(timeout: 3))
    }

    /// The payment names a shop that is nowhere near, as when a bank writes the
    /// owner's name. The user is asked, and what was paid follows their answer.
    func testAPickedPlaceHoldsWhenThePaymentNamesAnotherShop() {
        app.opensOnMoney()
        app.launchArguments += ["-showsAmounts", "1"]
        start(at: Self.betweenThree)
        turnOnApplePay()
        send("full")
        leaveSettings()
        app.mapTab.tap()
        tap(app.buttons["capture-strip"])
        tap(app.buttons["shutter"])
        let jannal = app.buttons.matching(NSPredicate(format: "identifier == 'place-choice' AND label BEGINSWITH 'Jannal Kadai'")).firstMatch
        XCTAssertTrue(jannal.waitForExistence(timeout: 90))
        capture("choices-paid")
        jannal.tap()
        XCTAssertTrue(app.buttons["look-place"].waitForExistence(timeout: 90))
        XCTAssertEqual(label(of: "look-facts"), "Mylapore · ₹425 not counted yet")
        app.buttons["keep"].tap()
        tap(app.buttons["stamp-done"])

        openFromSearch("Jannal Kadai", under: "Visited")
        let spent = app.staticTexts["place-spent"]
        XCTAssertTrue(spent.waitForExistence(timeout: 90))
        XCTAssertEqual(spent.label, "Spent here ₹0 · ₹425 awaiting")
    }

    /// Shoot, then pay. The photo comes first and the tap after it: the two are
    /// tied, and nobody is asked for a photo they have already taken.
    func testAPhotoBeforeThePaymentIsPaidForAndNotAskedForAgain() {
        app.opensOnMoney()
        app.launchArguments += ["-showsAmounts", "1"]
        start(at: Self.atThirdWave)
        turnOnApplePay()
        leaveSettings()
        app.mapTab.tap()
        tap(app.buttons["capture"])
        tap(app.buttons["shutter"])
        XCTAssertTrue(app.buttons["look-place"].waitForExistence(timeout: 90))
        app.buttons["keep"].tap()
        tap(app.buttons["stamp-done"])
        XCTAssertTrue(app.buttons["capture"].waitForExistence(timeout: 90))

        send("full")
        XCTAssertFalse(app.buttons["capture-strip"].waitForExistence(timeout: 5))
        openFromSearch("Third Wave Coffee", under: "Visited")
        let spent = app.staticTexts["place-spent"]
        XCTAssertTrue(spent.waitForExistence(timeout: 90))
        XCTAssertEqual(spent.label, "Spent here ₹0 · ₹425 awaiting")
        XCTAssertEqual(app.staticTexts["place-visits"].label, "1 visit")
    }

    /// A window the user doesn't want is sent away, and stays away.
    func testTheStripCanBeSentAway() {
        app.opensOnMoney()
        start(at: Self.atThirdWave)
        turnOnApplePay()
        send("full")
        leaveSettings()
        app.mapTab.tap()
        let strip = app.buttons["capture-strip"]
        XCTAssertTrue(strip.waitForExistence(timeout: 90))
        tap(app.buttons["capture-strip-dismiss"])
        XCTAssertTrue(strip.waitForNonExistence(timeout: 90))
        // The button still opens the camera, with no time running.
        tap(app.buttons["capture"])
        XCTAssertTrue(app.buttons["shutter"].waitForExistence(timeout: 90))
        XCTAssertEqual(app.buttons["shutter"].value as? String ?? "", "")
        tap(app.buttons["capture-close"])
        app.terminate()
        app.launchArguments = []
        app.launch()
        XCTAssertTrue(app.buttons["capture"].waitForExistence(timeout: 90))
        XCTAssertFalse(strip.waitForExistence(timeout: 3))
    }

    /// The reminder is off until it is turned on, which is when iOS asks. Then
    /// a tap brings a notification that says only "Take your photo", and
    /// tapping it opens the camera.
    func testTheReminderAsksOnlyWhenTurnedOnAndOpensTheCamera() {
        app.opensOnMoney()
        start(at: Self.atThirdWave)
        app.openSettings()
        app.openSetting("photo-reminder")
        let toggle = app.switches["photo-reminder-toggle"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 90))
        XCTAssertEqual(toggle.value as? String, "0")
        capture("reminder-off")
        let allow = home.alerts.buttons["Allow"]
        for _ in 0..<3 where toggle.value as? String != "1" {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
            let end = Date.now + 15
            while Date.now < end, toggle.value as? String != "1" {
                if allow.waitForExistence(timeout: 1) { allow.tap() }
            }
        }
        XCTAssertEqual(toggle.value as? String, "1")
        capture("reminder-on")
        app.navigationBars.buttons.firstMatch.tap()

        app.openSetting("sources")
        tap(app.buttons["apple-pay"])
        tap(app.buttons["new-account"])
        let name = app.textFields["account-name"]
        tap(name)
        name.typeText("Axis Card")
        tap(app.buttons["save-account"])
        tap(app.buttons["Turn on"])
        XCTAssertTrue(app.staticTexts["wallet-status"].waitForExistence(timeout: 90))
        // With Daijin in front the strip asks. The notification is for when it isn't.
        XCUIDevice.shared.press(.home)
        send("full")

        let notice = home.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'NotificationShortLookView' AND label CONTAINS 'Take your photo'")
        ).firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 90))
        // Anyone can read a lock screen: not what was paid, and not where.
        XCTAssertFalse(notice.label.contains("425") || notice.label.contains("Third Wave"), notice.label)
        let shot = XCTAttachment(screenshot: home.screenshot())
        shot.name = "notice"
        shot.lifetime = .keepAlways
        add(shot)
        notice.tap()
        let shutter = app.buttons["shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 90))
        XCTAssertTrue((shutter.value as? String ?? "").hasSuffix("minutes left"), shutter.value as? String ?? "")
    }

    /// "Remind me" at the start asks what tells Daijin of a payment, and opens
    /// that source's own page. Until one is on, the map says so, until it is put away.
    func testTheStartsReminderNeedsSomethingThatTellsOfAPayment() {
        app.launchArguments += ["-startScreen", "reminder"]
        app.launch()
        tap(app.buttons["start-remind"])
        XCTAssertTrue(app.buttons["hear-bank-sms"].waitForExistence(timeout: 90))
        XCTAssertTrue(app.staticTexts["hear-banks"].label.contains("Axis and HSBC"))
        capture("start-hearing")
        tap(app.buttons["hear-apple-pay"])
        allowNotifications()
        XCTAssertTrue(app.buttons["turn-on-wallet"].waitForExistence(timeout: 90))
        capture("start-apple-pay")
        tap(app.buttons["hearing-done"])

        // Nothing was turned on. The first photo still comes first.
        let first = app.buttons["first-photo"], missing = app.buttons["hearing-strip"]
        XCTAssertTrue(first.waitForExistence(timeout: 90))
        first.swipeLeft()
        XCTAssertTrue(missing.waitForExistence(timeout: 90))
        capture("reminder-missing")
        missing.tap()
        tap(app.buttons["hear-bank-sms"])
        tap(app.buttons["turn-on-messages"])
        XCTAssertTrue(app.staticTexts["messages-status"].waitForExistence(timeout: 90))
        tap(app.buttons["hearing-done"])
        XCTAssertTrue(first.waitForExistence(timeout: 90))
        XCTAssertTrue(missing.waitForNonExistence(timeout: 30))
    }

    /// Put away, the card doesn't come back at the next launch.
    func testTheMissingSourceCanBePutAway() {
        app.launchArguments += ["-startScreen", "hearing"]
        app.launch()
        tap(app.buttons["start-later"])
        allowNotifications()
        let first = app.buttons["first-photo"]
        XCTAssertTrue(first.waitForExistence(timeout: 90))
        first.swipeLeft()
        tap(app.buttons["hearing-strip-dismiss"])
        XCTAssertTrue(app.buttons["hearing-strip"].waitForNonExistence(timeout: 30))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["now-dots"].waitForExistence(timeout: 90))
        first.swipeLeft()
        XCTAssertTrue(app.buttons["round-strip"].waitForExistence(timeout: 90))
        XCTAssertFalse(app.buttons["hearing-strip"].exists)
    }

    /// After the first photo the reminder offers every way there is, not Apple Pay alone.
    func testTheStampOffersTheChoice() {
        app.launchEnvironment["DAIJIN_OPEN_SAMPLE"] = "1"
        app.launchArguments += ["-captureState", "stamp", "-captureFirst", "YES"]
        app.launch()
        tap(app.buttons["offer-reminder"])
        allowNotifications()
        tap(app.buttons["offer-source"])
        XCTAssertTrue(app.buttons["hear-apple-pay"].waitForExistence(timeout: 90))
        XCTAssertTrue(app.buttons["hear-bank-sms"].exists)
        capture("stamp-hearing")
        tap(app.buttons["hearing-done"])
        XCTAssertTrue(app.buttons["offer-source"].waitForExistence(timeout: 90))
    }

    // MARK: - Helpers

    /// iOS asks once on each iPhone.
    private func allowNotifications() {
        let allow = home.alerts.buttons["Allow"]
        if allow.waitForExistence(timeout: 5) { allow.tap() }
    }

    private var home: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }

    private func start(at location: String, line: UInt = #line) {
        app.launchEnvironment["DAIJIN_FAKE_LOCATION"] = location
        app.launch()
        app.startOwn(line: line)
    }

    private func turnOnApplePay() {
        app.openSettings()
        app.openSetting("sources")
        tap(app.buttons["apple-pay"])
        tap(app.buttons["new-account"])
        let name = app.textFields["account-name"]
        tap(name)
        name.typeText("Axis Card")
        tap(app.buttons["save-account"])
        tap(app.buttons["Turn on"])
        XCTAssertTrue(app.staticTexts["wallet-status"].waitForExistence(timeout: 90))
    }

    private func leaveSettings() {
        app.navigationBars.buttons.firstMatch.tap()
        tap(app.navigationBars.buttons.firstMatch)
        tap(app.buttons["Done"])
    }

    private func send(_ tap: String, line: UInt = #line) {
        let answered = XCTDarwinNotificationExpectation(notificationName: "dev.daijin.uitests.saved")
        notify_post("dev.daijin.uitests.tap.\(tap)")
        XCTAssertEqual(XCTWaiter.wait(for: [answered], timeout: 90), .completed, "The tap wasn't saved", line: line)
    }

    /// A place's sheet, by way of search, which lists the user's own places.
    private func openFromSearch(_ name: String, under heading: String, line: UInt = #line) {
        tap(app.buttons["map-search"], line: line)
        XCTAssertTrue(app.staticTexts[heading].waitForExistence(timeout: 90), "Nothing under \(heading)", line: line)
        let result = app.buttons.matching(NSPredicate(format: "identifier == 'picker-result' AND label BEGINSWITH %@", name)).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 90), "\(name) isn't listed", line: line)
        result.tap()
        XCTAssertTrue(app.staticTexts["place-name"].waitForExistence(timeout: 90), "No sheet for \(name)", line: line)
        XCTAssertEqual(app.staticTexts["place-name"].label, name, line: line)
    }

    private func label(of identifier: String) -> String {
        let element = app.descendants(matching: .any)[identifier]
        return element.exists ? element.label : ""
    }

    private func tap(_ element: XCUIElement, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 90), "Missing \(element)", line: line)
        element.tap()
    }

    private func capture(_ name: String, line: UInt = #line) {
        Thread.sleep(forTimeInterval: 0.6)
        let screenshot = app.screenshot()
        // Something hidden still "exists", so look at the picture itself.
        XCTAssertFalse(isEmpty(screenshot), "Nothing is on the screen at \(name)", line: line)
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Whether everything below the status bar is one color.
    private func isEmpty(_ screenshot: XCUIScreenshot) -> Bool {
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side)
        pixels.withUnsafeMutableBytes { memory in
            guard let image = screenshot.image.cgImage, let context = CGContext(
                data: memory.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return }
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        let page = pixels.dropFirst(side * 3)
        return Int(page.max() ?? 0) - Int(page.min() ?? 0) < 24
    }
}
