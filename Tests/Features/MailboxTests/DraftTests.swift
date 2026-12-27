import Foundation
import SwiftData
import Testing
@testable import Mailroom
@testable import Mailbox

@Test func aReplySurvivesReopeningTheStoreAndBelongsOnlyToItsMailroom() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let config = ModelConfiguration(url: directory.appending(path: "Drafts.store"), cloudKitDatabase: .none)
    let message = try #require(SampleMailbox.load().threads.first?.messages.first)
    let scope = Draft.matching(origin: "https://mail.example", cache: "one")
    do {
        let store = try ModelContainer(for: Draft.self, configurations: config)
        let context = ModelContext(store)
        let draft = Draft(origin: "https://mail.example", cache: "one", account: message.account, reply: message)
        #expect(try context.fetchCount(scope) == 0)
        draft.markdown = "I agree"
        try draft.save(in: context)
        draft.markdown += " with both changes.\n\nSam"
        try draft.save(in: context)
    }

    let reopened = try ModelContainer(for: Draft.self, configurations: config)
    let context = ModelContext(reopened)
    let drafts = try context.fetch(scope)
    #expect(drafts.count == 1)
    let restored = try #require(drafts.first)
    #expect(restored.markdown == "I agree with both changes.\n\nSam")
    #expect(restored.parent == message.id)
    #expect(restored.to == message.from.email)
    #expect(restored.subject == "Re: Workers migration plan")
    #expect(try context.fetchCount(Draft.matching(origin: "https://mail.example", cache: "two")) == 0)
    #expect(try context.fetchCount(Draft.matching(origin: "https://other.example", cache: "one")) == 0)
}

@Test func blankDraftClosesWithoutKeepingRecipientsOrSubjectAndDiscardNeverOvertakesSend() throws {
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    let store = try ModelContainer(for: Draft.self, configurations: config)
    let context = ModelContext(store)
    let draft = Draft(origin: "https://mail.example", cache: "example", account: "a")
    let scope = Draft.matching(origin: draft.origin, cache: draft.cache)
    try draft.discard()
    draft.to = "recipient@example.com"
    draft.subject = "Subject only"
    draft.markdown = "  \n\t  "
    try draft.save(in: context)
    #expect(!draft.hasBody)
    try draft.discard()
    #expect(try context.fetchCount(scope) == 0)

    let sending = Draft(origin: "https://mail.example", cache: "example", account: "a")
    sending.to = "recipient@example.com"
    sending.markdown = "A message to keep."
    try sending.save(in: context)
    #expect(sending.hasBody)
    try sending.beginSend(sending.input(forSending: true), pressedAt: .now)
    #expect(throws: Draft.Problem.inProgress) { try sending.discard() }
    #expect(try context.fetchCount(scope) == 1)
    #expect(try sending.operation()?.press != nil)
}

@Test func discardedReplyReplacesOnlyItsOwnPreviewOnce() throws {
    let thread = try #require(SampleMailbox.load().threads.first)
    let previous = try #require(thread.messages.last)
    let draft = Message(flags: .init(draft: true), account: previous.account, path: "Drafts",
                        uidValidity: 1, uid: 42, conversation: thread.summary.id, from: previous.from,
                        to: previous.to, cc: [], subject: "Edited subject", date: previous.date.addingTimeInterval(60),
                        preview: "Discard this text", avatar: nil)
    var row = thread.summary
    row.date = draft.date
    row.subject = draft.subject
    row.preview = draft.preview
    row.count += 1
    let replacement = ReplyPreview(draft: draft, previous: previous, count: row.count)
    let displayed = replacement.removing(draft.id, from: row)
    #expect(displayed.preview == previous.preview)
    #expect(displayed.subject == previous.subject)
    #expect(displayed.date == previous.date)
    #expect(displayed.count == thread.summary.count)
    #expect(replacement.removing(draft.id, from: displayed).count == displayed.count)
    #expect(replacement.removing(previous.id, from: row).preview == draft.preview)
    #expect(row.preview == draft.preview)
    row.preview = "A newer reply"
    #expect(replacement.removing(draft.id, from: row).preview == "A newer reply")
}

#if DEBUG
@Test(.enabled(if: UInt16(ProcessInfo.processInfo.environment["TRAIL_MIX_DEMO"] ?? "") != nil))
func discardingASavedDraftSurvivesRelaunchAndMovesOnlyThatReference() async throws {
    let port = try #require(UInt16(ProcessInfo.processInfo.environment["TRAIL_MIX_DEMO"] ?? ""))
    let origin = try #require(URL(string: "http://localhost:\(port)"))
    let client = try await MailroomClient(testOrigin: origin, visitor: false)
    let mailbox = Mailbox(client: client)
    await mailbox.refresh()
    let account = try #require(mailbox.accounts.first)
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let config = ModelConfiguration(url: directory.appending(path: "Drafts.store"), cloudKitDatabase: .none)
    let scope = Draft.matching(origin: origin.absoluteString, cache: client.cache)
    let subject = "Discard \(UUID().uuidString)"
    let ref: MessageRef
    do {
        let store = try ModelContainer(for: Draft.self, configurations: config)
        let context = ModelContext(store)
        let draft = Draft(origin: origin.absoluteString, cache: client.cache, account: account.id)
        draft.subject = subject
        draft.markdown = "Keep this until the move succeeds."
        try draft.save(in: context)
        ref = try await client.saveDraft(DraftSave(input: draft.input(forSending: false)), isAgain: false)
        try draft.record(nil, reference: ref)
        try draft.discard()
        #expect(try context.fetch(scope).filter { $0.handoff == nil }.isEmpty)
        #expect(draft.hasBody)
        #expect(throws: Draft.Problem.inProgress) { try draft.discard() }
    }
    let store = try ModelContainer(for: Draft.self, configurations: config)
    let context = ModelContext(store)
    let draft = try #require(context.fetch(scope).first)
    #expect(draft.reference == ref)
    #expect(draft.hasBody)
    await Delivery().follow(draft, in: mailbox) { _ in Issue.record("Delete reopened the draft") }
    #expect(try context.fetchCount(scope) == 0)
    let trash = try #require(mailbox.folders.first { $0.account == account.id && $0.role == .trash })
    for _ in 0..<20 {
        if try await client.conversations(in: trash.id).items.contains(where: {
            if case .conversation(let row) = $0 { return row.subject == subject }
            return false
        }) { return }
        try await Task.sleep(for: .milliseconds(150))
    }
    Issue.record("The saved draft did not arrive in Trash.")
}
#endif
