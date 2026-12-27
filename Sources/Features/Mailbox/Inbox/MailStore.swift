import Foundation
import Mailroom

/// Keep incoming pages intact. Overlay changes awaiting the Mailroom's index, then
/// outstanding gestures in tap order. Only a fresh page can retire an unrelated edit.
struct MailStore {
    private(set) var snapshot: [InboxItem] = []
    private(set) var pending: [MailChange] = []
    private(set) var inbox: [InboxItem]?
    private var unfiltered: [InboxItem]?
    private var accepted: [Receipt] = []
    private(set) var scope = MailScope()
    var selected: InboxItem?

    private struct Receipt {
        var edit: MailEdit
        let until: ContinuousClock.Instant
    }

    init(inbox: [InboxItem]? = nil) {
        self.inbox = inbox
        snapshot = inbox ?? []
    }

    var visible: [InboxItem] { project(snapshot, in: scope) }

    // A read removes the row from Unread, but the reader still needs the same flag and actions.
    var readerItem: InboxItem? {
        guard let selected else { return nil }
        if let current = visible.first(where: { $0.id == selected.id }) { return current }
        guard scope.unread else { return nil }
        return project([selected], in: scope.includingRead).first
    }

    private func project(_ page: [InboxItem], in view: MailScope, includingPending: Bool = true) -> [InboxItem] {
        var edits = accepted.map(\.edit)
        if includingPending { edits += pending.map(MailEdit.init) }
        return MailEdit.project(edits, over: page, in: view)
    }

    mutating func begin(_ change: MailChange) {
        guard !pending.contains(where: { $0 === change }) else { return }
        pending.append(change)
    }

    mutating func reject(_ change: MailChange) {
        pending.removeAll { $0 === change }
    }

    mutating func accept(_ change: MailChange, now: ContinuousClock.Instant = .now) {
        guard let index = pending.firstIndex(where: { $0 === change }) else { return }
        let edit = MailEdit(pending.remove(at: index))
        // A newer answer supersedes only the same property on the same rows.
        for i in accepted.indices where accepted[i].edit.field == edit.field {
            accepted[i].edit.rows.removeAll { change.ids.contains($0.id) }
        }
        accepted.removeAll { $0.edit.rows.isEmpty }
        accepted.append(Receipt(edit: edit, until: now + .seconds(10)))

        // These are retained views, not fresh server pages. Only accepted edits may enter them.
        if let inbox { self.inbox = Array(MailEdit.project([edit], over: inbox, in: MailScope()).prefix(50)) }
        if let unfiltered { self.unfiltered = MailEdit.project([edit], over: unfiltered, in: scope.includingRead) }
        if let selected, edit.field != .location {
            self.selected = MailEdit.project([edit], over: [selected], in: scope.includingRead).first
        }
    }

    mutating func receive(_ items: [InboxItem], in view: MailScope, next: Int?,
                          appending: Bool = false, now: ContinuousClock.Instant = .now) {
        scope = view
        if !appending { snapshot = [] }
        var seen = Set(snapshot.map(\.id))
        let page = items.filter { seen.insert($0.id).inserted }
        snapshot += page
        // A pagination response only speaks for the rows it just brought in.
        let incoming = Dictionary(uniqueKeysWithValues: page.map { ($0.id, $0) })
        for i in accepted.indices {
            let edit = accepted[i].edit
            let timedOut = now >= accepted[i].until
            accepted[i].edit.rows.removeAll { row in
                if appending && incoming[row.id] == nil { return false }
                return timedOut || edit.confirmed(row, by: incoming[row.id], in: view, complete: !appending && next == nil)
            }
        }
        accepted.removeAll { $0.edit.rows.isEmpty }
        if view == MailScope() {
            inbox = Array(project(snapshot, in: view, includingPending: false).prefix(50))
        }
    }

    /// Filtering is immediate even while the server looks for older unread mail.
    @discardableResult
    mutating func switchView(to view: MailScope) -> MailLoad {
        defer { scope = view }
        if scope.includingRead != view.includingRead {
            unfiltered = nil
            guard view.includingRead == MailScope(), let inbox else {
                snapshot = []
                return .loading
            }
            snapshot = inbox
        }
        if view.unread {
            unfiltered = project(snapshot, in: view.includingRead, includingPending: false)
        } else {
            snapshot = unfiltered ?? snapshot
            unfiltered = nil
        }
        return .ready
    }
}

