import XCTest

/// Imports invented statements into a throwaway ledger. `StatementRehearsal`
/// hands them over, so Files itself isn't covered here.
@MainActor
final class StatementFlowTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["DAIJIN_TEST_LEDGER"] = UUID().uuidString
    }

    func testCardAndBankAgreeAfterReviewAndCanBeUndone() {
        openStatements(["card", "card", "bank"])
        capture("statements-empty")
        tap(app.buttons["import-statement"])
        tap(app.buttons["statement-account"])
        tap(app.buttons["New account"])
        nameAccount("Axis Card")
        XCTAssertTrue(app.buttons["Import"].waitForExistence(timeout: 90))
        capture("statement-preview")
        tap(app.buttons["confirm-import"])

        open(statement: "Axis Card")
        expectStatus("Not checked yet")
        capture("statement-unchecked")
        back()

        // The same file again.
        tap(app.buttons["import-statement"])
        XCTAssertTrue(app.staticTexts.matching(label("already imported")).firstMatch.waitForExistence(timeout: 90))
        capture("statement-again")
        tap(app.buttons["OK"])

        // The account that paid the card, under a name that doesn't say so.
        tap(app.buttons["import-statement"])
        tap(app.buttons["statement-account"])
        tap(app.buttons["New account"])
        nameAccount("Salary Account")
        tap(app.buttons["confirm-import"])
        open(statement: "Salary Account")
        tap(app.buttons["Open Review"])

        // One question for each new layout, then the payment between the two.
        capture("statement-review")
        for _ in 1...2 {
            tap(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH 'statement'")).firstMatch)
            capture("statement-read-correctly")
            tap(app.buttons["accept-alerts"])
            XCTAssertTrue(app.buttons["accept-alerts"].waitForNonExistence(timeout: 90))
        }
        tap(app.staticTexts["NEFT 0099 BILLER"])
        capture("statement-transfer")
        tap(app.buttons["Yes, it’s the card bill"])
        XCTAssertTrue(app.buttons["Yes, it’s the card bill"].waitForNonExistence(timeout: 90))

        app.tabBars.buttons.element(boundBy: 1).tap()
        scroll(to: app.staticTexts["BIGBASKET"])
        capture("statement-activity")

        openSources()
        for account in ["Axis Card", "Salary Account"] {
            scroll(to: app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS '30 Nov'", account)).firstMatch)
        }
        capture("sources-checked")
        scrollUp(to: app.buttons["statements"])
        tap(app.buttons["statements"])
        open(statement: "Axis Card")
        expectStatus("Checked against this statement")
        capture("statement-checked")
        scroll(to: app.buttons["undo-import"])
        app.buttons["undo-import"].tap()
        tap(app.buttons["Undo import"])
        // Back on the list, the other statement is still there.
        XCTAssertTrue(app.buttons.matching(identifier: "statement").matching(label("Salary Account")).firstMatch.waitForExistence(timeout: 90))
        XCTAssertTrue(app.buttons.matching(identifier: "statement").matching(label("Axis Card")).firstMatch.waitForNonExistence(timeout: 90))
    }

    func testUnreadRowsBlockTheCheckAndUnknownFilesAreRefused() {
        openStatements(["other", "torn"])
        tap(app.buttons["import-statement"])
        XCTAssertTrue(app.staticTexts.matching(label("doesn’t know this statement’s layout")).firstMatch.waitForExistence(timeout: 90))
        capture("statement-refused")
        tap(app.buttons["OK"])

        tap(app.buttons["import-statement"])
        tap(app.buttons["statement-account"])
        tap(app.buttons["New account"])
        nameAccount("Axis Card")
        scroll(to: app.staticTexts.matching(label("no clear amount")).firstMatch)
        capture("statement-torn")
        tap(app.buttons["confirm-import"])
        open(statement: "Axis Card")
        tap(app.buttons["Open Review"])
        tap(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH 'statement'")).firstMatch)
        tap(app.buttons["accept-alerts"])
        XCTAssertTrue(app.buttons["accept-alerts"].waitForNonExistence(timeout: 90))
        openSources()
        tap(app.buttons["statements"])
        open(statement: "Axis Card")
        expectStatus("Not checked yet")
    }

    /// Card bill, Refund and Spending, where a statement's words were misleading:
    /// by swipe, from the menu, and in a payment's details.
    func testCorrectingWhatARowWas() {
        openStatements(["card", "bank"])
        for account in ["Axis Card", "Salary Account"] {
            tap(app.buttons["import-statement"])
            tap(app.buttons["statement-account"])
            tap(app.buttons["New account"])
            nameAccount(account)
            tap(app.buttons["confirm-import"])
            XCTAssertTrue(app.buttons["confirm-import"].waitForNonExistence(timeout: 90))
        }
        open(statement: "Axis Card")
        tap(app.buttons["Open Review"])

        func row(_ name: String) -> XCUIElement { app.buttons.matching(identifier: "alert-row").matching(label(name)).firstMatch }
        func expect(_ name: String, _ kind: String, line: UInt = #line) {
            let found = app.buttons.matching(identifier: "alert-row")
                .matching(NSPredicate(format: "label CONTAINS %@ AND (label CONTAINS %@ OR value CONTAINS %@)", name, kind, kind)).firstMatch
            XCTAssertTrue(found.waitForExistence(timeout: 90), "\(name) isn't \(kind): \(row(name).label) \(row(name).value ?? "")", line: line)
        }
        tap(app.staticTexts["Axis card statement"])
        // A refund that was really a card payment, by swipe, and back from the menu.
        XCTAssertTrue(row("REFUND THIRD WAVE").waitForExistence(timeout: 90))
        expect("REFUND THIRD WAVE", "Refund")
        row("REFUND THIRD WAVE").swipeLeft()
        capture("correct-swipe")
        tap(app.buttons["Card bill"])
        expect("REFUND THIRD WAVE", "Card bill")
        row("REFUND THIRD WAVE").press(forDuration: 1.2)
        capture("correct-menu")
        tap(app.buttons["Refund"])
        expect("REFUND THIRD WAVE", "Refund")
        // And a payment that was really a refund.
        row("PAYMENT RECEIVED").swipeLeft()
        tap(app.buttons["Refund"])
        expect("PAYMENT RECEIVED", "Refund")
        row("PAYMENT RECEIVED").swipeLeft()
        tap(app.buttons["Card bill"])
        expect("PAYMENT RECEIVED", "Card bill")
        capture("correct-done")
        tap(app.buttons["Later"])

        // The bank's side, from its details.
        app.tabBars.buttons.element(boundBy: 1).tap()
        scroll(to: app.staticTexts["NEFT 0099 BILLER"])
        app.staticTexts["NEFT 0099 BILLER"].tap()
        scroll(to: app.buttons["Card bill"])
        app.buttons["Card bill"].tap()
        XCTAssertTrue(app.buttons["Count as spending"].waitForExistence(timeout: 90))
        capture("correct-detail")
        app.tabBars.buttons.element(boundBy: 2).tap()
        tap(app.staticTexts["Axis account statement"])
        row("NEFT 0099").swipeLeft()
        capture("correct-spending")
        tap(app.buttons["Spending"])
        // No longer a card bill, so there is nothing left to correct.
        row("NEFT 0099").swipeLeft()
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 90))
        XCTAssertFalse(app.buttons["Spending"].exists)
    }

    func testALockedPDFAsksForItsPassword() {
        openStatements(["locked"])
        tap(app.buttons["import-statement"])
        let field = app.secureTextFields["pdf-password"]
        tap(field)
        field.typeText("wrong")
        tap(app.buttons["open-pdf"])
        XCTAssertTrue(app.staticTexts.matching(label("didn’t open the PDF")).firstMatch.waitForExistence(timeout: 90))
        capture("statement-password")
        tap(field)
        field.typeText("daijin")
        tap(app.buttons["open-pdf"])
        XCTAssertTrue(app.staticTexts.matching(label("BLUE TOKAI")).firstMatch.waitForExistence(timeout: 90))
        capture("statement-pdf")
    }

    /// Through the real Files screen. Needs a made-up "daijin-test.csv" under On My
    /// iPhone and `TEST_RUNNER_DAIJIN_FILES=1`.
    func testChoosingAFileInFiles() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DAIJIN_FILES"] == "1", "Needs a file in the Files app")
        openStatements([])
        tap(app.buttons["import-statement"])
        let file = app.cells.matching(label("daijin-test")).firstMatch
        if !file.waitForExistence(timeout: 10) {
            let browse = app.tabBars.buttons["Browse"].firstMatch
            if browse.waitForExistence(timeout: 5) { browse.tap() }
            capture("files-browse")
            let device = app.staticTexts["On My iPhone"].firstMatch
            if device.waitForExistence(timeout: 5) { device.tap() }
        }
        capture("files")
        tap(file)
        XCTAssertTrue(app.buttons["statement-account"].waitForExistence(timeout: 90))
        capture("files-preview")
    }

    // MARK: - Helpers

    private func openStatements(_ files: [String]) {
        app.launchEnvironment["DAIJIN_FAKE_STATEMENTS"] = files.joined(separator: ",")
        app.launch()
        tap(app.buttons["start-personal"])
        openSources()
        tap(app.buttons["statements"])
    }

    private func openSources() {
        // The tab bar shrinks while scrolling, and the first tap only brings it back.
        for _ in 0..<3 where !app.buttons["settings"].waitForExistence(timeout: 3) { app.tabBars.buttons.element(boundBy: 0).tap() }
        tap(app.buttons["settings"])
        tap(app.buttons["sources"])
    }

    private func nameAccount(_ text: String) {
        let name = app.textFields["account-name"]
        tap(name)
        name.typeText(text)
        tap(app.buttons["save-account"])
        XCTAssertTrue(name.waitForNonExistence(timeout: 90))
    }

    private func open(statement account: String, line: UInt = #line) {
        tap(app.buttons.matching(NSPredicate(format: "identifier == 'statement' AND label CONTAINS %@", account)).firstMatch, line: line)
    }

    private func back() { app.navigationBars.buttons.firstMatch.tap() }

    private func label(_ text: String) -> NSPredicate { NSPredicate(format: "label CONTAINS %@", text) }

    private func expectStatus(_ text: String, line: UInt = #line) {
        let status = app.staticTexts.matching(NSPredicate(format: "identifier == 'statement-status' AND label == %@", text)).firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 90), "Expected \(text)", line: line)
    }

    private func scroll(to element: XCUIElement, line: UInt = #line) {
        _ = element.waitForExistence(timeout: 3)
        for _ in 0..<8 where !(element.exists && element.isHittable) { app.swipeUp() }
        XCTAssertTrue(element.exists && element.isHittable, "Can't reach \(element)", line: line)
    }

    private func scrollUp(to element: XCUIElement) {
        // From the middle, so the sheet itself isn't dragged away.
        for _ in 0..<8 where !(element.exists && element.isHittable) {
            app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.35)).press(
                forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.7))
            )
        }
    }

    private func tap(_ element: XCUIElement, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 90), "Missing \(element)", line: line)
        if !element.isHittable { for _ in 0..<8 where !element.isHittable { app.swipeUp() } }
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
