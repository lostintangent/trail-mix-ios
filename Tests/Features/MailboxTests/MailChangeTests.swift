import Foundation
import Testing
@testable import Mailbox
@testable import Mailroom

#if DEBUG
@Test(.enabled(if: UInt16(ProcessInfo.processInfo.environment["TRAIL_MIX_DEMO"] ?? "") != nil))
func launchGesturesStayLocalUntilTheSavedMailroomIsConfirmed() async throws {
    let port = try #require(UInt16(ProcessInfo.processInfo.environment["TRAIL_MIX_DEMO"] ?? ""))
    let client = try await MailroomClient(localDemoPort: port)
    let sample = try SampleMailbox.load()
    let rows = sample.threads.map { InboxItem.conversation($0.summary) }
    let page = InboxPage(accounts: sample.accounts, folders: [], rows: rows)
    let unread = rows.first(where: \.isUnread)
    let row = try #require(unread)
    let mailbox = Mailbox(client: client, page: page)
    mailbox.perform(.trash, on: [row])
    #expect(!mailbox.items.contains { $0.id == row.id })
    let deletion = try #require(mailbox.undoableTrash)
    #expect(deletion.work == nil)
    mailbox.undoTrash(deletion)
    #expect(mailbox.items.map(\.id) == rows.map(\.id))
    #expect(mailbox.store.pending.isEmpty)
    mailbox.finishOpening(online: true)
    #expect(deletion.work == nil)

    let offline = Mailbox(client: client, page: page)
    offline.scope.unread = true
    offline.openConversation(row.id)
    let read = try #require(offline.store.pending.first)
    #expect(read.opening == nil && read.work == nil)
    #expect(!offline.items.contains { $0.id == row.id })
    offline.scope = MailScope(folder: .sent)
    offline.finishOpening(online: false)
    #expect(offline.scope == MailScope())
    #expect(offline.store.pending.isEmpty)
    #expect(offline.items.map(\.id) == rows.map(\.id))
    #expect(offline.failure != nil)
    #expect(!offline.perform(.archive, on: [row]))

    let reset = Mailbox(client: client, page: page)
    reset.perform(.trash, on: [row])
    let change = try #require(reset.undoableTrash)
    reset.expire()
    reset.finishOpening(online: true)
    #expect(change.work == nil)
    #expect(reset.store.pending.isEmpty && reset.items.isEmpty && reset.undoableTrash == nil)
}

@Test(.enabled(if: UInt16(ProcessInfo.processInfo.environment["TRAIL_MIX_DEMO"] ?? "") != nil))
func openingReadsOnceEvenIfTheUnreadFilterHidesTheSelection() async throws {
    let port = try #require(UInt16(ProcessInfo.processInfo.environment["TRAIL_MIX_DEMO"] ?? ""))
    let client = try await MailroomClient(localDemoPort: port)
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let cache = try InboxCache(at: folder.appending(path: "Inbox.store"))
    let mailbox = Mailbox(client: client, cache: cache)
    await mailbox.refresh()
    let item = try #require(mailbox.items.first {
        if case .conversation(let row) = $0 { return row.title == "Q4 planning" }
        return false
    })
    if !item.isUnread {
        mailbox.perform(.mark(.seen(false)), on: [item])
        await mailbox.store.pending.last?.work?.value
    }
    mailbox.scope.unread = true
    #expect(mailbox.items.contains { $0.id == item.id })
    mailbox.openConversation(item.id)
    // Assert before giving the query or the write any opportunity to run.
    #expect(!mailbox.items.contains { $0.id == item.id })
    #expect(mailbox.store.readerItem?.id == item.id)
    #expect(mailbox.store.readerItem?.isUnread == false)
    mailbox.openConversation(item.id)
    #expect(mailbox.store.pending.count == 1)
    let work = try #require(mailbox.store.pending.first?.work)
    mailbox.scope = MailScope(folder: .sent)
    await work.value
    #expect(mailbox.failure == nil)
    let saved = try #require(cache.page(origin: client.origin, member: client.cache))
    #expect(saved.rows.first { $0.id == item.id }?.isUnread == false)
    mailbox.scope = MailScope()
    #expect(mailbox.items.first { $0.id == item.id }?.isUnread == false)
    mailbox.store.selected = nil
    mailbox.openConversation(item.id)
    #expect(mailbox.store.pending.isEmpty)
    mailbox.perform(.mark(.seen(false)), on: [item])
    await mailbox.store.pending.last?.work?.value
    await mailbox.refresh()
    mailbox.openConversation(item.id)
    #expect(mailbox.store.pending.isEmpty)
    #expect(mailbox.store.readerItem?.isUnread == true)
}

