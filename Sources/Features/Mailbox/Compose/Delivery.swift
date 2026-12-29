import Foundation
import Mailroom
import Observation
import SwiftData

/// One operation per draft. Undo replaces the operation, so a late Send response can't win.
@Observable
final class Delivery {
    enum Status: Equatable {
        case working, waiting, failed(String), unconfirmed
    }

    private(set) var status = Status.working

    /// Dismiss immediately. A press that hasn't reached a live Mailroom is never an offline send.
    func confirm(_ press: SendPress, draft: Draft, in mailbox: Mailbox, reopen: (Draft) -> Void) async {
        func current() -> Bool {
            !Task.isCancelled && !mailbox.expired && draft.modelContext != nil &&
                mailbox.checkingSend[draft.id]?.id == press.id
        }
        guard current(), draft.belongs(to: mailbox.client) else { return }
        do {
            try await mailbox.client.verifyIdentity()
            guard current() else { return }
            guard Date.now < press.undoUntil else { throw MailroomError.unavailable(retryAfter: nil) }
            // The previous save may have finished while the identity check was running.
            var confirmed = press
            if let ref = draft.reference { confirmed.replaceDraft(ref, with: try draft.input(forSending: true)) }
            try draft.beginSend(confirmed)
            mailbox.checkingSend[draft.id] = nil
        } catch {
            guard current() else { return }
            mailbox.checkingSend[draft.id] = nil
            if isSessionFailure(error) { mailbox.expire(); return }
            draft.problem = "The message wasn’t sent. Your draft is saved on this iPhone. Try sending again."
            try? draft.modelContext?.save()
            reopen(draft)
        }
    }

    func follow(_ draft: Draft, in mailbox: Mailbox, reopen: (Draft) -> Void) async {
        guard let snapshot = draft.activeHandoff, draft.belongs(to: mailbox.client), !mailbox.expired else { return }
        guard let work = try? JSONDecoder().decode(Handoff.self, from: snapshot) else { status = .unconfirmed; return }
        status = .working
        var failures = 0
        let client = mailbox.client
        func current() -> Bool {
            !Task.isCancelled && !mailbox.expired && draft.modelContext != nil && draft.activeHandoff == snapshot
        }
        var acknowledged = false
        while current() {
            do {
                switch work {
                case .discard:
                    guard let ref = draft.reference, ref.account == draft.account else { throw MailroomError.invalidCall }
                    _ = try await client.move([ref], to: .trash)
                    guard current() else { return }
                    // Keep the replacement preview in place until the updated row arrives.
                    await mailbox.refresh()
                    guard current() else { return }
                    try draft.removeFromDevice()
                    return
                case .save(let save):
                    let again = mailbox.newSaves.remove(save.id) == nil
                    let saved = try await client.saveDraft(save, isAgain: again, files: draft.uploads(for: save.input))
                    acknowledged = true
                    guard current() else { return }
                    let parts = try await draft.savedParts(save.input, at: saved, client: client)
                    guard current() else { return }
                    try draft.finish(saved, parts: parts)
                    return
                case .undo(let press):
                    let restored = try await client.cancelSend(press.id)
                    acknowledged = true
                    guard current() else { return }
                    if let restored, let input = press.input {
                        let parts = try await draft.savedParts(input, at: restored, client: client)
                        guard current() else { return }
                        try draft.finish(restored, parts: parts)
                    } else {
                        try draft.record(nil, reference: restored ?? draft.reference)
                    }
                    reopen(draft)
                    return
                case .send(let press), .watch(let press, _):
                    let outgoing: Outgoing
                    if case .watch(_, let filed) = work {
                        try await client.verifyIdentity()
                        if let scheduled = try await client.outbox().first(where: { $0.id == press.id.uuidString }) {
                            outgoing = scheduled
                        } else {
                            // A missing row alone doesn't tell acceptance from another device's Undo.
                            guard current() else { return }
                            outgoing = try await client.send(press.filed(as: filed))
                        }
                    } else {
                        outgoing = try await client.send(press, files: draft.uploads(for: press.input))
                    }
                    guard current() else { return }
                    guard outgoing.id == press.id.uuidString, outgoing.draft.account == draft.account else {
                        throw MailroomError.invalidResponse
                    }
                    if case .watch(_, let expected) = work, outgoing.draft != expected {
                        throw MailroomError.invalidResponse
                    }
                    if outgoing.state == .accepted {
                        try draft.removeFromDevice()
                        await mailbox.refresh()
                        return
                    }
                    if case .send = work {
                        try draft.record(.watch(press, outgoing.draft), reference: draft.reference)
                        return
                    }
                    failures = 0
                    if outgoing.state == .failed {
                        status = .failed(outgoing.error ?? "The mail server refused the message.")
                    } else {
                        status = .working
                    }
                    // A lost hint must never leave a sent draft here.
                    let interval = outgoing.state == .failed ? 30 : min(30, max(1, outgoing.sendAt.timeIntervalSinceNow))
                    try await Task.sleep(for: .seconds(interval))
                }
            } catch {
                guard current() else { return }
                if isSessionFailure(error) { mailbox.expire(); return }
                if let delay = (error as? MailroomError)?.retryDelay(afterFailures: failures + 1) {
                    failures += 1
                    status = .waiting
                    do { try await Task.sleep(for: delay) } catch { return }
                    continue
                }
                // Failure to read the filed parts cannot turn an accepted Undo back into a Send.
                guard !acknowledged else { status = .unconfirmed; return }
                let reason: String
                switch error {
                case MailroomError.refused(let message): reason = message
                case MailroomError.invalidCall, MailroomError.invalidOrigin:
                    reason = "Trail Mix refused the request. Check the message and server."
                default:
                    // A malformed answer or failed local write can follow a real send.
                    // Preserve the original request. Never make an editable second copy.
                    status = .unconfirmed
                    return
                }
                do {
                    if case .save = work {
                        let next = try draft.operation()
                        mailbox.checkingSend[draft.id] = nil
                        draft.precedingSave = nil
                        draft.removeUnusedFiles()
                        try draft.record(nil, reference: draft.reference, problem: reason)
                        if case .discard = next {
                            try draft.discard()
                        } else if case .send = next {
                            reopen(draft)
                        } else {
                            mailbox.failure = "Your draft is saved on this iPhone. " + reason
                        }
                    } else if case .discard = work {
                        try draft.record(nil, reference: draft.reference)
                        mailbox.failure = "Couldn’t delete the draft. It’s back in Drafts."
                    } else if case .undo(let press) = work {
                        // A refused Undo says nothing about a Send still in flight.
                        try draft.record(.send(press), reference: draft.reference)
                        mailbox.failure = reason
                    } else {
                        try draft.record(nil, reference: draft.reference, problem: reason)
                        reopen(draft)
                    }
                } catch {
                    draft.modelContext?.rollback()
                    status = .unconfirmed
                }
                return
            }
        }
    }
}
