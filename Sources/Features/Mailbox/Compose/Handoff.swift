import Foundation
import Mailroom
import SwiftData

/// Keep the actual request with its draft, including the original time of the tap.
nonisolated enum Handoff: Codable, Sendable {
    case save(DraftSave)
    case discard
    case send(SendPress)
    case watch(SendPress, MessageRef)
    case undo(SendPress)

    var press: SendPress? {
        switch self {
        case .save, .discard: nil
        case .send(let press), .watch(let press, _), .undo(let press): press
        }
    }
}

extension Draft {
    enum Problem: Error { case recipient, copies, sender, inProgress }

    var hasBody: Bool { !markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// A saved draft leaves the list now, but retain its text and exact reference until
    /// the Mailroom accepts the move. Never resolve a deletion through the parent thread.
    func discard() throws {
        guard handoff == nil else { throw Problem.inProgress }
        if let reference {
            guard reference.account == account else { throw Problem.sender }
            try record(.discard, reference: reference)
        } else if modelContext != nil {
            try removeFromDevice()
        }
    }

    func removeFromDevice() throws {
        guard let modelContext else { throw MailroomError.secureStorage }
        modelContext.delete(self)
        do { try modelContext.save() }
        catch { modelContext.rollback(); throw MailroomError.secureStorage }
    }

    func input(forSending: Bool) throws -> DraftInput {
        guard handoff == nil else { throw Problem.inProgress }
        guard reference == nil || reference?.account == account else { throw Problem.sender }
        guard let recipients = try? Address.list(to), !forSending || !recipients.isEmpty else { throw Problem.recipient }
        guard let copies = try? Address.list(cc) else { throw Problem.copies }
        guard forward == nil || (parent == nil && forward?.message.account == account) else { throw Problem.sender }
        let files = forward?.files.map { DraftInput.SavedAttachment(in: $0.source, id: $0.id) } ?? []
        return DraftInput(account: account, to: recipients, cc: copies, subject: subject,
                          markdown: markdown, inReplyTo: parent, forwards: forward?.message, attachments: files)
    }

    /// Commit before making a request. If persistence fails, keep the previous operation intact.
    func record(_ work: Handoff?, reference newReference: MessageRef?, problem newProblem: String? = nil) throws {
        guard let modelContext else { throw MailroomError.secureStorage }
        let previous = (handoff, reference, problem)
        handoff = try work.map { try JSONEncoder().encode($0) }
        reference = newReference
        problem = newProblem
        do { try modelContext.save() }
        catch {
            (handoff, reference, problem) = previous
            throw error
        }
    }

    func beginSend(_ input: DraftInput, pressedAt: Date) throws {
        guard handoff == nil else { throw Problem.inProgress }
        let press = SendPress(input: input, replaces: reference, pressedAt: pressedAt)
        try record(.send(press), reference: reference)
    }

    func beginSave(_ input: DraftInput) throws -> UUID {
        guard handoff == nil else { throw Problem.inProgress }
        let save = DraftSave(input: input, replaces: reference)
        try record(.save(save), reference: reference)
        return save.id
    }

    func operation() throws -> Handoff? {
        try handoff.map { try JSONDecoder().decode(Handoff.self, from: $0) }
    }
}
