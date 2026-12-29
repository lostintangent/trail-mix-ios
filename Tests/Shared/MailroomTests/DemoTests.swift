import Foundation
import Testing
@testable import Mailroom

#if DEBUG
@Test(.enabled(if: UInt16(ProcessInfo.processInfo.environment["TRAIL_MIX_DEMO"] ?? "") != nil))
func searchUsesOnlyTheMatchingMessagesInTheRequestedMailbox() async throws {
    let port = try #require(UInt16(ProcessInfo.processInfo.environment["TRAIL_MIX_DEMO"] ?? ""))
    let client = try await MailroomClient(localDemoPort: port)
    let query = "workers migration"
    let inbox = try await client.search(query, within: .inbox)
    guard case .conversation(let reply) = inbox.items.first else {
        Issue.record("Expected the seeded plan in the Inbox.")
        return
    }
    let folders = try await client.folders()
    let sent = try #require(folders.first { $0.role == .sent && $0.account == reply.account })
    let other = try #require(folders.first { $0.role == .sent && $0.account != reply.account })
    let plans = try await client.search(query, within: .folder(sent.id))
    guard case .conversation(let plan) = plans.items.first(where: { $0.id == reply.id }) else {
        Issue.record("Expected the sent plan in the same conversation.")
        return
    }
    #expect(plan.preview.contains("Here is the draft plan"))
    #expect(reply.preview.contains("Durable Object approach"))
    #expect(plan.date < reply.date)
    let otherAccount = try await client.search(query, within: .folder(other.id))
    #expect(!otherAccount.items.contains { $0.id == reply.id })

    let photos = "trip photos favorite"
    let flagged = try await client.search(photos, within: .flagged)
    #expect(!flagged.items.isEmpty)
    let missing = try await client.search(photos, within: .folder(sent.id))
    #expect(missing.items.isEmpty)
    #expect(missing.within == .folder(sent.id))
}

@Test(.enabled(if: UInt16(ProcessInfo.processInfo.environment["TRAIL_MIX_DEMO"] ?? "") != nil))
func readsMailAndReplaysOneSaveOneSendAndUndo() async throws {
    let port = try #require(UInt16(ProcessInfo.processInfo.environment["TRAIL_MIX_DEMO"] ?? ""))
    let client = try await MailroomClient(localDemoPort: port)

    try await client.verifyIdentity()
    let accounts = try await client.accounts()
    let first = try await client.conversations()
    #expect(first.at == 0)
    #expect(first.total >= first.items.count)
    if let next = first.next {
        let second = try await client.conversations(at: next)
        #expect(second.at == next)
        #expect(!second.items.isEmpty)
    }
    if let bundle = first.items.compactMap({ item -> BundleSummary? in
        if case .bundle(let bundle) = item { return bundle }
        return nil
    }).first {
        let page = try await client.bundle(bundle.id)
        #expect(!page.items.isEmpty)
    }
    let row = try #require(first.items.compactMap { item -> ConversationSummary? in
        if case .conversation(let row) = item { return row }
        return nil
    }.first)
    let messages = try await client.conversation(row.id)
    let message = try #require(messages.first)
    _ = try await client.body(message.id)
    let account = try #require(accounts.first { $0.id == row.account })

    let save = DraftSave(input: DraftInput(
        account: account.id, to: [Address(email: account.address)],
        subject: "Demo retry check", markdown: "A simulated reply.", inReplyTo: message.id))
    let draft = try await client.saveDraft(save, isAgain: false)
    let recoveredSave = try roundTrip(save)
    let replayedDraft = try await client.saveDraft(recoveredSave, isAgain: true)
    #expect(draft == replayedDraft)

    let press = SendPress(draft: draft, pressedAt: .now)
    let queued = try await client.send(press)
    let recoveredPress = try roundTrip(press)
    let replayed = try await client.send(recoveredPress)
    let pending = try await client.outbox()
    let returned = try await client.cancelSend(press.id)
    let repeatedUndo = try await client.cancelSend(press.id)
    let afterUndo = try await client.outbox()
    #expect(queued.id == press.id.uuidString)
    #expect(replayed.id == queued.id)
    #expect(queued.state == .waiting)
    #expect(replayed.sendAt == queued.sendAt)
    #expect(abs(queued.sendAt.timeIntervalSince(press.pressedAt) - 10) < 1)
    #expect(pending.filter { $0.draft == draft }.count == 1)
    #expect(returned == draft)
    #expect(repeatedUndo == draft)
    #expect(!afterUndo.contains { $0.draft == draft })
    _ = try await client.body(draft)

    // A late retry of the original press cannot undo Undo.
    do {
        _ = try await client.send(recoveredPress)
        Issue.record("A cancelled press scheduled a second send.")
    } catch MailroomError.refused {
        // The Mailroom remembers this press was cancelled.
    }
}

private func roundTrip<T: Codable>(_ value: T) throws -> T {
    try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
}

