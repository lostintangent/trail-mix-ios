import Foundation

/// A connection belongs to one Mailroom. A change must still belong to that Mailroom when it leaves the phone.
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

    init(resuming access: AccessGrant, cache: String) {
        self.access = access
        self.cache = cache
        origin = access.service.origin
        visitor = false
        transport = access.service.transport
    }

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

    public func signOut() async throws {
        try await access?.signOut()
        transport.session.invalidateAndCancel()
    }

    #if DEBUG
    init(testOrigin origin: URL, visitor: Bool) async throws {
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

    #endif

    private func ask<Result: Decodable>(_ request: URLRequest) async throws -> Result {
        guard !visitor || transport.hasVisitorCookie else { throw MailroomError.sessionChanged }
        return try await transport.answer(request, access: access)
    }

    /// Check before resuming a saved operation. A new visitor or an erase means a different mailbox.
    public func verifyIdentity() async throws {
        let current: Device = try await ask(transport.request("thisDevice"))
        guard current.cache == cache, (current.visitor == true) == visitor else {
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

    public func people(_ typed: String) async throws -> [Address] {
        try await ask(transport.request("people", typed))
    }

    public func folders() async throws -> [MailFolder] {
        try await ask(transport.request("folders"))
    }

    public func conversations(in folder: FolderRef, unread: Bool = false, at offset: Int = 0) async throws -> Page<InboxItem> {
        struct View: Encodable {
            let `in` = "folder"
            let folder: FolderRef
            let unread: Bool?
        }
        return try await ask(transport.request("conversations", View(folder: folder, unread: unread ? true : nil), offset))
    }

    public func inbox(unread: Bool = false, at offset: Int = 0) async throws -> Page<InboxItem> {
        struct View: Encodable {
            let `in` = "inbox"
            let unread: Bool?
        }
        return try await ask(transport.request("conversations", View(unread: unread ? true : nil), offset))
    }

    public func flagged(at offset: Int = 0) async throws -> Page<InboxItem> {
        try await ask(transport.request("conversations", ["in": "flagged"], offset))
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

    /// Only the Mailroom can verify and post to a list's one-click address.
    public func unsubscribe(_ message: MessageRef) async throws {
        struct Answer: Decodable {
            let taken: Bool
            let reason: String?
        }
        try await verifyIdentity()
        let answer: Answer = try await ask(transport.request("unsubscribe", message))
        if !answer.taken { throw MailroomError.refused(answer.reason ?? "The list didn’t accept the request.") }
    }

    public func outbox() async throws -> [Outgoing] {
        try await ask(transport.request("outbox"))
    }

    public func move(_ messages: [MessageRef], to role: FolderRole) async throws -> [Moved] {
        try await verifyIdentity()
        return try await ask(transport.request("move", messages, role))
    }

    public func move(_ messages: [MessageRef], to folder: FolderRef) async throws -> [Moved] {
        try await verifyIdentity()
        return try await ask(transport.request("move", messages, folder))
    }

    public func move(_ bundle: BundleSummary, to role: FolderRole) async throws -> [Moved] {
        try await verifyIdentity()
        return try await ask(transport.request("move", BundleScope(bundle), role))
    }

    public func setFlags(_ messages: [MessageRef], _ change: FlagChange) async throws -> [MessageRef] {
        try await verifyIdentity()
        return try await ask(transport.request("setFlags", messages, change))
    }

    public func setFlags(_ bundle: BundleSummary, _ change: FlagChange) async throws -> [MessageRef] {
        try await verifyIdentity()
        return try await ask(transport.request("setFlags", BundleScope(bundle), change))
    }

    public func attachment(_ file: MessageBody.Attachment, in message: MessageRef) async throws -> Data {
        try await verifyIdentity()
        return try await transport.bytes(at: message.partURL(origin: origin, id: file.id), access: access)
    }

    /// WebKit never receives a cookie or bearer. The deployment fetches approved images.
    public func image(_ remote: URL) async throws -> MailImage {
        guard !visitor || transport.hasVisitorCookie else { throw MailroomError.sessionChanged }
        return try await transport.image(at: Self.imageURL(for: remote, origin: origin), access: access)
    }

    static func imageURL(for remote: URL, origin: URL) throws -> URL {
        guard ["https", "http"].contains(remote.scheme?.lowercased()), remote.host() != nil,
              remote.user == nil, remote.password == nil,
              var parts = URLComponents(url: origin.appending(path: "images"), resolvingAgainstBaseURL: false)
        else { throw MailroomError.invalidCall }
        parts.queryItems = [URLQueryItem(name: "url", value: remote.absoluteString)]
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacing("+", with: "%2B")
        guard let url = parts.url else { throw MailroomError.invalidCall }
        return url
    }

    public func avatar(_ key: String) async throws -> Data {
        guard key.wholeMatch(of: /^[0-9a-f]{64}$/) != nil else { throw MailroomError.invalidCall }
        guard !visitor || transport.hasVisitorCookie else { throw MailroomError.sessionChanged }
        return try await transport.bytes(at: origin.appending(path: "avatars").appending(path: key), access: access)
    }

    public func saveDraft(_ save: DraftSave, isAgain: Bool) async throws -> MessageRef {
        try await verifyIdentity()
        return try await ask(transport.request("saveDraft", save.input, save.replaces, save.id.uuidString, isAgain))
    }

    public func send(_ press: SendPress) async throws -> Outgoing {
        try await verifyIdentity()
        return try await ask(transport.sendRequest(press))
    }

    public func cancelSend(_ id: UUID) async throws -> MessageRef? {
        try await verifyIdentity()
        return try await ask(transport.request("cancelSend", id.uuidString))
    }
}
