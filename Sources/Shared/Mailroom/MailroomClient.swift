import Foundation

/// A connection belongs to one Mailroom. A change must still belong to that Mailroom when it leaves the phone.
public struct MailroomClient: Sendable {
    public var origin: URL { transport.origin }
    public let cache: String
    private let transport: Transport
    private let access: AccessGrant?

    private struct Device: Decodable {
        let cache: String
    }

    init(resuming access: AccessGrant, cache: String) {
        self.access = access
        self.cache = cache
        transport = access.service.transport
    }

    init(personal access: AccessGrant) async throws {
        let transport = access.service.transport
        let device: Device = try await transport.answer(transport.request("thisDevice"), access: access)
        guard !device.cache.isEmpty else { throw MailroomError.invalidResponse }
        self.init(resuming: access, cache: device.cache)
    }

    public func signOut() async throws {
        try await access?.signOut()
        transport.session.invalidateAndCancel()
    }

    #if DEBUG
    /// Only the isolated loopback provider may be used for connected tests.
    init(localDemoPort port: UInt16) async throws {
        access = nil
        let origin = URL(string: "http://localhost:\(port)")!
        let transport = Transport(origin: origin)
        self.transport = transport
        let device: Device = try await transport.answer(transport.request("thisDevice"))
        guard !device.cache.isEmpty else { throw MailroomError.invalidResponse }
        cache = device.cache
        let accounts = try await accounts()
        guard !accounts.isEmpty, accounts.allSatisfy({ $0.provider == "demo" }) else {
            throw MailroomError.notDemo
        }
    }
    #endif

    private func query<Result: Decodable, each Value: Encodable>(_ name: String, _ args: repeat each Value) async throws -> Result {
        try await transport.answer(transport.request(name, repeat each args), access: access)
    }

    private func command<Result: Decodable, each Value: Encodable>(_ name: String, _ args: repeat each Value) async throws -> Result {
        try await verifyIdentity()
        return try await query(name, repeat each args)
    }

    /// An erase or a different member means a different Mailroom.
    public func verifyIdentity() async throws {
        let current: Device = try await query("thisDevice")
        guard current.cache == cache else { throw MailroomError.sessionChanged }
    }

    public func updates() async throws -> AsyncThrowingStream<MailroomUpdate, Error> {
        try await verifyIdentity()
        return try await transport.updates(access: access)
    }

    public func accounts() async throws -> [Account] {
        try await query("accounts")
    }

    public func people(_ typed: String) async throws -> [Person] {
        try await query("people", typed)
    }

    public func folders() async throws -> [MailFolder] {
        try await query("folders")
    }

    /// No folder means the unified Inbox.
    public func conversations(in folder: FolderRef? = nil, unread: Bool = false, at offset: Int = 0) async throws -> Page<InboxItem> {
        struct View: Encodable {
            let `in`: String
            let folder: FolderRef?
            let unread: Bool?
        }
        let view = View(in: folder == nil ? "inbox" : "folder", folder: folder, unread: unread ? true : nil)
        return try await query("conversations", view, offset)
    }

    public func flagged(at offset: Int = 0) async throws -> Page<InboxItem> {
        try await query("conversations", ["in": "flagged"], offset)
    }

    struct Search: Encodable {
        let `in` = "search"
        let text: String
        let within: SearchScope?

        func checked(_ page: Page<InboxItem>) throws -> Page<InboxItem> {
            guard page.within == within else { throw MailroomError.unsupportedSearchScope }
            return page
        }
    }

    public func search(_ text: String, within: SearchScope? = nil, at offset: Int = 0) async throws -> Page<InboxItem> {
        let search = Search(text: text, within: within)
        return try await search.checked(query("conversations", search, offset))
    }

    public func bundle(_ id: String, at offset: Int = 0) async throws -> Page<ConversationSummary> {
        try await query("bundle", id, offset)
    }

    public func conversation(_ id: String) async throws -> [Message] {
        try await query("conversation", id)
    }

    public func body(_ message: MessageRef) async throws -> MessageBody {
        try await query("body", message)
    }

    public func allowImages(from sender: String, in account: String) async throws {
        // The only successful response to this command is JSON null.
        let _: Never? = try await command("allowImages", account, sender.lowercased())
    }

    /// Only the Mailroom can verify and post to a list's one-click address.
    public func unsubscribe(_ message: MessageRef) async throws {
        struct Answer: Decodable {
            let taken: Bool
            let reason: String?
        }
        let answer: Answer = try await command("unsubscribe", message)
        if !answer.taken { throw MailroomError.refused(answer.reason ?? "The list didn’t accept the request.") }
    }

    public func outbox() async throws -> [Outgoing] {
        try await query("outbox")
    }

    public func move(_ messages: [MessageRef], to role: FolderRole) async throws -> [Moved] {
        try await command("move", messages, role)
    }

    public func move(_ messages: [MessageRef], to folder: FolderRef) async throws -> [Moved] {
        try await command("move", messages, folder)
    }

    public func move(_ bundle: BundleSummary, to role: FolderRole) async throws -> [Moved] {
        try await command("move", BundleScope(bundle), role)
    }

    public func setFlags(_ messages: [MessageRef], _ change: FlagChange) async throws -> [MessageRef] {
        try await command("setFlags", messages, change)
    }

    public func setFlags(_ bundle: BundleSummary, _ change: FlagChange) async throws -> [MessageRef] {
        try await command("setFlags", BundleScope(bundle), change)
    }

    public func attachment(_ file: MessageBody.Attachment, in message: MessageRef) async throws -> Data {
        try await verifyIdentity()
        return try await transport.bytes(at: message.partURL(origin: origin, id: file.id), access: access)
    }

    /// WebKit never receives a cookie or bearer. The deployment fetches approved images.
    public func image(_ remote: URL) async throws -> MailImage {
        try await transport.image(at: Self.imageURL(for: remote, origin: origin), access: access)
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
        return try await transport.bytes(at: origin.appending(path: "avatars").appending(path: key), access: access)
    }

    public func saveDraft(_ save: DraftSave, isAgain: Bool, files: [MailUpload] = []) async throws -> MessageRef {
        try save.input.validate(files)
        try await verifyIdentity()
        let request = try transport.request("saveDraft", save.input, save.replaces, save.id.uuidString, isAgain, files: files)
        return try await transport.answer(request, access: access)
    }

    public func send(_ press: SendPress, files: [MailUpload] = []) async throws -> Outgoing {
        try await verifyIdentity()
        // Compute elapsed time after the identity check, as close to the request as possible.
        return try await transport.answer(transport.sendRequest(press, files: files), access: access)
    }

    public func cancelSend(_ id: UUID) async throws -> MessageRef? {
        try await command("cancelSend", id.uuidString)
    }
}
