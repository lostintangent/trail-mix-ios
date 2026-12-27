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

    func follow(_ draft: Draft, in mailbox: Mailbox, reopen: (Draft) -> Void) async {
        guard let snapshot = draft.handoff, draft.belongs(to: mailbox.client), !mailbox.expired else { return }
        guard let work = try? draft.operation() else { status = .unconfirmed; return }
        status = .working
        var failures = 0
        let client = mailbox.client
        func current() -> Bool {
            !Task.isCancelled && !mailbox.expired && draft.modelContext != nil && draft.handoff == snapshot
        }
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
                    let saved = try await client.saveDraft(save, isAgain: again)
                    guard current() else { return }
                    if draft.forward?.files.isEmpty == false, let body = try? await client.body(saved) {
                        guard current() else { return }
                        draft.forward?.rebind(to: saved, body: body)
                    }
                    try draft.record(nil, reference: saved)
                    return
                case .undo(let press):
                    let restored = try await client.cancelSend(press.id)
                    guard current() else { return }
                    try draft.record(nil, reference: restored ?? draft.reference)
                    reopen(draft)
                    return
                case .send(let press), .watch(let press, _):
                    let outgoing: Outgoing
                    if case .watch = work {
                        try await client.verifyIdentity()
                        if let scheduled = try await client.outbox().first(where: { $0.id == press.id.uuidString }) {
                            outgoing = scheduled
                        } else {
                            // A missing row alone doesn't tell acceptance from another device's Undo.
                            guard current() else { return }
                            outgoing = try await client.send(press)
                        }
                    } else {
                        outgoing = try await client.send(press)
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
                        try draft.record(.watch(press, outgoing.draft), reference: outgoing.draft)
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
                    if case .discard = work {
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
                } catch { status = .unconfirmed }
                return
            }
        }
    }
}
