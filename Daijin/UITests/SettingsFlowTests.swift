import XCTest

/// Settings: finding one by its words, the choices that live there, a backup as
/// far as the Files picker, and Money locked and put away.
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
        XCTAssertTrue(app.buttons["money"].waitForNonExistence(timeout: 30))
        capture("settings-search")
        about.tap()
        XCTAssertTrue(any("version").waitForExistence(timeout: 90))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(search.waitForExistence(timeout: 90))
        search.tap()
        search.typeText(" zzz")
        XCTAssertTrue(any("settings-none").waitForExistence(timeout: 90))
    }

    /// On from the start, and off for good once the user says so.
    func testQuietHoursAreKept() {
        openSettings()
        app.openSetting("quiet-hours")
        let toggle = app.switches["quiet-toggle"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 90))
        XCTAssertEqual(toggle.value as? String, "1")
        XCTAssertTrue(any("quiet-start").exists)
        capture("quiet-hours")
        turn(toggle, to: "0")
        app.terminate()
        app.launch()
        app.openSettings()
        app.openSetting("quiet-hours")
        XCTAssertTrue(toggle.waitForExistence(timeout: 90))
        XCTAssertEqual(toggle.value as? String, "0")
        XCTAssertFalse(any("quiet-start").exists)
    }

    func testWhoSeesWhatIsChosenByKindOfPlace() {
        openSettings(sample: true)
        app.openSetting("who-sees-what")
        tap(any("audience-kinds"))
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

    /// A password comes with it, typed twice, unless the user doesn't want one.
    func testABackupHasAPasswordAndEndsInFiles() {
        openSettings()
        app.openSetting("backup")
        capture("backup")
        tap(app.buttons["backup-start"])
        let money = app.switches["backup-money"].firstMatch
        XCTAssertTrue(money.waitForExistence(timeout: 90))
        turn(money, to: money.value as? String == "1" ? "0" : "1")
        let password = app.switches["backup-password-toggle"].firstMatch
        XCTAssertEqual(password.value as? String, "1")
        XCTAssertFalse(app.buttons["backup-make"].isEnabled)
        capture("backup-make")
        turn(password, to: "0")
        XCTAssertTrue(any("backup-password-note").label.contains("Anyone"), any("backup-password-note").label)
        tap(app.buttons["backup-make"])
        let save = app.buttons.matching(NSPredicate(format: "label IN {'Save', 'Move', 'Export'}")).firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 90))
    }

    /// A backup of this very journal, looked at and added: nothing is there twice.
    func testBringingBackShowsWhatIsInItFirst() {
        app.launchArguments += ["-restoreScreen", "contents"]
        app.launch()
        app.startOwn()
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
        tap(any("report-facts"))
        let text = any("report-text")
        XCTAssertTrue(text.waitForExistence(timeout: 90))
        XCTAssertTrue(text.label.contains("Visits"), text.label)
        for word in ["₹", "Chennai", "Axis", "HSBC"] { XCTAssertFalse(text.label.contains(word), text.label) }
        capture("report")
    }

    /// Locked, its pages wait for the user. Put away, the tab is gone until it is switched on again.
    func testMoneyIsLockedAndPutAway() {
        app.launchEnvironment["DAIJIN_FAKE_LOCK"] = "yes"
        openSettings()
        app.openSetting("money")
        turn(app.switches["money-lock-toggle"].firstMatch, to: "1")
        capture("settings-money")
        app.terminate()
        app.launch()
        XCTAssertTrue(any("money-locked").waitForExistence(timeout: 90))
        tap(app.buttons["unlock-money"])
        app.openSettings()
        app.openSetting("money")
        let shows = app.switches["show-money-toggle"].firstMatch
        for _ in 0..<6 where !(shows.exists && shows.isHittable) { app.swipeUp(velocity: .slow) }
        shows.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        tap(app.buttons["Put away"])
        XCTAssertTrue(app.moneyTab.waitForNonExistence(timeout: 90))
    }

    /// Whoever may not see Money may not erase it.
    func testErasingAsksWhereMoneyIsLocked() {
        lockMoney()
        app.terminate()
        app.launchEnvironment["DAIJIN_FAKE_LOCK"] = "no"
        app.launch()
        XCTAssertTrue(any("money-locked").waitForExistence(timeout: 90))
        eraseEverything()
        XCTAssertTrue(any("erase-lock-message").waitForExistence(timeout: 90))
        capture("erase-locked")
        app.terminate()
        app.launchEnvironment["DAIJIN_FAKE_LOCK"] = "yes"
        app.launch()
        // Refused, nothing is gone.
        XCTAssertTrue(any("money-locked").waitForExistence(timeout: 90))
        eraseEverything()
        XCTAssertTrue(app.buttons["start-personal"].waitForExistence(timeout: 90))
    }

    /// Money locks after a minute away, and a page half filled in doesn't stay over the lock.
    func testNoSheetStaysOpenOverTheLock() {
        lockMoney()
        tap(app.navigationBars.buttons["Done"].firstMatch)
        tap(app.buttons["add-entry"])
        let amount = app.textFields["amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 90))
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 63)
        app.activate()
        XCTAssertTrue(any("money-locked").waitForExistence(timeout: 90))
        XCTAssertTrue(app.buttons["save-entry"].waitForNonExistence(timeout: 90))
        capture("locked-without-a-sheet")
        // The page under the sheet, not the sheet itself.
        XCTAssertTrue(app.buttons["settings"].isHittable)
        tap(app.buttons["unlock-money"])
        XCTAssertTrue(app.buttons["add-entry"].waitForExistence(timeout: 90))
        XCTAssertFalse(amount.exists)
    }

    // MARK: - Helpers

    /// Leaves Settings open at the page about Money.
    private func lockMoney() {
        app.launchEnvironment["DAIJIN_FAKE_LOCK"] = "yes"
        openSettings()
        app.openSetting("money")
        turn(app.switches["money-lock-toggle"].firstMatch, to: "1")
    }

    private func eraseEverything() {
        app.openSettings()
        app.openSetting("erase")
        // The row has the same words.
        tap(app.buttons.matching(NSPredicate(format: "label == 'Erase everything' AND identifier != 'erase'")).firstMatch)
    }

    private func openSettings(sample: Bool = false, line: UInt = #line) {
        if sample { app.launchEnvironment["DAIJIN_OPEN_SAMPLE"] = "1" }
        app.launch()
        if !sample {
            app.startOwn(line: line)
        }
        app.openSettings(line: line)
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
