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

@Test func readingAndUnflaggingApplyToTheThreadWhileFlaggingAndUnreadTargetOnlyTheNewest() throws {
    let messages = try #require(SampleMailbox.load().threads.first).messages
    let newest = try #require(messages.first)
    for action in [MailAction.flagged(true), .seen(false)] {
        #expect(action.targets(in: messages.reversed(), scope: MailScope(), folders: []) == [newest.id])
    }
    for action in [MailAction.flagged(false), .seen(true)] {
        #expect(action.targets(in: messages, scope: MailScope(), folders: []) == messages.map(\.id))
    }
}