/// A saved reply can supply the list preview. While moving it to Trash, use the
/// previous message only for that exact snapshot. A new arrival always wins.
struct ReplyPreview {
    let draft: Message
    let previous: Message
    let count: Int

    func removing(_ reference: MessageRef?, from row: ConversationSummary) -> ConversationSummary {
        guard draft.flags.draft, draft.id == reference, draft.conversation == row.id,
              previous.conversation == row.id, !previous.flags.draft, row.count == count, count > 1,
              row.date == draft.date, row.subject == draft.subject, row.preview == draft.preview else { return row }
        var result = row
        result.preview = previous.preview
        result.subject = previous.subject
        result.date = previous.date
        result.count = count - 1
        return result
    }
}

/// A value, separate from a request's task and receipts. Undo must never mutate a previous answer.
struct MailEdit {
    enum Field { case read, flag, location }
    let action: MailAction
    let scope: MailScope
    let restoring: Bool
    var rows: [InboxItem]

    init(_ change: MailChange) {
        action = change.action
        scope = change.scope
        restoring = change.undoRequested
        rows = change.rows
    }

    var field: Field {
        switch action {
        case .mark(.seen): .read
        case .mark(.flagged): .flag
        default: .location
        }
    }

    private func applies(in view: MailScope) -> Bool {
        field != .location || scope.includingRead == view.includingRead ||
            (scope.isInbox && view.isInbox && (scope.account == nil || view.account == nil))
    }

    func confirmed(_ row: InboxItem, by fresh: InboxItem?, in view: MailScope, complete: Bool) -> Bool {
        if let fresh {
            switch action {
            case .mark(.seen(let read)): return fresh.isUnread != read || fresh.date > row.date
            case .mark(.flagged(let flag)): return fresh.isFlagged == flag
            default: return applies(in: view) && (restoring || fresh.date > row.date)
            }
        }
        // Absence on another page, a partial page or a narrower filter proves nothing.
        guard complete else { return false }
        switch action {
        case .mark(.flagged(false)): return view == MailScope(folder: .flagged)
        case .mark(.seen(true)): return view.unread && view.includingRead == scope.includingRead
        case .mark: return false
        default: return !restoring && view == scope.includingRead
        }
    }

    static func project(_ edits: [Self], over page: [InboxItem], in view: MailScope) -> [InboxItem] {
        var result = page
        for edit in edits where edit.applies(in: view) {
            if edit.restoring {
                var present = Set(result.map(\.id))
                let missing = edit.rows.filter { item in
                    if view.isInbox, let account = view.account, item.account != account { return false }
                    return present.insert(item.id).inserted
                }
                if !missing.isEmpty {
                    result += missing
                    result.sort { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
                }
            } else {
                let ids = Set(edit.rows.map(\.id))
                result = result.compactMap { ids.contains($0.id) ? edit.action.applying(to: $0) : $0 }
            }
        }
        // Filter only after the last edit. A later Mark as Unread can reverse an earlier read.
        if view.unread { result = result.filter(\.isUnread) }
        if view.folder == .flagged && view.search.isEmpty { result = result.filter(\.isFlagged) }
        return result
    }
}

private extension InboxItem {
    var account: String {
        switch self {
        case .conversation(let row): row.account
        case .bundle(let row): row.account
        }
    }
}

private extension MailAction {
    func applying(to item: InboxItem) -> InboxItem? {
        guard case .mark(let mark) = self else { return nil }
        func update(_ unread: inout Int, _ flagged: inout Bool) {
            switch mark {
            case .seen(let read): unread = read ? 0 : max(1, unread)
            case .flagged(let value): flagged = value
            }
        }
        switch item {
        case .conversation(var row):
            update(&row.unread, &row.flagged)
            return .conversation(row)
        case .bundle(var row):
            update(&row.unread, &row.flagged)
            return .bundle(row)
        }
    }
}
