import Foundation
import SwiftUI
import Testing
@testable import Mailbox
@testable import Mailroom

private func highlights(_ value: AttributedString) -> [String] {
    value.runs.filter { $0.backgroundColor != nil }.map { String(value[$0.range].characters) }
}

@Test func searchMarksOnlyWordBeginningsAndKeepsTheOriginalText() {
    let text = "Re: Lunch at Lune, on Thursday 🎉 Café naïve"
    let marked = SearchMarks("lun, th thursd CAFE naï").marked(text)
    #expect(highlights(marked) == ["Lun", "Lun", "Thursd", "Café", "naï"])
    #expect(String(marked.characters) == text)
    #expect(highlights(SearchMarks("unch").marked("Brunch")).isEmpty)
    #expect(highlights(SearchMarks("   *? +").marked(text)).isEmpty)
    #expect(highlights(SearchMarks("CAFÉ").marked("Cafe on Friday")) == ["Cafe"])
}

@Test func searchMarksKeepUnicodeGraphemesIntact() {
    let text = "ﬁle, Ｆｉｌｅ, Cafe\u{301}, Йод иод, Σοφός, Straße"
    let marked = SearchMarks("fil cafe иод σοφόσ strasse").marked(text)
    #expect(highlights(marked) == ["ﬁl", "Ｆｉｌ", "Cafe\u{301}", "иод", "Σοφός"])
    #expect(String(marked.characters) == text)
}

@Test func latePreviewMatchesKeepContextAndEarlyOrAbsentMatchesKeepTheWholePreview() {
    let text = "Some text that comes before the important part of the message. Ticket number 2026."
    let marks = SearchMarks("tick 202")
    let preview = marks.marked(text, preview: true)
    #expect(String(preview.characters).hasPrefix("… "))
    #expect(String(preview.characters).hasSuffix("message. Ticket number 2026."))
    #expect(highlights(preview) == ["Tick", "202"])
    #expect(String(marks.marked(text).characters) == text)
    #expect(String(SearchMarks("some").marked(text, preview: true).characters) == text)
    #expect(String(SearchMarks("absent").marked(text, preview: true).characters) == text)
}

@Test func searchScopesFollowTheMailboxAndKeepTheTypedText() {
    var unified = MailScope(search: "trip")
    #expect(unified.searchesAllMail)
    unified.searchArea = .mailbox
    #expect(!unified.searchesAllMail)
    #expect(unified.search == "trip")
    unified.searchArea = .allMail
    #expect(unified == MailScope(search: "trip"))
    unified.searchArea = .mailbox
    unified.search = ""
    #expect(unified == MailScope())
    for folder in Folder.allCases {
        var scoped = MailScope(account: "work", folder: folder, unread: true, search: "trip")
        #expect(scoped.searchArea == .mailbox)
        #expect(!scoped.filtersUnread)
        #expect(scoped.actionFolder == folder)
        scoped.searchArea = .allMail
        #expect(scoped.searchesAllMail)
        #expect(scoped.actionFolder == .inbox)
        #expect(scoped.search == "trip")
        scoped.search = ""
        #expect(scoped == MailScope(account: "work", folder: folder, unread: true))
    }
}

@Test func mergedSearchUsesTheMailroomTieBreakAndCapsTheCombinedList() throws {
    let sample = try SampleMailbox.load()
    var a = try #require(sample.threads.first?.summary)
    var b = try #require(sample.threads.last?.summary)
    try #require(a.id != b.id)
    let scope = MailScope(folder: .sent, search: "work")
    a.date = b.date
    let tied = [InboxItem.conversation(a), .conversation(b)]
    let expected = [a.id, b.id].sorted(by: >)
    #expect(scope.mergedPage(tied, at: 0, hasMore: false).0.map(\.id) == expected)
    #expect(scope.mergedPage(tied.reversed(), at: 0, hasMore: false).0.map(\.id) == expected)
    b.date.addTimeInterval(1)
    let rows = [InboxItem.conversation(a), .conversation(b)]
    #expect(scope.mergedPage(rows, at: 0, hasMore: false).0.map(\.id) == [b.id, a.id])
    let many = Array(repeating: rows[0], count: 1_012)
    #expect(scope.mergedPage(many, at: 900, hasMore: true).1 == 950)
    let last = scope.mergedPage(many, at: 950, hasMore: true)
    #expect(last.0.count == 50)
    #expect(last.1 == nil)
    #expect(scope.mergedPage(many, at: 1_000, hasMore: true).0.isEmpty)
    #expect(MailScope(folder: .sent).mergedPage(many, at: 950, hasMore: true).1 == 1_000)
}

@Test func scopedSearchPreservesTheSourceFolderForMoves() throws {
    let folder = MailScope(account: "work", folder: .sent, search: "Planning")
    let folders = try JSONDecoder().decode([MailFolder].self, from: Data(#"""
        [{"account":"personal","path":"Sent","role":"sent"},
         {"account":"work","path":"Inbox","role":"sent"},
         {"account":"work","path":"Sent","role":"inbox"}]
        """#.utf8))
    #expect(folders.filter(folder.includes).map(\.id) == [FolderRef(account: "work", path: "Inbox")])
    let trash = MailScope(folder: .trash, search: "Planning")
    #expect(trash.actionFolder.moveAction.role == .inbox)
    let junk = MailScope(folder: .junk, search: "Planning")
    #expect(junk.actionFolder.moveAction.role == .inbox)
}

#if DEBUG
@Test(.enabled(if: UInt16(ProcessInfo.processInfo.environment["TRAIL_MIX_DEMO"] ?? "") != nil))
func mailboxSearchStaysInOneAccountUntilAllMailAndRestoresUnreadOnClear() async throws {
    let port = try #require(UInt16(ProcessInfo.processInfo.environment["TRAIL_MIX_DEMO"] ?? ""))
    let client = try await MailroomClient(localDemoPort: port)
    let mailbox = Mailbox(client: client)
    let query = "trip photos favorite"
    mailbox.scope = MailScope(folder: .flagged, search: query)
    await mailbox.refresh()
    guard case .conversation(let photo) = mailbox.items.first else {
        Issue.record("Expected a flagged photo in the demo.")
        return
    }
    let other = try #require(mailbox.accounts.first { $0.id != photo.account })
    mailbox.scope = MailScope(account: other.id, unread: true, search: query)
    await mailbox.refresh()
    #expect(mailbox.loadState == .ready)
    #expect(mailbox.subtitle == other.name)
    #expect(!mailbox.items.contains { $0.id == photo.id })
    mailbox.scope.searchArea = .allMail
    await mailbox.refresh()
    #expect(mailbox.subtitle == "All Accounts")
    #expect(mailbox.items.contains { $0.id == photo.id })
    mailbox.scope.search = ""
    #expect(mailbox.items.isEmpty)
    #expect(mailbox.scope == MailScope(account: other.id, unread: true))
    await mailbox.refresh()
    #expect(mailbox.loadState == .ready)
    #expect(mailbox.items.allSatisfy { $0.isUnread })
}
#endif
