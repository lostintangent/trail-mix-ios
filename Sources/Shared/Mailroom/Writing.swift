import Foundation

/// A plain message or reply with no new files.
public struct DraftInput: Codable, Sendable {
    public let account: String
    public let to: [Address]
    public let cc: [Address]
    public let bcc: [Address]
    public let subject: String
    public let markdown: String
    public let inReplyTo: MessageRef?
    public let forwards: MessageRef?
    public let attachments: [SavedAttachment]

    public struct SavedAttachment: Codable, Sendable {
        public let `in`: MessageRef
        public let id: String

        public init(in message: MessageRef, id: String) {
            self.in = message
            self.id = id
        }
    }

    public init(
        account: String, to: [Address], cc: [Address] = [], bcc: [Address] = [],
        subject: String, markdown: String, inReplyTo: MessageRef? = nil,
        forwards: MessageRef? = nil, attachments: [SavedAttachment] = []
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
}

/// Retries keep the original edit and identifier, even if the composer has newer text.
public struct DraftSave: Identifiable, Codable, Sendable {
    public let id: UUID
    public let input: DraftInput
    public let replaces: MessageRef?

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

    let source: Source
    public let pressedAt: Date
    public let scheduledFor: Date?

    public init(draft: MessageRef, pressedAt: Date, scheduledFor: Date? = nil) {
        self.id = UUID()
        source = .saved(draft)
        self.pressedAt = pressedAt
        self.scheduledFor = scheduledFor
    }

    public init(input: DraftInput, replaces: MessageRef?, pressedAt: Date) {
        id = UUID()
        source = .writing(LastSave(save: input, replaces: replaces))
        self.pressedAt = pressedAt
        scheduledFor = nil
    }

    public var undoUntil: Date { pressedAt.addingTimeInterval(10) }

    func waited(at now: Date) -> Int {
        Int(max(0, now.timeIntervalSince(pressedAt)) * 1_000)
    }
}

extension Transport {
    func sendRequest(_ press: SendPress, now: Date = .now) throws -> URLRequest {
        let at = press.scheduledFor?.ISO8601Format()
        let waited = press.waited(at: now)
        switch press.source {
        case .saved(let ref):
            return try request("send", ref, at, waited, press.id.uuidString)
        case .writing(let last):
            return try request("send", last, at, waited, press.id.uuidString)
        }
    }
}
