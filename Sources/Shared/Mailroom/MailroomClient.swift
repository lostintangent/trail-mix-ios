import Foundation

/// A connection belongs to one Mailroom. Personal connections allow only queries.
public struct MailroomClient: Sendable {
    public let origin: URL
    public let cache: String
    private let transport: Transport
    private let visitor: Bool
    private let access: AccessGrant?
    public var isPersonal: Bool { access != nil }

    private struct Device: Decodable {
        let cache: String
        let visitor: Bool?
    }

    public static func demo() async throws -> Self {
        try await Self(origin: URL(string: "https://trail-mix-demo.lostintangent.workers.dev")!, visitor: true)
    }

    #if DEBUG
    public static func localDemo(port: UInt16) async throws -> Self {
        try await Self(origin: URL(string: "http://localhost:\(port)")!, visitor: false)
    }
    #endif

    init(personal access: AccessGrant) async throws {
        self.access = access
        origin = access.service.origin
        visitor = false
        let transport = access.service.transport
        self.transport = transport
        let device: Device = try await transport.answer(transport.request("thisDevice"), access: access)
        guard !device.cache.isEmpty, device.visitor == nil else { throw MailroomError.invalidResponse }
        cache = device.cache
    }

    public func signOut() async {
        await access?.signOut()
        transport.session.invalidateAndCancel()
    }

    private init(origin: URL, visitor: Bool) async throws {
        access = nil
        self.origin = origin
        self.visitor = visitor
        let transport = Transport(origin: origin)
        self.transport = transport

        // Two first requests without a cookie would create two separate visitor mailboxes.
        let device: Device = try await transport.answer(transport.request("thisDevice"))
        guard !device.cache.isEmpty else { throw MailroomError.invalidResponse }
        if visitor {
            guard device.visitor == true else { throw MailroomError.notDemo }
            guard transport.hasVisitorCookie else { throw MailroomError.sessionChanged }
        }
        cache = device.cache
        let accounts = try await accounts()
        guard !accounts.isEmpty, accounts.allSatisfy({ $0.provider == "demo" }) else {
            throw MailroomError.notDemo
        }
    }

    private func ask<Result: Decodable>(_ request: URLRequest) async throws -> Result {
        guard !visitor || transport.hasVisitorCookie else { throw MailroomError.sessionChanged }
        return try await transport.answer(request, access: access)
    }

    /// Check before resuming a saved operation. A new visitor or an erase means a different mailbox.
    public func verifyIdentity() async throws {
        let current: Device = try await ask(transport.request("thisDevice"))
        guard current.cache == cache, !visitor || current.visitor == true else {
            throw MailroomError.sessionChanged
        }
    }

    public func updates() async throws -> AsyncThrowingStream<MailroomUpdate, Error> {
        try await verifyIdentity()
        return try await transport.updates(access: access)
    }

    public func accounts() async throws -> [Account] {
        try await ask(transport.request("accounts"))
    }

    public func folders() async throws -> [MailFolder] {
        try await ask(transport.request("folders"))
    }

    public func conversations(in folder: FolderRef, at offset: Int = 0) async throws -> Page<InboxItem> {
        struct View: Encodable {
            let `in` = "folder"
            let folder: FolderRef
        }
        return try await ask(transport.request("conversations", View(folder: folder), offset))
    }

    public func inbox(at offset: Int = 0) async throws -> Page<InboxItem> {
        try await ask(transport.request("conversations", ["in": "inbox"], offset))
    }

    public func search(_ text: String, at offset: Int = 0) async throws -> Page<InboxItem> {
        try await ask(transport.request("conversations", ["in": "search", "text": text], offset))
    }

    public func bundle(_ id: String, at offset: Int = 0) async throws -> Page<ConversationSummary> {
        try await ask(transport.request("bundle", id, offset))
    }

    public func conversation(_ id: String) async throws -> [Message] {
        try await ask(transport.request("conversation", id))
    }

    public func body(_ message: MessageRef) async throws -> MessageBody {
        try await ask(transport.request("body", message))
    }

    public func outbox() async throws -> [Outgoing] {
        try await ask(transport.request("outbox"))
    }

    private func verifyDemoWrite() async throws {
        guard !isPersonal else { throw MailroomError.readOnly }
        try await verifyIdentity()
    }

    public func move(_ messages: [MessageRef], to role: FolderRole) async throws -> [Moved] {
        try await verifyDemoWrite()
        return try await ask(transport.request("move", messages, role))
    }

    public func move(_ messages: [MessageRef], to folder: FolderRef) async throws -> [Moved] {
        try await verifyDemoWrite()
        return try await ask(transport.request("move", messages, folder))
    }

    public func saveDraft(_ save: DraftSave, isAgain: Bool) async throws -> MessageRef {
        try await verifyDemoWrite()
        return try await ask(transport.request("saveDraft", save.input, save.replaces, save.id.uuidString, isAgain))
    }

    public func send(_ press: SendPress) async throws -> Outgoing {
        try await verifyDemoWrite()
        return try await ask(transport.request(
            "send", press.draft, press.scheduledFor?.ISO8601Format(), press.waited(at: .now), press.id.uuidString))
    }

    public func cancelSend(_ id: UUID) async throws -> MessageRef? {
        try await verifyDemoWrite()
        return try await ask(transport.request("cancelSend", id.uuidString))
    }
}
