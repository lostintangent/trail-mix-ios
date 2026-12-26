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
    var undoRequested = false
    @ObservationIgnored var trashed: [MessageRef] = []
    @ObservationIgnored var work: Task<Void, Never>?

    init(_ action: MailAction, scope: MailScope, rows: [InboxItem]) {
        self.action = action
        self.scope = scope
        self.rows = rows
        ids = Set(rows.map(\.id))
    }

    func applying(to items: [InboxItem], in view: MailScope) -> [InboxItem] {
        // Flags follow the same conversation across folders. Inbox moves also affect the unified Inbox.
        guard action.flag != nil || scope.includingRead == view.includingRead ||
                (scope.isInbox && view.includingRead == MailScope()) else { return items }
        if undoRequested {
            let present = Set(items.map(\.id))
            let missing = rows.filter { !present.contains($0.id) && (!view.unread || $0.isUnread) }
            guard !missing.isEmpty else { return items }
            return (items + missing).sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
        }
        return items.compactMap { item in
            ids.contains(item.id) ? action.applying(to: item, in: view) : item
        }
    }
}

extension MailAction {
    var flag: Bool? {
        guard case .mark(.flagged(let on)) = self else { return nil }
        return on
    }

    func applying(to item: InboxItem, in view: MailScope) -> InboxItem? {
        switch item {
        case .conversation(var row):
            guard update(unread: &row.unread, flagged: &row.flagged, in: view) else { return nil }
            return .conversation(row)
        case .bundle(var row):
            guard update(unread: &row.unread, flagged: &row.flagged, in: view) else { return nil }
            return .bundle(row)
        }
    }

    private func update(unread: inout Int, flagged: inout Bool, in view: MailScope) -> Bool {
        switch self {
        case .mark(.seen(let read)):
            unread = read ? 0 : max(1, unread)
            return !view.unread || !read
        case .mark(.flagged(let on)):
            flagged = on
            return view.folder != .flagged || !view.search.isEmpty || on
        default:
            return false
        }
    }
}

extension Mailbox {
    var undoableTrash: MailChange? {
        recentTrash.last { $0.scope.includingRead == scope.includingRead }
    }

    @discardableResult
    func perform(_ action: MailAction, on rows: [InboxItem]) -> Bool {
        guard !expired, !rows.isEmpty else { return false }
        let change = MailChange(action, scope: scope, rows: rows)
        if case .trash = action {
            recentTrash.append(change)
            Task {
                try? await Task.sleep(for: .seconds(5))
                recentTrash.removeAll { $0 === change }
            }
        }
        apply(change)
        return true
    }

    func undoTrash(_ change: MailChange) {
        guard !expired, change === undoableTrash else { return }
        recentTrash.removeAll { $0 === change }
        change.undoRequested = true
        // An in-flight move will reverse its own receipts as soon as it answers.
        if !changes.contains(where: { $0 === change }) { apply(change) }
    }

    private func apply(_ change: MailChange) {
        let knownFolders = folders
        // Preserve tap order on overlapping selections. Unrelated rows can proceed independently.
        let earlier = changes.filter { !$0.ids.isDisjoint(with: change.ids) }.compactMap(\.work)
        changes.append(change)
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
                recentTrash.removeAll { $0 === change }
                failure = change.undoRequested
                    ? "Couldn’t confirm Undo. Check Trash for any remaining messages."
                    : "Couldn’t finish updating mail. Check the refreshed list before trying again."
            }
            changes.removeAll { $0 === change }
            await refresh()
        }
    }
}