/// Only this test’s newly generated, simulated messages may move.
@Test(.enabled(if: UInt16(ProcessInfo.processInfo.environment["TRAIL_MIX_DEMO"] ?? "") != nil))
func oneSimulatedDeliveryCanBeRecoveredFromTrashAndJunkByReference() async throws {
    let port = try #require(UInt16(ProcessInfo.processInfo.environment["TRAIL_MIX_DEMO"] ?? ""))
    let client = try await MailroomClient(localDemoPort: port)
    var changes = try await client.updates().makeAsyncIterator()
    let initial = try await changes.next()
    try #require(initial == .opened)
    defer { withExtendedLifetime(changes) {} }
    let accounts = try await client.accounts()
    let account = try #require(accounts.first)
    let folders = try await client.folders().filter { $0.account == account.id }
    let sent = try #require(folders.first { $0.role == .sent })
    let inbox = try #require(folders.first { $0.role == .inbox })
    let trash = try #require(folders.first { $0.role == .trash })
    let junk = try #require(folders.first { $0.role == .junk })
    let subject = "Demo delivery \(UUID().uuidString)"
    let notes = MailUpload(name: "Résumé.txt", type: "text/plain", data: Data("A note.\r\n".utf8))
    let extra = MailUpload(name: "sample.bin", type: "application/octet-stream", data: Data([0, 13, 10, 255, 33]))
    var input = DraftInput(account: account.id, to: [Address(email: account.address)], subject: subject,
                           markdown: "Test delivery.", attachments: [.local(notes.id)])
    let save = DraftSave(input: input)
    let draft = try await client.saveDraft(save, isAgain: false, files: [notes])
    let replay = try await client.saveDraft(try roundTrip(save), isAgain: true, files: [notes])
    #expect(draft == replay)
    let body = try await client.body(draft)
    let part = try #require(body.attachments.first)
    #expect(part.name == notes.name)
    input.attachments = [.saved(draft, part.id), .local(extra.id)]
    let press = SendPress(input: input, replaces: draft, pressedAt: .now)
    let outgoing = try await client.send(press, files: [extra])
    let retried = try await client.send(try roundTrip(press).filed(as: outgoing.draft))
    #expect(retried.draft == outgoing.draft)
    let deadline = ContinuousClock.now + .seconds(35)
    var copies: [Message] = []
    repeat {
        try await Task.sleep(for: .seconds(1))
        let results = try await client.search(subject)
        guard case .conversation(let row) = results.items.first else { continue }
        copies = try await client.conversation(row.id).filter {
            $0.account == account.id && $0.subject == subject && ($0.path == sent.path || $0.path == inbox.path)
        }
    } while copies.count < 2 && ContinuousClock.now < deadline
    try #require(copies.filter { $0.path == sent.path }.count == 1)
    try #require(copies.filter { $0.path == inbox.path }.count == 1)
    for copy in copies {
        let received = try await client.body(copy.id)
        #expect(received.attachments.map(\.name) == [notes.name, extra.name])
        for (part, file) in zip(received.attachments, [notes, extra]) {
            let receivedData = try await client.attachment(part, in: copy.id)
            #expect(receivedData == file.data)
        }
    }
    let moved = try await client.move(copies.map(\.id), to: .trash)
    try #require(moved.count == 2)
    #expect(moved.allSatisfy { $0.to.path == trash.path })
    for move in moved {
        let original = FolderRef(account: move.from.account, path: move.from.path)
        let restored = try await client.move([move.to], to: original)
        #expect(restored.count == 1)
        #expect(restored.first?.to.path == original.path)
        if original == inbox.id {
            // Junk has its own conversations. Follow the move receipts across folders.
            let filed = try await client.move(restored.map(\.to), to: .junk)
            let misplaced = try #require(filed.first?.to)
            #expect(misplaced.folder == junk.id)
            let recovered = try await client.move([misplaced], to: .inbox)
            #expect(recovered.map(\.to.folder) == [inbox.id])
        }
    }
}

@Test(.enabled(if: UInt16(ProcessInfo.processInfo.environment["TRAIL_MIX_DEMO"] ?? "") != nil))
func forwardingCarriesTheOriginalAndOnlyTheChosenFiles() async throws {
    let port = try #require(UInt16(ProcessInfo.processInfo.environment["TRAIL_MIX_DEMO"] ?? ""))
    let client = try await MailroomClient(localDemoPort: port)
    let results = try await client.search("Invoice for October")
    let row = try #require(results.items.first)
    let messages = try await client.conversation(row.id)
    let original = try #require(messages.first { $0.subject == "Invoice for October" })
    let body = try await client.body(original.id)
    let file = try #require(body.attachments.first)
    let input = DraftInput(account: original.account, to: [], subject: "Fwd: Invoice for October",
                           markdown: "See attached.", forwards: original.id,
                           attachments: [.init(in: original.id, id: file.id)])
    let ref = try await client.saveDraft(DraftSave(input: input), isAgain: false)
    let saved = try await client.body(ref)
    #expect(saved.text?.contains("See attached.") == true)
    #expect(saved.text?.contains("Fieldnote Studio") == true)
    let savedFile = try #require(saved.attachments.first)
    #expect(savedFile.name == file.name)
    let copy = try await client.attachment(savedFile, in: ref)
    let bytes = try await client.attachment(file, in: original.id)
    #expect(copy == bytes)

    let stripped = DraftInput(account: original.account, to: [], subject: input.subject,
                              markdown: "No attachment.", forwards: original.id)
    let revised = try await client.saveDraft(DraftSave(input: stripped, replaces: ref), isAgain: false)
    let result = try await client.body(revised)
    #expect(result.attachments.isEmpty)
    #expect(result.text?.contains("Fieldnote Studio") == true)
}
#endif
