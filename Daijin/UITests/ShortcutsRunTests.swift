import XCTest

/// Has the Shortcuts app run "Record Wallet tap" while Daijin is closed. It
/// depends on Apple's screens and leaves a shortcut behind, so it only runs when
/// asked: `TEST_RUNNER_DAIJIN_SHORTCUTS=1 xcodebuild … test`.
@MainActor
final class ShortcutsRunTests: XCTestCase {
    func testShortcutsSavesATapWithoutOpeningDaijin() throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["DAIJIN_SHORTCUTS"] == nil, "Only runs when asked")
        continueAfterFailure = false

        let app = XCUIApplication()

        app.opensOnMoney()
        app.launchEnvironment["DAIJIN_TEST_LEDGER"] = UUID().uuidString
        app.launchEnvironment["DAIJIN_TEST_NEXT_LAUNCH"] = "1"
        app.launch()
        for button in ["start-personal", "start-open", "settings"] { find(app.buttons[button]).tap() }
        app.openSetting("sources")
        for button in ["apple-pay", "new-account"] { find(app.buttons[button]).tap() }
        let name = find(app.textFields["account-name"])
        name.tap()
        name.typeText("Axis Card")
        app.buttons["save-account"].tap()
        find(app.buttons["Turn on"]).tap()
        find(app.staticTexts["wallet-status"])
        app.terminate()

        let shortcuts = XCUIApplication(bundleIdentifier: "com.apple.shortcuts")
        shortcuts.launch()
        find(shortcuts.buttons["main.button.newshortcut"]).tap()
        // "Edit" isn't in the accessibility tree while the page opens.
        Thread.sleep(forTimeInterval: 1.5)
        shortcuts.coordinate(withNormalizedOffset: .init(dx: 0.88, dy: 0.097)).tap()
        find(shortcuts.searchFields.firstMatch).tap()
        find(shortcuts.keyboards.firstMatch)
        shortcuts.typeText("Record Wallet")
        find(shortcuts.cells["Record Wallet tap"]).tap()
        for (field, text) in [("Amount", "₹425.00"), ("Merchant", "Third Wave Coffee")] {
            find(shortcuts.buttons.matching(NSPredicate(format: "identifier == 'textInput' AND label == %@", field)).firstMatch).tap()
            find(shortcuts.keyboards.firstMatch)
            shortcuts.typeText(text + "\n")
        }
        find(shortcuts.buttons["play"]).tap()
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCTAssertTrue(system.staticTexts["Saved in Daijin"].waitForExistence(timeout: 60))
        XCTAssertNotEqual(app.state, .runningForeground)
        // Left alone, it would cover the next test.
        find(system.buttons["Done"]).tap()

        app.launch()
        app.openActivity()
        find(app.staticTexts["Third Wave Coffee"])
    }

    @discardableResult
    private func find(_ element: XCUIElement, line: UInt = #line) -> XCUIElement {
        XCTAssertTrue(element.waitForExistence(timeout: 90), "Missing \(element)", line: line)
        return element
    }
}
