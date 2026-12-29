import Foundation
@testable import Mailroom
import Testing
@testable import Mailbox

private extension MailStore {
    mutating func finish(_ change: MailChange, now: ContinuousClock.Instant = .now) {
        begin(change)
        accept(change, now: now)
    }
}

private extension MailChange {
    func applying(to page: [InboxItem], in scope: MailScope) -> [InboxItem] {
        MailEdit.project([MailEdit(self)], over: page, in: scope)
    }
}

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
    var search = MailScope(account: "work", search: "planning")
    #expect(!search.showsAccountStamps(accountCount: 2))
    search.searchArea = .allMail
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
    var rows = MailStore()
    rows.receive(all, in: MailScope(), next: nil)
    let unread = MailScope(unread: true)
    rows.switchView(to: unread)
    #expect(rows.visible.map(\.id) == threads.map(\.summary).filter { $0.unread > 0 }.map(\.id))
    rows.receive([], in: unread, next: nil)
    rows.switchView(to: MailScope())
    #expect(rows.visible.map(\.id) == all.map(\.id))
    rows.switchView(to: unread)
    rows.switchView(to: MailScope(folder: .sent))
    #expect(rows.visible.isEmpty)
    rows.switchView(to: MailScope())
    #expect(rows.visible.map(\.id) == all.map(\.id))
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

