import Foundation
import SwiftData
import Testing
@testable import Mailroom
@testable import Mailbox

@Test func filesSurviveRelaunchAndEditsDuringAnOptimisticSave() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let config = ModelConfiguration(url: directory.appending(path: "Drafts.store"), cloudKitDatabase: .none)
    let origin = "https://mail.example"
    let scope = Draft.matching(origin: origin, cache: "one")
    let first = MailUpload(name: "photo.jpg", type: "image/jpeg", data: Data(repeating: 3, count: 512_000))
    let second = MailUpload(name: "photo.jpg", type: "image/jpeg", data: Data(repeating: 4, count: 512_000))
    let originalSave: UUID
    do {
        let store = try ModelContainer(for: Draft.self, configurations: config)
        let context = ModelContext(store)
        let draft = Draft(origin: origin, cache: "one", account: "a")
        draft.to = "someone@example.com"
        try draft.attach([first, second], in: context)
        #expect(draft.hasBody)
        originalSave = try draft.beginSave(draft.input(forSending: false))
        #expect(draft.editable)
        #expect((draft.handoff?.count ?? .max) < 2048)
        draft.remove(try #require(draft.attached.first))
        draft.markdown = "Edited while saving"
        try draft.save(in: context)
        _ = try draft.beginSave(draft.input(forSending: false))
    }
    let store = try ModelContainer(for: Draft.self, configurations: config)
    let context = ModelContext(store)
    let draft = try #require(context.fetch(scope).first)
    #expect(draft.editable)
    #expect(draft.attached.map(\.id) == [second.id])
    let snapshot = try #require(draft.activeHandoff)
    guard case .save(let prior) = try JSONDecoder().decode(Handoff.self, from: snapshot) else {
        Issue.record("Missing first save")
        return
    }
    #expect(prior.id == originalSave)
    let files = try draft.uploads(for: prior.input)
    #expect(files.map(\.data) == [first.data, second.data])
    let ref = MessageRef(account: "a", path: "Drafts", uidValidity: 1, uid: 98)
    try draft.finish(ref, parts: [.local(first.id): "0", .local(second.id): "1"])
    guard case .save(let next) = try draft.operation() else {
        Issue.record("Missing second save")
        return
    }
    #expect(next.id != originalSave)
    #expect(next.replaces == ref)
    #expect(next.input.markdown == "Edited while saving")
    #expect(next.input.attachments == [.saved(ref, "1")])
    #expect(try draft.uploads(for: next.input).isEmpty)
    #expect(draft.attached.first?.bytes == nil)
    #expect(try context.fetchCount(FetchDescriptor<DraftFile>()) == 1)
    let now = Date.now
    try draft.beginSend(draft.input(forSending: true), pressedAt: now)
    let press = try #require(draft.undoablePress)
    #expect(press.buttonUntil == now.addingTimeInterval(5))
    #expect(press.undoUntil == now.addingTimeInterval(10))
    #expect(!draft.editable)
    try draft.undoBeforeSend()
    #expect(draft.editable)
    #expect(draft.undoablePress == nil)
    try draft.beginSend(draft.input(forSending: true), pressedAt: now)
    let committed = try #require(draft.undoablePress)
    let latest = MessageRef(account: "a", path: "Drafts", uidValidity: 1, uid: 99)
    try draft.finish(latest, parts: [.saved(ref, "1"): "0"])
    #expect(draft.undoablePress?.id == committed.id)
    #expect(draft.undoablePress?.input?.attachments == [.saved(latest, "0")])
    try draft.removeFromDevice()
    #expect(try context.fetchCount(FetchDescriptor<DraftFile>()) == 0)
}

@Test func deleteDuringSaveOnlyMovesTheNewlyFiledReference() throws {
    let store = try ModelContainer(for: Draft.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    let context = ModelContext(store)
    let draft = Draft(origin: "https://mail.example", cache: "one", account: "a")
    draft.markdown = "Filing"
    try draft.save(in: context)
    _ = try draft.beginSave(draft.input(forSending: false))
    try draft.discard()
    #expect(!draft.editable)
    #expect(draft.precedingSave != nil)
    let ref = MessageRef(account: "a", path: "Drafts", uidValidity: 3, uid: 10)
    try draft.finish(ref, parts: [:])
    #expect(draft.reference == ref)
    guard case .discard = try draft.operation() else { Issue.record("Discard lost"); return }
    #expect(draft.markdown == "Filing")
}

@Test func removingAFileAfterASecondSaveKeepsOnlyTheBytesThatSaveNeeds() throws {
    let store = try ModelContainer(for: Draft.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    let context = ModelContext(store)
    let draft = Draft(origin: "https://mail.example", cache: "one", account: "a")
    draft.markdown = "Original"
    try draft.save(in: context)
    _ = try draft.beginSave(draft.input(forSending: false))
    let photo = MailUpload(name: "new.jpg", type: "image/jpeg", data: Data([9, 8, 7]))
    try draft.attach([photo], in: context)
    _ = try draft.beginSave(draft.input(forSending: false))
    draft.remove(try #require(draft.attached.first))
    try draft.save(in: context)
    let first = MessageRef(account: "a", path: "Drafts", uidValidity: 1, uid: 1)
    try draft.finish(first, parts: [:])
    guard case .save(let second) = try draft.operation() else {
        Issue.record("Missing subsequent save")
        return
    }
    #expect(try draft.uploads(for: second.input).map(\.data) == [photo.data])
    #expect(try draft.input(forSending: false).attachments.isEmpty)
    let latest = MessageRef(account: "a", path: "Drafts", uidValidity: 1, uid: 2)
    try draft.finish(latest, parts: [.local(photo.id): "0"])
    #expect(try context.fetchCount(FetchDescriptor<DraftFile>()) == 0)
    #expect(draft.reference == latest)
    #expect(draft.attachmentCount == 0)
}
