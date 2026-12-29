import Foundation
import Mailroom
import SwiftData

/// A single, disposable page. No drafts, message bodies, attachments or credentials.
struct InboxPage: Codable {
    let accounts: [Account]
    let folders: [MailFolder]
    let rows: [InboxItem]

    var avatarKeys: Set<String> {
        Set(rows.compactMap { row in
            guard case .conversation(let summary) = row else { return nil }
            return summary.avatar
        })
    }
}

@Model
final class CachedInbox {
    var origin: URL
    var member: String
    var data: Data
    var thumbnails: [String: Data]?

    init(origin: URL, member: String, data: Data) {
        self.origin = origin
        self.member = member
        self.data = data
    }
}

public final class InboxCache {
    private let context: ModelContext
    private var saved: CachedInbox?
    private var keys: Set<String> = []

    public init(at url: URL) throws {
        let config = ModelConfiguration(url: url, cloudKitDatabase: .none)
        let container = try ModelContainer(for: CachedInbox.self, configurations: config)
        context = ModelContext(container)
        saved = try context.fetch(FetchDescriptor<CachedInbox>()).first
    }

    private func record(origin: URL, member: String) -> CachedInbox? {
        guard let saved, saved.origin == origin, saved.member == member else { return nil }
        return saved
    }

    func page(origin: URL, member: String) -> InboxPage? {
        guard let saved = record(origin: origin, member: member),
              let page = try? JSONDecoder().decode(InboxPage.self, from: saved.data) else { return nil }
        keys = page.avatarKeys
        return page
    }

    func save(_ page: InboxPage, origin: URL, member: String) {
        let current = page.avatarKeys
        do {
            let data = try JSONEncoder().encode(page)
            if let saved = record(origin: origin, member: member) {
                saved.data = data
                if let thumbnails = saved.thumbnails, !thumbnails.keys.allSatisfy(current.contains) {
                    saved.thumbnails = thumbnails.filter { current.contains($0.key) }
                }
            } else {
                if let saved { context.delete(saved) }
                let replacement = CachedInbox(origin: origin, member: member, data: data)
                context.insert(replacement)
                saved = replacement
            }
            try context.save()
            keys = current
        } catch {
            context.rollback()
            saved = try? context.fetch(FetchDescriptor<CachedInbox>()).first
        }
    }

    func thumbnail(_ key: String, origin: URL, member: String) -> Data? {
        record(origin: origin, member: member)?.thumbnails?[key]
    }

    // A late download cannot bring back a removed row or a previous member's picture.
    func saveThumbnail(_ data: @autoclosure () -> Data?, for key: String, origin: URL, member: String) {
        guard keys.contains(key), let saved = record(origin: origin, member: member),
              saved.thumbnails?[key] == nil, let bytes = data() else { return }
        var thumbnails = saved.thumbnails ?? [:]
        thumbnails[key] = bytes
        saved.thumbnails = thumbnails
        do { try context.save() } catch { context.rollback() }
    }

    func clear() {
        if let saved { context.delete(saved) }
        try? context.save()
        saved = nil
        keys = []
    }
}
