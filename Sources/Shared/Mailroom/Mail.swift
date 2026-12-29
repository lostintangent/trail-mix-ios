import Foundation

public struct Account: Codable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let address: String
    public let stamp: String
    public let provider: String
    public let allowImagesFrom: [String]?
    public let lightPaperFrom: [String]?
}

public struct Address: Codable, Hashable, Sendable {
    public let name: String?
    public let email: String

    public init(name: String? = nil, email: String) {
        self.name = name
        self.email = email
    }

    public var displayName: String {
        guard let name, !name.isEmpty else { return email }
        return name
    }
}

/// A ranked completion. Only the address goes into a draft or a message.
public struct Person: Decodable, Sendable {
    public let name: String?
    public let email: String
    public let avatar: String?

    public var address: Address { Address(name: name, email: email) }
}

/// A UID only identifies a message within one incarnation of one folder.
public struct MessageRef: Codable, Hashable, Sendable {
    public var folder: FolderRef { FolderRef(account: account, path: path) }
    public let account: String
    public let path: String
    public let uidValidity: UInt32
    public let uid: UInt32
}

public struct Message: Decodable, Identifiable, Sendable {
    public struct Flags: Decodable, Sendable { public let draft: Bool }
    public let flags: Flags
    public var id: MessageRef { MessageRef(account: account, path: path, uidValidity: uidValidity, uid: uid) }
    public let account: String
    public let path: String
    public let uidValidity: UInt32
    public let uid: UInt32
    public let conversation: String
    public let from: Address
    public let to: [Address]
    public let cc: [Address]
    public let subject: String
    public let date: Date
    public let preview: String
    public let hasAttachments: Bool
    public let avatar: String?
}

public struct ConversationSummary: Codable, Identifiable, Sendable {
    public let id: String
    public let account: String
    public package(set) var subject: String
    public let senders: [Address]
    public let recipients: [Address]
    public package(set) var preview: String
    public package(set) var date: Date
    public package(set) var count: Int
    public package(set) var unread: Int
    public package(set) var flagged: Bool
    public let hasAttachments: Bool
    public let avatar: String?

    public var title: String {
        let trimmed = subject.replacing(/^\s*(?i:re)\s*(?:\[\d+\])?\s*:\s*/, with: "")
        return trimmed.isEmpty ? "(No Subject)" : trimmed
    }

    public func correspondent(for account: Account) -> Address? {
        (senders + recipients).first { $0.email.caseInsensitiveCompare(account.address) != .orderedSame }
            ?? senders.first
    }
}

public struct MessageBody: Decodable, Sendable {
    public let text: String?
    public let html: String?
    public let attachments: [Attachment]
    public let headers: [[String]]?
    public let unsubscribe: String?

    /// Older Mailrooms omit inline. Keep their files accessible until the server can classify them.
    public var files: [Attachment] { attachments.filter { $0.inline != true } }

    public var replyAddresses: [Address] {
        guard let pair = headers?.first(where: { $0.first?.lowercased() == "reply-to" }),
              pair.count == 2 else { return [] }
        return (try? Address.list(pair[1])) ?? []
    }

    public struct Attachment: Decodable, Identifiable, Sendable {
        public let id: String
        public let name: String
        public let type: String
        public let size: Int
        public let contentId: String?
        public let inline: Bool?
    }
}

extension JSONDecoder {
    public static func mailroom() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