@Test(.enabled(if: UInt16(ProcessInfo.processInfo.environment["TRAIL_MIX_DEMO"] ?? "") != nil))
func immediateUndoAndRapidFlagChangesSurviveAnOverlappingRefresh() async throws {
    let port = try #require(UInt16(ProcessInfo.processInfo.environment["TRAIL_MIX_DEMO"] ?? ""))
    let client = try await MailroomClient(localDemoPort: port)
    let mailbox = Mailbox(client: client)
    await mailbox.refresh()
    let picked = mailbox.items.first { item in
        guard case .conversation(let row) = item else { return false }
        return row.title == "Workers migration plan"
    }
    let item = try #require(picked)
    func current() -> ConversationSummary? {
        guard case .conversation(let row) = mailbox.items.first(where: { $0.id == item.id }) else { return nil }
        return row
    }
    let original = try #require(current()).flagged
    // No suspension between the gesture and the assertion. The Mailroom cannot have answered yet.
    mailbox.perform(.trash, on: [item])
    #expect(current() == nil)
    let change = try #require(mailbox.undoableTrash)
    mailbox.undoTrash(change)
    #expect(current() != nil)
    #expect(mailbox.undoableTrash == nil)
    mailbox.perform(.mark(.flagged(!original)), on: [item])
    #expect(current()?.flagged == !original)
    mailbox.perform(.mark(.flagged(original)), on: [item])
    #expect(current()?.flagged == original)
    let work = try #require(mailbox.store.pending.last?.work)
    await mailbox.refresh()
    #expect(current()?.flagged == original)
    await work.value
    await mailbox.refresh()
    #expect(current()?.flagged == original)
    #expect(mailbox.store.pending.isEmpty)
    #expect(mailbox.failure == nil)
}

@Test(.enabled(if: UInt16(ProcessInfo.processInfo.environment["TRAIL_MIX_DEMO"] ?? "") != nil))
func returningToInboxImmediatelyProjectsPendingAndSettledMovesOverTheSavedPage() async throws {
    let port = try #require(UInt16(ProcessInfo.processInfo.environment["TRAIL_MIX_DEMO"] ?? ""))
    let client = try await MailroomClient(localDemoPort: port)
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let cache = try InboxCache(at: folder.appending(path: "Inbox.store"))
    let mailbox = Mailbox(client: client, cache: cache)
    await mailbox.refresh()
    let total = try #require(mailbox.inboxUnread)
    #expect(total > 0)
    let saved = try #require(cache.page(origin: client.origin, member: client.cache))
    #expect(Mailbox(client: client, page: saved).inboxUnread == nil)
    mailbox.scope = MailScope(account: mailbox.accounts.first?.id, folder: .sent)
    await mailbox.refresh()
    #expect(mailbox.inboxUnread == total)
    mailbox.scope = MailScope()
    let ids = mailbox.items.map(\.id)
    let item = try #require(mailbox.items.first)
    // No awaits after the first page. Navigation must work before any response can arrive.
    for action in [MailAction.archive, .trash] {
        let change = MailChange(action, scope: MailScope(), rows: [item])
        mailbox.store.begin(change)
        mailbox.scope = MailScope(folder: .archive)
        #expect(mailbox.items.isEmpty)
        mailbox.scope = MailScope()
        #expect(mailbox.loadState == .ready)
        #expect(mailbox.items.map(\.id) == Array(ids.dropFirst()))
        mailbox.store.reject(change) // a refusal removes only the pending change
        #expect(mailbox.items.map(\.id) == ids)
    }
    let trash = MailChange(.trash, scope: MailScope(), rows: [item])
    mailbox.scope = MailScope(folder: .sent)
    mailbox.store.begin(trash)
    mailbox.settle(trash)
    mailbox.scope = MailScope()
    #expect(mailbox.items.map(\.id) == Array(ids.dropFirst()))
    #expect(cache.page(origin: client.origin, member: client.cache)?.rows.map(\.id) == Array(ids.dropFirst()))
    trash.undoRequested = true
    mailbox.store.begin(trash)
    mailbox.settle(trash)
    mailbox.scope = MailScope(search: "search")
    mailbox.scope = MailScope()
    #expect(Set(mailbox.items.map(\.id)) == Set(ids))
    mailbox.expire()
    #expect(mailbox.inboxUnread == 0)
    mailbox.scope = MailScope(folder: .archive)
    mailbox.scope = MailScope()
    #expect(mailbox.items.isEmpty)
    #expect(cache.page(origin: client.origin, member: client.cache) == nil)
}
#endif
