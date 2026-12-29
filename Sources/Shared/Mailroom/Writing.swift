import Foundation

/// Persist the attachment references with the request. The draft owns any bytes still on this device.
public struct DraftInput: Codable, Sendable {
    public let account: String
    public let to: [Address]
    public let cc: [Address]
    public let bcc: [Address]
    public let subject: String
    public let markdown: String
    public let inReplyTo: MessageRef?
    public let forwards: MessageRef?
    public package(set) var attachments: [Attachment]

    public enum Attachment: Codable, Hashable, Sendable {
        case saved(MessageRef, String)
        case local(UUID)

        public init(in message: MessageRef, id: String) {
            self = .saved(message, id)
        }

        private enum Key: String, CodingKey { case message = "in", id, file }

        public init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: Key.self)
            if let file = try values.decodeIfPresent(UUID.self, forKey: .file) {
                self = .local(file)
            } else {
                self = .saved(try values.decode(MessageRef.self, forKey: .message),
                              try values.decode(String.self, forKey: .id))
            }
        }

        public func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: Key.self)
            switch self {
            case .saved(let ref, let id):
                try values.encode(ref, forKey: .message)
                try values.encode(id, forKey: .id)
            case .local(let id):
                if let order = encoder.userInfo[.uploadOrder] as? [UUID] {
                    guard let index = order.firstIndex(of: id) else { throw MailroomError.invalidCall }
                    try values.encode(["$file": index], forKey: .file)
                } else {
                    try values.encode(id, forKey: .file)
                }
            }
        }
    }

    public init(
        account: String, to: [Address], cc: [Address] = [], bcc: [Address] = [],
        subject: String, markdown: String, inReplyTo: MessageRef? = nil,
        forwards: MessageRef? = nil, attachments: [Attachment] = []
    ) {
        self.account = account
        self.to = to
        self.cc = cc
        self.bcc = bcc
        self.subject = subject
        self.markdown = markdown
        self.inReplyTo = inReplyTo
        self.forwards = forwards
        self.attachments = attachments
    }

    /// A removed attachment must never travel as an unused multipart field.
    func validate(_ files: [MailUpload]) throws {
        let requested = attachments.compactMap { item -> UUID? in
            if case .local(let id) = item { return id }
            return nil
        }
        guard attachments.count <= MailUpload.countLimit,
              requested.count == files.count, Set(requested).count == requested.count,
              Set(requested) == Set(files.map(\.id)) else { throw MailroomError.invalidCall }
    }
}

/// Retries keep the original edit and identifier, even if the composer has newer text.
public struct DraftSave: Identifiable, Codable, Sendable {
    public let id: UUID
    public package(set) var input: DraftInput
    public package(set) var replaces: MessageRef?

    public init(input: DraftInput, replaces: MessageRef? = nil) {
        self.id = UUID()
        self.input = input
        self.replaces = replaces
    }
}

/// Press time, including time spent waiting for a save, anchors the Mailroom’s Undo window.
public struct SendPress: Identifiable, Codable, Sendable {
    public let id: UUID
    /// The Mailroom files an unsaved message and schedules it in a single request.
    enum Source: Codable, Sendable {
        case saved(MessageRef)
        case writing(LastSave)
    }

    struct LastSave: Codable, Sendable {
        let save: DraftInput
        let replaces: MessageRef?
    }

    private(set) var source: Source
    public let pressedAt: Date

    public init(draft: MessageRef, pressedAt: Date) {
        self.id = UUID()
        source = .saved(draft)
        self.pressedAt = pressedAt
    }

    public init(input: DraftInput, replaces: MessageRef?, pressedAt: Date) {
        id = UUID()
        source = .writing(LastSave(save: input, replaces: replaces))
        self.pressedAt = pressedAt
    }

    public var undoUntil: Date { pressedAt.addingTimeInterval(10) }

    package var input: DraftInput? {
        if case .writing(let last) = source { return last.save }
        return nil
    }

    package mutating func replaceDraft(_ ref: MessageRef, with input: DraftInput) {
        source = .writing(LastSave(save: input, replaces: ref))
    }

    /// Once the Mailroom names its filed draft, query the same press without uploading the files again.
    package func filed(as reference: MessageRef) -> Self {
        var press = self
        press.source = .saved(reference)
        return press
    }

    func waited(at now: Date) -> Int {
        Int(max(0, now.timeIntervalSince(pressedAt)) * 1_000)
    }
}

extension Transport {
    func sendRequest(_ press: SendPress, now: Date = .now, files: [MailUpload] = []) throws -> URLRequest {
        let waited = press.waited(at: now)
        switch press.source {
        case .saved(let ref):
            guard files.isEmpty else { throw MailroomError.invalidCall }
            return try request("send", ref, nil as String?, waited, press.id.uuidString)
        case .writing(let last):
            try last.save.validate(files)
            return try request("send", last, nil as String?, waited, press.id.uuidString, files: files)
        }
    }
}
