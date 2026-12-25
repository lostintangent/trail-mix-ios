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
    /// Resolve only the selected rows in the view the person confirmed. A new hint may reorder them.
    func perform(_ action: MailAction, on rows: [InboxItem]) async -> Bool {
        guard !moving, !rows.isEmpty, !expired else { return false }
        moving = true
        defer { moving = false }
        let current = scope
        let knownFolders = folders
        do {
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
            guard !expired, scope == current else { return false }
            guard !refs.isEmpty || !bundles.isEmpty else { throw MailroomError.invalidCall }
            if let change = action.flag {
                if !refs.isEmpty { _ = try await client.setFlags(refs, change) }
                for bundle in bundles { _ = try await client.setFlags(bundle, change) }
            } else if case .restore = action {
                try await restore(refs)
            } else if let role = action.role {
                if !refs.isEmpty { remember(try await client.move(refs, to: role), to: role) }
                for bundle in bundles { remember(try await client.move(bundle, to: role), to: role) }
            }
            await refresh()
            return true
        } catch {
            if isSessionFailure(error) { expire() }
            else if !Task.isCancelled {
                failure = "Couldn’t finish updating mail. Check the refreshed list before trying again."
                await refresh()
            }
            return false
        }
    }

    private func remember(_ moves: [Moved], to role: FolderRole) {
        guard role == .trash else { return }
        for move in moves {
            originals[move.to] = FolderRef(account: move.from.account, path: move.from.path)
        }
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
