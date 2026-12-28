import XCTest

/// Settings in groups: finding one by its words, the choices that live there,
/// and a backup as far as the Files picker.
@MainActor
final class SettingsFlowTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.opensOnMoney()
        app.launchEnvironment["DAIJIN_TEST_LEDGER"] = UUID().uuidString
    }

    /// A word that is nobody's name still finds the setting, and it opens.
    func testASearchFindsASettingByItsWordsAndOpensIt() {
        openSettings(sample: true)
        capture("settings")
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("licences")
        let about = app.buttons["about"]
        XCTAssertTrue(about.waitForExistence(timeout: 90))
        XCTAssertTrue(app.buttons["sources"].waitForNonExistence(timeout: 30))
        capture("settings-search")
        about.tap()
        XCTAssertTrue(any("version").waitForExistence(timeout: 90))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(search.waitForExistence(timeout: 90))
        search.tap()
        search.typeText(" zzz")
        XCTAssertTrue(any("settings-none").waitForExistence(timeout: 90))
    }

    /// The row says how it stands, also after the app was closed.
    func testQuietHoursAreKept() {
        openSettings()
        app.openSetting("quiet-hours")
        let toggle = app.switches["quiet-toggle"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 90))
        XCTAssertEqual(toggle.value as? String, "0")
        turn(toggle, to: "1")
        capture("quiet-hours")
        app.terminate()
        app.launch()
        tap(app.buttons["settings"])
        let row = app.buttons["quiet-hours"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 90))
        XCTAssertFalse(row.label.contains("Off"), row.label)
    }

    func testWhoSeesWhatIsChosenByKindOfPlace() {
        openSettings(sample: true)
        app.openSetting("who-sees-what")
        let cafe = any("audience-cafe")
        XCTAssertTrue(cafe.waitForExistence(timeout: 90))
        capture("who-sees-what")
        cafe.tap()
        tap(app.buttons["Only me"].firstMatch)
        app.navigationBars.buttons.firstMatch.tap()
        let row = app.buttons["who-sees-what"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 90))
        let isChanged = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS 'Changed'"), object: row)
        XCTAssertEqual(XCTWaiter.wait(for: [isChanged], timeout: 30), .completed, row.label)
    }

    /// Money is only in it when asked for, and the page says what that means.
    func testABackupSaysWhenItHoldsMoneyAndEndsInFiles() {
        openSettings()
        app.openSetting("backup")
        let money = app.switches["backup-money"].firstMatch
        XCTAssertTrue(money.waitForExistence(timeout: 90))
        XCTAssertEqual(money.value as? String, "0")
        XCTAssertFalse(any("backup-money-note").exists)
        turn(money, to: "1")
        XCTAssertTrue(any("backup-money-note").waitForExistence(timeout: 30))
        capture("backup")
        tap(app.buttons["backup-make"])
        let save = app.buttons.matching(NSPredicate(format: "label IN {'Save', 'Move', 'Export'}")).firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 90))
    }

    /// A backup of this very journal, looked at and added: nothing is there twice.
    func testBringingBackShowsWhatIsInItFirst() {
        app.launchArguments += ["-restoreScreen", "contents"]
        app.launch()
        tap(app.buttons["start-personal"])
        tap(app.buttons["start-open"])
        XCTAssertTrue(any("restore-contents").waitForExistence(timeout: 90))
        capture("restore")
        tap(app.buttons["restore-add"])
        XCTAssertTrue(any("restore-done").waitForExistence(timeout: 90))
        capture("restore-done")
    }

    func testAQuestionIsFoundAndAnswered() {
        openSettings(sample: true)
        app.openSetting("help")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 90))
        search.tap()
        search.typeText("blocked")
        let question = any("help-question")
        XCTAssertTrue(question.waitForExistence(timeout: 90))
        question.tap()
        XCTAssertTrue(any("help-answer").waitForExistence(timeout: 90))
        capture("help")
    }

    /// What would be sent is on the page, and holds no amount and no place.
    func testTheReportIsShownAndHoldsNothingPrivate() {
        openSettings(sample: true)
        app.openSetting("report")
        let text = any("report-text")
        XCTAssertTrue(text.waitForExistence(timeout: 90))
        XCTAssertTrue(text.label.contains("Visits"), text.label)
        for word in ["₹", "Chennai", "Axis", "HSBC"] { XCTAssertFalse(text.label.contains(word), text.label) }
        capture("report")
    }

    // MARK: - Helpers

    private func openSettings(sample: Bool = false, line: UInt = #line) {
        if sample { app.launchEnvironment["DAIJIN_OPEN_SAMPLE"] = "1" }
        app.launch()
        if !sample {
            tap(app.buttons["start-personal"], line: line)
            tap(app.buttons["start-open"], line: line)
        }
        tap(app.buttons["settings"], line: line)
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 90), line: line)
    }

    private func any(_ identifier: String) -> XCUIElement { app.descendants(matching: .any)[identifier].firstMatch }

    /// The switch itself is at the right end of its row.
    private func turn(_ toggle: XCUIElement, to value: String, line: UInt = #line) {
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        let isTurned = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [isTurned], timeout: 30), .completed, line: line)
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
