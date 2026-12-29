import Foundation
import Mailroom
import Observation

/// One gesture, projected over each incoming snapshot until the Mailroom answers.
@Observable
final class MailChange: Identifiable {
    let action: MailAction
    let scope: MailScope
    let rows: [InboxItem]
    let ids: Set<String>
    let openedID: String?
    var undoRequested = false
    @ObservationIgnored var trashed: [MessageRef] = []
    @ObservationIgnored var work: Task<Void, Never>?
    @ObservationIgnored var opening: Task<[Message], Error>?

    init(_ action: MailAction, scope: MailScope, rows: [InboxItem], openedID: String? = nil) {
        self.action = action
        self.scope = scope
        self.rows = rows
        self.openedID = openedID
        ids = Set(rows.map(\.id))
    }
}

extension Mailbox {
    // Only a deliberate selection reads mail. Rebuilding the reader after a hint, a fold or
    // Mark as Unread must never enqueue another change. Share the first snapshot with the reader.
    func openConversation(_ id: String) {
        guard !expired, connection != .offline, store.selected?.id != id, let item = items.first(where: { $0.id == id }),
              case .conversation = item else { return }
        store.selected = item
        guard item.isUnread else { return }
        apply(MailChange(.mark(.seen(true)), scope: scope, rows: [item], openedID: id))
    }

    func conversation(_ id: String) async throws -> [Message] {
        if let opening = store.pending.first(where: { $0.ids.contains(id) && $0.opening != nil })?.opening {
            return try await opening.value
        }
        return try await client.conversation(id)
    }

    var undoableTrash: MailChange? {
        recentTrash.last { $0.scope.includingRead == scope.includingRead }
    }

    @discardableResult
    func perform(_ action: MailAction, on rows: [InboxItem]) -> Bool {
        guard !expired, connection != .offline, !rows.isEmpty else { return false }
        let change = MailChange(action, scope: scope, rows: rows)
        if case .trash = action {
            recentTrash.append(change)
            Task {
                try? await Task.sleep(for: .seconds(3))
                recentTrash.removeAll { $0 === change }
            }
        }
        apply(change)
        return true
    }

    func undoTrash(_ change: MailChange) {
        guard !expired, change === undoableTrash else { return }
        recentTrash.removeAll { $0 === change }
        if connection == .checking {
            store.reject(change)
            return
        }
        change.undoRequested = true
        // An in-flight move will reverse its own receipts as soon as it answers.
        if !store.pending.contains(where: { $0 === change }) { apply(change) }
    }

    private func apply(_ change: MailChange) {
        store.begin(change)
        if connection == .ready { start(change) }
    }

    func start(_ change: MailChange) {
        if let id = change.openedID {
            change.opening = Task { try await client.conversation(id) }
        }
        let knownFolders = folders
        // Preserve tap order on overlapping selections. Unrelated rows can proceed independently.
        let earlier = store.pending.prefix { $0 !== change }.filter { !$0.ids.isDisjoint(with: change.ids) }.compactMap(\.work)
        change.work = Task {
            for operation in earlier { await operation.value }
            guard !expired else { return }
            do {
                if !change.undoRequested { try await submit(change, folders: knownFolders) }
                if change.undoRequested { try await restore(change.trashed) }
                guard !expired else { return }
                settle(change)
            } catch {
                if isSessionFailure(error) { expire(); return }
                store.reject(change)
                recentTrash.removeAll { $0 === change }
                failure = change.undoRequested
                    ? "Couldn’t confirm Undo. Check Trash for any remaining messages."
                    : "Couldn’t finish updating mail. Check the refreshed list before trying again."
            }
            await refresh()
        }
    }
}
