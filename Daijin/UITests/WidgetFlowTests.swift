import XCTest

/// The widget's page and the privacy page in Settings, what a tap on the widget
/// opens, and the line under a stamp. The widget itself belongs to the Home
/// Screen, so its rule is tested in the core.
@MainActor
final class WidgetFlowTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["DAIJIN_TEST_LEDGER"] = UUID().uuidString
    }

    /// The widget as it would look, and what stays and goes. Neither page has an amount.
    func testSettingsShowTheWidgetAndSayWhatIsPrivate() {
        app.launchEnvironment["DAIJIN_OPEN_SAMPLE"] = "1"
        app.launch()
        // By way of the profile: the map behind it has no amounts to count.
        tap(app.buttons["map-profile"])
        tap(row("profile-settings"))
        app.openSetting("widget")
        XCTAssertTrue(app.navigationBars["Widget"].waitForExistence(timeout: 90))
        XCTAssertTrue(any("widget-small").waitForExistence(timeout: 90))
        XCTAssertTrue(any("widget-medium").exists)
        expectNoAmount()
        capture("widget")
        let choose = any("widget-choose")
        for _ in 0..<6 where !(choose.exists && choose.isHittable) { app.swipeUp() }
        XCTAssertTrue(choose.exists)
        app.navigationBars.buttons.firstMatch.tap()

        app.openSetting("privacy")
        XCTAssertTrue(app.navigationBars["Privacy"].waitForExistence(timeout: 90))
        capture("privacy")
        tap(row("what-leaves"))
        XCTAssertTrue(app.staticTexts["On this iPhone"].waitForExistence(timeout: 90))
        let lines = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'what you write on them'")).firstMatch
        for _ in 0..<6 where !lines.exists { app.swipeUp() }
        XCTAssertTrue(lines.exists)
        expectNoAmount()
        capture("what-leaves")
    }

    /// With nothing new and nothing else to show, the widget looks back at a friend's visit.
    func testTheWidgetLooksBackOnAQuietDay() {
        app.launchEnvironment["DAIJIN_OPEN_SAMPLE"] = "1"
        app.launchArguments += ["-quietFriends", "1"]
        app.launch()
        tap(app.buttons["map-profile"])
        tap(row("profile-settings"))
        app.openSetting("widget")
        let face = any("widget-medium")
        XCTAssertTrue(face.waitForExistence(timeout: 90))
        let looksBack = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS '’s photo'"), object: face)
        XCTAssertEqual(XCTWaiter.wait(for: [looksBack], timeout: 60), .completed, face.label)
        expectNoAmount()
        capture("widget-quiet")
    }

    /// Today's pick on the widget opens that place on the map, over whatever
    /// else was open.
    func testATapOnThePickOpensItsPlace() {
        app.launchEnvironment["DAIJIN_FAKE_LOCATION"] = "13.033574,80.255295"
        app.launch()
        app.startOwn()
        tap(app.buttons["map-profile"])
        XCTAssertTrue(any("profile-header").waitForExistence(timeout: 90))
        app.open(URL(string: "daijin://pick/seed.che_0011")!)
        let name = app.staticTexts["place-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 90))
        XCTAssertEqual(name.label, "Pumpkin Tales")
        XCTAssertFalse(any("profile-header").exists)
        capture("pick")
    }

    /// One more line under a stamp, when there is something to say.
    func testAStampHasALineForAFact() {
        app.launchArguments += ["-captureState", "stamp", "-captureFact", "First time in Indiranagar"]
        app.launchEnvironment["DAIJIN_OPEN_SAMPLE"] = "1"
        app.launch()
        let stamp = any("stamp-earned")
        XCTAssertTrue(stamp.waitForExistence(timeout: 90))
        XCTAssertTrue(stamp.label.hasSuffix("First time in Indiranagar"), stamp.label)
        capture("stamp-fact")
    }

    // MARK: - Helpers

    private func any(_ identifier: String) -> XCUIElement { app.descendants(matching: .any)[identifier].firstMatch }

    /// A row further down, which a list only makes once it is near.
    private func row(_ identifier: String) -> XCUIElement {
        let row = app.buttons[identifier]
        _ = row.waitForExistence(timeout: 5)
        for _ in 0..<8 where !(row.exists && row.isHittable) { app.swipeUp() }
        return row
    }

    private func expectNoAmount(line: UInt = #line) {
        let amounts = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '₹'"))
        XCTAssertEqual(amounts.count, 0, "An amount is on this page", line: line)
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
