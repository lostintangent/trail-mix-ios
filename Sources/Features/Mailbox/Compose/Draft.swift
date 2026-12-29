import Foundation
import Mailroom
import SwiftData

/// Local work that hasn't been acknowledged by the mail server.
@Model
public final class Draft {
    @Attribute(.unique) public private(set) var id: UUID
    var origin: String
    var cache: String
    var account: String
    var parent: MessageRef?
    var forward: Forward?
    var conversation: String?
    var to: String
    var cc: String
    var subject: String
    var markdown: String
    var modifiedAt: Date

    // Optional so drafts written before Send was available remain ordinary, editable drafts.
    var reference: MessageRef?
    var handoff: Data?
    var precedingSave: Data?
    @Relationship(deleteRule: .cascade) var files: [DraftFile] = []
    var problem: String?
    @Transient var replyPreview: ReplyPreview?

    init(origin: String, cache: String, account: String, reply: Message? = nil, own: [String] = [], all: Bool = false, replyTo: [Address] = []) {
        id = UUID()
        self.origin = origin
        self.cache = cache
        self.account = account
        parent = reply?.id
        conversation = reply?.conversation
        let recipients = reply?.recipients(own: own, replyTo: replyTo, all: all)
        to = recipients?.to.map(\.email).joined(separator: ", ") ?? ""
        cc = recipients?.cc.map(\.email).joined(separator: ", ") ?? ""
        subject = reply?.replySubject ?? ""
        markdown = ""
        modifiedAt = .now
    }

    /// Insert on the first edit. Merely opening and dismissing a composer leaves nothing behind.
    func save(in context: ModelContext) throws {
        if modelContext == nil { context.insert(self) }
        modifiedAt = .now
        try context.save()
    }

    func belongs(to client: MailroomClient) -> Bool {
        origin == client.origin.absoluteString && cache == client.cache
    }

    static func matching(origin: String, cache: String) -> FetchDescriptor<Draft> {
        FetchDescriptor(
            predicate: #Predicate { $0.origin == origin && $0.cache == cache },
            sortBy: [SortDescriptor(\.modifiedAt, order: .reverse)])
    }
}
