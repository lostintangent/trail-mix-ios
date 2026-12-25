import XCTest

@MainActor
final class MailboxUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication(bundleIdentifier: "mx.trl.TrailMix")
        app.launchArguments = ["-TestDraftStore", UUID().uuidString, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        return app
    }

    func testEditTrashesAndRestoresOnlyCheckedConversations() {
        let app = launch()
        let edit = app.buttons["Edit"].firstMatch
        let plan = app.descendants(matching: .any)["conversation.Workers migration plan"].firstMatch
        let quarter = app.descendants(matching: .any)["conversation.Q4 planning"].firstMatch
        let invoice = app.descendants(matching: .any)["conversation.Invoice for October"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 6))
        let title = app.navigationBars.staticTexts["Inbox"].firstMatch
        capture("Inbox toolbar")
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        XCTAssertLessThan(edit.frame.maxX, title.frame.minX)
        XCTAssertTrue(edit.frame.minY...edit.frame.maxY ~= title.frame.midY)
        edit.tap()
        let trash = app.buttons["Trash"].firstMatch
        XCTAssertTrue(trash.waitForExistence(timeout: 4))
        XCTAssertFalse(trash.isEnabled)
        plan.tap()
        quarter.tap()
        XCTAssertTrue(trash.isEnabled)
        capture("Edit")
        trash.tap()
        let confirm = app.buttons["Trash 2 Conversations"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 4))
        confirm.tap()
        XCTAssertTrue(plan.waitForNonExistence(timeout: 5))
        XCTAssertFalse(quarter.exists)
        XCTAssertTrue(invoice.exists)
        app.buttons["Mailboxes"].firstMatch.tap()
        app.buttons["Trash"].firstMatch.tap()
        XCTAssertTrue(plan.waitForExistence(timeout: 4))
        XCTAssertTrue(quarter.exists)
        XCTAssertFalse(invoice.exists)
        edit.tap()
        app.buttons["Select All"].firstMatch.tap()
        let restore = app.buttons["Restore"].firstMatch
        XCTAssertTrue(restore.isEnabled)
        capture("Restore")
        restore.tap()
        XCTAssertTrue(plan.waitForNonExistence(timeout: 5))
        app.buttons["Mailboxes"].firstMatch.tap()
        app.buttons["Inbox"].firstMatch.tap()
        XCTAssertTrue(quarter.waitForExistence(timeout: 4))
        plan.tap()
        XCTAssertTrue(app.buttons["Reply"].firstMatch.waitForExistence(timeout: 5))
    }

    func testSearchOpensTheMatchingAttachment() {
        let app = launch()
        let search = app.searchFields.firstMatch
        if !search.waitForExistence(timeout: 2) { app.buttons["Search"].firstMatch.tap() }
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("trip photos")
        let result = app.descendants(matching: .any)["conversation.Trip photos"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["conversation.Workers migration plan"].firstMatch.exists)
        result.tap()
        let attachment = app.buttons["ridge.png"]
        XCTAssertTrue(attachment.waitForExistence(timeout: 5))
        attachment.tap()
        XCTAssertTrue(app.otherElements["Image canvas"].firstMatch.waitForExistence(timeout: 8))
        capture("Photo")
    }

    func testNewMessageSurvivesRelaunch() {
        let app = launch()
        let compose = app.buttons["Compose"]
        XCTAssertTrue(compose.waitForExistence(timeout: 6))
        compose.tap()
        let subject = app.textFields["Subject"].firstMatch
        XCTAssertTrue(subject.waitForExistence(timeout: 5))
        subject.tap()
        subject.typeText("Saturday plans")
        let message = app.textViews["messageBody"]
        message.tap()
        message.typeText("Meet at the north gate.")
        app.terminate()
        app.launch()
        let drafts = app.descendants(matching: .any)["localDrafts"].firstMatch
        XCTAssertTrue(drafts.waitForExistence(timeout: 6))
        drafts.tap()
        let saved = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Saturday plans")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        saved.tap()
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        XCTAssertEqual(message.value as? String, "Meet at the north gate.")
    }

    func testReplySurvivesTerminationBeforeClosingComposer() {
        let app = launch()
        let row = app.descendants(matching: .any)["conversation.Workers migration plan"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        capture("Inbox")
        row.tap()
        let reply = app.buttons["Reply"].firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 5))
        capture("Reader")
        reply.tap()
        let message = app.textViews["messageBody"]
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        message.tap()
        let text = "I agree with both changes. I’ll update the plan this afternoon."
        message.typeText(text)
        XCTAssertEqual(message.value as? String, text)
        app.terminate()
        app.launch()
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        let resume = app.buttons["Continue Reply"]
        XCTAssertTrue(resume.waitForExistence(timeout: 5))
        resume.tap()
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        XCTAssertEqual(message.value as? String, text)
        capture("Recovered reply")
        app.buttons["saveDraft"].tap()
        XCTAssertTrue(resume.waitForExistence(timeout: 5))
    }

    private func capture(_ name: String) {
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = name
        capture.lifetime = .keepAlways
        add(capture)
    }
}
