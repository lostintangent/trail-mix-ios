import Foundation
import Mailroom

/// The Mailroom writes the original and its inline images under the sender's note.
nonisolated struct Forward: Codable {
    struct File: Codable, Identifiable {
        var source: MessageRef
        var id: String
        let name: String
        let size: Int
    }

    let message: MessageRef
    let from: String
    let subject: String
    let date: Date
    var files: [File]

    init(_ original: Message, body: MessageBody) {
        message = original.id
        from = original.from.displayName
        subject = original.subject
        date = original.date
        files = Self.files(in: body, source: original.id)
    }

    private static func files(in body: MessageBody, source: MessageRef) -> [File] {
        let inline = Set((body.html ?? "").matches(of: /(?i)(?:^|["'(=;\s])cid:([^\s"'()<>&]+)/).map {
            let id = String($0.1)
            return (id.removingPercentEncoding ?? id).trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
        })
        return body.attachments.compactMap { part in
            if let id = part.contentId, inline.contains(id) { return nil }
            return File(source: source, id: part.id, name: part.name, size: part.size)
        }
    }

    mutating func rebind(to saved: MessageRef, body: MessageBody) {
        var parts = Self.files(in: body, source: saved)
        for index in files.indices {
            let file = files[index]
            if let match = parts.firstIndex(where: { $0.name == file.name && $0.size == file.size }) {
                files[index] = parts.remove(at: match)
            }
        }
    }

    var title: String {
        if subject.contains(/^\s*(?i:fwd?)\s*:/) { return subject }
        return subject.isEmpty ? "Fwd:" : "Fwd: " + subject
    }
}
