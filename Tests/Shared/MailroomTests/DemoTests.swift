import Foundation
import Testing
@testable import Mailroom

#if DEBUG
private extension MailroomClient {
    static func demo() async throws -> Self {
        try await Self(testOrigin: URL(string: "https://trail-mix-demo.lostintangent.workers.dev")!, visitor: true)
    }

    static func localDemo(port: UInt16) async throws -> Self {
        try await Self(testOrigin: URL(string: "http://localhost:\(port)")!, visitor: false)
    }
}

/// Only a loopback port or the fixed public demo is accepted. The client checks both providers first.
@Test(.enabled(if: ProcessInfo.processInfo.environment["TRAIL_MIX_DEMO"] != nil))
func readsMailAndReplaysOneSaveOneSendAndUndo() async throws {
    let target = try #require(ProcessInfo.processInfo.environment["TRAIL_MIX_DEMO"])
    let client: MailroomClient
    if target == "public" {
        client = try await .demo()
    } else {
        client = try await .localDemo(port: #require(UInt16(target)))
    }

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
    if target != "public" {
        #expect(abs(queued.sendAt.timeIntervalSince(press.pressedAt) - 10) < 1)
    }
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
    let client = try await MailroomClient.localDemo(port: port)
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
    let save = DraftSave(input: DraftInput(
        account: account.id, to: [Address(email: account.address)], subject: subject, markdown: "Test delivery."))
    let draft = try await client.saveDraft(save, isAgain: false)
    let press = SendPress(draft: draft, pressedAt: .now)
    _ = try await client.send(press)
    _ = try await client.send(try roundTrip(press))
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
    let client = try await MailroomClient.localDemo(port: port)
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
