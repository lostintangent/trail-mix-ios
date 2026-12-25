import Foundation
import Mailroom
import SwiftData
import Testing
@testable import Mailbox

/// The exact stored fields from build 8. Upgrading must never turn a draft into a send.
private enum Build8 {
    @Model
    final class Draft {
        @Attribute(.unique) var id: UUID
        var origin: String
        var cache: String
        var account: String
        var parent: MessageRef?
        var conversation: String?
        var to: String
        var cc: String
        var subject: String
        var markdown: String
        var modifiedAt: Date

        init() {
            id = UUID()
            origin = "https://mail.example"
            cache = "one"
            account = "account"
            to = "recipient@example.com"
            cc = ""
            subject = "A message written before updating"
            markdown = "Keep these exact words."
            modifiedAt = .now
        }
    }
}

@Test func upgradingRetainsTheDraftAndRecoveryKeepsOnePress() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let config = ModelConfiguration(url: directory.appending(path: "Drafts.store"), cloudKitDatabase: .none)
    let scope = Draft.matching(origin: "https://mail.example", cache: "one")
    let id: UUID
    do {
        let container = try ModelContainer(for: Build8.Draft.self, configurations: config)
        let context = ModelContext(container)
        let original = Build8.Draft()
        id = original.id
        context.insert(original)
        try context.save()
    }
    let press: UUID
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    do {
        let container = try ModelContainer(for: Draft.self, configurations: config)
        let context = ModelContext(container)
        let draft = try #require(context.fetch(scope).first)
        #expect(draft.id == id)
        #expect(draft.markdown == "Keep these exact words.")
        #expect(draft.handoff == nil)
        #expect(draft.reference == nil)
        let input = try draft.input(forSending: true)
        #expect(input.to.map(\.email) == ["recipient@example.com"])
        try draft.beginSend(input, pressedAt: now)
        press = try #require(draft.operation()?.press?.id)
        #expect(throws: Draft.Problem.inProgress) { try draft.beginSend(input, pressedAt: now) }
    }
    do {
        let container = try ModelContainer(for: Draft.self, configurations: config)
        let context = ModelContext(container)
        let draft = try #require(context.fetch(scope).first)
        let recovered = try #require(draft.operation()?.press)
        #expect(recovered.id == press)
        #expect(recovered.undoUntil == now.addingTimeInterval(10))
        try draft.record(.undo(recovered), reference: nil)
    }
    let store = try ModelContainer(for: Draft.self, configurations: config)
    let context = ModelContext(store)
    let draft = try #require(context.fetch(scope).first)
    guard case .undo(let recovered) = try draft.operation() else {
        Issue.record("Expected the original Undo request after relaunch")
        return
    }
    #expect(recovered.id == press)
    #expect(draft.markdown == "Keep these exact words.")
}

@Test func invalidRecipientsCannotBeDroppedFromASend() throws {
    let draft = Draft(origin: "https://mail.example", cache: "one", account: "a")
    #expect(throws: Draft.Problem.recipient) { try draft.input(forSending: true) }
    draft.to = "Ada <ada@example.com>, bad"
    #expect(throws: Draft.Problem.recipient) { try draft.input(forSending: true) }
    draft.to = "\"Park, Ada\" <ada@example.com>; sam@example.com"
    draft.cc = "invalid"
    #expect(throws: Draft.Problem.copies) { try draft.input(forSending: true) }
    draft.cc = ""
    #expect(try draft.input(forSending: true).to.map(\.email) == ["ada@example.com", "sam@example.com"])
}
