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

    var hasBody: Bool { !markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attached.isEmpty }

    var editable: Bool {
        if case .save = try? operation() { return true }
        return handoff == nil
    }

    var activeHandoff: Data? { precedingSave ?? handoff }

    /// A saved draft leaves the list now, but retain its text and exact reference until
    /// the Mailroom accepts the move. Never resolve a deletion through the parent thread.
    func discard() throws {
        guard editable else { throw Problem.inProgress }
        if handoff != nil { try submit(.discard) }
        else if let reference {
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
        guard editable else { throw Problem.inProgress }
        guard reference == nil || reference?.account == account else { throw Problem.sender }
        guard let recipients = try? Address.list(to), !forSending || !recipients.isEmpty else { throw Problem.recipient }
        guard let copies = try? Address.list(cc) else { throw Problem.copies }
        guard forward == nil || (parent == nil && forward?.message.account == account) else { throw Problem.sender }
        var files = forward?.files.map { DraftInput.Attachment(in: $0.source, id: $0.id) } ?? []
        files += try attached.map { try $0.attachment(in: reference) }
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
        try beginSend(SendPress(input: input, replaces: reference, pressedAt: pressedAt))
    }

    func beginSend(_ press: SendPress) throws {
        guard editable else { throw Problem.inProgress }
        try submit(.send(press))
    }

    func beginSave(_ input: DraftInput) throws -> UUID {
        guard editable else { throw Problem.inProgress }
        let save = DraftSave(input: input, replaces: reference)
        try submit(.save(save))
        return save.id
    }

    // Reopening a draft doesn't interrupt the first save. Coalesce subsequent edits behind it.
    private func submit(_ work: Handoff) throws {
        let old = precedingSave
        if old == nil { precedingSave = handoff }
        do { try record(work, reference: reference) }
        catch { precedingSave = old; throw error }
    }

    func undoBeforeSend() throws {
        guard let precedingSave, let modelContext else { throw Problem.inProgress }
        handoff = precedingSave
        self.precedingSave = nil
        do { try modelContext.save() }
        catch { modelContext.rollback(); throw error }
    }

    /// Advance both the editor and any newer submission to the exact draft that was filed.
    func finish(_ saved: MessageRef, parts: [DraftInput.Attachment: String]) throws {
        guard let modelContext else { throw MailroomError.secureStorage }
        var next = precedingSave == nil ? nil : try operation()
        func updated(_ input: DraftInput) -> DraftInput {
            var input = input
            input.attachments = input.attachments.map { item in
                parts[item].map { .saved(saved, $0) } ?? item
            }
            return input
        }
        switch next {
        case .save(var save):
            save.input = updated(save.input)
            save.replaces = saved
            next = .save(save)
        case .send(var press):
            guard let input = press.input else { throw MailroomError.invalidCall }
            press.replaceDraft(saved, with: updated(input))
            next = .send(press)
        case .discard, nil: break
        default: throw MailroomError.invalidCall
        }

        do {
            for file in files where !file.removed {
                if let id = parts[try file.attachment(in: reference)] {
                    file.part = id
                    file.bytes = nil
                }
            }
            if var original = forward {
                for index in original.files.indices {
                    let file = original.files[index]
                    if let id = parts[.saved(file.source, file.id)] {
                        original.files[index].source = saved
                        original.files[index].id = id
                    }
                }
                forward = original
            }
            // The saved snapshot may not include a file added to a later save and since removed.
            if case .save(let save) = next { removeUnusedFiles(keeping: save.input.attachments) }
            else { removeUnusedFiles() }
            precedingSave = nil
            try record(next, reference: saved)
        } catch {
            modelContext.rollback()
            throw error
        }
    }

    func removeUnusedFiles(keeping pending: [DraftInput.Attachment] = []) {
        let unused = files.filter { $0.removed && !pending.contains(.local($0.id)) }
        guard !unused.isEmpty else { return }
        let ids = Set(unused.map(\.id))
        files.removeAll { ids.contains($0.id) }
        for file in unused { modelContext?.delete(file) }
    }

    func operation() throws -> Handoff? {
        try handoff.map { try JSONDecoder().decode(Handoff.self, from: $0) }
    }
}

extension SendPress {
    /// The server keeps its ten-second grace period. The phone offers Undo for the first five.
    var buttonUntil: Date { pressedAt.addingTimeInterval(5) }
}

extension Draft {
    var undoablePress: SendPress? {
        switch try? operation() {
        case .send(let press), .watch(let press, _): press
        default: nil
        }
    }
}
