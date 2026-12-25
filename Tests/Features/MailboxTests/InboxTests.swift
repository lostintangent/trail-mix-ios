import Foundation
import Testing
@testable import Mailbox

@Test func sampleHasCompleteConversations() throws {
    let mailbox = Mailbox(sample: try .load())
    #expect(mailbox.accounts.count == 2)
    #expect(mailbox.threads.count == 13)
    for thread in mailbox.threads {
        #expect(mailbox.account(for: thread.summary.account) != nil)
        #expect(thread.messages.count == thread.summary.count)
        #expect(thread.bodies.count == thread.messages.count)
        #expect(thread.messages.allSatisfy { $0.conversation == thread.id })
        #expect(Set(thread.messages.map(\.id)).count == thread.messages.count)
        #expect(thread.bodies.allSatisfy { $0.text?.isEmpty == false })
    }
}

@Test func searchesAndFiltersStayWithinTheSelectedMailbox() throws {
    let mailbox = Mailbox(sample: try .load())
    mailbox.search = "ada MIGRATION"
    let plan = try #require(mailbox.visible.first)
    #expect(mailbox.visible.count == 1)
    mailbox.accountID = "work"
    #expect(mailbox.visible.isEmpty)
    mailbox.accountID = nil
    mailbox.onlyUnread = true
    #expect(mailbox.visible.count == 1)
    mailbox.unread.remove(plan.id)
    #expect(mailbox.visible.isEmpty)
    mailbox.onlyUnread = false
    mailbox.archived.insert(plan.id)
    #expect(mailbox.visible.isEmpty)
    mailbox.folder = .archive
    #expect(mailbox.visible.map(\.id) == [plan.id])
}

@Test func trashOnlyMovesVisibleSelectionsAndRestoresTheirPreviousFolders() throws {
    let mailbox = Mailbox(sample: try .load())
    let first = try #require(mailbox.visible.first)
    let other = try #require(mailbox.visible.first { $0.summary.account != first.summary.account })
    let ids = Set([first.id, other.id])
    mailbox.flagged = ids
    mailbox.accountID = first.summary.account
    mailbox.moveToTrash(ids)
    #expect(mailbox.trashed == [first.id])
    mailbox.accountID = nil
    mailbox.archived.insert(other.id)
    mailbox.folder = .flagged
    #expect(mailbox.visible.map(\.id) == [other.id])
    mailbox.moveToTrash(ids)
    #expect(mailbox.visible.isEmpty)
    mailbox.folder = .archive
    #expect(mailbox.visible.isEmpty)
    mailbox.folder = .trash
    #expect(Set(mailbox.visible.map(\.id)) == ids)
    mailbox.restore(ids)
    #expect(mailbox.visible.isEmpty)
    mailbox.folder = .archive
    #expect(mailbox.visible.map(\.id) == [other.id])
    mailbox.folder = .inbox
    #expect(mailbox.visible.contains { $0.id == first.id })
    #expect(mailbox.flagged == ids)
}
