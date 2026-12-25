import Foundation
import Mailroom
import SwiftData

/// A single, disposable page. No drafts, message bodies, attachments or credentials.
struct InboxPage: Codable {
    let accounts: [Account]
    let folders: [MailFolder]
    let rows: [InboxItem]
}

@Model
final class CachedInbox {
    var origin: URL
    var member: String
    var data: Data

    init(origin: URL, member: String, data: Data) {
        self.origin = origin
        self.member = member
        self.data = data
    }
}

public final class InboxCache {
    private let context: ModelContext

    public init(at url: URL) throws {
        let config = ModelConfiguration(url: url, cloudKitDatabase: .none)
        let container = try ModelContainer(for: CachedInbox.self, configurations: config)
        context = ModelContext(container)
    }

    func page(origin: URL, member: String) -> InboxPage? {
        guard let saved = try? context.fetch(FetchDescriptor<CachedInbox>()).first,
              saved.origin == origin, saved.member == member else { return nil }
        return try? JSONDecoder().decode(InboxPage.self, from: saved.data)
    }

    func save(_ page: InboxPage, origin: URL, member: String) {
        do {
            let data = try JSONEncoder().encode(page)
            if let saved = try context.fetch(FetchDescriptor<CachedInbox>()).first {
                saved.origin = origin
                saved.member = member
                saved.data = data
            } else {
                context.insert(CachedInbox(origin: origin, member: member, data: data))
            }
            try context.save()
        } catch {
            context.rollback()
        }
    }

    func clear() {
        try? context.delete(model: CachedInbox.self)
        try? context.save()
    }
}
