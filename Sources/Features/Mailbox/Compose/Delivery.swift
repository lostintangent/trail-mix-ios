import Foundation
import Mailroom
import Observation
import SwiftData

/// One operation per draft. Undo replaces the operation, so a late Send response can't win.
@Observable
final class Delivery {
    private(set) var waiting = false
    private(set) var failure: String?
    private(set) var storageFailed = false

    func follow(_ draft: Draft, in mailbox: Mailbox, reopen: (Draft) -> Void) async {
        guard let snapshot = draft.handoff, draft.origin == mailbox.client.origin.absoluteString,
              draft.cache == mailbox.client.cache, !mailbox.expired else { return }
        let work: Handoff
        do {
            guard let current = try draft.operation() else { return }
            work = current
        } catch {
            storageFailed = true
            return
        }
        waiting = false
        failure = nil
        storageFailed = false
        var failures = 0
        let client = mailbox.client
        func current() -> Bool {
            !Task.isCancelled && !mailbox.expired && draft.modelContext != nil && draft.handoff == snapshot
        }
        while current() {
            do {
                switch work {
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
                    guard current(), let context = draft.modelContext else { return }
                    guard outgoing.id == press.id.uuidString, outgoing.draft.account == draft.account else {
                        throw MailroomError.invalidResponse
                    }
                    if case .watch(_, let expected) = work, outgoing.draft != expected {
                        throw MailroomError.invalidResponse
                    }
                    waiting = false
                    if outgoing.state == .accepted {
                        context.delete(draft)
                        do { try context.save() }
                        catch { context.rollback(); throw MailroomError.secureStorage }
                        await mailbox.refresh()
                        return
                    }
                    if case .send = work {
                        try draft.record(.watch(press, outgoing.draft), reference: outgoing.draft)
                        return
                    }
                    failure = outgoing.state == .failed ? outgoing.error ?? "The mail server refused the message." : nil
                    failures = 0
                    // Hints refresh this view too. A lost hint must never leave a sent draft here.
                    let seconds = outgoing.sendAt.timeIntervalSinceNow
                    let interval = failure == nil ? min(30, max(1, seconds)) : 30
                    try await Task.sleep(for: .seconds(interval))
                }
            } catch {
                guard current() else { return }
                if isSessionFailure(error) { mailbox.expire(); return }
                if let error = error as? MailroomError {
                    if let delay = error.retryDelay(afterFailures: failures + 1) {
                        failures += 1
                        waiting = true
                        do { try await Task.sleep(for: delay) } catch { return }
                        continue
                    }
                    if case .refused(let reason) = error {
                        do {
                            if case .undo(let press) = work {
                                // A refused Undo says nothing about a Send still in flight.
                                try draft.record(.send(press), reference: draft.reference)
                                mailbox.failure = reason
                            } else {
                                try draft.record(nil, reference: draft.reference, problem: reason)
                                reopen(draft)
                            }
                        } catch { storageFailed = true }
                        return
                    }
                    if error == .invalidCall || error == .invalidOrigin {
                        do {
                            if case .undo(let press) = work {
                                try draft.record(.send(press), reference: draft.reference)
                            } else {
                                try draft.record(nil, reference: draft.reference, problem: "Trail Mix refused the request. Check the message and server.")
                                reopen(draft)
                            }
                        } catch { storageFailed = true }
                        return
                    }
                }
                // A malformed success or a local write failure might follow a real send.
                // Keep the same request for recovery. Never make an editable second copy.
                storageFailed = true
                return
            }
        }
    }
}
