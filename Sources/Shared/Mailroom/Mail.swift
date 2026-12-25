import Foundation

public struct Account: Codable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let address: String
    public let fromName: String?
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

/// A UID only identifies a message within one incarnation of one folder.
public struct MessageRef: Codable, Hashable, Sendable {
    public let account: String
    public let path: String
    public let uidValidity: UInt32
    public let uid: UInt32
}

public struct Message: Decodable, Identifiable, Sendable {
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
    public let verified: Bool
    public let avatar: String?
}

public struct ConversationSummary: Codable, Identifiable, Sendable {
    public let id: String
    public let account: String
    public let subject: String
    public let senders: [Address]
    public let recipients: [Address]
    public let preview: String
    public let date: Date
    public let count: Int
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
    }
}

extension JSONDecoder {
    public static func mailroom() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer().decode(String.self)
            if let date = try? Date(value, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) {
                return date
            }
            return try Date(value, strategy: .iso8601)
        }
        return decoder
    }
}
