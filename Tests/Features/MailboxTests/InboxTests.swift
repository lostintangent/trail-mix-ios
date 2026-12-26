import Foundation
import Mailroom
import Testing
@testable import Mailbox

/// Test data only. The app uses the same Mailroom queries for every connection.
struct SampleMailbox: Decodable {
    struct Thread: Decodable {
        let messages: [Message]
        let summary: ConversationSummary
        let bodies: [MessageBody]
    }
    let accounts: [Account]
    let threads: [Thread]

    static func load() throws -> Self {
        let file = try #require(Bundle.module.url(forResource: "Mailbox", withExtension: "json"))
        return try JSONDecoder.mailroom().decode(Self.self, from: Data(contentsOf: file))
    }
}

@Test func accountStampsOnlyDistinguishAccountsInASharedView() {
    #expect(!MailScope().showsAccountStamps(accountCount: 1))
    #expect(MailScope().showsAccountStamps(accountCount: 2))
    #expect(!MailScope(account: "work").showsAccountStamps(accountCount: 2))
    let search = MailScope(account: "work", search: "planning")
    #expect(search.showsAccountStamps(accountCount: 2))
    #expect(!search.showsAccountStamps(accountCount: 1))
}

@Test func unreadBadgeCountsMessagesAcrossInboxesOnly() throws {
    let folders = try JSONDecoder().decode([MailFolder].self, from: Data(#"""
        [{"account":"personal","path":"Mail","role":"inbox","unread":144},
         {"account":"work","path":"Received","role":"inbox","unread":14},
         {"account":"work","path":"Spam","role":"junk","unread":31},
         {"account":"personal","path":"Inbox","role":"archive","unread":6},
         {"account":"personal","path":"Nested","unread":2}]
        """#.utf8))
    #expect(folders.inboxUnread == 158)
    #expect(folders.filter { $0.role != .inbox }.inboxUnread == 0)
    let saved = try JSONDecoder().decode([MailFolder].self, from: Data(#"""
        [{"account":"personal","path":"Mail","role":"inbox"}]
        """#.utf8))
    #expect((folders + saved).inboxUnread == nil)
}

@Test func bulkMovesUseFolderRolesAndLeaveOtherCopiesAlone() throws {
    let thread = try #require(SampleMailbox.load().threads.first)
    let account = thread.summary.account
    let folders = try JSONDecoder().decode([MailFolder].self, from: Data(#"""
      [{"path":"INBOX","account":"\#(account)","role":"inbox","name":"Other","unread":1,"total":2},
       {"path":"Sent","account":"\#(account)","role":"sent","name":"Inbox","unread":0,"total":1}]
      """#.utf8))
    let inbox = thread.messages.filter { $0.path == "INBOX" }.map(\.id)
    #expect(inbox.count == 2)
    let messages = thread.messages
    #expect(MailAction.trash.targets(in: messages, scope: MailScope(), folders: folders) == inbox)
    #expect(MailAction.archive.targets(in: messages, scope: MailScope(search: "migration"), folders: folders) == inbox)
    #expect(MailAction.trash.targets(in: messages, scope: MailScope(account: "other"), folders: folders).isEmpty)
    #expect(MailAction.restore.targets(in: messages, scope: MailScope(folder: .trash), folders: folders).isEmpty)
    #expect(MailAction.trash.targets(in: messages, scope: MailScope(), folders: []).isEmpty)
}

@Test func junkUsesTheAccountRoleAndMovesOnlyThatCopyToInbox() throws {
    let messages = try #require(SampleMailbox.load().threads.first).messages
    let target = try #require(messages.first)
    let folders = try JSONDecoder().decode([MailFolder].self, from: Data(#"""
    [{"path":"\#(target.path)","account":"\#(target.account)","role":"junk"},
     {"path":"Spam","account":"\#(target.account)","role":"archive"}]
    """#.utf8))
    let scope = MailScope(folder: .junk)
    #expect(scope.includes(folders[0]))
    #expect(!scope.includes(folders[1]))
    #expect(!MailScope(account: "other", folder: .junk).includes(folders[0]))
    let action = scope.folder.moveAction
    #expect(action.role == .inbox)
    #expect(action.targets(in: messages, scope: scope, folders: folders) ==
        messages.filter { $0.id.folder == target.id.folder }.map(\.id))
}

@Test func readingAndUnflaggingApplyToTheThreadWhileFlaggingAndUnreadTargetOnlyTheNewest() throws {
    let messages = try #require(SampleMailbox.load().threads.first).messages
    let newest = try #require(messages.first)
    for action in [MailAction.mark(.flagged(true)), .mark(.seen(false))] {
        #expect(action.targets(in: messages.reversed(), scope: MailScope(), folders: []) == [newest.id])
    }
    for action in [MailAction.mark(.flagged(false)), .mark(.seen(true))] {
        #expect(action.targets(in: messages, scope: MailScope(), folders: []) == messages.map(\.id))
    }
}

@Test func unreadIsImmediateAndReversibleWhileTheServerChecksTheFolder() throws {
    let threads = try SampleMailbox.load().threads
    let all = threads.map { InboxItem.conversation($0.summary) }
    var rows = MailRows()
    rows.visible = all
    let unread = MailScope(unread: true)
    rows.switchView(from: MailScope(), to: unread)
    #expect(rows.visible.map(\.id) == threads.map(\.summary).filter { $0.unread > 0 }.map(\.id))
    rows.visible = []
    rows.switchView(from: unread, to: MailScope())
    #expect(rows.visible.map(\.id) == all.map(\.id))
    rows.switchView(from: MailScope(), to: unread)
    rows.switchView(from: unread, to: MailScope(folder: .sent))
    #expect(rows.visible.isEmpty)
    rows.switchView(from: MailScope(folder: .sent), to: MailScope())
    #expect(rows.visible.isEmpty)
}

@Test func theSavedInboxIsBoundToItsDeploymentAndMemberAndClearsOnSignOut() throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appending(path: "Inbox.store")
    let fixture = try SampleMailbox.load()
    let origin = try #require(URL(string: "https://mail.example"))
    let other = try #require(URL(string: "https://other.example"))
    let bundle = try JSONDecoder.mailroom().decode(InboxItem.self, from: Data(#"""
    {"kind":"bundle","id":"abc","repository":"studio/test","account":"a","date":"2026-09-17T11:51:00Z",
     "newest":{"title":"One issue","kind":"issue"},"threads":1,"count":1,"unread":1,"flagged":false}
    """#.utf8))
    let messages = fixture.threads.map { InboxItem.conversation($0.summary) } + [bundle]
    let page = InboxPage(accounts: fixture.accounts, folders: [], rows: messages)
    try InboxCache(at: url).save(page, origin: origin, member: "member")
    let disk = try InboxCache(at: url)
    #expect(disk.page(origin: other, member: "member") == nil)
    #expect(disk.page(origin: origin, member: "another") == nil)
    let restored = try #require(disk.page(origin: origin, member: "member"))
    #expect(restored.rows.map(\.id) == messages.map(\.id))
    #expect(restored.accounts.map(\.id) == fixture.accounts.map(\.id))
    disk.clear()
    #expect(try InboxCache(at: url).page(origin: origin, member: "member") == nil)
}

@Test func changesProjectOverRefetchesAndUndoReturnsOnlyTheOriginalRows() throws {
    let all = try SampleMailbox.load().threads.map { InboxItem.conversation($0.summary) }
    let unreadRow = all.first(where: \.isUnread)
    let first = try #require(unreadRow)
    let scope = MailScope()
    let read = MailChange(.mark(.seen(true)), scope: scope, rows: [first])
    let filtered = MailScope(unread: true)
    #expect(read.applying(to: all, in: filtered).allSatisfy { $0.id != first.id })
    #expect(!read.applying(to: [first], in: scope)[0].isUnread)
    let unread = MailChange(.mark(.seen(false)), scope: scope, rows: [first])
    let updated = unread.applying(to: read.applying(to: [first], in: scope), in: scope)
    #expect(updated[0].isUnread)
    let trash = MailChange(.trash, scope: scope, rows: [first])
    #expect(trash.applying(to: all.reversed(), in: scope).map(\.id) == all.reversed().filter { $0.id != first.id }.map(\.id))
    #expect(trash.applying(to: all, in: MailScope(folder: .trash)).map(\.id) == all.map(\.id))
    var page = MailRows()
    page.visible = all
    page.switchView(from: scope, to: filtered)
    page.settle(trash, in: filtered)
    page.switchView(from: filtered, to: scope)
    #expect(!page.visible.contains { $0.id == first.id })
    trash.undoRequested = true
    page.settle(trash, in: scope)
    #expect(Set(page.visible.map(\.id)) == Set(all.map(\.id)))
    #expect(trash.applying(to: all, in: scope).count == all.count)
    #expect(trash.applying(to: [], in: MailScope(account: "another")).isEmpty)
}

@Test func flagAndArchiveAreImmediateAndNeverMutateTheIncomingSnapshot() throws {
    var summary = try #require(SampleMailbox.load().threads.first).summary
    summary.flagged = false
    let item = InboxItem.conversation(summary)
    let flag = MailChange(.mark(.flagged(true)), scope: MailScope(), rows: [item])
    let flagged = flag.applying(to: [item], in: MailScope())
    guard case .conversation(let result) = try #require(flagged.first) else { Issue.record("Expected a thread"); return }
    #expect(result.flagged)
    #expect(!summary.flagged)
    let view = MailScope(folder: .flagged)
    let unflag = MailChange(.mark(.flagged(false)), scope: view, rows: flagged)
    #expect(unflag.applying(to: flagged, in: view).isEmpty)
    let archive = MailChange(.archive, scope: MailScope(), rows: [item])
    #expect(archive.applying(to: flagged, in: MailScope()).isEmpty)
}

@Test func unflagSurvivesStaleSnapshotsUntilTheLastRowIsGone() throws {
    var summary = try #require(SampleMailbox.load().threads.first).summary
    summary.flagged = true
    let item = InboxItem.conversation(summary)
    let view = MailScope(folder: .flagged)
    let now = ContinuousClock.now
    var rows = MailRows()
    rows.visible = [item]
    let change = MailChange(.mark(.flagged(false)), scope: view, rows: [item])
    rows.settle(change, in: view, now: now)
    #expect(rows.visible.isEmpty)
    rows.receive([item], in: view, next: nil, now: now + .seconds(1))
    #expect(rows.visible.isEmpty)
    rows.receive([], in: MailScope(), next: nil, now: now + .seconds(2))
    rows.receive([], in: view, next: 50, now: now + .seconds(3))
    rows.receive([item], in: view, next: nil, appending: true, now: now + .seconds(4))
    #expect(rows.visible.isEmpty)
    rows.receive([], in: view, next: nil, now: now + .seconds(5))
    // The next flag may come from a different device.
    rows.receive([item], in: view, next: nil, now: now + .seconds(6))
    #expect(rows.visible.map(\.id) == [item.id])
}

@Test func acceptedFlagsFollowTheRowAndYieldToNewerChangesOrTimeout() throws {
    var summary = try #require(SampleMailbox.load().threads.first).summary
    summary.flagged = true
    let item = InboxItem.conversation(summary)
    let view = MailScope(folder: .flagged)
    let inbox = MailScope()
    let now = ContinuousClock.now
    var rows = MailRows()
    rows.settle(MailChange(.mark(.flagged(false)), scope: view, rows: [item]), in: inbox, now: now)
    rows.receive([item], in: inbox, next: nil, now: now)
    #expect(rows.visible.first?.isFlagged == false)
    let unflagged = rows.visible
    rows.settle(MailChange(.mark(.flagged(true)), scope: inbox, rows: unflagged), in: inbox, now: now)
    rows.receive(unflagged, in: inbox, next: nil, now: now + .seconds(1))
    #expect(rows.visible.first?.isFlagged == true)
    rows.receive(unflagged, in: inbox, next: nil, now: now + .seconds(10))
    #expect(rows.visible.first?.isFlagged == false)
}

@Test func newestActionsSkipSavedRepliesAndUseTheCurrentOrderForTies() throws {
    func message(_ uid: Int, draft: Bool = false) throws -> Message {
        let json = #"""
        {"account":"a","path":"mail","uidValidity":1,"uid":\#(uid),"conversation":"c","date":"2026-10-02T01:01:01Z",
         "from":{"email":"ada@example.org"},"to":[],"cc":[],"subject":"Trip","preview":"","flags":{"draft":\#(draft)}}
        """#
        return try JSONDecoder.mailroom().decode(Message.self, from: Data(json.utf8))
    }
    let first = try message(1), last = try message(2), draft = try message(3, draft: true)
    for action in [MailAction.mark(.flagged(true)), .mark(.seen(false))] {
        #expect(action.targets(in: [first, last, draft], scope: MailScope(), folders: []) == [last.id])
        #expect(action.targets(in: [last, first, draft], scope: MailScope(), folders: []) == [first.id])
    }
}
