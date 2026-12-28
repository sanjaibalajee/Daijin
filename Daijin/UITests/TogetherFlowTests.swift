import XCTest

/// Plans, left notes, replies and favourites, with the sample's friends. They
/// answer by themselves after a few seconds. Nobody in here is real.
@MainActor
final class TogetherFlowTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["DAIJIN_TEST_LEDGER"] = UUID().uuidString
    }

    /// Both want to go somewhere: the friend and the place are chosen, one tap
    /// asks, and the friend's In comes to the plan's page.
    func testAskingAFriendAndTheirAnswer() {
        opensSample(screen: "planNew")
        let ask = app.buttons["plan-ask"]
        XCTAssertTrue(ask.waitForExistence(timeout: 90))
        XCTAssertEqual(ask.label, "Ask Asha")
        XCTAssertTrue(any("plan-where").firstMatch.exists)
        capture("plan-new")
        ask.tap()

        // Asked, and then in.
        XCTAssertTrue(any("plan-in-people").firstMatch.waitForExistence(timeout: 90))
        expect(any("plan-in-people").firstMatch, "label CONTAINS 'Asha'")
        XCTAssertTrue(app.buttons["plan-directions"].exists)
        XCTAssertTrue(app.buttons["plan-calendar"].exists)
        expectNoAmount("plan")
        capture("plan-answered")

        tap(app.buttons["plan-share"])
        XCTAssertTrue(app.buttons["plan-send-picture"].waitForExistence(timeout: 90))
        XCTAssertTrue(app.buttons["plan-send-text"].exists)
        // Nobody else learns who was asked.
        XCTAssertFalse(any("plan-picture").firstMatch.label.contains("Asha"))
        capture("plan-share")
    }

    /// Another meal changes what the page says, and a second place can be added.
    func testAnotherTimeAndAnotherPlace() {
        opensSample(screen: "planNew")
        let title = app.staticTexts["plan-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 90))
        tap(app.buttons["plan-when"])
        tap(app.buttons.matching(NSPredicate(format: "identifier == 'plan-meal' AND label == 'Breakfast'")).firstMatch)
        expect(title, "label BEGINSWITH 'Breakfast'")
        tap(app.buttons["plan-when"])

        tap(app.buttons["plan-another"])
        let idea = app.buttons.matching(identifier: "plan-idea").firstMatch
        XCTAssertTrue(idea.waitForExistence(timeout: 90))
        reach(idea)
        idea.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "plan-remove-place").element(boundBy: 1).waitForExistence(timeout: 90))
        capture("plan-two-places")
    }

    /// A friend's plan: In, a vote, and Can't, each of which can be changed.
    func testAnsweringAPlan() {
        opensSample(screen: "plan")
        let yes = app.buttons["plan-in"], no = app.buttons["plan-out"]
        XCTAssertTrue(yes.waitForExistence(timeout: 90))
        capture("plan-asked")
        yes.tap()
        expect(yes, "selected == true")
        expect(any("plan-in-people").firstMatch, "label BEGINSWITH 'You'")

        let vote = app.buttons.matching(identifier: "plan-vote").firstMatch
        reach(vote)
        vote.tap()
        expect(vote, "selected == true")
        no.tap()
        expect(no, "selected == true")
        expect(any("plan-out-people").firstMatch, "label BEGINSWITH 'You'")
        capture("plan-cannot")
    }

    /// On its own day a plan takes a line with one tap, or in one's own words. A
    /// friend answers, and one's own can be taken back.
    func testALineOnAPlanIsAnsweredAndTakenBack() {
        opensSample(screen: "planToday")
        expect(any("plan-in-people").firstMatch, "label CONTAINS 'Asha'")
        let onMyWay = app.buttons.matching(NSPredicate(format: "identifier == 'plan-quick' AND label == 'On my way'")).firstMatch
        tap(onMyWay)
        XCTAssertTrue(any("plan-line-mine").matching(NSPredicate(format: "label CONTAINS 'On my way'")).firstMatch.waitForExistence(timeout: 90))
        XCTAssertTrue(onMyWay.waitForNonExistence(timeout: 90))
        XCTAssertTrue(any("plan-line-theirs").firstMatch.waitForExistence(timeout: 90), "Nobody wrote back")

        let field = any("plan-line-text").firstMatch
        field.tap()
        field.typeText("Save me a seat")
        tap(app.buttons["plan-line-send"])
        let mine = any("plan-line-mine").matching(NSPredicate(format: "label CONTAINS 'Save me a seat'")).firstMatch
        XCTAssertTrue(mine.waitForExistence(timeout: 90))
        expectNoAmount("plan with lines")
        capture("plan-lines")
        mine.press(forDuration: 1)
        tap(app.buttons["plan-line-delete"])
        XCTAssertTrue(mine.waitForNonExistence(timeout: 90))
    }

    /// A line the server won't take stays with the user, who can do away with it.
    func testALineThatWasNotAccepted() {
        opensSample(screen: "planRefused")
        let delete = app.buttons["plan-line-not-sent-delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 90))
        XCTAssertTrue(app.buttons["plan-line-retry"].exists)
        reach(delete)
        capture("plan-line-refused")
        delete.tap()
        XCTAssertTrue(delete.waitForNonExistence(timeout: 90))
    }

    /// Whoever made the plan sees who left, and asks them once more.
    func testWhoLeftIsAskedAgain() {
        opensSample(screen: "planLeft")
        let left = any("plan-left").firstMatch
        XCTAssertTrue(left.waitForExistence(timeout: 90))
        XCTAssertEqual(left.label, "Asha left")
        capture("plan-left")
        tap(app.buttons["plan-ask-again"])
        XCTAssertTrue(left.waitForNonExistence(timeout: 90))
        expect(any("plan-in-people").firstMatch, "label CONTAINS 'Asha'")
    }

    /// A settled plan moves to another time, and the page says before the tap that everybody is asked again.
    func testASettledPlanCanBeMoved() {
        opensSample(screen: "planSettled")
        tap(app.buttons["plan-menu"])
        tap(app.buttons["plan-change"])
        let ask = app.buttons["plan-ask"]
        XCTAssertTrue(ask.waitForExistence(timeout: 90))
        XCTAssertEqual(ask.label, "Save")
        XCTAssertFalse(ask.isEnabled)
        XCTAssertFalse(any("plan-asks-again").firstMatch.exists)
        tap(app.buttons["plan-when"])
        tap(app.buttons.matching(NSPredicate(format: "identifier == 'plan-meal' AND label == 'Breakfast'")).firstMatch)
        XCTAssertTrue(any("plan-asks-again").firstMatch.waitForExistence(timeout: 90))
        expect(ask, "label == 'Ask again'")
        capture("plan-move")
        ask.tap()
        XCTAssertTrue(ask.waitForNonExistence(timeout: 90))
        expect(app.staticTexts["plan-title"], "label BEGINSWITH 'Breakfast'")
    }

    /// A friend moved the plan after the user's In, so it asks once more.
    func testAMovedPlanAsksItsGuestsAgain() {
        opensSample(screen: "planMoved")
        let moved = any("plan-moved").firstMatch
        XCTAssertTrue(moved.waitForExistence(timeout: 90))
        capture("plan-moved")
        tap(app.buttons["plan-in"])
        XCTAssertTrue(moved.waitForNonExistence(timeout: 90))
    }

    /// Nothing new for days: the round begins with somewhere a friend has been, and a plan is a tap away.
    func testAQuietDayLooksBack() {
        app.launchArguments += ["-quietFriends", "1"]
        opensSample(tab: "map")
        tap(app.buttons["note-strip"])
        XCTAssertTrue(any("note-words").firstMatch.waitForExistence(timeout: 90))
        tap(app.buttons["together-close"])
        tap(app.buttons["round-strip"])
        let earlier = app.buttons["round-earlier"]
        XCTAssertTrue(earlier.waitForExistence(timeout: 90))
        XCTAssertTrue(earlier.label.contains(" here "), earlier.label)
        expectNoAmount("quiet day")
        capture("round-quiet")
        tap(app.buttons["round-plan"])
        XCTAssertTrue(app.buttons["plan-ask"].waitForExistence(timeout: 90))
    }

    /// The rows above the feed are two at most, and "Plans and notes" has the rest.
    func testTheFeedStaysAFeed() {
        opensSample()
        XCTAssertTrue(app.buttons["feed-requests"].waitForExistence(timeout: 90))
        let rows = app.buttons.matching(NSPredicate(format: "identifier IN {'feed-requests', 'feed-plan', 'feed-note', 'feed-want'}"))
        XCTAssertLessThanOrEqual(rows.count, 2)
        capture("feed")
        tap(app.buttons["feed-together"])
        XCTAssertTrue(app.buttons.matching(identifier: "plan-row").firstMatch.waitForExistence(timeout: 90))
        // Kabir wrote on the one the user is going to.
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'plan-row' AND label CONTAINS 'Kabir wrote'")).firstMatch.exists)
        XCTAssertTrue(app.buttons.matching(identifier: "note-row").firstMatch.exists)
        expectNoAmount("plans and notes")
        capture("plans-and-notes")
    }

    /// Sealed, a note has no words anywhere. Opened, they come by themselves.
    func testASealedNoteKeepsItsWords() {
        opensSample(screen: "note")
        XCTAssertTrue(app.buttons["note-person"].waitForExistence(timeout: 90))
        XCTAssertFalse(any("note-words").firstMatch.waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["note-thank"].exists)
        capture("note-sealed")
    }

    func testANoteOpensAndIsThankedFor() {
        opensSample(screen: "noteOpen")
        XCTAssertTrue(any("note-words").firstMatch.waitForExistence(timeout: 90))
        capture("note-open")
        tap(app.buttons["note-thank"])
        XCTAssertTrue(any("note-thanked").firstMatch.waitForExistence(timeout: 90))
    }

    /// One friend, one line. The writer then sees that it is there, and nothing more.
    func testLeavingANote() {
        opensSample(screen: "noteNew")
        let circle = app.buttons.matching(identifier: "friend-circle").firstMatch
        XCTAssertTrue(circle.waitForExistence(timeout: 90))
        XCTAssertTrue(any("note-how").firstMatch.exists)
        circle.tap()
        let field = any("note-text").firstMatch
        field.tap()
        field.typeText("Ask for the corner table")
        tap(app.buttons["note-leave"])
        tap(app.buttons["note-done"])

        tap(app.buttons["feed-together"])
        let row = app.buttons.matching(identifier: "note-left-row").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 90))
        reach(row)
        XCTAssertTrue(row.label.contains("Left there"), row.label)
    }

    /// A line to a friend about their visit, and theirs back.
    func testAReplyIsAnswered() {
        opensSample(screen: "reply")
        let theirs = any("reply-theirs")
        XCTAssertTrue(theirs.firstMatch.waitForExistence(timeout: 90))
        let before = theirs.count
        let field = any("reply-text").firstMatch
        field.tap()
        field.typeText("Take me along")
        tap(app.buttons["reply-send"])
        let mine = any("reply-mine").matching(NSPredicate(format: "label CONTAINS 'Take me along'")).firstMatch
        XCTAssertTrue(mine.waitForExistence(timeout: 90))
        XCTAssertTrue(theirs.element(boundBy: before).waitForExistence(timeout: 90), "Nobody wrote back")
        capture("reply")
    }

    /// What somebody wrote can be copied, theirs and one's own.
    func testAReplyCanBeCopied() {
        opensSample(screen: "reply")
        let theirs = any("reply-theirs").firstMatch
        XCTAssertTrue(theirs.waitForExistence(timeout: 90))
        theirs.press(forDuration: 1)
        let copy = app.buttons["reply-copy"]
        XCTAssertTrue(copy.waitForExistence(timeout: 90))
        capture("reply-menu")
        copy.tap()
        XCTAssertTrue(copy.waitForNonExistence(timeout: 90))
    }

    /// One comes off and another goes on, and the account shows them.
    func testChoosingFavourites() {
        opensSample(screen: "favourites")
        let remove = app.buttons.matching(identifier: "favourite-remove").firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 90))
        remove.tap()
        tap(app.buttons.matching(identifier: "favourite-place").firstMatch)
        capture("favourites")
        tap(app.buttons["favourites-save"])
        tap(app.buttons["friends-account"])
        XCTAssertTrue(app.buttons.matching(identifier: "favourite").firstMatch.waitForExistence(timeout: 90))
        capture("account")
    }

    /// The map leads to a note that opened, and is quiet about it afterwards.
    func testTheMapLeadsToAnOpenedNote() {
        opensSample(tab: "map")
        let strip = app.buttons["note-strip"]
        XCTAssertTrue(strip.waitForExistence(timeout: 90))
        capture("map-note")
        strip.tap()
        XCTAssertTrue(any("note-words").firstMatch.waitForExistence(timeout: 90))
        tap(app.buttons["together-close"])
        XCTAssertTrue(strip.waitForNonExistence(timeout: 90))
    }

    // MARK: - Getting around

    private func opensSample(screen: String? = nil, tab: String = "friends") {
        app.launchEnvironment["DAIJIN_OPEN_SAMPLE"] = "1"
        app.launchArguments += ["-startTab", tab]
        if let screen { app.launchArguments += ["-friendsScreen", screen] }
        app.launch()
    }

    private func any(_ identifier: String) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: identifier)
    }

    private func expect(_ element: XCUIElement, _ format: String, line: UInt = #line) {
        let seen = expectation(for: NSPredicate(format: format), evaluatedWith: element)
        XCTAssertEqual(XCTWaiter.wait(for: [seen], timeout: 90), .completed, "\(element) isn't \(format)", line: line)
    }

    private func expectNoAmount(_ screen: String, line: UInt = #line) {
        let amounts = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '₹'"))
        XCTAssertEqual(amounts.count, 0, "An amount on \(screen)", line: line)
    }

    private func reach(_ element: XCUIElement) {
        for _ in 0..<6 where !element.isHittable || element.frame.maxY > app.frame.maxY - 120 { app.swipeUp(velocity: .slow) }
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
