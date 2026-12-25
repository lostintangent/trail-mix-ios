import Foundation
import Mailroom
import Observation

/// One gesture, projected over each incoming snapshot until the Mailroom answers.
@Observable
final class MailChange: Identifiable {
    let id = UUID()
    let action: MailAction
    let scope: MailScope
    let rows: [InboxItem]
    let ids: Set<String>
    var offersUndo = false
    var undoRequested = false
    var finished = false
    @ObservationIgnored var receipts: [Moved] = []
    @ObservationIgnored var work: Task<Void, Never>?

    init(_ action: MailAction, scope: MailScope, rows: [InboxItem]) {
        self.action = action
        self.scope = scope
        self.rows = rows
        ids = Set(rows.map(\.id))
        if case .trash = action { offersUndo = true }
    }

    func applying(to items: [InboxItem], in view: MailScope) -> [InboxItem] {
        guard scope.includingRead == view.includingRead else { return items }
        if undoRequested {
            let present = Set(items.map(\.id))
            let missing = rows.filter { !present.contains($0.id) && (!view.unread || $0.isUnread) }
            guard !missing.isEmpty else { return items }
            return (items + missing).sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
        }
        return items.compactMap { item in
            guard ids.contains(item.id) else { return item }
            switch item {
            case .conversation(var row):
                guard update(unread: &row.unread, flagged: &row.flagged, in: view) else { return nil }
                return .conversation(row)
            case .bundle(var row):
                guard update(unread: &row.unread, flagged: &row.flagged, in: view) else { return nil }
                return .bundle(row)
            }
        }
    }

    private func update(unread: inout Int, flagged: inout Bool, in view: MailScope) -> Bool {
        switch action {
        case .seen(let read):
            unread = read ? 0 : max(1, unread)
            return !view.unread || !read
        case .flagged(let on):
            flagged = on
            return view.folder != .flagged || !view.search.isEmpty || on
        default:
            return false
        }
    }
}

extension Mailbox {
    var undoableTrash: MailChange? {
        changes.last { $0.offersUndo && $0.scope.includingRead == scope.includingRead }
    }

    @discardableResult
    func perform(_ action: MailAction, on rows: [InboxItem]) -> Bool {
        guard !expired, !rows.isEmpty else { return false }
        let change = MailChange(action, scope: scope, rows: rows)
        let knownFolders = folders
        // Preserve tap order on the same rows. Unrelated mail can proceed independently.
        let earlier = changes.filter { !$0.ids.isDisjoint(with: change.ids) }.compactMap(\.work)
        changes.append(change)
        if change.offersUndo {
            Task {
                try? await Task.sleep(for: .seconds(5))
                change.offersUndo = false
                if change.finished && !change.undoRequested { forget(change) }
            }
        }
        change.work = Task {
            for operation in earlier { await operation.value }
            guard !expired else { return }
            if change.undoRequested { forget(change); return }
            do {
                try await submit(change, folders: knownFolders)
            } catch {
                if isSessionFailure(error) { expire(); return }
                if !change.undoRequested {
                    forget(change)
                    failure = "Couldn’t finish updating mail. Check the refreshed list before trying again."
                    await refresh()
                    return
                }
                // A request whose answer was lost might have moved more than we can reverse.
                failure = "Couldn’t confirm the move. Check Trash for any remaining messages."
            }
            guard !expired else { return }
            if change.undoRequested {
                await reverse(change)
            } else {
                settle(change)
                change.finished = true
                change.work = nil
                if !change.offersUndo { forget(change) }
                await refresh()
            }
        }
        return true
    }

    func undoTrash(_ change: MailChange) {
        guard !expired, change.offersUndo, changes.contains(where: { $0 === change }) else { return }
        change.offersUndo = false
        change.undoRequested = true
        if change.finished { change.work = Task { await reverse(change) } }
    }

    private func reverse(_ change: MailChange) async {
        do {
            // Reverse only this gesture's receipts, even if Undo interrupted a bulk move.
            let groups = Dictionary(grouping: change.receipts) { FolderRef(account: $0.from.account, path: $0.from.path) }
            for (destination, moves) in groups {
                guard !expired else { return }
                let refs = moves.map(\.to)
                _ = try await client.move(refs, to: destination)
                for ref in refs { originals[ref] = nil }
            }
            settle(change)
        } catch {
            if isSessionFailure(error) { expire(); return }
            failure = "Couldn’t undo the move. Check Trash for any remaining messages."
        }
        forget(change)
        await refresh()
    }

    private func forget(_ change: MailChange) {
        changes.removeAll { $0 === change }
    }
}
