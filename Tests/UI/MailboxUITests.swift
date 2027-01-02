import CoreImage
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
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.alerts.containing(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "Trail Mix", "Notifications"))
            .buttons["Allow"].firstMatch
        if allow.waitForExistence(timeout: 2) {
            capture("Badge permission")
            allow.tap()
        }
        XCTAssertTrue(app.buttons["Compose"].firstMatch.exists)
    }

    func testInboxBadge() async throws {
        let app = try await openDemo()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        func badge(_ name: String) throws -> Int {
            app.terminate()
            let icon = springboard.icons["Trail Mix"].firstMatch
            XCTAssertTrue(icon.waitForExistence(timeout: 6))
            capture(name)
            let value = try XCTUnwrap(icon.value as? String)
            if value.isEmpty { return 0 }
            return try XCTUnwrap(Int(value.prefix(while: \.isNumber)))
        }
        func reopen() {
            app.launch()
            XCTAssertTrue(app.buttons["Edit"].firstMatch.wait(for: \.isEnabled, toEqual: true, timeout: 15))
        }
        let initial = try badge("Unread Inboxes")
        XCTAssertGreaterThan(initial, 0)
        reopen()
        let row = app.descendants(matching: .any)["conversation.Q4 planning"].firstMatch
        let filter = app.buttons["Filter Unread"].firstMatch
        filter.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        capture("Before opening")
        row.tap()
        XCTAssertTrue(app.buttons["Reply"].firstMatch.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        XCTAssertTrue(app.buttons["Archive"].firstMatch.exists)
        capture("Opened from Unread")
        goBack(app)
        XCTAssertTrue(filter.waitForExistence(timeout: 5))
        XCTAssertFalse(row.exists)
        pullToRefresh(app)
        XCTAssertFalse(row.exists)
        capture("Remaining unread")
        filter.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        capture("After opening")
        XCTAssertEqual(try badge("After opening mail"), initial - 1)
        reopen()
        markUnread(row, in: app)
        XCTAssertEqual(try badge("After marking unread"), initial)
        reopen()
        app.buttons["Mailboxes"].firstMatch.tap()
        app.buttons["Sign Out"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Sign In"].waitForExistence(timeout: 6))
        XCTAssertEqual(try badge("After signing out"), 0)
    }

    private func goBack(_ app: XCUIApplication) {
        let back = app.buttons["BackButton"].firstMatch
        if back.exists { back.tap() } else { app.navigationBars.buttons.firstMatch.tap() }
    }

    private func markUnread(_ row: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        row.press(forDuration: 0.8)
        let action = app.buttons["Mark as Unread"].firstMatch
        XCTAssertTrue(action.waitForExistence(timeout: 3))
        action.tap()
        pullToRefresh(app)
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
        goBack(app)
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

    func testSelectAllStaysBesideTitle() async throws {
        let app = try await openDemo()
        app.buttons["Edit"].firstMatch.tap()
        let title = app.staticTexts["Inbox"].firstMatch
        let trash = app.buttons["Trash"].firstMatch
        for label in ["Select All", "Deselect All"] {
            let button = app.buttons[label].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 4))
            capture(label)
            XCTAssertGreaterThan(button.frame.minX, title.frame.maxX)
            XCTAssertLessThanOrEqual(button.frame.maxX, app.frame.maxX)
            XCTAssertTrue(button.frame.minY...button.frame.maxY ~= title.frame.midY)
            XCTAssertEqual(trash.isEnabled, label == "Deselect All")
            button.tap()
        }
        XCTAssertTrue(app.buttons["Select All"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertFalse(trash.isEnabled)
    }

    func testEditTrashesAndRestoresOnlyCheckedConversations() async throws {
        let app = try await openDemo()
        let edit = app.buttons["Edit"].firstMatch
        let plan = app.descendants(matching: .any)["conversation.Workers migration plan"].firstMatch
        let quarter = app.descendants(matching: .any)["conversation.Q4 planning"].firstMatch
        let invoice = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'conversation.' AND identifier ENDSWITH 'Invoice for October'")).firstMatch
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

    func testUnreadFilterKeepsLoadedMailAndEdit() async throws {
        let app = try await openDemo()
        let filter = app.buttons["Filter Unread"].firstMatch
        let edit = app.buttons["Edit"].firstMatch
        let read = app.descendants(matching: .any)["conversation.Lunch Thursday?"].firstMatch
        let unread = app.descendants(matching: .any)["conversation.Q4 planning"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 4))
        filter.tap()
        XCTAssertTrue(edit.isEnabled)
        XCTAssertTrue(unread.exists)
        XCTAssertFalse(read.exists)
        XCTAssertFalse(app.staticTexts["Loading Mail…"].exists)
        capture("Unread")
        filter.tap()
        XCTAssertTrue(edit.isEnabled)
        XCTAssertTrue(read.exists)
        XCTAssertTrue(unread.exists)
    }

    func testSavedInboxRespondsBeforeVerificationAndKeepsTheChosenFolder() async throws {
        let app = try await openDemo()
        let read = app.descendants(matching: .any)["conversation.Lunch Thursday?"].firstMatch
        let unread = app.descendants(matching: .any)["conversation.Q4 planning"].firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 5))
        capture("Before cold launch")
        app.terminate()
        app.launchArguments += ["-TestVerificationDelay", "20"]
        app.launch()
        XCTAssertTrue(unread.waitForExistence(timeout: 4))
        capture("Cold launch")
        let filter = app.buttons["Filter Unread"].firstMatch
        filter.tap()
        XCTAssertFalse(read.exists)
        XCTAssertTrue(unread.exists)
        filter.tap()
        XCTAssertTrue(read.exists)
        let edit = app.buttons["Edit"].firstMatch
        edit.tap()
        unread.tap()
        XCTAssertTrue(app.buttons["Trash"].firstMatch.isEnabled)
        capture("Cold selection")
        app.buttons["Done"].firstMatch.tap()
        app.buttons["Mailboxes"].firstMatch.tap()
        app.buttons["Sent"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Loading Mail…"].firstMatch.waitForExistence(timeout: 2))
        XCTAssertFalse(unread.exists)
        XCTAssertTrue(edit.wait(for: \.isEnabled, toEqual: true, timeout: 23))
        XCTAssertTrue(app.staticTexts["Sent"].firstMatch.exists)
        capture("Sent after launch")
    }

    func testFailedConnectionRestoresALaunchSwipeAndKeepsTheSavedInbox() async throws {
        let app = try await openDemo()
        let row = app.descendants(matching: .any)["conversation.Q4 planning"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        app.terminate()
        let arguments = app.launchArguments
        app.launchArguments += ["-TestVerificationDelay", "10", "-TestOffline", "YES"]
        app.launch()
        XCTAssertTrue(row.waitForExistence(timeout: 4))
        let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        let end = row.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.25)
        XCTAssertTrue(app.buttons["undoTrash"].firstMatch.waitForExistence(timeout: 2))
        XCTAssertFalse(row.exists)
        capture("Deleted before verification")
        let failure = app.alerts["Couldn’t Update Mail"].firstMatch
        XCTAssertTrue(failure.waitForExistence(timeout: 12))
        failure.buttons["OK"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Try Again"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertTrue(row.exists)
        XCTAssertFalse(app.buttons["Edit"].firstMatch.isEnabled)
        row.tap()
        XCTAssertTrue(app.buttons["Try Again"].firstMatch.exists)
        XCTAssertFalse(app.buttons["Reply"].firstMatch.exists)
        capture("Saved Inbox")
        app.terminate()
        app.launchArguments = arguments + ["-TestVerificationDelay", "6"]
        app.launch()
        XCTAssertTrue(app.buttons["Edit"].firstMatch.wait(for: \.isEnabled, toEqual: true, timeout: 15))
        XCTAssertTrue(row.exists)
        XCTAssertFalse(app.buttons["Try Again"].exists)
        row.tap()
        XCTAssertTrue(app.buttons["Reply"].firstMatch.wait(for: \.isEnabled, toEqual: true, timeout: 12))
        capture("Reconnected")
        goBack(app)
        markUnread(row, in: app)
    }

    func testPullOnAnEmptyListKeepsTheFilter() async throws {
        let app = try await openDemo()
        let menu = app.buttons["Mailboxes"].firstMatch
        menu.tap()
        capture("Mailbox folders")
        app.buttons["Junk"].firstMatch.tap()
        let junk = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'conversation.'")).firstMatch
        XCTAssertTrue(junk.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["All Accounts"].firstMatch.exists)
        capture("All Junk")
        junk.press(forDuration: 0.8)
        XCTAssertTrue(app.buttons["Move to Inbox"].firstMatch.waitForExistence(timeout: 4))
        capture("Junk actions")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.04)).tap()
        menu.tap()
        app.buttons["Work"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Work"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["No junk mail."].firstMatch.waitForExistence(timeout: 8))
        capture("Work Junk")
        menu.tap()
        app.buttons["Inbox"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Edit"].firstMatch.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        capture("One account")
        menu.tap()
        app.buttons["Trash"].firstMatch.tap()
        let empty = app.staticTexts["No Messages"].firstMatch
        XCTAssertTrue(empty.waitForExistence(timeout: 8))
        pullToRefresh(app)
        XCTAssertTrue(empty.waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["Work"].firstMatch.exists)
        capture("Empty Trash")
        app.buttons["Filter Unread"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["All caught up"].waitForExistence(timeout: 5))
        capture("Caught up")
        pullToRefresh(app)
        XCTAssertTrue(app.staticTexts["All caught up"].firstMatch.exists)
    }

    func testLongPressReadFlagAndArchive() async throws {
        let app = try await openDemo()
        let row = app.descendants(matching: .any)["conversation.Q4 planning"].firstMatch
        func choose(_ label: String) {
            XCTAssertTrue(row.waitForExistence(timeout: 6))
            row.press(forDuration: 0.8)
            let action = app.buttons[label].firstMatch
            XCTAssertTrue(action.waitForExistence(timeout: 3))
            action.tap()
        }
        choose("Mark as Read")
        choose("Flag")
        capture("Read and flagged")
        choose("Mark as Unread")
        choose("Unflag")
        choose("Archive")
        XCTAssertTrue(row.waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Edit"].firstMatch.isEnabled)
        let menu = app.buttons["Mailboxes"].firstMatch
        menu.tap()
        app.buttons["Archive"].firstMatch.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        menu.tap()
        app.buttons["Inbox"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["conversation.Workers migration plan"].firstMatch.exists)
        XCTAssertFalse(app.staticTexts["Loading Mail…"].exists)
        XCTAssertFalse(row.exists)
        capture("Return to Inbox")
        menu.tap()
        app.buttons["Archive"].firstMatch.tap()
        choose("Move to Inbox")
        XCTAssertTrue(row.waitForNonExistence(timeout: 3))
        menu.tap()
        app.buttons["Inbox"].firstMatch.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        let bundle = app.descendants(matching: .any)["bundle"].firstMatch
        bundle.press(forDuration: 0.8)
        XCTAssertTrue(app.buttons["Trash"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["Archive"].firstMatch.exists)
        capture("Bundle actions")
    }

    func testLongPressAndUndoTrash() async throws {
        let app = try await openDemo()
        let row = app.descendants(matching: .any)["conversation.Q4 planning"].firstMatch
        let edit = app.buttons["Edit"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 4))
        row.press(forDuration: 0.8)
        let trash = app.buttons["Trash"].firstMatch
        XCTAssertTrue(trash.waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["Mark as Read"].firstMatch.exists)
        XCTAssertTrue(app.buttons["Flag"].firstMatch.exists)
        XCTAssertTrue(app.buttons["Archive"].firstMatch.exists)
        capture("Long press")
        trash.tap()
        let undo = app.buttons["undoTrash"].firstMatch
        XCTAssertTrue(undo.exists || undo.waitForExistence(timeout: 1))
        XCTAssertEqual(undo.label, "Undo Delete")
        XCTAssertFalse(row.exists)
        XCTAssertTrue(edit.isEnabled)
        capture("Undo Trash")
        undo.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 3))
        XCTAssertFalse(undo.exists)
        pullToRefresh(app)
        XCTAssertTrue(row.exists)
        capture("Restored to Inbox")
    }

    func testFullSwipeAndReaderTrashCanBeRestored() async throws {
        let app = try await openDemo()
        let row = app.descendants(matching: .any)["conversation.Q4 planning"].firstMatch
        let menu = app.buttons["Mailboxes"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        func swipe(from start: Double, to end: Double) {
            let a = row.coordinate(withNormalizedOffset: CGVector(dx: start, dy: 0.5))
            let b = row.coordinate(withNormalizedOffset: CGVector(dx: end, dy: 0.5))
            a.press(forDuration: 0.05, thenDragTo: b, withVelocity: .slow, thenHoldForDuration: 0.25)
        }
        swipe(from: 0.25, to: 0.58)
        capture("Read and Flag")
        row.tap()
        swipe(from: 0.77, to: 0.44)
        capture("Trash and Archive")
        row.tap()
        swipe(from: 0.80, to: 0.01)
        let undo = app.buttons["undoTrash"].firstMatch
        XCTAssertTrue(undo.exists || undo.waitForExistence(timeout: 1))
        XCTAssertFalse(row.exists)
        XCTAssertTrue(app.buttons["Edit"].firstMatch.isEnabled)
        XCTAssertTrue(undo.waitForNonExistence(timeout: 4))
        for iteration in 1...2 {
            menu.tap()
            app.buttons["Trash"].firstMatch.tap()
            XCTAssertTrue(row.waitForExistence(timeout: 6))
            row.tap()
            let restore = app.buttons["Restore"].firstMatch
            XCTAssertTrue(restore.waitForExistence(timeout: 5))
            restore.tap()
            XCTAssertTrue(menu.waitForExistence(timeout: 6))
            menu.tap()
            app.buttons["Inbox"].firstMatch.tap()
            XCTAssertTrue(row.waitForExistence(timeout: 6))
            if iteration == 1 {
                row.tap()
                let trash = app.buttons["Trash"].firstMatch
                XCTAssertTrue(trash.waitForExistence(timeout: 5))
                capture("Reader actions")
                trash.tap()
                XCTAssertTrue(menu.waitForExistence(timeout: 6))
                XCTAssertFalse(row.exists)
            }
        }
        markUnread(row, in: app)
    }

    func testForwardCarriesOriginalAndFiles() async throws {
        let app = try await openDemo()
        let invoice = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'conversation.' AND identifier ENDSWITH 'Invoice for October'")).firstMatch
        XCTAssertTrue(invoice.waitForExistence(timeout: 6))
        invoice.tap()
        let forward = app.buttons["Forward"].firstMatch
        XCTAssertTrue(forward.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        XCTAssertTrue(app.images["Has attachments"].firstMatch.exists)
        capture("Invoice reader")
        forward.tap()
        let title = app.descendants(matching: .any)["subjectField"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.value as? String, "Fwd: Invoice for October")
        let file = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Remove ' AND label ENDSWITH '.pdf'")).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["sendMessage"].firstMatch.isEnabled)
        let to = app.descendants(matching: .any)["recipient.To"].firstMatch
        to.tap()
        to.typeText("demo-receiver@example.com")
        XCTAssertTrue(app.buttons["sendMessage"].firstMatch.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertTrue(app.buttons["attach"].firstMatch.isHittable)
        capture("Forward")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Edit"].firstMatch.wait(for: \.isEnabled, toEqual: true, timeout: 12))
        mailboxesWithOneDraft(app).tap()
        app.buttons["Drafts"].firstMatch.tap()
        app.buttons.containing(NSPredicate(format: "label CONTAINS 'Fwd: Invoice for October'")).firstMatch.tap()
        XCTAssertTrue(file.waitForExistence(timeout: 5))
        app.buttons["sendMessage"].firstMatch.tap()
        let undo = app.buttons["undoSend"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 6))
        undo.tap()
        XCTAssertTrue(file.waitForExistence(timeout: 6))
        file.tap()
        XCTAssertFalse(file.exists)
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
        let load = app.buttons["Load Images"].firstMatch
        XCTAssertTrue(load.waitForExistence(timeout: 12))
        XCTAssertTrue(app.webViews.staticTexts["This week: what QUIC changed"].firstMatch.waitForExistence(timeout: 5))
        // The placeholder and SVG share the same alt text and size. Verify the
        // cream paper changes to navy even when WebKit hides the SVG's text.
        let banner = app.webViews.images["Kernel Weekly"].firstMatch
        func showsMasthead() -> Bool {
            guard banner.exists, app.frame.intersects(banner.frame),
                  let image = CIImage(image: banner.screenshot().image) else {
                return app.webViews.staticTexts["SYSTEMS, EVERY FRIDAY"].firstMatch.exists
            }
            let average = image.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: image.extent)])
            var rgba = [UInt8](repeating: 0, count: 4)
            CIContext().render(average, toBitmap: &rgba, rowBytes: 4, bounds: average.extent,
                               format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            return rgba[0] < 128 && rgba[2] > rgba[0]
        }
        func expectMasthead() async throws {
            let deadline = ContinuousClock.now + .seconds(10)
            while !showsMasthead() && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(200)) }
            XCTAssertTrue(showsMasthead())
        }
        XCTAssertFalse(showsMasthead())
        let trackerCount = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[0-9]+ trackers? blocked")).firstMatch
        XCTAssertFalse(trackerCount.exists)
        let leave = app.buttons["Unsubscribe"].firstMatch
        XCTAssertTrue(leave.waitForExistence(timeout: 4))
        capture("Remote images blocked")
        load.tap()
        XCTAssertTrue(load.waitForNonExistence(timeout: 6))
        try await expectMasthead()
        XCTAssertFalse(trackerCount.exists)
        capture("Newsletter")
        leave.tap()
        XCTAssertTrue(app.staticTexts["Unsubscribed"].firstMatch.waitForExistence(timeout: 6))
        capture("Unsubscribed")
        // Loading once must not grant permission. Reopen, choose the sender, then start
        // a new process and verify a different issue without sharing any reader state.
        func reopen(_ title: String) {
            app.terminate()
            app.launch()
            XCTAssertTrue(app.buttons["Edit"].firstMatch.wait(for: \.isEnabled, toEqual: true, timeout: 15))
            if !search.waitForExistence(timeout: 2) { app.buttons["Search"].firstMatch.tap() }
            search.tap()
            search.typeText("Kernel Weekly")
            let row = app.descendants(matching: .any)["conversation.\(title)"].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 8))
            row.tap()
        }
        reopen("Issue 212: what QUIC changed")
        XCTAssertTrue(load.waitForExistence(timeout: 10))
        app.buttons["Image Options"].firstMatch.tap()
        let always = app.buttons["Always Load from This Sender"].firstMatch
        XCTAssertTrue(always.waitForExistence(timeout: 4))
        capture("Image options")
        always.tap()
        XCTAssertTrue(load.waitForNonExistence(timeout: 5))
        try await expectMasthead()
        reopen("Issue 211: the cost of a syscall")
        XCTAssertTrue(app.webViews.staticTexts["This week: the cost of a syscall"].firstMatch.waitForExistence(timeout: 10))
        try await expectMasthead()
        XCTAssertFalse(load.exists)
        capture("Remembered sender")
    }

    func testInboxTitleScrollsBeforeAndAfterSearch() async throws {
        let app = try await openDemo()
        let list = app.descendants(matching: .any)["conversationList"].firstMatch
        let title = app.staticTexts["Inbox"].firstMatch
        let account = app.staticTexts["All Accounts"].firstMatch
        let edit = app.buttons["Edit"].firstMatch
        let sideToolbar = app.buttons["Mailboxes"].firstMatch.frame.minY > edit.frame.maxY

        func checkTitle() {
            XCTAssertTrue(title.waitForExistence(timeout: 5))
            XCTAssertTrue(account.exists)
            if sideToolbar {
                XCTAssertEqual(title.frame.minX, account.frame.minX, accuracy: 1)
                XCTAssertGreaterThan(title.frame.minX, edit.frame.maxX)
                XCTAssertLessThan(account.frame.maxX, app.frame.midX)
            }
        }
        func checkScroll(_ stage: String) {
            checkTitle()
            capture("Inbox title " + stage)
            list.swipeUp()
            if sideToolbar {
                XCTAssertTrue(title.waitForNonExistence(timeout: 3))
                XCTAssertFalse(account.exists)
            }
            capture("Scrolled Inbox " + stage)
            list.swipeDown()
            checkTitle()
        }
        checkScroll("before Search")
        let field = app.searchFields.firstMatch
        if field.exists { field.tap() }
        else { app.buttons["Search"].firstMatch.tap() }
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["All Mail"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(account.exists)
        capture("Search from list")
        app.buttons["close"].firstMatch.tap()
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        checkScroll("after Search")
    }

    func testSearchInOneAccountsInbox() async throws {
        let app = try await openDemo()
        let field = app.searchFields.firstMatch
        let inbox = app.buttons["Inbox"].firstMatch
        let all = app.buttons["All Mail"].firstMatch
        let edit = app.buttons["Edit"].firstMatch
        let sideToolbar = app.buttons["Mailboxes"].firstMatch.frame.minY > edit.frame.maxY
        var firstFrame: CGRect?
        func checkPicker() {
            let picker = inbox.frame.union(all.frame)
            XCTAssertLessThanOrEqual(picker.maxY, app.cells.firstMatch.frame.minY)
            if sideToolbar {
                // On the Duo cover the field and title share the width beside the status area.
                XCTAssertEqual(picker.midX, field.frame.midX, accuracy: 1)
                XCTAssertLessThan(picker.width, field.frame.width)
            }
            if let firstFrame {
                XCTAssertEqual(picker.width, firstFrame.width, accuracy: 1)
                XCTAssertEqual(picker.midX, firstFrame.midX, accuracy: 1)
            } else {
                firstFrame = picker
            }
        }
        func startSearch() {
            if field.waitForExistence(timeout: 2) { field.tap() }
            else { app.buttons["Search"].firstMatch.tap() }
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            XCTAssertTrue(inbox.waitForExistence(timeout: 4))
            XCTAssertTrue(all.exists)
            checkPicker()
        }
        func closeSearch() {
            app.buttons["close"].firstMatch.tap()
            XCTAssertTrue(all.waitForNonExistence(timeout: 3))
            XCTAssertTrue(edit.waitForExistence(timeout: 4))
            XCTAssertTrue(app.staticTexts["Inbox"].firstMatch.waitForExistence(timeout: 3))
        }
        startSearch()
        XCTAssertTrue(all.isSelected)
        capture("All Mail before typing")
        closeSearch()
        app.buttons["Mailboxes"].firstMatch.tap()
        app.buttons["Personal"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Personal"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["Edit"].firstMatch.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        startSearch()
        XCTAssertTrue(inbox.isSelected)
        capture("Inbox before typing")
        all.tap()
        XCTAssertTrue(all.isSelected)
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        field.typeText("trip photos favorite")
        let photos = app.descendants(matching: .any).matching(identifier: "conversation.Trip photos")
        XCTAssertTrue(photos.element(boundBy: 1).waitForExistence(timeout: 8))
        XCTAssertTrue(all.isSelected)
        XCTAssertEqual(field.value as? String, "trip photos favorite")
        XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertLessThanOrEqual(field.frame.maxY, app.keyboards.firstMatch.frame.minY + 1)
        capture("Archived trips in All Mail")
        inbox.tap()
        XCTAssertEqual(field.value as? String, "trip photos favorite")
        XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(inbox.isSelected)
        // Only the newest trip is in Personal's Inbox. Older ones are archived.
        XCTAssertEqual(photos.count, 1)
        checkPicker()
        capture("One account Inbox search")
        XCTAssertFalse(app.staticTexts["Mailbox Search Unavailable"].exists)
        closeSearch()
        capture("Back to Inbox")
        startSearch()
        XCTAssertTrue(inbox.isSelected)
        XCTAssertFalse(all.isSelected)
        closeSearch()
    }

    func testSearchSwitchesBetweenSentAndAllMail() async throws {
        let app = try await openDemo()
        let menu = app.buttons["Mailboxes"].firstMatch
        menu.tap()
        app.buttons["Sent"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Edit"].firstMatch.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        let field = app.searchFields.firstMatch
        if !field.waitForExistence(timeout: 2) { app.buttons["Search"].firstMatch.tap() }
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        let query = "workers migration"
        field.typeText(query)
        let sent = app.buttons["Sent"].firstMatch
        let all = app.buttons["All Mail"].firstMatch
        XCTAssertTrue(sent.waitForExistence(timeout: 5))
        XCTAssertTrue(sent.isSelected)
        // One thread has a sent plan and a newer reply. The preview must come
        // from the newest matching message in the selected scope.
        func result(containing text: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(
                format: "identifier == %@ AND label CONTAINS %@", "conversation.Workers migration plan", text
            )).firstMatch
        }
        let plan = result(containing: "Here is the draft plan")
        let reply = result(containing: "Durable Object approach")
        XCTAssertTrue(plan.waitForExistence(timeout: 8))
        XCTAssertFalse(reply.exists)
        capture("Sent search")
        all.tap()
        XCTAssertEqual(field.value as? String, query)
        XCTAssertTrue(reply.waitForExistence(timeout: 8))
        XCTAssertFalse(plan.exists)
        capture("All Mail matches")
        sent.tap()
        XCTAssertEqual(field.value as? String, query)
        XCTAssertTrue(plan.waitForExistence(timeout: 8))
        XCTAssertFalse(reply.exists)
    }

    func testSearchOpensTheMatchingAttachment() async throws {
        let app = try await openDemo()
        let search = app.searchFields.firstMatch
        if !search.waitForExistence(timeout: 2) { app.buttons["Search"].firstMatch.tap() }
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("trip photos favorite")
        let result = app.descendants(matching: .any)["conversation.Trip photos"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["All Mail"].firstMatch.isSelected)
        XCTAssertTrue(app.descendants(matching: .any)["conversation.Workers migration plan"].firstMatch.waitForNonExistence(timeout: 6))
        capture("Highlighted results")
        app.buttons["Inbox"].firstMatch.tap()
        XCTAssertEqual(search.value as? String, "trip photos favorite")
        XCTAssertTrue(result.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Inbox"].firstMatch.isSelected)
        result.tap()
        let image = app.webViews.images.firstMatch
        XCTAssertTrue(image.waitForExistence(timeout: 10))
        XCTAssertTrue(image.wait(for: \.isHittable, toEqual: true, timeout: 8))
        let attachment = app.buttons["lake.png"].firstMatch
        XCTAssertTrue(attachment.waitForExistence(timeout: 5))
        XCTAssertTrue(app.images["Has attachments"].firstMatch.exists)
        XCTAssertFalse(app.buttons["ridge.png"].exists)
        capture("Inline photo and attached photo")
        attachment.tap()
        XCTAssertTrue(app.otherElements["Image canvas"].firstMatch.waitForExistence(timeout: 8))
        capture("Photo")
    }

    func testPaperclipMarksOnlyTheReplyWithFiles() async throws {
        let app = try await openDemo()
        let search = app.searchFields.firstMatch
        if !search.waitForExistence(timeout: 2) { app.buttons["Search"].firstMatch.tap() }
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("venue quote offsite")
        let thread = app.descendants(matching: .any)["conversation.Venue quote for the offsite"].firstMatch
        XCTAssertTrue(thread.waitForExistence(timeout: 8))
        thread.tap()

        // The newest reply has only a signature. The earlier one also has two files.
        let logo = app.webViews.images.firstMatch
        XCTAssertTrue(logo.wait(for: \.isHittable, toEqual: true, timeout: 10))
        let quote = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Has attachments'")).firstMatch
        if !quote.isHittable { app.swipeUp() }
        XCTAssertTrue(quote.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertTrue(quote.label.contains("Quote Q-3184 for the offsite"))
        XCTAssertEqual(app.images.matching(identifier: "Has attachments").count, 1)
        XCTAssertFalse(app.buttons["logo.png"].exists)
        let pdf = app.buttons["Q-3184.pdf"].firstMatch
        XCTAssertFalse(pdf.exists)
        capture("Collapsed reply with files")
        quote.tap()
        let menu = app.buttons["Menu options.csv"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 8))
        // The older reply's HTML takes its full height after its signature loads.
        app.swipeUp()
        XCTAssertTrue(app.webViews.images.element(boundBy: 1).waitForExistence(timeout: 8))
        if !menu.isHittable { app.swipeUp() }
        XCTAssertTrue(menu.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(pdf.exists)
        XCTAssertFalse(app.buttons["logo.png"].exists)
        capture("Files below the signature")
        menu.tap()
        XCTAssertTrue(app.staticTexts["Buffet lunch"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["31"].firstMatch.exists)
        capture("CSV in Quick Look")
        app.buttons["QLOverlayDoneButtonAccessibilityIdentifier"].firstMatch.tap()
        XCTAssertTrue(pdf.wait(for: \.isHittable, toEqual: true, timeout: 5))
        pdf.tap()
        XCTAssertTrue(app.navigationBars["Q-3184"].firstMatch.waitForExistence(timeout: 10))
        capture("PDF in Quick Look")
    }

    private func mailboxesWithOneDraft(_ app: XCUIApplication) -> XCUIElement {
        let menu = app.buttons["Mailboxes"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        // The system's vertical bar describes a numeric badge as "1 item".
        XCTAssertTrue(["1 draft", "1 item"].contains(menu.value as? String ?? ""))
        return menu
    }

    private func pill(_ email: String, in app: XCUIApplication, field: String = "To") -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == %@ AND value == %@", "recipientPill." + field, email)).firstMatch
    }

    private func pickPerson(_ name: String, email: String, in field: XCUIElement, app: XCUIApplication) {
        field.tap()
        field.typeText(name)
        let choice = app.buttons.matching(NSPredicate(format: "identifier == 'recipientSuggestion' AND label CONTAINS %@", email)).firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 6))
        capture("Complete " + name)
        choice.tap()
        XCTAssertTrue(choice.waitForNonExistence(timeout: 4))
        XCTAssertTrue(pill(email, in: app, field: field.label).exists)
    }

    func testRecipientListScrollsAboveKeyboard() async throws {
        let app = try await openDemo()
        app.buttons["Compose"].firstMatch.tap()
        let to = app.descendants(matching: .any)["recipient.To"].firstMatch
        XCTAssertTrue(to.waitForExistence(timeout: 5))
        to.tap()
        to.typeText("example")
        let choices = app.buttons.matching(identifier: "recipientSuggestion")
        XCTAssertTrue(choices.firstMatch.waitForExistence(timeout: 6))
        XCTAssertGreaterThan(choices.count, 2)
        let list = app.scrollViews["recipientSuggestions"].firstMatch
        XCTAssertTrue(list.exists)
        XCTAssertGreaterThanOrEqual(list.frame.minY, to.frame.maxY)
        if app.keyboards.firstMatch.waitForExistence(timeout: 4) {
            XCTAssertLessThanOrEqual(list.frame.maxY, app.keyboards.firstMatch.frame.minY + 1)
        }
        capture("People")
        // The Mailroom ranks contacts by correspondence. The last address changes as mail arrives.
        let last = choices.element(boundBy: choices.count - 1)
        XCTAssertGreaterThan(last.frame.midY, list.frame.maxY)
        list.swipeUp()
        let bounds = list.frame
        let center = CGPoint(x: last.frame.midX, y: last.frame.midY)
        XCTAssertTrue(bounds.contains(center))
        let selected = last.label
        capture("End of suggestions")
        // Tap the point the user sees, without letting XCTest scroll the list again.
        list.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: center.x - bounds.minX, dy: center.y - bounds.minY)).tap()
        XCTAssertTrue(choices.firstMatch.waitForNonExistence(timeout: 4))
        let email = try XCTUnwrap(app.buttons["recipientPill.To"].firstMatch.value as? String)
        XCTAssertTrue(email.contains("@") && selected.contains(email))
    }

    func testCompleteRecipients() async throws {
        let app = try await openDemo()
        app.buttons["Compose"].firstMatch.tap()
        let to = app.descendants(matching: .any)["recipient.To"].firstMatch
        XCTAssertTrue(to.waitForExistence(timeout: 5))
        pickPerson("ada", email: "ada@example.com", in: to, app: app)
        app.buttons["Add Cc"].firstMatch.tap()
        let cc = app.descendants(matching: .any)["recipient.Cc"].firstMatch
        pickPerson("priya", email: "priya@example.com", in: cc, app: app)
        XCTAssertTrue(pill("ada@example.com", in: app).exists)
        capture("Completed recipients")
    }

    func testReturnCompletesThenAdvancesThroughTheVisibleFields() async throws {
        let app = try await openDemo()
        app.buttons["Compose"].firstMatch.tap()
        let to = app.descendants(matching: .any)["recipient.To"].firstMatch
        let subject = app.textFields["subjectField"].firstMatch
        let choice = app.buttons["recipientSuggestion"].firstMatch
        let keyboard = app.keyboards.firstMatch
        // typeText simulates a hardware keyboard and hides the one we're testing.
        func type(_ letters: String) {
            for letter in letters {
                keyboard.keys.matching(NSPredicate(format: "label ==[c] %@", String(letter))).firstMatch.tap()
            }
        }
        func next() {
            XCTAssertTrue(keyboard.exists)
            keyboard.buttons.matching(NSPredicate(format: "label ==[c] 'Next'")).firstMatch.tap()
            XCTAssertTrue(keyboard.exists)
        }
        XCTAssertTrue(to.waitForExistence(timeout: 5))
        to.tap()
        type("ada")
        XCTAssertTrue(choice.waitForExistence(timeout: 6))
        next()
        XCTAssertTrue(choice.waitForNonExistence(timeout: 4))
        capture("Completed To")
        XCTAssertTrue(pill("ada@example.com", in: app).exists)
        next()
        type("Map")
        XCTAssertEqual(subject.value as? String, "Map")

        app.buttons["Add Cc"].firstMatch.tap()
        let cc = app.descendants(matching: .any)["recipient.Cc"].firstMatch
        XCTAssertTrue(cc.waitForExistence(timeout: 4))
        to.tap()
        next()
        type("priya")
        XCTAssertTrue(choice.waitForExistence(timeout: 6))
        next()
        XCTAssertTrue(choice.waitForNonExistence(timeout: 4))
        XCTAssertTrue(pill("priya@example.com", in: app, field: "Cc").exists)
        next()
        next()
        type("Hi")
        keyboard.buttons.matching(NSPredicate(format: "label ==[c] 'Return'")).firstMatch.tap()
        type("A")
        XCTAssertEqual(app.textViews["messageBody"].value as? String, "Hi\nA")
        XCTAssertEqual(subject.value as? String, "Map")
        for field in [to, cc] {
            XCTAssertEqual(field.value as? String ?? "", "")
        }
        capture("Return to message")
    }

    func testRemovingRecipientsKeepsTheOtherPillsAndDraft() async throws {
        let app = try await openDemo()
        app.buttons["Compose"].firstMatch.tap()
        let to = app.textFields["recipient.To"].firstMatch
        XCTAssertTrue(to.waitForExistence(timeout: 5))
        pickPerson("ada", email: "ada@example.com", in: to, app: app)
        pickPerson("priya", email: "priya@example.com", in: to, app: app)
        let ada = pill("ada@example.com", in: app)
        let priya = pill("priya@example.com", in: app)
        capture("Two recipients")
        pickPerson("kwa", email: "kwame@example.net", in: to, app: app)
        let kwame = pill("kwame@example.net", in: app)
        XCTAssertTrue(kwame.wait(for: \.isHittable, toEqual: true, timeout: 3))
        capture("More recipients")
        kwame.tap()
        XCTAssertFalse(kwame.exists)
        ada.tap()
        XCTAssertFalse(ada.exists)
        XCTAssertTrue(priya.exists)
        app.terminate()
        app.launch()
        mailboxesWithOneDraft(app).tap()
        app.buttons["Drafts"].firstMatch.tap()
        app.buttons.containing(NSPredicate(format: "label CONTAINS 'priya@example.com'")).firstMatch.tap()
        XCTAssertTrue(priya.waitForExistence(timeout: 5))
        XCTAssertFalse(ada.exists)
        to.tap()
        app.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertTrue(priya.waitForNonExistence(timeout: 3))
        XCTAssertFalse(app.buttons["sendMessage"].firstMatch.isEnabled)
    }

    func testCompleteReplyRecipient() async throws {
        let app = try await openDemo()
        app.descendants(matching: .any)["conversation.Workers migration plan"].firstMatch.tap()
        let reply = app.buttons["Reply"].firstMatch
        XCTAssertTrue(reply.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        reply.tap()
        let to = app.descendants(matching: .any)["recipient.To"].firstMatch
        XCTAssertTrue(to.waitForExistence(timeout: 5))
        let original = try XCTUnwrap(to.value as? String)
        to.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.5)).tap()
        to.typeText(", kwa")
        let match = app.buttons["recipientSuggestion"].firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: 6))
        match.tap()
        XCTAssertTrue(pill(original, in: app).exists)
        XCTAssertTrue(pill("kwame@example.net", in: app).exists)
        capture("Completed reply")
    }

    func testCompleteForwardRecipient() async throws {
        let app = try await openDemo()
        app.descendants(matching: .any)["conversation.Workers migration plan"].firstMatch.tap()
        let forward = app.buttons["Forward"].firstMatch
        XCTAssertTrue(forward.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        forward.tap()
        let to = app.descendants(matching: .any)["recipient.To"].firstMatch
        XCTAssertTrue(to.waitForExistence(timeout: 5))
        pickPerson("priya", email: "priya@example.com", in: to, app: app)
        capture("Completed forward")
    }

    func testClosingAnEmptyBodyDiscardsWithoutAskingAndWrittenMailStillAsks() async throws {
        let app = try await openDemo()
        let compose = app.buttons["Compose"].firstMatch
        let close = app.buttons["Close"].firstMatch
        let menu = app.buttons["Mailboxes"].firstMatch
        let subject = app.descendants(matching: .any)["subjectField"].firstMatch
        compose.tap()
        XCTAssertTrue(subject.waitForExistence(timeout: 6))
        subject.tap()
        subject.typeText("Only a subject")
        let body = app.textViews["messageBody"].firstMatch
        body.tap()
        body.typeText("   ")
        close.tap()
        XCTAssertTrue(compose.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertFalse(app.buttons["saveDraft"].exists)
        XCTAssertEqual(menu.value as? String ?? "", "")

        compose.tap()
        XCTAssertTrue(body.waitForExistence(timeout: 5))
        body.tap()
        body.typeText("Keep until I choose.")
        close.tap()
        let delete = app.buttons["Delete Draft"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["saveDraft"].firstMatch.exists)
        capture("Written draft")
        delete.tap()
        XCTAssertTrue(compose.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertEqual(menu.value as? String ?? "", "")
    }

    func testDeletingASavedDraftRemovesTheRowAndBadgeAcrossRelaunch() async throws {
        let app = try await openDemo()
        writeMessage(app, subject: "Delete this draft")
        app.buttons["Close"].firstMatch.tap()
        app.buttons["saveDraft"].firstMatch.tap()
        let menu = mailboxesWithOneDraft(app)
        menu.tap()
        app.buttons["Drafts"].firstMatch.tap()
        let row = app.buttons.containing(NSPredicate(format: "label CONTAINS 'Delete this draft'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        row.press(forDuration: 0.8)
        let delete = app.buttons["Delete Draft"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 4))
        capture("Delete saved draft")
        delete.tap()
        XCTAssertFalse(row.exists)
        XCTAssertTrue(app.staticTexts["No Drafts"].firstMatch.waitForExistence(timeout: 4))
        capture("After deleting draft")
        goBack(app)
        XCTAssertTrue(menu.waitForExistence(timeout: 6))
        XCTAssertEqual(menu.value as? String ?? "", "")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Edit"].firstMatch.wait(for: \.isEnabled, toEqual: true, timeout: 15))
        XCTAssertEqual(menu.value as? String ?? "", "")
        menu.tap()
        app.buttons["Drafts"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["No Drafts"].firstMatch.waitForExistence(timeout: 4))
    }

    func testNewMessageSurvivesRelaunch() async throws {
        let app = try await openDemo()
        XCTAssertEqual(app.buttons["Mailboxes"].firstMatch.value as? String ?? "", "")
        let compose = app.buttons["Compose"]
        XCTAssertTrue(compose.waitForExistence(timeout: 6))
        compose.tap()
        let subject = app.descendants(matching: .any)["subjectField"].firstMatch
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
        XCTAssertFalse(app.buttons["Drafts"].firstMatch.exists)
        pullToRefresh(app)
        capture("Draft badge")
        mailboxesWithOneDraft(app).tap()
        let drafts = app.buttons["Drafts"].firstMatch
        XCTAssertTrue(drafts.waitForExistence(timeout: 5))
        capture("Drafts menu")
        XCTAssertEqual(drafts.label, "Drafts (1)")
        drafts.tap()
        let saved = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Saturday plans")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        saved.tap()
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        XCTAssertEqual(message.value as? String, "Meet at the north gate.")
    }

    #if targetEnvironment(simulator)
    func testFoldingKeepsTheConversationAndReply() async throws {
        // The 27.2 Duo simulator exposes a hinge but rejects reading its angle.
        guard #available(iOS 27.3, *), let hinge = XCUIDevice.shared.hinge else {
            throw XCTSkip("Requires the iPhone Duo simulator on iOS 27.3 or later.")
        }
        let initial = hinge.angle
        defer { hinge.angle = initial }
        hinge.angle = 0
        let app = try await openDemo()
        let cover = app.frame
        let row = app.descendants(matching: .any)["conversation.Workers migration plan"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        let body = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Durable Object approach")).firstMatch
        XCTAssertTrue(body.waitForExistence(timeout: 8))

        hinge.angle = .pi
        XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertTrue(body.isHittable)
        let open = app.frame
        XCTAssertNotEqual(open, cover)
        capture("Open conversation")
        app.buttons["Reply"].firstMatch.tap()
        let message = app.textViews["messageBody"].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        message.tap()
        let text = "I agree with the plan."
        message.typeText(text)

        hinge.angle = 0
        XCTAssertTrue(app.wait(for: \.frame, toEqual: cover, timeout: 6))
        XCTAssertEqual(message.value as? String, text)
        capture("Folded reply")
        message.typeText(" Thanks!")
        hinge.angle = .pi
        XCTAssertTrue(app.wait(for: \.frame, toEqual: open, timeout: 6))
        XCTAssertEqual(message.value as? String, text + " Thanks!")
        capture("Unfolded reply")
        app.buttons["Close"].firstMatch.tap()
        app.buttons["Delete Draft"].firstMatch.tap()
        XCTAssertTrue(body.wait(for: \.isHittable, toEqual: true, timeout: 6))

        hinge.angle = 0
        XCTAssertTrue(app.wait(for: \.frame, toEqual: cover, timeout: 6))
        XCTAssertTrue(body.isHittable)
        XCTAssertFalse(row.exists && row.isHittable)
        capture("Folded conversation")
    }
    #endif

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
        app.buttons["Close"].firstMatch.tap()
        app.buttons["saveDraft"].firstMatch.tap()
        XCTAssertTrue(resume.waitForExistence(timeout: 8))

        // Discard the saved reply from inside the thread. The first view back must
        // already reflect the deletion, even if the move to Trash is still pending.
        resume.tap()
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["attach"].firstMatch.isHittable)
        XCTAssertEqual(message.value as? String, text)
        capture("Reopened reply")
        app.buttons["Close"].firstMatch.tap()
        let delete = app.buttons["Delete Draft"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 4))
        delete.tap()
        XCTAssertFalse(message.exists)
        XCTAssertTrue(reply.isHittable)
        XCTAssertFalse(resume.exists)
        capture("Reply discarded")
        goBack(app)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertFalse(row.label.contains("I agree with both changes"))
        capture("Preview after deleting reply")
        XCTAssertEqual(app.buttons["Mailboxes"].firstMatch.value as? String ?? "", "")
    }

    private func writeMessage(_ app: XCUIApplication, subject: String, recipient: String = "demo-receiver@example.com") {
        app.buttons["Compose"].firstMatch.tap()
        let to = app.descendants(matching: .any)["recipient.To"].firstMatch
        XCTAssertTrue(to.waitForExistence(timeout: 6))
        to.tap()
        to.typeText(recipient)
        let title = app.descendants(matching: .any)["subjectField"].firstMatch
        title.tap()
        title.typeText(subject)
        let message = app.textViews["messageBody"].firstMatch
        message.tap()
        message.typeText("Meet at the north gate.")
    }

    func testFailedSendReturnsToWriting() async throws {
        let app = try await openDemo()
        writeMessage(app, subject: "Check delivery", recipient: "test@unreachable.example")
        let tapped = ContinuousClock.now
        app.buttons["sendMessage"].firstMatch.tap()
        let undo = app.buttons["undoSend"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Compose"].firstMatch.isHittable)
        XCTAssertTrue(undo.waitForNonExistence(timeout: 6))
        let elapsed = tapped.duration(to: .now)
        XCTAssertGreaterThan(elapsed, .seconds(4))
        XCTAssertLessThan(elapsed, .seconds(8))
        let review = app.buttons["Review"].firstMatch
        XCTAssertTrue(review.waitForExistence(timeout: 30))
        review.tap()
        let edit = app.buttons["Return to Draft"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        capture("Failed send")
        edit.tap()
        let body = app.textViews["messageBody"].firstMatch
        XCTAssertTrue(body.waitForExistence(timeout: 10))
        XCTAssertEqual(body.value as? String, "Meet at the north gate.")
    }

    func testSendFromSavedDraftAfterRelaunch() async throws {
        let app = try await openDemo()
        writeMessage(app, subject: "On the phone")
        app.buttons["Close"].firstMatch.tap()
        app.buttons["saveDraft"].firstMatch.tap()
        let menu = mailboxesWithOneDraft(app)
        app.terminate()
        app.launch()
        XCTAssertTrue(menu.waitForExistence(timeout: 12))
        menu.tap()
        app.buttons["Drafts"].firstMatch.tap()
        let saved = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "On the phone")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        saved.tap()
        let send = app.buttons["sendMessage"].firstMatch
        XCTAssertTrue(send.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        send.tap()
        let undo = app.buttons["undoSend"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 6))
        capture("Undo from Drafts")
        undo.tap()
        let body = app.textViews["messageBody"].firstMatch
        XCTAssertTrue(body.waitForExistence(timeout: 8))
        XCTAssertEqual(body.value as? String, "Meet at the north gate.")
    }

    func testEmailLinksOpenTheComposerAndPreserveDraftsAcrossLaunches() async throws {
        let app = try await openDemo()
        let link = try XCTUnwrap(URL(string: "mailto:sam+plans@example.org?cc=pat%40example.org&subject=Trail%20plans&body=Lunch%20%26%20a%20walk"))
        app.open(link)
        let subject = app.descendants(matching: .any)["subjectField"].firstMatch
        let message = app.textViews["messageBody"].firstMatch
        XCTAssertTrue(subject.waitForExistence(timeout: 12))
        XCTAssertEqual(subject.value as? String, "Trail plans")
        XCTAssertEqual(message.value as? String, "Lunch & a walk")
        XCTAssertTrue(pill("sam+plans@example.org", in: app).exists)
        XCTAssertTrue(pill("pat@example.org", in: app, field: "Cc").exists)
        XCTAssertTrue(app.buttons["sendMessage"].firstMatch.isEnabled)
        capture("Email link")
        message.tap()
        message.typeText("!")
        let edited = try XCTUnwrap(message.value as? String)
        XCTAssertTrue(edited.contains("!"))
        let other = try XCTUnwrap(URL(string: "mailto:new@example.org?subject=Another%20plan"))
        // XCTest opens the URL by launching the app again. The edited message must survive.
        app.terminate()
        app.open(other)
        XCTAssertTrue(pill("new@example.org", in: app).waitForExistence(timeout: 12))
        XCTAssertEqual(subject.value as? String, "Another plan")
        app.buttons["Close"].firstMatch.tap()
        mailboxesWithOneDraft(app).tap()
        app.buttons["Drafts"].firstMatch.tap()
        let saved = app.buttons.containing(NSPredicate(format: "label CONTAINS 'Trail plans'")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        saved.tap()
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        XCTAssertEqual(message.value as? String, edited)
    }

    func testAttachmentChoices() async throws {
        let app = try await openDemo()
        app.buttons["Compose"].firstMatch.tap()
        let paperclip = app.buttons["attach"].firstMatch
        XCTAssertTrue(paperclip.waitForExistence(timeout: 5))
        let send = app.buttons["sendMessage"].firstMatch
        XCTAssertTrue(paperclip.isHittable)
        XCTAssertGreaterThan(paperclip.frame.midY, send.frame.maxY)
        capture("Attach in composer")
        paperclip.tap()
        let files = app.buttons["Attach Files"].firstMatch
        XCTAssertTrue(files.waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["Photo Library"].firstMatch.exists)
        capture("Attachment choices")
        app.buttons["Photo Library"].firstMatch.tap()
        let cancel = app.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 7))
        cancel.tap()
        XCTAssertTrue(paperclip.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertFalse(app.buttons["sendMessage"].firstMatch.isEnabled)
    }

    func testUndoSendRestoresTheSameDraft() async throws {
        let app = try await openDemo()
        writeMessage(app, subject: "The north gate")
        let send = app.buttons["sendMessage"].firstMatch
        XCTAssertTrue(send.isEnabled)
        capture("Send")
        send.tap()
        let undo = app.buttons["undoSend"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 6))
        XCTAssertEqual(undo.label, "Undo Send")
        XCTAssertFalse(app.staticTexts["Sending…"].exists)
        capture("Undo")
        undo.tap()
        let body = app.textViews["messageBody"].firstMatch
        XCTAssertTrue(body.waitForExistence(timeout: 8))
        XCTAssertEqual(body.value as? String, "Meet at the north gate.")
        XCTAssertEqual(app.descendants(matching: .any)["subjectField"].firstMatch.value as? String, "The north gate")
        XCTAssertTrue(send.isEnabled)
        capture("Undone")
    }

    func testSendSurvivesRelaunchAndReachesSent() async throws {
        let app = try await openDemo()
        let title = "Park plans " + UUID().uuidString.prefix(6)
        writeMessage(app, subject: title)
        app.buttons["sendMessage"].firstMatch.tap()
        XCTAssertTrue(app.buttons["undoSend"].firstMatch.waitForExistence(timeout: 6))
        app.terminate()
        app.launch()
        let menu = app.buttons["Mailboxes"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 12))
        menu.tap()
        let sent = app.buttons["Sent"].firstMatch
        XCTAssertTrue(sent.wait(for: \.isHittable, toEqual: true, timeout: 5))
        sent.tap()
        XCTAssertTrue(app.staticTexts["Sent"].firstMatch.waitForExistence(timeout: 5))
        let row = app.descendants(matching: .any)["conversation." + title].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["undoSend"].exists)
        capture("Sent")
        menu.tap()
        app.buttons["Drafts"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["No Drafts"].waitForExistence(timeout: 6))
    }

    private func capture(_ name: String) {
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = name
        capture.lifetime = .keepAlways
        add(capture)
    }
}
