import Foundation
import SwiftData
import Testing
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
