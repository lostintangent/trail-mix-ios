import XCTest

@MainActor
final class MailboxUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch(demo: Bool = false) -> XCUIApplication {
        let app = XCUIApplication(bundleIdentifier: "mx.trl.TrailMix")
        app.launchArguments = ["-TestDraftStore", UUID().uuidString, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        if demo { app.launchArguments += ["-TestServerPort", "5732"] }
        app.launch()
        return app
    }

    func testWelcomeOffersSignInOnly() {
        let app = launch()
        XCTAssertTrue(app.buttons["Sign In"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.textFields["Server"].firstMatch.value as? String, "trl.mx")
        XCTAssertFalse(app.buttons["Try the Demo"].exists)
        XCTAssertFalse(app.buttons["Edit"].exists)
        capture("Sign in")
    }

    private func openDemo() async throws -> XCUIApplication {
        let response = try? await URLSession.shared.data(from: URL(string: "http://localhost:5732/health")!)
        try XCTSkipUnless(response?.0.contains(Data("development".utf8)) == true, "Run the local demo on port 5732.")
        let app = launch(demo: true)
        enterDemo(app)
        return app
    }

    private func enterDemo(_ app: XCUIApplication) {
        let demo = app.buttons["Sign In"].firstMatch
        XCTAssertTrue(demo.waitForExistence(timeout: 6))
        demo.tap()
        XCTAssertTrue(app.buttons["Edit"].firstMatch.wait(for: \.isEnabled, toEqual: true, timeout: 16))
        XCTAssertTrue(app.buttons["Compose"].firstMatch.exists)
    }

    private func pullToRefresh(_ app: XCUIApplication) {
        let list = app.descendants(matching: .any)["conversationList"].firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.27))
        let end = list.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.82))
        start.press(forDuration: 0.08, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.65)
    }

    func testSharedInbox() async throws {
        let app = try await openDemo()
        let menu = app.buttons["Mailboxes"].firstMatch
        let row = app.descendants(matching: .any)["conversation.Workers migration plan"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        pullToRefresh(app)
        XCTAssertTrue(row.exists)
        capture("Connected inbox")
        row.tap()
        let body = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Durable Object approach")).firstMatch
        XCTAssertTrue(body.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Reply"].firstMatch.exists)
        XCTAssertTrue(app.buttons["Archive"].firstMatch.exists)
        capture("Connected reader")
        let back = app.buttons["BackButton"].firstMatch
        if back.exists { back.tap() } else { app.navigationBars.buttons.firstMatch.tap() }
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        let bundle = app.descendants(matching: .any)["bundle"].firstMatch
        XCTAssertTrue(bundle.waitForExistence(timeout: 4))
        bundle.tap()
        let leave = app.buttons["leaveBundle"].firstMatch
        XCTAssertTrue(leave.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Edit"].firstMatch.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        capture("Repository")
        leave.tap()
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.tap()
        app.buttons["Sign Out"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Sign In"].waitForExistence(timeout: 5))
        XCTAssertFalse(row.exists)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Sign In"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Edit"].exists)
    }

    func testEditTrashesAndRestoresOnlyCheckedConversations() async throws {
        let app = try await openDemo()
        let edit = app.buttons["Edit"].firstMatch
        let plan = app.descendants(matching: .any)["conversation.Workers migration plan"].firstMatch
        let quarter = app.descendants(matching: .any)["conversation.Q4 planning"].firstMatch
        let invoice = app.descendants(matching: .any)["conversation.Invoice for October"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 6))
        XCTAssertTrue(plan.waitForExistence(timeout: 6))
        let title = app.staticTexts["Inbox"].firstMatch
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
        pullToRefresh(app)
        XCTAssertTrue(invoice.exists)
        app.buttons["Mailboxes"].firstMatch.tap()
        app.buttons["Trash"].firstMatch.tap()
        XCTAssertTrue(plan.waitForExistence(timeout: 4))
        XCTAssertTrue(quarter.exists)
        XCTAssertFalse(invoice.exists)
        edit.tap()
        plan.tap()
        quarter.tap()
        let restore = app.buttons["Restore"].firstMatch
        XCTAssertTrue(restore.isEnabled)
        capture("Restore")
        restore.tap()
        XCTAssertTrue(plan.waitForNonExistence(timeout: 5))
        app.buttons["Mailboxes"].firstMatch.tap()
        app.buttons["Inbox"].firstMatch.tap()
        XCTAssertTrue(quarter.waitForExistence(timeout: 8))
        XCTAssertTrue(plan.waitForExistence(timeout: 8))
        plan.tap()
        XCTAssertTrue(app.buttons["Reply"].firstMatch.waitForExistence(timeout: 5))
    }

    func testPullOnAnEmptyListKeepsTheFilter() async throws {
        let app = try await openDemo()
        let menu = app.buttons["Mailboxes"].firstMatch
        menu.tap()
        app.buttons["Work"].firstMatch.tap()
        menu.tap()
        app.buttons["Trash"].firstMatch.tap()
        let empty = app.staticTexts["No Messages"].firstMatch
        XCTAssertTrue(empty.waitForExistence(timeout: 8))
        pullToRefresh(app)
        XCTAssertTrue(empty.waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["Work"].firstMatch.exists)
        capture("Empty Trash")
    }

    func testImageNewsletter() async throws {
        let app = try await openDemo()
        let search = app.searchFields.firstMatch
        if !search.waitForExistence(timeout: 2) { app.buttons["Search"].firstMatch.tap() }
        search.tap()
        search.typeText("what QUIC changed")
        let article = app.descendants(matching: .any)["conversation.Issue 212: what QUIC changed"].firstMatch
        XCTAssertTrue(article.waitForExistence(timeout: 8))
        XCTAssertTrue(app.descendants(matching: .any)["conversation.Workers migration plan"].firstMatch.waitForNonExistence(timeout: 6))
        article.tap()
        let load = app.buttons["Load Remote Images"].firstMatch
        XCTAssertTrue(load.waitForExistence(timeout: 12))
        XCTAssertTrue(app.webViews.staticTexts["This week: what QUIC changed"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.webViews.staticTexts["SYSTEMS, EVERY FRIDAY"].firstMatch.exists)
        capture("Remote images blocked")
        load.tap()
        XCTAssertTrue(load.waitForNonExistence(timeout: 6))
        let masthead = app.webViews.staticTexts["SYSTEMS, EVERY FRIDAY"].firstMatch
        XCTAssertTrue(masthead.waitForExistence(timeout: 10))
        XCTAssertTrue(app.frame.intersects(masthead.frame))
        capture("Newsletter")
    }

    func testSearchOpensTheMatchingAttachment() async throws {
        let app = try await openDemo()
        let search = app.searchFields.firstMatch
        if !search.waitForExistence(timeout: 2) { app.buttons["Search"].firstMatch.tap() }
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("trip photos")
        let result = app.descendants(matching: .any)["conversation.Trip photos"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["conversation.Workers migration plan"].firstMatch.waitForNonExistence(timeout: 6))
        result.tap()
        let image = app.webViews.images.firstMatch
        XCTAssertTrue(image.waitForExistence(timeout: 10))
        XCTAssertTrue(image.wait(for: \.isHittable, toEqual: true, timeout: 8))
        capture("Inline photo")
        let attachment = app.buttons["ridge.png"].firstMatch
        XCTAssertTrue(attachment.waitForExistence(timeout: 5))
        attachment.tap()
        XCTAssertTrue(app.otherElements["Image canvas"].firstMatch.waitForExistence(timeout: 8))
        capture("Photo")
    }

    func testNewMessageSurvivesRelaunch() async throws {
        let app = try await openDemo()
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
        XCTAssertTrue(app.buttons["Edit"].firstMatch.wait(for: \.isEnabled, toEqual: true, timeout: 16))
        XCTAssertFalse(app.buttons["Sign In"].exists)
        let drafts = app.descendants(matching: .any)["localDrafts"].firstMatch
        XCTAssertTrue(drafts.waitForExistence(timeout: 6))
        pullToRefresh(app)
        drafts.tap()
        let saved = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Saturday plans")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        saved.tap()
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        XCTAssertEqual(message.value as? String, "Meet at the north gate.")
    }

    func testReplySurvivesTerminationBeforeClosingComposer() async throws {
        let app = try await openDemo()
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
        XCTAssertTrue(app.buttons["Edit"].firstMatch.wait(for: \.isEnabled, toEqual: true, timeout: 16))
        XCTAssertFalse(app.buttons["Sign In"].exists)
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
