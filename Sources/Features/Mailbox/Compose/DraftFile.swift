import Foundation
import Mailroom
import SwiftData

/// Keep new bytes outside the operation log, even when a press must be retried after relaunch.
@Model
final class DraftFile {
    var id: UUID
    var position: Int
    var name: String
    var type: String
    var size: Int
    var part: String?
    var removed = false
    @Attribute(.externalStorage) var bytes: Data?

    init(_ upload: MailUpload, position: Int) {
        id = upload.id
        self.position = position
        name = upload.name
        type = upload.type
        size = upload.data.count
        bytes = upload.data
    }

    func attachment(in reference: MessageRef?) throws -> DraftInput.Attachment {
        if let part, let reference { return .saved(reference, part) }
        guard bytes != nil else { throw MailroomError.secureStorage }
        return .local(id)
    }
}

extension Draft {
    var attached: [DraftFile] { files.filter { !$0.removed }.sorted { $0.position < $1.position } }
    var attachmentCount: Int { attached.count + (forward?.files.count ?? 0) }
    var remainingBytes: Int {
        MailUpload.byteLimit - attached.filter { $0.part == nil }.reduce(0) { $0 + $1.size }
    }

    func attach(_ uploads: [MailUpload], in context: ModelContext) throws {
        guard editable else { throw Problem.inProgress }
        guard attachmentCount + uploads.count <= MailUpload.countLimit else {
            throw MailroomError.refused("A message can have up to 100 attachments.")
        }
        guard uploads.reduce(0, { $0 + $1.data.count }) <= remainingBytes else {
            throw MailroomError.refused("Choose up to 25 MB of new files at a time.")
        }
        if modelContext == nil { context.insert(self) }
        let start = (files.map(\.position).max() ?? -1) + 1
        for (offset, upload) in uploads.enumerated() {
            let file = DraftFile(upload, position: start + offset)
            context.insert(file)
            files.append(file)
        }
        try save(in: context)
    }

    func remove(_ file: DraftFile) {
        // A save already on the wire must remain reproducible until it has an answer.
        if handoff != nil { file.removed = true }
        else {
            files.removeAll { $0.id == file.id }
            modelContext?.delete(file)
        }
    }

    func uploads(for input: DraftInput?) throws -> [MailUpload] {
        try (input?.attachments ?? []).compactMap { item in
            guard case .local(let id) = item else { return nil }
            guard let file = files.first(where: { $0.id == id }), let data = file.bytes, data.count == file.size
            else { throw MailroomError.secureStorage }
            return MailUpload(id: id, name: file.name, type: file.type, data: data)
        }
    }

    /// Match the submitted snapshot, including removed parts. Two equal filenames can carry different bytes.
    @MainActor func savedParts(_ input: DraftInput, at saved: MessageRef, client: MailroomClient) async throws
        -> [DraftInput.Attachment: String] {
        guard saved.account == account else { throw MailroomError.invalidResponse }
        guard !input.attachments.isEmpty else { return [:] }
        let parts = Forward.files(in: try await client.body(saved), source: saved)
        guard parts.count == input.attachments.count else { throw MailroomError.invalidResponse }
        var result: [DraftInput.Attachment: String] = [:]
        for (item, part) in zip(input.attachments, parts) {
            if case .local(let id) = item {
                guard let file = files.first(where: { $0.id == id }), part.size == file.size else {
                    throw MailroomError.invalidResponse
                }
            }
            result[item] = part.id
        }
        return result
    }
}
