import Foundation
import Mailroom
import SwiftData

/// Keep the actual request with its draft, including the original time of the tap.
nonisolated enum Handoff: Codable, Sendable {
    case save(DraftSave)
    case send(SendPress)
    case watch(SendPress, MessageRef)
    case undo(SendPress)

    var press: SendPress? {
        switch self {
        case .save: nil
        case .send(let press), .watch(let press, _), .undo(let press): press
        }
    }

    var isUndoing: Bool {
        if case .undo = self { return true }
        return false
    }
}

extension Draft {
    enum Problem: Error { case recipient, copies, sender, inProgress }

    func input(forSending: Bool) throws -> DraftInput {
        guard handoff == nil else { throw Problem.inProgress }
        guard reference == nil || reference?.account == account else { throw Problem.sender }
        guard let recipients = try? Address.list(to), !forSending || !recipients.isEmpty else { throw Problem.recipient }
        guard let copies = try? Address.list(cc) else { throw Problem.copies }
        return DraftInput(account: account, to: recipients, cc: copies, subject: subject,
                          markdown: markdown, inReplyTo: parent)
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
