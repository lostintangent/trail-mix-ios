import Foundation

/// Search pages echo the scope applied by the Mailroom. An older deployment
/// ignores the request field, so its answer cannot be shown as a folder search.
public struct SearchScope: Codable, Equatable, Sendable {
    private enum Kind: String, Codable { case inbox, flagged, folder }
    private let `in`: Kind
    private let folder: FolderRef?

    public static let inbox = Self(in: .inbox, folder: nil)
    public static let flagged = Self(in: .flagged, folder: nil)
    public static func folder(_ folder: FolderRef) -> Self { Self(in: .folder, folder: folder) }
}

public struct Page<Item: Decodable & Sendable>: Decodable, Sendable {
    public let items: [Item]
    public let at: Int
    public let total: Int
    public let within: SearchScope?

    public var next: Int? {
        guard !items.isEmpty, at >= 0, at < total, items.count < total - at else { return nil }
        return at + items.count
    }
}

public enum InboxItem: Codable, Sendable, Identifiable {
    case conversation(ConversationSummary)
    case bundle(BundleSummary)

    public var id: String {
        switch self {
        case .conversation(let row): row.id
        case .bundle(let row): row.id
        }
    }

    private enum CodingKeys: CodingKey { case kind }

    public func encode(to encoder: Encoder) throws {
        switch self {
        case .conversation(let row):
            try row.encode(to: encoder)
        case .bundle(let row):
            var fields = encoder.container(keyedBy: CodingKeys.self)
            try fields.encode("bundle", forKey: .kind)
            try row.encode(to: encoder)
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if try container.decodeIfPresent(String.self, forKey: .kind) == "bundle" {
            self = .bundle(try BundleSummary(from: decoder))
        } else {
            self = .conversation(try ConversationSummary(from: decoder))
        }
    }
}

public struct BundleSummary: Codable, Sendable, Identifiable {
    public let id: String
    public let account: String
    public let repository: String
    public let date: Date
    public let newest: Thread
    public let threads: Int
    public package(set) var unread: Int
    public package(set) var flagged: Bool

    public struct Thread: Codable, Sendable {
        public let title: String
    }
}

public struct Outgoing: Decodable, Identifiable, Sendable {
    public enum State: String, Decodable, Sendable { case waiting, sending, accepted, failed }
    public let id: String
    public let draft: MessageRef
    public let sendAt: Date
    public let state: State
    public let error: String?
}

public struct FolderRef: Codable, Hashable, Sendable {
    public let account: String
    public let path: String

    public init(account: String, path: String) {
        self.account = account
        self.path = path
    }
}

public enum FolderRole: String, Codable, Sendable {
    case inbox, sent, drafts, archive, trash, junk
}

public struct MailFolder: Codable, Identifiable, Sendable {
    public var id: FolderRef { FolderRef(account: account, path: path) }
    public let account: String
    public let path: String
    public let role: FolderRole?
    /// Older saved Inbox pages did not store folder totals.
    public let unread: Int?
}

public struct Moved: Decodable, Sendable {
    public let from: MessageRef
    public let to: MessageRef
}
