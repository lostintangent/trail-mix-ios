import Foundation
import Mailroom

enum MailAction {
    case trash, restore, archive, inbox, seen(Bool), flagged(Bool)

    var flag: FlagChange? {
        switch self {
        case .seen(let on): .seen(on)
        case .flagged(let on): .flagged(on)
        default: nil
        }
    }

    var role: FolderRole? {
        switch self {
        case .trash: .trash
        case .restore, .inbox: .inbox
        case .archive: .archive
        default: nil
        }
    }

    func targets(in messages: [Message], scope: MailScope, folders: [MailFolder]) -> [MessageRef] {
        switch self {
        case .seen(false), .flagged(true):
            return messages.max(by: { $0.date < $1.date }).map { [$0.id] } ?? []
        case .seen(true), .flagged(false):
            return messages.map(\.id)
        default:
            return messages.compactMap { message in
                guard let folder = folders.first(where: {
                    $0.account == message.account && $0.path == message.path
                }), scope.includes(folder), folder.role != role else { return nil }
                return message.id
            }
        }
    }
}

extension Mailbox {
    func submit(_ change: MailChange, folders: [MailFolder]) async throws {
        let action = change.action
        let (refs, bundles) = try await resolve(action, on: change.rows, in: change.scope, folders: folders)
        guard !expired, !change.undoRequested else { return }
        if let flag = action.flag {
            if !refs.isEmpty { _ = try await client.setFlags(refs, flag) }
            for bundle in bundles where !expired { _ = try await client.setFlags(bundle, flag) }
        } else if case .restore = action {
            try await restore(refs)
        } else if let role = action.role {
            func record(_ moves: [Moved]) {
                guard role == .trash else { return }
                for move in moves {
                    originals[move.to] = FolderRef(account: move.from.account, path: move.from.path)
                }
                change.receipts += moves
            }
            if !refs.isEmpty { record(try await client.move(refs, to: role)) }
            for bundle in bundles {
                if change.undoRequested || expired { break }
                record(try await client.move(bundle, to: role))
            }
        }
    }

    /// Resolve only the selected rows in the view the person confirmed. A new hint may reorder them.
    private func resolve(_ action: MailAction, on rows: [InboxItem], in current: MailScope, folders knownFolders: [MailFolder])
        async throws -> (refs: [MessageRef], bundles: [BundleSummary]) {
        var refs: [MessageRef] = []
        var bundles: [BundleSummary] = []
        for row in rows {
            switch row {
            case .conversation(let summary):
                let messages = try await client.conversation(summary.id)
                guard messages.allSatisfy({ $0.account == summary.account && $0.conversation == summary.id })
                else { throw MailroomError.invalidResponse }
                refs += action.targets(in: messages, scope: current, folders: knownFolders)
            case .bundle(let bundle):
                bundles.append(bundle)
            }
        }
        try Task.checkCancellation()
        guard !refs.isEmpty || !bundles.isEmpty else { throw MailroomError.invalidCall }
        return (refs, bundles)
    }

    private func restore(_ refs: [MessageRef]) async throws {
        // Mail already in Trash when the session began has no recorded source. Return it to Inbox.
        for (destination, group) in Dictionary(grouping: refs, by: { originals[$0] }) {
            if let destination {
                _ = try await client.move(group, to: destination)
            } else {
                _ = try await client.move(group, to: .inbox)
            }
            for ref in group { originals[ref] = nil }
        }
    }
}
