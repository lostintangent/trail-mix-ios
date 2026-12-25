import Foundation
import Mailroom
import Observation

/// One of the demo provider's conversations, with the message bodies fetched ahead of time.
struct SampleConversation: Decodable, Identifiable {
    let summary: ConversationSummary
    let messages: [Message]
    let bodies: [MessageBody]
    var id: String { summary.id }
}

struct SampleMailbox: Decodable {
    let accounts: [Account]
    let threads: [SampleConversation]

    static func load() throws -> Self {
        guard let file = Bundle.module.url(forResource: "Mailbox", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try JSONDecoder.mailroom().decode(Self.self, from: Data(contentsOf: file))
    }
}

@Observable
final class Mailbox {
    enum Folder: String, CaseIterable, Identifiable {
        case inbox = "Inbox", flagged = "Flagged", archive = "Archive", trash = "Trash"
        var id: Self { self }

        var symbol: String {
            switch self {
            case .inbox: "tray"
            case .flagged: "flag"
            case .archive: "archivebox"
            case .trash: "trash"
            }
        }
    }

    let accounts: [Account]
    let threads: [SampleConversation]
    let dateOffset: TimeInterval
    var folder = Folder.inbox
    var accountID: String?
    var onlyUnread = false
    var search = ""
    var unread: Set<String>
    var flagged: Set<String>
    var archived: Set<String> = []
    private(set) var trashed: Set<String> = []

    /// A stale selection must never act on mail outside the current search or account.
    func moveToTrash(_ ids: Set<String>) {
        trashed.formUnion(ids.intersection(visible.map(\.id)))
    }

    func restore(_ ids: Set<String>) {
        trashed.subtract(ids)
    }

    init(sample: SampleMailbox, now: Date = .now) {
        accounts = sample.accounts
        threads = sample.threads.sorted { $0.summary.date > $1.summary.date }
        dateOffset = now.timeIntervalSince(threads.first?.summary.date ?? now) - 300
        unread = Set(threads.filter { $0.summary.unread > 0 }.map(\.id))
        flagged = Set(threads.filter { $0.summary.flagged }.map(\.id))
    }

    func account(for id: Account.ID) -> Account? {
        accounts.first { $0.id == id }
    }

    var visible: [SampleConversation] {
        let words = search.split(whereSeparator: \.isWhitespace)
        return threads.filter { thread in
            let row = thread.summary
            if let accountID, row.account != accountID { return false }
            guard trashed.contains(row.id) == (folder == .trash) else { return false }
            if onlyUnread && !unread.contains(row.id) { return false }
            switch folder {
            case .inbox where archived.contains(row.id): return false
            case .archive where !archived.contains(row.id): return false
            case .flagged where !flagged.contains(row.id): return false
            default: break
            }
            guard !words.isEmpty else { return true }
            let fields = [row.subject, row.preview] + (row.senders + row.recipients).flatMap { [$0.displayName, $0.email] }
            return words.allSatisfy { word in fields.contains { $0.localizedStandardContains(word) } }
        }
    }
}