@Test func onlyThumbnailsForTheCurrentInboxAndMemberSurviveRelaunch() throws {
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appending(path: "Inbox.store")
    let origin = try #require(URL(string: "https://mail.example"))
    let other = try #require(URL(string: "https://other.example"))
    let key = String(repeating: "a", count: 64)
    let bytes = Data([1, 2, 3])
    let row = ConversationSummary(id: "one", account: "work", subject: "", senders: [], recipients: [],
                                  preview: "", date: .now, count: 1, unread: 1, flagged: false,
                                  hasAttachments: false, avatar: key)
    let page = InboxPage(accounts: [], folders: [], rows: [.conversation(row)])
    do {
        let cache = try InboxCache(at: url)
        cache.save(page, origin: origin, member: "first")
        cache.saveThumbnail(bytes, for: key, origin: origin, member: "first")
    }
    let cache = try InboxCache(at: url)
    _ = try #require(cache.page(origin: origin, member: "first"))
    #expect(cache.thumbnail(key, origin: origin, member: "first") == bytes)
    #expect(cache.thumbnail(key, origin: other, member: "first") == nil)
    #expect(cache.thumbnail(key, origin: origin, member: "second") == nil)
    cache.save(InboxPage(accounts: [], folders: [], rows: []), origin: origin, member: "first")
    cache.saveThumbnail(bytes, for: key, origin: origin, member: "first")
    cache.save(page, origin: origin, member: "first")
    #expect(cache.thumbnail(key, origin: origin, member: "first") == nil)
    cache.saveThumbnail(bytes, for: key, origin: origin, member: "first")
    cache.save(page, origin: origin, member: "second")
    cache.saveThumbnail(bytes, for: key, origin: origin, member: "first")
    #expect(cache.thumbnail(key, origin: origin, member: "second") == nil)
    cache.clear()
    cache.saveThumbnail(bytes, for: key, origin: origin, member: "second")
    #expect(try InboxCache(at: url).page(origin: origin, member: "second") == nil)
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
    var page = MailStore()
    page.receive(all, in: scope, next: nil)
    page.switchView(to: filtered)
    page.finish(trash)
    page.switchView(to: scope)
    #expect(!page.visible.contains { $0.id == first.id })
    trash.undoRequested = true
    page.finish(trash)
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

@Test func aReadSurvivesStalePagesWithoutMaskingFlagsOrNewMail() throws {
    var summary = try #require(SampleMailbox.load().threads.first).summary
    summary.unread = 1
    summary.flagged = false
    let item = InboxItem.conversation(summary)
    let inbox = MailScope()
    let unread = MailScope(unread: true)
    let now = ContinuousClock.now
    var rows = MailStore()
    rows.receive([item], in: MailScope(), next: nil)
    rows.switchView(to: unread)
    let read = MailChange(.mark(.seen(true)), scope: unread, rows: [item])
    rows.finish(read, now: now)
    rows.finish(MailChange(.mark(.flagged(true)), scope: unread, rows: [item]), now: now)
    rows.receive([item], in: unread, next: nil, now: now)
    #expect(rows.visible.isEmpty)
    rows.switchView(to: inbox)
    #expect(rows.visible.first?.isUnread == false)
    #expect(rows.visible.first?.isFlagged == true)
    rows.receive([item], in: inbox, next: nil, now: now)
    #expect(rows.visible.first?.isUnread == false)
    #expect(rows.visible.first?.isFlagged == true)
    summary.unread = 0
    rows.receive([.conversation(summary)], in: inbox, next: nil, now: now)
    rows.receive([item], in: inbox, next: nil, now: now)
    #expect(rows.visible.first?.isUnread == true)
    #expect(rows.visible.first?.isFlagged == true)

    rows.finish(read, now: now)
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    var reply = try #require(JSONSerialization.jsonObject(with: encoder.encode(item)) as? [String: Any])
    reply["date"] = item.date.addingTimeInterval(60).ISO8601Format()
    let newer = try JSONDecoder.mailroom().decode(InboxItem.self, from: JSONSerialization.data(withJSONObject: reply))
    rows.receive([newer], in: inbox, next: nil, now: now)
    #expect(rows.visible.first?.isUnread == true)
    rows.finish(read, now: now)
    rows.receive([item], in: inbox, next: nil, now: now + .seconds(10))
    #expect(rows.visible.first?.isUnread == true)
}

@Test func unflagSurvivesStaleSnapshotsUntilTheLastRowIsGone() throws {
    var summary = try #require(SampleMailbox.load().threads.first).summary
    summary.flagged = true
    let item = InboxItem.conversation(summary)
    let view = MailScope(folder: .flagged)
    let now = ContinuousClock.now
    var rows = MailStore()
    rows.receive([item], in: view, next: nil)
    let change = MailChange(.mark(.flagged(false)), scope: view, rows: [item])
    rows.finish(change, now: now)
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
    var rows = MailStore()
    rows.finish(MailChange(.mark(.flagged(false)), scope: view, rows: [item]), now: now)
    rows.receive([item], in: inbox, next: nil, now: now)
    #expect(rows.visible.first?.isFlagged == false)
    let unflagged = rows.visible
    rows.finish(MailChange(.mark(.flagged(true)), scope: inbox, rows: unflagged), now: now)
    rows.receive(unflagged, in: inbox, next: nil, now: now + .seconds(1))
    #expect(rows.visible.first?.isFlagged == true)
    rows.receive(unflagged, in: inbox, next: nil, now: now + .seconds(10))
    #expect(rows.visible.first?.isFlagged == false)
}

@Test func newestActionsSkipSavedRepliesAndUseTheCurrentOrderForTies() throws {
    func message(_ uid: Int, draft: Bool = false) throws -> Message {
        let json = #"""
        {"account":"a","path":"mail","uidValidity":1,"uid":\#(uid),"conversation":"c","date":"2026-10-02T01:01:01Z",
         "from":{"email":"ada@example.org"},"to":[],"cc":[],"subject":"Trip","preview":"","hasAttachments":false,"flags":{"draft":\#(draft)}}
        """#
        return try JSONDecoder.mailroom().decode(Message.self, from: Data(json.utf8))
    }
    let first = try message(1), last = try message(2), draft = try message(3, draft: true)
    for action in [MailAction.mark(.flagged(true)), .mark(.seen(false))] {
        #expect(action.targets(in: [first, last, draft], scope: MailScope(), folders: []) == [last.id])
        #expect(action.targets(in: [last, first, draft], scope: MailScope(), folders: []) == [first.id])
    }
}

@Test func outOfOrderDeletesCannotResurrectEachOtherOrClobberAnUndo() throws {
    let all = try SampleMailbox.load().threads.map { InboxItem.conversation($0.summary) }
    try #require(all.count >= 3)
    let view = MailScope()
    let now = ContinuousClock.now
    let deletes = all.prefix(3).map { MailChange(.trash, scope: view, rows: [$0]) }
    var store = MailStore(inbox: all)
    for change in deletes {
        store.begin(change)
        store.begin(change)
    }
    #expect(store.pending.count == 3)
    #expect(store.visible.map(\.id) == all.dropFirst(3).map(\.id))
    #expect(store.snapshot.map(\.id) == all.map(\.id))
    store.accept(deletes[1], now: now)
    store.accept(deletes[1], now: now)
    #expect(store.pending.count == 2)
    #expect(store.inbox?.map(\.id) == all.filter { $0.id != all[1].id }.map(\.id))
    for _ in 0..<2 {
        store.receive(all, in: view, next: 50, now: now)
        #expect(store.visible.map(\.id) == all.dropFirst(3).map(\.id))
    }
    store.reject(deletes[0])
    store.reject(deletes[0])
    #expect(store.visible.map(\.id) == [all[0].id] + all.dropFirst(3).map(\.id))
    store.accept(deletes[2], now: now)
    store.receive([all[0]], in: view, next: 1, now: now)
    store.receive(Array(all.dropFirst()), in: view, next: nil, appending: true, now: now)
    #expect(store.visible.map(\.id) == [all[0].id] + all.dropFirst(3).map(\.id))

    deletes[2].undoRequested = true
    store.begin(deletes[2])
    #expect(store.visible.contains { $0.id == all[2].id })
    store.accept(deletes[2], now: now)
    let stale = all.filter { $0.id != all[2].id }
    for _ in 0..<2 {
        store.receive(stale, in: view, next: nil, now: now)
        #expect(store.visible.filter { $0.id == all[2].id }.count == 1)
        #expect(!store.visible.contains { $0.id == all[1].id })
    }
    store.switchView(to: MailScope(folder: .trash))
    store.receive([all[1]], in: MailScope(folder: .trash), next: nil, now: now)
    #expect(store.visible.map(\.id) == [all[1].id])
    store.switchView(to: view)
    #expect(!store.visible.contains { $0.id == all[1].id })
    let confirmed = all.filter { $0.id != all[1].id }
    store.receive(confirmed, in: view, next: nil, now: now)
    store.receive(all, in: view, next: nil, now: now)
    #expect(store.visible.map(\.id) == all.map(\.id))
}

@Test func anotherGestureOrAnAppendedPageCannotExpireADeleteOverOldData() throws {
    let all = try SampleMailbox.load().threads.map { InboxItem.conversation($0.summary) }
    try #require(all.count >= 3)
    let view = MailScope()
    let now = ContinuousClock.now
    var store = MailStore(inbox: [all[0], all[1]])
    store.finish(MailChange(.trash, scope: view, rows: [all[0]]), now: now)
    let later = now + .seconds(15)
    store.finish(MailChange(.mark(.flagged(true)), scope: view, rows: [all[1]]), now: later)
    #expect(store.visible.map(\.id) == [all[1].id])
    store.receive([all[1], all[2]], in: view, next: nil, appending: true, now: later)
    #expect(store.visible.map(\.id) == [all[1].id, all[2].id])
    #expect(store.visible.first?.isFlagged == true)
    store.receive(all, in: view, next: nil, now: later)
    #expect(store.visible.map(\.id) == all.map(\.id))
}

@Test func projectionIsIdempotentAndTheLastChoiceWinsBeforeFiltering() throws {
    var summary = try #require(SampleMailbox.load().threads.first).summary
    summary.unread = 1
    summary.flagged = true
    let item = InboxItem.conversation(summary)
    let view = MailScope(unread: true)
    let edits = [MailAction.mark(.seen(true)), .mark(.flagged(false)), .mark(.seen(false))].map {
        MailEdit(MailChange($0, scope: view, rows: [item]))
    }
    let once = MailEdit.project(edits, over: [item], in: view)
    let twice = MailEdit.project(edits, over: once, in: view)
    for result in [once, twice] {
        #expect(result.count == 1)
        #expect(result.first?.isUnread == true)
        #expect(result.first?.isFlagged == false)
    }
    #expect(item.isUnread && item.isFlagged)
}
