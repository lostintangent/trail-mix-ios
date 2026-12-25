import Foundation
import Testing
@testable import Mailbox
@testable import Mailroom

#if DEBUG
@Test(.enabled(if: UInt16(ProcessInfo.processInfo.environment["TRAIL_MIX_DEMO"] ?? "") != nil))
func immediateUndoAndRapidFlagChangesSurviveAnOverlappingRefresh() async throws {
    let port = try #require(UInt16(ProcessInfo.processInfo.environment["TRAIL_MIX_DEMO"] ?? ""))
    let origin = try #require(URL(string: "http://localhost:\(port)"))
    let client = try await MailroomClient(testOrigin: origin, visitor: false)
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
    let work = try #require(mailbox.changes.last?.work)
    await mailbox.refresh()
    #expect(current()?.flagged == original)
    await work.value
    await mailbox.refresh()
    #expect(current()?.flagged == original)
    #expect(mailbox.changes.isEmpty)
    #expect(mailbox.failure == nil)
}
#endif
