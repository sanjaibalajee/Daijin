import XCTest

/// Friends, on the pretend server: the sample's friends, and signing in from
/// the user's own ledger with `DAIJIN_FAKE_FRIENDS`. Nobody in here is real.
@MainActor
final class FriendsFlowTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["DAIJIN_TEST_LEDGER"] = UUID().uuidString
    }

    /// The feed, a photo, a friend's page, People, and the account's pages:
    /// photos and words, and not one rupee sign.
    func testTheSamplesFriendsAreThereAndNoScreenHasAnAmount() {
        opensSample()
        XCTAssertTrue(week("This week").waitForExistence(timeout: 90))
        let photo = app.buttons.matching(identifier: "friend-photo").firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 90))
        XCTAssertTrue(app.staticTexts["sample-mark"].exists)
        expectNoAmount("feed")
        capture("feed")

        photo.tap()
        let lines = any("photo-lines").firstMatch
        XCTAssertTrue(lines.waitForExistence(timeout: 90))
        expectNoAmount("photo")
        capture("photo")
        tap(app.buttons["photo-close"])

        tap(app.buttons.matching(identifier: "visit-author").firstMatch)
        XCTAssertTrue(app.staticTexts["person-name"].waitForExistence(timeout: 90))
        XCTAssertTrue(app.buttons.matching(identifier: "person-photo").firstMatch.waitForExistence(timeout: 90))
        XCTAssertTrue(app.staticTexts["person-handle"].label.hasPrefix("@"), app.staticTexts["person-handle"].label)
        XCTAssertTrue(app.staticTexts["person-summary"].label.hasPrefix("Friends since"), app.staticTexts["person-summary"].label)
        expectNoAmount("person")
        capture("person")
        back()

        tap(app.buttons["friends-people"])
        XCTAssertTrue(app.buttons["request-accept"].waitForExistence(timeout: 90))
        XCTAssertTrue(app.buttons["invite"].exists)
        expectNoAmount("people")
        capture("people")
        back()

        tap(app.buttons["friends-account"])
        XCTAssertTrue(app.buttons["account-shares"].waitForExistence(timeout: 90))
        expectNoAmount("account")
        tap(app.buttons["account-agreement"])
        XCTAssertTrue(app.staticTexts["What you paid"].waitForExistence(timeout: 90))
        XCTAssertTrue(app.staticTexts["Never shared"].exists)
        expectNoAmount("agreement")
        back()
        tap(app.buttons["account-shares"])
        XCTAssertTrue(any("own-share").firstMatch.waitForExistence(timeout: 90))
        expectNoAmount("shares")
        capture("shares")
    }

    /// A place in the feed opens on the map, with that place's own sheet.
    func testAPlaceOpensOnTheMap() {
        opensSample()
        let visit = app.buttons.matching(identifier: "friend-visit").firstMatch
        XCTAssertTrue(visit.waitForExistence(timeout: 90))
        let label = visit.label
        reach(visit)
        visit.tap()
        XCTAssertTrue(app.hasInFront("Map"))
        XCTAssertTrue(app.staticTexts["place-name"].waitForExistence(timeout: 90))
        XCTAssertTrue(label.hasPrefix(app.staticTexts["place-name"].label), "\(label) isn't \(app.staticTexts["place-name"].label)")
    }

    /// Apple's button, then what is shared for somebody who is 18, and a name
    /// that makes its own handle: one that is taken, one that isn't allowed, one
    /// that is free. Earlier visits are picked afterwards, without "Only me" and
    /// a brewery. Signing out leaves the journal.
    func testSigningInAndOut() {
        app.launchEnvironment["DAIJIN_FAKE_FRIENDS"] = "visits"
        app.launchArguments += ["-startTab", "friends"]
        app.launch()
        app.startOwn()
        let apple = app.buttons["apple-sign-in"]
        XCTAssertTrue(apple.waitForExistence(timeout: 90))
        capture("signed-out")
        apple.tap()

        XCTAssertTrue(app.buttons["agree"].waitForExistence(timeout: 90))
        XCTAssertTrue(app.buttons["adult-no"].exists)
        capture("agreement")
        for words in ["Your photo", "The place and where you took the photo", "The time", "What you had", "What you paid", "Your cards", "Bank messages", "Your live location"] {
            XCTAssertTrue(app.staticTexts[words].waitForExistence(timeout: 90), words)
        }
        for _ in 0..<3 where !any("conduct").firstMatch.isHittable { app.swipeUp() }
        XCTAssertTrue(any("conduct").firstMatch.label.contains("Harassment"))
        tap(app.buttons["agree"])

        let next = app.buttons["name-continue"], check = any("handle-check").firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 90))
        capture("name")
        tap(app.textFields["profile-name"])
        app.textFields["profile-name"].typeText("Ilango")
        expect(check, "label == '@ilango is free'")
        XCTAssertTrue(next.isEnabled)
        let handle = app.textFields["profile-handle"]
        handle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        handle.typeText(delete(6) + "Asha")
        expect(check, "label CONTAINS 'is taken'")
        XCTAssertFalse(next.isEnabled)
        handle.typeText(delete(4) + "daijin_fan")
        // Said while typing, and not only after Continue.
        expect(check, "label CONTAINS 'isn’t allowed'")
        XCTAssertFalse(next.isEnabled)
        handle.typeText(delete(10) + "ilango")
        expect(check, "label CONTAINS 'is free'")
        capture("handle")
        next.tap()

        XCTAssertTrue(app.buttons.matching(identifier: "friend-photo").firstMatch.waitForExistence(timeout: 90))
        tap(app.buttons["friends-account"])
        pickEarlierVisits()
        tap(app.buttons["account-shares"])
        XCTAssertTrue(own("Cappuccino").waitForExistence(timeout: 90))
        expect(any("sharing").firstMatch, "label CONTAINS 'Friends see this from'")
        capture("waiting")
        for _ in 0..<4 where !own("Croissant").exists { app.swipeUp() }
        XCTAssertTrue(own("Croissant").exists)
        app.swipeUp()
        XCTAssertFalse(own("Secret cake").exists)
        XCTAssertFalse(own("Wheat beer").exists)
        back()

        tap(app.buttons["sign-out"])
        confirm("Sign out")
        XCTAssertTrue(apple.waitForExistence(timeout: 90))
        XCTAssertFalse(app.buttons["friend-photo"].exists)
        expectJournal("4 visits")
    }

    /// The tab's number is the one person waiting. Accepted, their visit is in the feed.
    func testARequestAcceptedBringsTheirVisits() {
        opensSample()
        let row = app.buttons["feed-requests"]
        XCTAssertTrue(row.waitForExistence(timeout: 90))
        XCTAssertEqual(row.label, "Rohan Kapoor wants to be friends")
        XCTAssertFalse(author("Rohan Kapoor").exists)
        row.tap()
        tap(app.buttons["request-accept"])
        // The two of them have a moment.
        expect(any("new-friend").firstMatch, "label CONTAINS 'Rohan'")
        XCTAssertTrue(app.buttons["new-friend-plan"].exists)
        capture("new-friend")
        tap(app.buttons["new-friend-done"])
        XCTAssertTrue(app.buttons["request-accept"].waitForNonExistence(timeout: 90))
        XCTAssertTrue(any("person").matching(NSPredicate(format: "label BEGINSWITH 'Rohan Kapoor'")).firstMatch.waitForExistence(timeout: 90))
        back()
        XCTAssertTrue(app.buttons.matching(identifier: "friend-photo").firstMatch.waitForExistence(timeout: 90))
        XCTAssertFalse(row.exists)
        for _ in 0..<10 where !author("Rohan Kapoor").exists { app.swipeUp() }
        XCTAssertTrue(author("Rohan Kapoor").exists)
    }

    /// Someone found by handle is asked, and the list says so.
    func testFindingSomeoneByHandle() {
        opensSample()
        tap(app.buttons["friends-people"])
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 90))
        field.tap()
        field.typeText("nik")
        let add = app.buttons.matching(identifier: "person-action").firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 90))
        XCTAssertEqual(add.label, "Add Nikhil Das")
        add.tap()
        XCTAssertTrue(app.staticTexts["Asked"].waitForExistence(timeout: 90))
        capture("asked")
    }

    /// A paw is given and taken back, and the ones on the user's own visits have names.
    func testAPaw() {
        opensSample()
        let paw = app.buttons.matching(identifier: "paw").firstMatch
        XCTAssertTrue(paw.waitForExistence(timeout: 90))
        reach(paw)
        XCTAssertEqual(paw.value as? String, "Not given")
        paw.tap()
        expect(paw, "value == 'Given'")
        capture("paw")
        paw.tap()
        expect(paw, "value == 'Not given'")

        tap(app.buttons["friends-account"])
        tap(app.buttons["account-shares"])
        let given = any("sharing").matching(NSPredicate(format: "label CONTAINS 'left a paw'")).firstMatch
        for _ in 0..<6 where !given.exists { app.swipeUp() }
        XCTAssertTrue(given.label.contains("Asha and Kabir left a paw"), given.label)
    }

    /// Blocked, a person and their visits are gone at once, and the list has them.
    func testBlockingHidesAPersonAndTheirVisits() {
        opensSample()
        let menu = app.buttons.matching(NSPredicate(format: "identifier == 'person-menu' AND label == 'More about Asha'")).firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 90))
        menu.tap()
        tap(app.buttons["block"])
        capture("block")
        confirm("Block")
        XCTAssertTrue(menu.waitForNonExistence(timeout: 90))
        XCTAssertTrue(app.buttons.matching(identifier: "friend-photo").firstMatch.waitForExistence(timeout: 90))
        for _ in 0..<6 {
            XCTAssertFalse(author("Asha Raman").exists)
            app.swipeUp()
        }
        tap(app.buttons["friends-account"])
        tap(app.buttons["account-blocked"])
        XCTAssertTrue(any("blocked-person").firstMatch.waitForExistence(timeout: 90))
        XCTAssertTrue(any("blocked-person").firstMatch.label.contains("Asha Raman"))
        capture("blocked")
        tap(app.buttons["unblock"])
        XCTAssertTrue(app.staticTexts["blocked-empty"].waitForExistence(timeout: 90))
    }

    func testReportingAVisit() {
        opensSample()
        tap(app.buttons.matching(identifier: "person-menu").firstMatch)
        tap(app.buttons["report"])
        let send = app.buttons["report-send"]
        XCTAssertTrue(send.waitForExistence(timeout: 90))
        XCTAssertFalse(send.isEnabled)
        app.buttons.matching(identifier: "report-reason").firstMatch.tap()
        XCTAssertTrue(send.isEnabled)
        capture("report")
        send.tap()
        XCTAssertTrue(app.staticTexts["report-sent"].waitForExistence(timeout: 90))
        tap(app.buttons["report-done"])
        XCTAssertTrue(app.staticTexts["report-sent"].waitForNonExistence(timeout: 90))
    }

    /// Reported, a person is gone from the feed at once. Their page and the
    /// account say so, and "Show" brings everything back.
    func testReportingAPersonHidesThem() {
        opensSample(screen: "people")
        let row = any("person").matching(NSPredicate(format: "label BEGINSWITH 'Asha Raman'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 90))
        row.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "person-photo").firstMatch.waitForExistence(timeout: 90))
        tap(app.buttons["person-menu"])
        tap(app.buttons["report"])
        tap(app.buttons.matching(identifier: "report-reason").firstMatch)
        tap(app.buttons["report-send"])
        expect(app.staticTexts["report-sent"], "label CONTAINS 'Asha is hidden'")
        capture("report-person-sent")
        XCTAssertTrue(app.buttons["report-block"].exists)
        tap(app.buttons["report-done"])

        XCTAssertTrue(app.staticTexts["person-hidden"].waitForExistence(timeout: 90))
        XCTAssertFalse(app.buttons.matching(identifier: "person-photo").firstMatch.exists)
        XCTAssertFalse(app.buttons["person-plan"].exists)
        capture("person-hidden")
        back()
        XCTAssertTrue(app.staticTexts["Hidden"].waitForExistence(timeout: 90))
        back()
        XCTAssertTrue(app.buttons.matching(identifier: "friend-photo").firstMatch.waitForExistence(timeout: 90))
        for _ in 0..<6 {
            XCTAssertFalse(author("Asha Raman").exists)
            app.swipeUp()
        }

        tap(app.buttons["friends-account"])
        for _ in 0..<3 where !app.buttons["account-hidden"].exists { app.swipeUp() }
        tap(app.buttons["account-hidden"])
        XCTAssertTrue(any("hidden-person").firstMatch.waitForExistence(timeout: 90))
        XCTAssertTrue(any("hidden-person").firstMatch.label.contains("Asha Raman"))
        capture("hidden")
        tap(app.buttons["unhide"])
        XCTAssertTrue(app.staticTexts["hidden-empty"].waitForExistence(timeout: 90))
        back()
        XCTAssertTrue(app.buttons["account-hidden"].waitForNonExistence(timeout: 90))
        back()
        for _ in 0..<8 where !author("Asha Raman").exists { app.swipeDown() }
        XCTAssertTrue(author("Asha Raman").waitForExistence(timeout: 90))
    }

    /// The same way back stands on the person's own page.
    func testShowingAHiddenPersonFromTheirPage() {
        opensSample(screen: "hiddenPerson")
        XCTAssertTrue(app.staticTexts["person-hidden"].waitForExistence(timeout: 90))
        tap(app.buttons["person-show"])
        XCTAssertTrue(app.staticTexts["person-hidden"].waitForNonExistence(timeout: 90))
        XCTAssertTrue(app.buttons.matching(identifier: "person-photo").firstMatch.waitForExistence(timeout: 90))
    }

    /// Off, the switch is still off on coming back to the page.
    func testBeingFoundBySearchCanBeSwitchedOff() {
        opensSample(screen: "account")
        let toggle = app.switches["account-findable"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 90))
        XCTAssertEqual(toggle.value as? String, "1")
        toggle.switches.firstMatch.tap()
        expect(toggle, "value == '0'")
        capture("findable-off")
        back()
        tap(app.buttons["friends-account"])
        XCTAssertTrue(toggle.waitForExistence(timeout: 90))
        XCTAssertEqual(toggle.value as? String, "0")
    }

    /// What the server won't take says so instead of waiting for ever, and goes once it is changed.
    func testARefusedVisitIsChangedAndShared() {
        app.launchEnvironment["DAIJIN_FAKE_FRIENDS"] = "refused"
        app.launchArguments += ["-startTab", "friends"]
        app.launch()
        app.startOwn()
        tap(app.buttons["apple-sign-in"])
        tap(app.buttons["agree"])
        tap(app.textFields["profile-name"])
        app.textFields["profile-name"].typeText("Ilango")
        expect(any("handle-check").firstMatch, "label CONTAINS 'is free'")
        app.buttons["name-continue"].tap()

        tap(app.buttons["friends-account"])
        pickEarlierVisits()
        tap(app.buttons["account-shares"])
        let refused = any("sharing-refused").firstMatch
        XCTAssertTrue(refused.waitForExistence(timeout: 90))
        XCTAssertTrue(refused.label.contains("Couldn’t be shared"), refused.label)
        capture("refused")
        // As it is, it is refused again.
        refused.tap()
        tap(app.buttons["sharing-retry"])
        // On its way for a moment, and then back.
        Thread.sleep(forTimeInterval: 3)
        XCTAssertTrue(refused.waitForExistence(timeout: 90))

        refused.tap()
        tap(app.buttons["sharing-edit"])
        let note = any("refused-note").firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 90))
        XCTAssertFalse(app.buttons["refused-save"].isEnabled)
        note.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        note.typeText(delete(30) + "Cappuccino")
        capture("refused-note")
        tap(app.buttons["refused-save"])
        XCTAssertTrue(refused.waitForNonExistence(timeout: 90))
        XCTAssertTrue(own("Cappuccino").waitForExistence(timeout: 90))
        expect(any("sharing").firstMatch, "label CONTAINS 'Friends see this from'")
    }

    /// Terms, policy and contact can be read before signing in, and don't stand there in a build without them.
    func testTheSignInPageLeadsToTheOwnersPages() {
        app.launchEnvironment["DAIJIN_FAKE_FRIENDS"] = "1"
        app.launchArguments += ["-startTab", "friends", "-friendsScreen", "signInLinks"]
        app.launch()
        app.startOwn()
        XCTAssertTrue(app.buttons["apple-sign-in"].waitForExistence(timeout: 90))
        for name in ["sign-in-terms", "sign-in-policy", "sign-in-support"] {
            let link = any(name).firstMatch
            XCTAssertTrue(link.waitForExistence(timeout: 90), name)
            XCTAssertTrue(link.isHittable, name)
            XCTAssertGreaterThanOrEqual(link.frame.height, 44, name)
        }
        capture("sign-in-links")
    }

    /// The sample's brewery visit never was with friends. One that is goes with "Only me".
    func testOnlyMeNeverShowsUnderWhatFriendsSee() {
        opensSample()
        tap(app.buttons["friends-account"])
        tap(app.buttons["account-shares"])
        let newest = any("own-share").firstMatch
        XCTAssertTrue(newest.waitForExistence(timeout: 90))
        XCTAssertTrue(newest.label.contains("Chai"), newest.label)
        tap(app.buttons.matching(identifier: "share-menu").firstMatch)
        tap(app.buttons["share-only-me"])
        XCTAssertTrue(own("Chai").waitForNonExistence(timeout: 90))
        for _ in 0..<14 {
            XCTAssertFalse(own("Wheat beer").exists)
            XCTAssertFalse(own("Chai").exists)
            app.swipeUp()
        }
    }

    /// One friend more on the list needs no question, and is still there on coming back.
    func testPuttingAFriendOnTheCloseList() {
        opensSample(screen: "close")
        let asha = app.buttons.matching(NSPredicate(format: "identifier == 'close-friend' AND label CONTAINS 'Asha'")).firstMatch
        let kabir = app.buttons.matching(NSPredicate(format: "identifier == 'close-friend' AND label CONTAINS 'Kabir'")).firstMatch
        XCTAssertTrue(asha.waitForExistence(timeout: 90))
        XCTAssertTrue(asha.isSelected)
        XCTAssertFalse(kabir.isSelected)
        kabir.tap()
        expect(kabir, "isSelected == true")
        capture("close-friends")
        back()
        tap(app.buttons["account-close"])
        XCTAssertTrue(kabir.waitForExistence(timeout: 90))
        XCTAssertTrue(kabir.isSelected)
    }

    /// The line about oneself is typed in the editor and shows on the account.
    func testTheLineAboutOneself() {
        opensSample(screen: "edit")
        let line = any("profile-about").firstMatch
        tap(line)
        line.typeText(", dosa third\n")
        capture("about-line")
        tap(app.buttons["profile-save"])
        XCTAssertTrue(line.waitForNonExistence(timeout: 90))
        XCTAssertTrue(app.buttons["account-edit"].label.contains("dosa third"), app.buttons["account-edit"].label)
    }

    /// Stopped by the owner, the tab says so and leaves the way to the account open.
    func testASuspendedAccountIsToldSo() {
        opensSample(screen: "suspended")
        XCTAssertTrue(app.staticTexts["Your account is suspended"].waitForExistence(timeout: 90))
        capture("suspended")
        tap(app.buttons["suspended-account"])
        for _ in 0..<6 where !app.buttons["delete-account"].exists { app.swipeUp() }
        XCTAssertTrue(app.buttons["delete-account"].waitForExistence(timeout: 90))
    }

    /// Deleting the account asks once, says what goes, and leaves the journal alone.
    func testDeletingTheAccount() {
        opensSample()
        tap(app.buttons["friends-account"])
        XCTAssertTrue(app.buttons["account-shares"].waitForExistence(timeout: 90))
        for _ in 0..<6 where !app.buttons["delete-account"].exists { app.swipeUp() }
        reach(app.buttons["delete-account"])
        tap(app.buttons["delete-account"])
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'every visit and photo you shared'")).firstMatch.waitForExistence(timeout: 90))
        capture("delete")
        confirm("Delete account")
        XCTAssertTrue(app.buttons["apple-sign-in"].waitForExistence(timeout: 90))
        expectJournal("48 visits")

        // Nothing of the old account is left: signing in asks from the start.
        app.tabBars.buttons["Friends"].firstMatch.tap()
        tap(app.buttons["apple-sign-in"])
        XCTAssertTrue(app.buttons["agree"].waitForExistence(timeout: 90))
        tap(app.buttons["setup-close"])
        XCTAssertTrue(app.buttons["apple-sign-in"].waitForExistence(timeout: 90))
    }

    /// "Want to go" on a friend's visit: the place is on the user's own list,
    /// and taken back it is gone from there.
    func testWantingToGoWhereAFriendWent() {
        opensSample()
        let want = app.buttons.matching(identifier: "want").element(boundBy: 1)
        XCTAssertTrue(want.waitForExistence(timeout: 90))
        reach(want)
        XCTAssertEqual(want.value as? String, "Not saved")
        let place = want.label.replacingOccurrences(of: "Want to go to ", with: "")
        want.tap()
        expect(want, "value == 'Saved'")
        capture("want")
        expectSaved(place, true)
        app.tabBars.buttons["Friends"].firstMatch.tap()
        reach(want)
        want.tap()
        expect(want, "value == 'Not saved'")
        expectSaved(place, false)
    }

    /// What friends did is a list with new things first, and opening it clears its part of the number.
    func testActivityOpensTheVisitItIsAbout() {
        opensSample()
        let bell = app.buttons["friends-activity"]
        XCTAssertTrue(bell.waitForExistence(timeout: 90))
        expect(bell, "label MATCHES 'Activity, ([5-9]|1[0-9]) new'")
        bell.tap()
        let want = any("activity").matching(NSPredicate(format: "label BEGINSWITH 'Kabir wants to go to'")).firstMatch
        XCTAssertTrue(want.waitForExistence(timeout: 90))
        XCTAssertTrue(app.staticTexts["New"].exists)
        capture("activity")
        want.tap()
        tap(app.buttons["visit-done"])
        back()
        expect(bell, "label == 'Activity'")
    }

    /// Someone's code opens a page that adds them in one tap, and asks nobody by itself.
    /// Signed out, it waits. "Not now" lets go of it, and opened again it is there again.
    func testACodeOpensThePerson() {
        // The sample's friends are made up: the invite waits for the own account.
        opensSample()
        XCTAssertTrue(app.buttons["friends-people"].waitForExistence(timeout: 90))
        app.open(URL(string: "daijin://add/nikhil")!)
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 90))
        XCTAssertFalse(app.staticTexts["person-name"].exists)
        app.terminate()

        app.launchEnvironment["DAIJIN_OPEN_SAMPLE"] = nil
        app.launchEnvironment["DAIJIN_FAKE_FRIENDS"] = "1"
        app.launchEnvironment["DAIJIN_TEST_LEDGER"] = UUID().uuidString
        app.launch()
        app.startOwn()
        XCTAssertTrue(app.buttons["apple-sign-in"].waitForExistence(timeout: 90))
        app.open(URL(string: "daijin://add/asha")!)
        XCTAssertTrue(app.staticTexts["Sign in to add @asha"].waitForExistence(timeout: 90))
        app.open(URL(string: "daijin://add/nikhil")!)
        XCTAssertTrue(app.staticTexts["Sign in to add @nikhil"].waitForExistence(timeout: 90))

        app.buttons["apple-sign-in"].tap()
        tap(app.buttons["agree"])
        tap(app.textFields["profile-name"])
        app.textFields["profile-name"].typeText("Ilango")
        expect(any("handle-check").firstMatch, "label CONTAINS 'is free'")
        app.buttons["name-continue"].tap()

        let name = app.staticTexts["invitation-name"], add = app.buttons["invitation-add"]
        XCTAssertTrue(name.waitForExistence(timeout: 90))
        XCTAssertEqual(name.label, "Nikhil Das")
        XCTAssertEqual(add.label, "Add Nikhil")
        capture("invited")
        tap(app.buttons["invitation-later"])
        XCTAssertTrue(name.waitForNonExistence(timeout: 90))
        // Let go of: Friends doesn't bring it up again by itself.
        app.mapTab.tap()
        app.tabBars.buttons["Friends"].firstMatch.tap()
        XCTAssertFalse(name.waitForExistence(timeout: 3))

        openLink("daijin://add/nikhil")
        tap(add)
        XCTAssertTrue(name.waitForNonExistence(timeout: 90))
        // Asked by now, there is nothing left to answer: it opens the person's own page.
        openLink("daijin://add/nikhil")
        XCTAssertTrue(app.staticTexts["person-name"].waitForExistence(timeout: 90))
        XCTAssertEqual(app.staticTexts["person-name"].label, "Nikhil Das")
        XCTAssertFalse(name.exists)
        back()
        openLink("daijin://add/nobody_here")
        XCTAssertTrue(app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Nobody is called @nobody_here'")).firstMatch.waitForExistence(timeout: 90))
    }

    /// Somebody who asked first is a friend after one tap on their invitation.
    func testAnInvitationFromSomebodyWhoAsked() {
        opensSample(screen: "invitationAsked")
        expect(app.staticTexts["invitation-name"], "label == 'Rohan Kapoor wants to be friends'")
        capture("invited-asked")
        tap(app.buttons["invitation-add"])
        expect(any("new-friend").firstMatch, "label CONTAINS 'Rohan'")
    }

    /// They are asked from the user's other iPhone while their page is up here, and the
    /// connection drops for a moment. No page opens behind it, and the next code has its turn.
    func testNothingMovesBehindAnInvitation() {
        app.launchEnvironment["DAIJIN_FAKE_FRIENDS"] = "1"
        app.launchEnvironment["DAIJIN_TEST_LEDGER"] = UUID().uuidString
        app.launchArguments += ["-startTab", "friends", "-friendsScreen", "invitationElsewhere"]
        app.launch()
        app.startOwn()
        XCTAssertTrue(app.buttons["apple-sign-in"].waitForExistence(timeout: 90))
        app.open(URL(string: "daijin://add/nikhil")!)
        XCTAssertTrue(app.staticTexts["Sign in to add @nikhil"].waitForExistence(timeout: 90))
        app.buttons["apple-sign-in"].tap()
        tap(app.buttons["agree"])
        tap(app.textFields["profile-name"])
        app.textFields["profile-name"].typeText("Ilango")
        expect(any("handle-check").firstMatch, "label CONTAINS 'is free'")
        app.buttons["name-continue"].tap()

        let name = app.staticTexts["invitation-name"]
        expect(name, "label == 'Nikhil Das'")
        // The connection goes and comes back behind the page.
        Thread.sleep(forTimeInterval: 5)
        XCTAssertEqual(name.label, "Nikhil Das")
        openLink("daijin://add/zoya")
        expect(name, "label == 'Zoya Khan'")
        tap(app.buttons["invitation-later"])
        XCTAssertTrue(name.waitForNonExistence(timeout: 90))
        XCTAssertFalse(app.staticTexts["person-name"].waitForExistence(timeout: 3), "A page opened behind the invitation")
        XCTAssertTrue(app.buttons["friends-people"].isHittable)
    }

    /// At the largest text the cat makes way, and the words stand above the buttons.
    func testAnInvitationIsReadableInLargeText() {
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        opensSample(screen: "invitationAsked")
        let name = app.staticTexts["invitation-name"], add = app.buttons["invitation-add"]
        XCTAssertTrue(name.waitForExistence(timeout: 90))
        capture("invited-asked-large")
        // Under the picture alone. With the cat it starts below the middle.
        XCTAssertLessThan(name.frame.minY, 380)
        XCTAssertLessThanOrEqual(name.frame.maxY, add.frame.minY)
        tap(add)
        let friend = any("new-friend").firstMatch
        XCTAssertTrue(friend.waitForExistence(timeout: 90))
        capture("new-friend-large")
        XCTAssertLessThan(friend.frame.minY, 380)
        XCTAssertLessThanOrEqual(friend.frame.maxY, app.buttons["new-friend-plan"].frame.minY)
    }

    /// A visit another iPhone took back says so here, and is shared again from there.
    func testAVisitTakenBackElsewhereIsSharedAgain() {
        opensSample(screen: "takenBack")
        let line = any("sharing-taken-back").firstMatch
        expect(line, "label CONTAINS 'Taken back on your other iPhone'")
        capture("taken-back")
        line.tap()
        tap(app.buttons["share-again"])
        XCTAssertTrue(line.waitForNonExistence(timeout: 90))
        expect(any("sharing").firstMatch, "label CONTAINS 'Friends see this'")
    }

    /// "Only me" without a connection has changed nothing for friends yet.
    func testOnlyMeSaysThatFriendsStillSeeItUntilItIsSent() {
        opensSample(screen: "stillSeen")
        expect(any("sharing").firstMatch, "label CONTAINS 'Friends still see this until it’s sent'")
        capture("still-seen")
    }

    /// Hidden after reports, a visit's line leads to somebody to write to.
    func testAHiddenVisitOffersToWrite() {
        opensSample(screen: "hiddenVisit")
        let line = any("sharing-hidden").firstMatch
        expect(line, "label CONTAINS 'Hidden after reports'")
        line.tap()
        XCTAssertTrue(app.buttons["hidden-support"].waitForExistence(timeout: 90))
        capture("hidden-visit")
    }

    /// When what is shared grows, it is asked about in one step. "Later" keeps everything and asks at the next start.
    func testTheAgreementIsAskedAgain() {
        opensSample(screen: "agreementAgain")
        tap(app.buttons["agree-later"])
        XCTAssertTrue(app.buttons["agree-later"].waitForNonExistence(timeout: 90))
        XCTAssertTrue(app.buttons.matching(identifier: "friend-photo").firstMatch.waitForExistence(timeout: 90))
        app.terminate()

        app.launch()
        XCTAssertTrue(app.buttons["agree-again"].waitForExistence(timeout: 90))
        capture("agreement-again")
        tap(app.buttons["agree-again"])
        XCTAssertTrue(app.buttons["agree-again"].waitForNonExistence(timeout: 90))
        XCTAssertTrue(app.buttons.matching(identifier: "friend-photo").firstMatch.waitForExistence(timeout: 90))
    }

    /// Where Apple couldn't be told, the last page says what is left to do.
    func testADeletedAccountThatAppleStillLists() {
        opensSample(screen: "deletedAtApple")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'remove Daijin under Apple Account'")).firstMatch.waitForExistence(timeout: 90))
        capture("deleted-at-apple")
    }

    /// After days without news one visit from before stands where the new ones end.
    func testQuietFriendsBringSomethingFromBefore() {
        app.launchArguments += ["-quietFriends", "1"]
        opensSample()
        let quiet = app.staticTexts["feed-quiet"]
        XCTAssertTrue(app.buttons.matching(identifier: "friend-photo").firstMatch.waitForExistence(timeout: 90))
        for _ in 0..<16 where !quiet.exists { app.swipeUp() }
        XCTAssertTrue(quiet.exists)
        XCTAssertTrue(quiet.label.contains("here "), quiet.label)
        expectNoAmount("quiet")
        capture("feed-quiet")
    }

    /// The scanner goes the way of an opened link, and says why it can't read.
    func testScanningACode() {
        opensSample(screen: "scan")
        // The Simulator has no camera to read codes with.
        XCTAssertTrue(any("scan-unsupported").firstMatch.waitForExistence(timeout: 90))
        capture("scan-unsupported")
        XCTAssertTrue(app.buttons["scan-photo"].exists)
        app.segmentedControls.buttons["My code"].tap()
        XCTAssertTrue(any("invite-code").firstMatch.waitForExistence(timeout: 90))
        app.terminate()

        app.launchArguments += ["-scanShows", "upi://pay?pa=shop@bank"]
        app.launch()
        XCTAssertTrue(app.staticTexts["That isn’t a Daijin code"].waitForExistence(timeout: 90))
        capture("scan-other")
        app.terminate()

        app.launchArguments[app.launchArguments.count - 1] = "refused"
        app.launch()
        XCTAssertTrue(app.buttons["Open Settings"].waitForExistence(timeout: 90))
        capture("scan-refused")
        app.terminate()

        // The sample's friends are made up, so there it only says that the invite waits.
        app.launchArguments[app.launchArguments.count - 1] = "daijin://add/nikhil"
        app.launch()
        XCTAssertTrue(app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS '@nikhil'")).firstMatch.waitForExistence(timeout: 90))
    }

    /// Turning earlier visits off says how many friends lose, and does nothing until that is confirmed.
    func testTakingEarlierVisitsBackIsAskedFirst() {
        opensSample()
        tap(app.buttons["friends-account"])
        let toggle = app.switches["account-earlier"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 90))
        XCTAssertEqual(toggle.value as? String, "1")
        toggle.switches.firstMatch.tap()
        XCTAssertTrue(app.buttons["Take back"].waitForExistence(timeout: 90))
        capture("take-back")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Take back '")).firstMatch.exists)
        confirm("Take back")
        expect(toggle, "value == '0'")
    }

    /// A build without a server has no Friends tab, even when that was the one asked for.
    func testWithoutAServerThereIsNoFriendsTab() {
        app.launchArguments += ["-startTab", "friends"]
        app.launch()
        app.startOwn()
        XCTAssertTrue(app.mapTab.waitForExistence(timeout: 90))
        XCTAssertTrue(app.hasInFront("Map"))
        XCTAssertFalse(app.tabBars.buttons["Friends"].exists)
        XCTAssertFalse(app.buttons["apple-sign-in"].exists)
    }

    /// A place's sheet says which friends have been there, also where the user
    /// hasn't, and a visit's page who sees it.
    func testAPlaceAndAVisitSayWhatFriendsHaveToDoWithThem() {
        opensPlace("Kaapi Kadai")
        let both = any("both-been-here").firstMatch
        // Pulled up by hand: a height asked for at launch is ignored on a slow simulator.
        XCTAssertTrue(app.staticTexts["place-visits"].waitForExistence(timeout: 90))
        app.staticTexts["place-name"].press(forDuration: 0.1, thenDragTo: app.buttons["map-search"])
        expect(both, "label CONTAINS 'You and Asha have both been here'")
        // Under the photos, which come first.
        reach(both)
        XCTAssertTrue(both.isHittable)
        capture("place-friends")
        let visit = app.buttons.matching(identifier: "place-visit").firstMatch
        reach(visit)
        visit.tap()
        XCTAssertTrue(app.buttons["visit-done"].waitForExistence(timeout: 90))
        expect(any("sharing").firstMatch, "label CONTAINS 'Friends see this'")
        capture("visit-friends")
        app.terminate()

        app.launchArguments = []
        opensPlace("Koramangala Cake Studio")
        expect(both, "label CONTAINS 'Meera has been here'")
        // The sheet is at its lowest here and made room for the line.
        XCTAssertTrue(both.isHittable)
        XCTAssertLessThan(both.frame.maxY, app.windows.firstMatch.frame.maxY)
        capture("place-friends-only")
    }

    /// Two friends' visits to one table are one thing in the feed, and each of them can be opened from it.
    func testATableIsShownOnce() {
        app.launchArguments += ["-friendsQuery", "Kabir"]
        opensSample(screen: "table")
        let people = any("table-people").matching(NSPredicate(format: "label CONTAINS 'Kabir and Meera'")).firstMatch
        XCTAssertTrue(people.waitForExistence(timeout: 90))
        capture("table")
        expectNoAmount("table")
        people.tap()
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Meera'")).firstMatch)
        XCTAssertTrue(app.staticTexts["person-name"].waitForExistence(timeout: 90))
        XCTAssertTrue(app.staticTexts["person-name"].label.hasPrefix("Meera"))
    }

    /// The user's own visit says who was at the same table, with their photo.
    func testAVisitSaysWhoWasAtTheSameTable() {
        opensPlace("Poonga Café")
        XCTAssertTrue(app.staticTexts["place-visits"].waitForExistence(timeout: 90))
        app.staticTexts["place-name"].press(forDuration: 0.1, thenDragTo: app.buttons["map-search"])
        let visit = app.buttons.matching(NSPredicate(format: "identifier == 'place-visit' AND label CONTAINS 'Pasta'")).firstMatch
        XCTAssertTrue(visit.waitForExistence(timeout: 90))
        reach(visit)
        visit.tap()
        let photo = any("same-table-photo").firstMatch
        _ = app.buttons["visit-done"].waitForExistence(timeout: 90)
        for _ in 0..<6 where !photo.exists { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(photo.waitForExistence(timeout: 90))
        XCTAssertTrue(app.staticTexts["same-table"].exists)
        reach(photo)
        capture("same-table")
        photo.tap()
        XCTAssertTrue(any("photo-lines").matching(NSPredicate(format: "label CONTAINS 'Asha'")).firstMatch.waitForExistence(timeout: 90))
    }

    /// Where both go back to, and what is new, one tap from the user's own list.
    func testWhatTwoPeopleHaveInCommon() {
        opensSample(screen: "common")
        let together = app.buttons["person-side-together"]
        XCTAssertTrue(together.waitForExistence(timeout: 90))
        expect(together, "isSelected == true")
        // Rows are built as they come on screen.
        for _ in 0..<10 where !any("person-both").firstMatch.exists { app.swipeUp(velocity: .slow) }
        let kaapi = any("person-both").matching(NSPredicate(format: "label CONTAINS 'Kaapi Kadai'")).firstMatch
        for _ in 0..<4 where !kaapi.exists { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(kaapi.exists)
        for _ in 0..<10 where !any("person-new").firstMatch.exists { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(any("person-new").firstMatch.exists)
        capture("common")
        let want = app.buttons.matching(identifier: "want").firstMatch
        reach(want)
        want.tap()
        expect(want, "value == 'Saved'")
    }

    /// A friend's page opens on their map. Its pages turn by their words and by a swipe,
    /// and a town leads to its own page. None of it has an amount.
    func testAFriendsPageHasAMapAndThreeSides() {
        opensSample(screen: "person")
        let journal = app.buttons["person-side-journal"], cities = app.buttons["person-side-cities"], together = app.buttons["person-side-together"]
        XCTAssertTrue(journal.waitForExistence(timeout: 90))
        XCTAssertTrue(journal.isSelected)
        expectNoAmount("person")

        cities.tap()
        expect(cities, "isSelected == true")
        let town = app.buttons.matching(identifier: "person-town").firstMatch
        XCTAssertTrue(town.waitForExistence(timeout: 90))
        capture("person-cities")
        expectNoAmount("cities")
        app.staticTexts["person-name"].swipeLeft()
        expect(together, "isSelected == true")
        // From the middle: from the edge a swipe is the way out of the page.
        let name = app.staticTexts["person-name"].coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
        name.withOffset(CGVector(dx: 110, dy: 0)).press(forDuration: 0.05, thenDragTo: name.withOffset(CGVector(dx: 320, dy: 0)))
        expect(cities, "isSelected == true")

        reach(town)
        town.tap()
        XCTAssertTrue(app.staticTexts["person-town-name"].waitForExistence(timeout: 90))
        expectNoAmount("town")
        capture("person-town")
        back()

        for _ in 0..<4 where !app.buttons["person-map"].isHittable { app.swipeDown() }
        // Clear of the picture on its lower edge.
        app.buttons["person-map"].coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5)).tap()
        let close = app.buttons["person-map-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 90))
        expectNoAmount("map")
        capture("person-map")
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 90))
    }

    /// Since the user last looked there is something new, and a stamp leads to a town
    /// whose unknown places are saved in one go.
    func testAFriendsPageHasTheNewsAndStampsOfTheirTowns() {
        opensSample(screen: "person")
        let news = app.buttons["person-news"]
        XCTAssertTrue(news.waitForExistence(timeout: 90))
        XCTAssertNotNil(news.label.range(of: #"^\d+ new since "#, options: .regularExpression), news.label)
        expectNoAmount("person news")
        let stamp = app.buttons.matching(identifier: "town-stamp").firstMatch
        XCTAssertTrue(stamp.waitForExistence(timeout: 90))
        capture("person-stamps")
        stamp.tap()
        XCTAssertTrue(app.staticTexts["person-town-name"].waitForExistence(timeout: 90))
        let save = app.buttons["person-town-save"]
        for _ in 0..<8 where !save.exists { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(save.waitForExistence(timeout: 90))
        reach(save)
        save.tap()
        expect(save, "label == 'All on your list'")
        capture("person-town-saved")
    }

    /// Days away are one spread, and open day by day.
    func testAFriendsTripOpensDayByDay() {
        opensSample(screen: "personTrip")
        XCTAssertTrue(app.staticTexts["person-trip-name"].waitForExistence(timeout: 90))
        for _ in 0..<4 where !any("person-trip-day").firstMatch.exists { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(any("person-trip-day").firstMatch.label.hasPrefix("Day 1"), any("person-trip-day").firstMatch.label)
        expectNoAmount("trip")
        capture("person-trip")
    }

    /// "Notify me" is one friend's own switch, and a muted friend has none.
    func testNotifyMeIsKeptForOneFriend() {
        opensSample(screen: "person")
        let bell = app.buttons["person-bell"]
        XCTAssertTrue(bell.waitForExistence(timeout: 90))
        // The news comes in above it and moves it down.
        XCTAssertTrue(app.buttons["person-news"].waitForExistence(timeout: 90))
        XCTAssertEqual(bell.value as? String, "Off")
        bell.tap()
        expect(bell, "value == 'On'")
        capture("bell")
        tap(app.buttons["person-menu"])
        tap(app.buttons["mute"])
        expect(bell, "isEnabled == false")
        XCTAssertEqual(bell.value as? String, "Off")
    }

    /// The user's own page is the one friends see: no pages about the two of them, and it is changed from there.
    func testTheOwnPageAsFriendsSeeIt() {
        opensSample()
        tap(app.buttons["friends-account"])
        tap(app.buttons["account-own"])
        XCTAssertTrue(app.staticTexts["person-name"].waitForExistence(timeout: 90))
        XCTAssertTrue(app.buttons["person-side-cities"].waitForExistence(timeout: 90))
        XCTAssertFalse(app.buttons["person-side-together"].exists)
        XCTAssertFalse(app.buttons["person-menu"].exists)
        expectNoAmount("own page")
        capture("own-page")
        tap(app.buttons["own-edit"])
        XCTAssertTrue(app.buttons["profile-save"].waitForExistence(timeout: 90))
    }

    /// What friends shared is found by a dish and by a name, on this iPhone.
    func testSearchingWhatFriendsShared() {
        opensSample()
        tap(app.buttons["friends-people"])
        tap(app.buttons["friends-search"])
        let dish = app.buttons.matching(identifier: "friend-search-dish").firstMatch
        XCTAssertTrue(dish.waitForExistence(timeout: 90))
        capture("friend-search")
        dish.tap()
        XCTAssertTrue(any("friend-search-found").firstMatch.waitForExistence(timeout: 90))
        expectNoAmount("friend search")
        capture("friend-search-found")
        let field = app.searchFields.firstMatch
        field.tap()
        field.typeText(delete(30) + "Asha")
        XCTAssertTrue(any("person").matching(NSPredicate(format: "label BEGINSWITH 'Asha Raman'")).firstMatch.waitForExistence(timeout: 90))
        field.typeText(delete(4) + "qqqq")
        XCTAssertTrue(any("friend-search-empty").firstMatch.waitForExistence(timeout: 90))
    }

    /// Muted, a friend's visits leave the feed and nobody else's do. Their page has them, and the way back.
    func testMutingAFriend() {
        opensSample()
        let menu = app.buttons.matching(NSPredicate(format: "identifier == 'person-menu' AND label == 'More about Asha'")).firstMatch
        tap(menu)
        tap(app.buttons["mute"])
        XCTAssertTrue(author("Asha Raman").waitForNonExistence(timeout: 90))
        XCTAssertTrue(app.buttons.matching(identifier: "friend-photo").firstMatch.exists)
        capture("muted")
        tap(app.buttons["friends-people"])
        let row = any("person").matching(NSPredicate(format: "label BEGINSWITH 'Asha Raman'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 90))
        row.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "person-photo").firstMatch.waitForExistence(timeout: 90))
        tap(app.buttons["person-unmute"])
        XCTAssertTrue(app.staticTexts["person-muted"].waitForNonExistence(timeout: 90))
        back()
        back()
        XCTAssertTrue(author("Asha Raman").waitForExistence(timeout: 90))
    }

    /// Under a photo, the friend's line opens their page and the place's line the map.
    func testTheLinesUnderAPhotoLeadOn() {
        opensSample()
        let photo = app.buttons.matching(identifier: "friend-photo").firstMatch, lines = any("photo-lines").firstMatch
        tap(photo)
        XCTAssertTrue(lines.waitForExistence(timeout: 90))
        XCTAssertTrue(app.buttons["photo-more"].exists)
        lines.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.65)).tap()
        XCTAssertTrue(app.staticTexts["person-name"].waitForExistence(timeout: 90))
        back()
        tap(photo)
        XCTAssertTrue(lines.waitForExistence(timeout: 90))
        lines.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.35)).tap()
        XCTAssertTrue(app.staticTexts["place-name"].waitForExistence(timeout: 90))
        XCTAssertTrue(app.hasInFront("Map"))
    }

    /// Off the user's own list, the friend's bookmark is empty again.
    func testLeavingTheListTakesTheWantBack() {
        opensSample()
        let want = app.buttons.matching(identifier: "want").element(boundBy: 1)
        XCTAssertTrue(want.waitForExistence(timeout: 90))
        reach(want)
        let place = want.label.replacingOccurrences(of: "Want to go to ", with: "")
        want.tap()
        expect(want, "value == 'Saved'")
        for _ in 0..<4 where !app.mapTab.exists { app.swipeDown() }
        app.mapTab.tap()
        tap(app.buttons["map-profile"])
        tap(any("profile-saved").firstMatch)
        let row = any("saved-place").matching(NSPredicate(format: "label BEGINSWITH %@", place)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 90))
        row.swipeLeft()
        tap(app.buttons["Remove"])
        XCTAssertTrue(row.waitForNonExistence(timeout: 90))
        back()
        tap(app.buttons["Done"])
        app.tabBars.buttons["Friends"].firstMatch.tap()
        expect(want, "value == 'Not saved'")
    }

    /// A visit deleted from Activity can be brought back there.
    func testAVisitDeletedFromActivityCanBeUndone() {
        opensSample(screen: "activity")
        tap(any("activity").matching(NSPredicate(format: "label BEGINSWITH 'Kabir wants to go to'")).firstMatch)
        XCTAssertTrue(app.buttons["visit-done"].waitForExistence(timeout: 90))
        tap(app.buttons["visit-more"])
        tap(app.menuItem("Delete visit"))
        let undo = app.buttons["undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 90))
        XCTAssertTrue(app.hasInFront("Friends"))
        capture("activity-undo")
        undo.tap()
        XCTAssertTrue(undo.waitForNonExistence(timeout: 90))
    }

    /// What is new says so until the feed is left, and under it nothing is missing.
    func testTheFeedSaysWhatIsNew() {
        opensSample()
        let new = app.buttons.matching(NSPredicate(format: "identifier IN {'visit-author', 'table-people'} AND value == 'New'")).firstMatch
        XCTAssertTrue(new.waitForExistence(timeout: 90))
        capture("feed-new")
        for _ in 0..<14 where !any("caught-up").firstMatch.exists { app.swipeUp() }
        XCTAssertTrue(any("caught-up").firstMatch.exists)
        capture("feed-caught-up")
    }

    /// Before the first friend the feed is the code and one way to send it.
    func testTheFirstEveningBeginsWithAnInvite() {
        opensSample(screen: "alone")
        XCTAssertTrue(app.buttons["invite-share"].waitForExistence(timeout: 90))
        XCTAssertTrue(any("invite-code").firstMatch.waitForExistence(timeout: 90))
        capture("alone")
        tap(app.buttons["find-friends"])
        tap(app.buttons["invite"])
        XCTAssertTrue(app.segmentedControls.buttons["Scan"].waitForExistence(timeout: 90))
        capture("add-friend")
    }

    // MARK: - Helpers

    /// Into the running app: `app.open` starts it anew, and the pretend server with it.
    private func openLink(_ link: String) {
        XCUIDevice.shared.system.open(URL(string: link)!)
        let ask = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Open"]
        if ask.waitForExistence(timeout: 3) { ask.tap() }
    }

    /// From the account: all visits from before joining that friends could see, which are two.
    private func pickEarlierVisits(line: UInt = #line) {
        let row = app.buttons["account-pick-earlier"]
        XCTAssertTrue(row.waitForExistence(timeout: 90), line: line)
        reach(row)
        row.tap()
        let visits = app.buttons.matching(identifier: "earlier-visit")
        XCTAssertTrue(visits.firstMatch.waitForExistence(timeout: 90), line: line)
        XCTAssertFalse(app.buttons["earlier-share"].isEnabled, line: line)
        tap(app.buttons["earlier-all"], line: line)
        capture("earlier-visits")
        tap(app.buttons["earlier-share"], line: line)
        // One of the two is from today.
        XCTAssertTrue(app.staticTexts["Friends see them within two hours"].waitForExistence(timeout: 90), line: line)
        tap(app.buttons["earlier-done"], line: line)
    }

    private func expectSaved(_ place: String, _ isSaved: Bool, line: UInt = #line) {
        // The tab bar folds away while the page is scrolled down.
        for _ in 0..<4 where !app.mapTab.exists { app.swipeDown() }
        app.mapTab.tap()
        tap(app.buttons["map-profile"], line: line)
        tap(any("profile-saved").firstMatch, line: line)
        let row = any("saved-place").matching(NSPredicate(format: "label BEGINSWITH %@", place)).firstMatch
        XCTAssertTrue(any("saved-place").firstMatch.waitForExistence(timeout: 90), line: line)
        XCTAssertEqual(row.waitForExistence(timeout: 5), isSaved, place, line: line)
        back()
        tap(app.buttons["Done"], line: line)
    }

    private func opensSample(screen: String? = nil) {
        app.launchEnvironment["DAIJIN_OPEN_SAMPLE"] = "1"
        app.launchArguments += ["-startTab", "friends"]
        if let screen { app.launchArguments += ["-friendsScreen", screen] }
        app.launch()
    }

    private func opensPlace(_ name: String) {
        app.launchEnvironment["DAIJIN_OPEN_SAMPLE"] = "1"
        app.launchArguments += ["-startTab", "map", "-mapPlace", name]
        app.launch()
        XCTAssertTrue(app.staticTexts["place-name"].waitForExistence(timeout: 90))
    }

    private func any(_ identifier: String) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: identifier)
    }

    private func week(_ title: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "identifier == 'feed-week' AND label == %@", title)).firstMatch
    }

    private func author(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == 'visit-author' AND label == %@", name)).firstMatch
    }

    private func own(_ note: String) -> XCUIElement {
        any("own-share").matching(NSPredicate(format: "label CONTAINS %@", note)).firstMatch
    }

    private func expectNoAmount(_ screen: String, line: UInt = #line) {
        let amounts = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '₹'"))
        XCTAssertEqual(amounts.count, 0, "An amount on \(screen)", line: line)
    }

    /// The journal is another file: its count is what it was.
    private func expectJournal(_ count: String, line: UInt = #line) {
        app.mapTab.tap()
        tap(app.buttons["map-profile"], line: line)
        expect(any("profile-header").firstMatch, "label CONTAINS '\(count)'", line: line)
        tap(app.buttons["Done"], line: line)
    }

    private func expect(_ element: XCUIElement, _ format: String, line: UInt = #line) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: format), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 60), .completed, "\(element.exists ? element.label : "missing"): \(format)", line: line)
    }

    /// The answer in a confirmation, which has the same words as the row behind it.
    private func confirm(_ title: String, line: UInt = #line) {
        let sheet = app.sheets.buttons[title].firstMatch
        if sheet.waitForExistence(timeout: 5) { return sheet.tap() }
        let all = app.buttons.matching(NSPredicate(format: "label == %@", title))
        XCTAssertGreaterThan(all.count, 0, "No answer \(title)", line: line)
        all.element(boundBy: all.count - 1).tap()
    }

    private func reach(_ element: XCUIElement) {
        for _ in 0..<6 where !element.isHittable || element.frame.maxY > app.frame.maxY - 120 { app.swipeUp(velocity: .slow) }
    }

    private func back() { app.navigationBars.buttons.firstMatch.tap() }

    private func delete(_ count: Int) -> String { String(repeating: XCUIKeyboardKey.delete.rawValue, count: count) }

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
