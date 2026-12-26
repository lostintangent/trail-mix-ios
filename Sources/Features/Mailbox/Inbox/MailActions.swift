import Foundation
import Mailroom

enum MailAction {
    case trash, restore, archive, inbox, mark(FlagChange)

    var role: FolderRole? {
        switch self {
        case .trash: .trash
        case .restore, .inbox: .inbox
        case .archive: .archive
        case .mark: nil
        }
    }

    func targets(in messages: [Message], scope: MailScope, folders: [MailFolder]) -> [MessageRef] {
        switch self {
        case .mark(.seen(false)), .mark(.flagged(true)):
            // The Mailroom returns oldest first. A saved reply can follow the newest mail.
            let newest = messages.last { !$0.flags.draft } ?? messages.last
            return newest.map { [$0.id] } ?? []
        case .mark(.seen(true)), .mark(.flagged(false)):
            return messages.map(\.id)
        default:
            return messages.compactMap { message in
                guard let folder = folders.first(where: { $0.id == message.id.folder }),
                      scope.includes(folder), folder.role != role else { return nil }
                return message.id
            }
        }
    }
}

extension Mailbox {
    func submit(_ change: MailChange, folders: [MailFolder]) async throws {
        let action = change.action
        let (refs, bundles) = try await resolve(change, folders: folders)
        guard !expired, !change.undoRequested else { return }
        if case .mark(let flag) = action {
            if !refs.isEmpty { _ = try await client.setFlags(refs, flag) }
            for bundle in bundles where !expired { _ = try await client.setFlags(bundle, flag) }
        } else if case .restore = action {
            try await restore(refs)
        } else if let role = action.role {
            do {
                if !refs.isEmpty { record(try await client.move(refs, to: role), for: change) }
                for bundle in bundles {
                    if change.undoRequested || expired { break }
                    record(try await client.move(bundle, to: role), for: change)
                }
            } catch {
                // Even a partially refused bulk move can have receipts to undo.
                if change.undoRequested && !isSessionFailure(error) { try await restore(change.trashed) }
                throw error
            }
        }
    }

    /// Resolve only the selected rows in the view the person confirmed. A new hint may reorder them.
    private func resolve(_ change: MailChange, folders: [MailFolder])
        async throws -> (refs: [MessageRef], bundles: [BundleSummary]) {
        var refs: [MessageRef] = []
        var bundles: [BundleSummary] = []
        for row in change.rows {
            if expired || change.undoRequested { return ([], []) }
            switch row {
            case .conversation(let summary):
                let messages = if let opening = change.opening {
                    try await opening.value
                } else {
                    try await client.conversation(summary.id)
                }
                guard messages.allSatisfy({ $0.account == summary.account && $0.conversation == summary.id })
                else { throw MailroomError.invalidResponse }
                refs += change.action.targets(in: messages, scope: change.scope, folders: folders)
            case .bundle(let bundle):
                bundles.append(bundle)
            }
        }
        try Task.checkCancellation()
        guard !refs.isEmpty || !bundles.isEmpty else { throw MailroomError.invalidCall }
        return (refs, bundles)
    }

    private func record(_ moves: [Moved], for change: MailChange) {
        guard case .trash = change.action else { return }
        for move in moves {
            originals[move.to] = move.from.folder
            change.trashed.append(move.to)
        }
    }

    func restore(_ refs: [MessageRef]) async throws {
        // Mail already in Trash when the session began has no recorded source. Return it to Inbox.
        for (destination, group) in Dictionary(grouping: refs, by: { originals[$0] }) {
            guard !expired else { return }
            if let destination {
                _ = try await client.move(group, to: destination)
            } else {
                _ = try await client.move(group, to: .inbox)
            }
            for ref in group { originals[ref] = nil }
        }
    }
}
