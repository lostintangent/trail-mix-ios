import Foundation
import Mailroom
import Observation

enum Folder: String, CaseIterable, Identifiable {
    case inbox = "Inbox", flagged = "Flagged", sent = "Sent", archive = "Archive", junk = "Junk", trash = "Trash"
    var id: Self { self }

    var symbol: String {
        switch self {
        case .inbox: "tray"
        case .flagged: "flag"
        case .sent: "paperplane"
        case .archive: "archivebox"
        case .junk: "xmark.bin"
        case .trash: "trash"
        }
    }

    var moveAction: MailAction {
        switch self {
        case .trash: .restore
        case .archive, .junk: .inbox
        default: .archive
        }
    }

    var role: FolderRole {
        switch self {
        case .inbox, .flagged: .inbox
        case .sent: .sent
        case .archive: .archive
        case .junk: .junk
        case .trash: .trash
        }
    }
}

enum MailLoad { case loading, ready, failed }

struct MailScope: Equatable {
    var account: String?
    var folder = Folder.inbox
    var unread = false
    var search = ""
    var bundle: String?
    var repository: String?

    var isInbox: Bool { folder == .inbox && search.isEmpty && bundle == nil }

    var actionFolder: Folder { search.isEmpty ? folder : .inbox }

    var title: String {
        if !search.isEmpty { return "Search" }
        return repository ?? folder.rawValue
    }

    func showsAccountStamps(accountCount: Int) -> Bool {
        accountCount > 1 && (account == nil || !search.isEmpty)
    }

    var includingRead: Self {
        var copy = self
        copy.unread = false
        return copy
    }

    func includes(_ folder: MailFolder) -> Bool {
        if !search.isEmpty { return folder.role != .sent && folder.role != .drafts }
        return folder.role == self.folder.role && (account == nil || folder.account == account)
    }
}

/// The server filters by folder, and can find older unread mail beyond the loaded page.
/// While it answers, use the rows already on screen. Keep the original order for switching back.
struct MailRows {
    var visible: [InboxItem] = []
    private var unfiltered: [InboxItem]?

    // setFlags can finish before the index catches up. Stop projecting each flag at the
    // first confirming snapshot, or after ten seconds if that confirmation never arrives.
    private var acceptedFlags: [String: (value: Bool, until: ContinuousClock.Instant)] = [:]

    mutating func settle(_ change: MailChange, in scope: MailScope, now: ContinuousClock.Instant = .now) {
        if let flag = change.action.flag {
            for id in change.ids { acceptedFlags[id] = (flag, now + .seconds(10)) }
        }
        visible = change.applying(to: visible, in: scope)
        if let unfiltered {
            self.unfiltered = change.applying(to: unfiltered, in: scope.includingRead)
        }
    }

    mutating func receive(_ items: [InboxItem], in scope: MailScope, next: Int?,
                          appending: Bool = false, now: ContinuousClock.Instant = .now) {
        acceptedFlags = acceptedFlags.filter { now < $0.value.until }
        var seen = appending ? Set(visible.map(\.id)) : []
        let page = items.compactMap { item -> InboxItem? in
            guard seen.insert(item.id).inserted else { return nil }
            guard let flag = acceptedFlags[item.id] else { return item }
            if flag.value == item.isFlagged {
                acceptedFlags[item.id] = nil
                return item
            }
            return MailAction.mark(.flagged(flag.value)).applying(to: item, in: scope)
        }
        // Only the entire Flagged list can confirm an unflag by absence.
        if !appending, next == nil, scope == MailScope(folder: .flagged) {
            acceptedFlags = acceptedFlags.filter { id, flag in flag.value || seen.contains(id) }
        }
        if appending { visible += page } else { visible = page }
    }

    @discardableResult
    mutating func switchView(from previous: MailScope, to current: MailScope, inbox: [InboxItem]? = nil) -> MailLoad {
        if previous.includingRead != current.includingRead {
            unfiltered = nil
            guard current.includingRead == MailScope(), let inbox else {
                visible = []
                return .loading
            }
            visible = inbox
        }
        if current.unread {
            unfiltered = visible
            visible = visible.filter(\.isUnread)
        } else {
            visible = unfiltered ?? visible
            unfiltered = nil
        }
        return .ready
    }
}

@Observable
final class Mailbox {
    let client: MailroomClient
    private let cache: InboxCache?
    var scope = MailScope() {
        didSet {
            guard oldValue != scope else { return }
            generation += 1
            loadState = rows.switchView(from: oldValue, to: scope, inbox: inbox)
            next = nil
        }
    }
    private(set) var accounts: [Account] = []
    private(set) var folders: [MailFolder] = []
    /// Only a verified refresh can supply a count. Never project the saved page onto the app icon.
    var inboxUnread: Int? {
        guard !expired else { return 0 }
        guard revision > 0 else { return nil }
        return folders.inboxUnread
    }
    private var rows = MailRows()
    // Keep only the unified first page. Pending gestures are applied once, by items.
    @ObservationIgnored private var inbox: [InboxItem]?
    var changes: [MailChange] = []
    var recentTrash: [MailChange] = []
    var items: [InboxItem] {
        changes.reduce(rows.visible) { $1.applying(to: $0, in: scope) }
    }

    func settle(_ change: MailChange) {
        generation += 1
        rows.settle(change, in: scope)
        if change.scope.isInbox || change.action.flag != nil, let inbox {
            saveInbox(change.applying(to: inbox, in: MailScope()))
        }
    }

    private func saveInbox(_ items: [InboxItem]) {
        let page = InboxPage(accounts: accounts, folders: folders, rows: Array(items.prefix(50)))
        inbox = page.rows
        cache?.save(page, origin: client.origin, member: client.cache)
    }

    private(set) var next: Int?
    private(set) var loadState = MailLoad.loading
    private(set) var expired = false
    private(set) var revision = 0
    private(set) var outboxRevision = 0
    @ObservationIgnored var newSaves: Set<UUID> = []
    private var generation = 0
    enum Unsubscribe { case pending, done }
    var unsubscribe: [String: Unsubscribe] = [:]
    var failure: String?
    var originals: [MessageRef: FolderRef] = [:]

    init(client: MailroomClient, cache: InboxCache? = nil, page: InboxPage? = nil) {
        self.client = client
        self.cache = cache
        if let page {
            accounts = page.accounts
            folders = page.folders
            inbox = page.rows
            rows.visible = page.rows
        }
    }

    var subtitle: String {
        if accounts.count == 1, let account = accounts.first { return account.name }
        guard scope.search.isEmpty, let id = scope.account else { return "All Accounts" }
        return accounts.first { $0.id == id }?.name ?? "All Accounts"
    }

    func changeScope() async {
        if !scope.search.isEmpty {
            do { try await Task.sleep(for: .milliseconds(280)) } catch { return }
        }
        await refresh()
    }

    func refresh() async {
        guard !expired else { return }
        generation += 1
        let request = generation
        let current = scope
        let limit = rows.visible.count
        do {
            try await client.verifyIdentity()
            async let accounts = client.accounts()
            let folders = try await client.folders()
            var (rows, cursor) = try await page(for: current, folders: folders, at: 0)
            while let offset = cursor, rows.count < limit {
                let (more, following) = try await page(for: current, folders: folders, at: offset)
                rows += more
                cursor = following
            }
            let listed = try await accounts
            guard request == generation, current == scope, !Task.isCancelled else { return }
            self.accounts = listed
            self.folders = folders
            self.rows.receive(rows, in: current, next: cursor)
            next = cursor
            if current == MailScope() { saveInbox(self.rows.visible) }
            revision += 1
            loadState = .ready
        } catch {
            guard request == generation, current == scope, !Task.isCancelled else { return }
            handle(error)
        }
    }

    func fetchMore(at offset: Int) async {
        let request = generation
        let current = scope
        do {
            let (more, cursor) = try await page(for: current, folders: folders, at: offset)
            guard generation == request, scope == current, next == offset, !Task.isCancelled else { return }
            rows.receive(more, in: current, next: cursor, appending: true)
            next = cursor
        } catch {
            if request == generation && !Task.isCancelled { handle(error) }
        }
    }

    func watch() async {
        var failures = 0
        while !Task.isCancelled && !expired {
            do {
                for try await update in try await client.updates() {
                    try Task.checkCancellation()
                    if update == .everything { expire(); return }
                    failures = 0
                    if update == .opened || update == .outbox { outboxRevision += 1 }
                    if update != .outbox { await refresh() }
                }
            } catch {
                if Task.isCancelled { return }
                if isSessionFailure(error) { expire(); return }
            }
            failures += 1
            let wait = MailroomError.unavailable(retryAfter: nil).retryDelay(afterFailures: failures)
            do { try await Task.sleep(for: wait ?? .seconds(30)) } catch { return }
        }
    }

    private func handle(_ error: Error) {
        if isSessionFailure(error) { expire() }
        else { loadState = .failed }
    }

    func expire() {
        generation += 1
        rows = MailRows()
        inbox = nil
        changes.removeAll()
        recentTrash.removeAll()
        originals.removeAll()
        next = nil
        cache?.clear()
        accounts = []
        folders = []
        expired = true
    }

    private func page(for scope: MailScope, folders: [MailFolder], at offset: Int) async throws -> ([InboxItem], Int?) {
        if !scope.search.isEmpty {
            let page = try await client.search(scope.search, at: offset)
            return (page.items, page.next)
        }
        if let id = scope.bundle {
            let page = try await client.bundle(id, at: offset)
            return (page.items.map(InboxItem.conversation), page.next)
        }
        if scope.folder == .flagged {
            let page = try await client.flagged(at: offset)
            return (page.items, page.next)
        }
        if scope.folder == .inbox && scope.account == nil {
            let page = try await client.conversations(unread: scope.unread, at: offset)
            return (page.items, page.next)
        }
        let matching = folders.filter(scope.includes)
        guard matching.count != 1 else {
            let page = try await client.conversations(in: matching[0].id, unread: scope.unread, at: offset)
            return (page.items, page.next)
        }
        // Role folders are per account. Merge their newest prefixes before slicing a unified page.
        let end = offset + 50
        var rows: [InboxItem] = []
        var hasMore = false
        for folder in matching {
            var cursor: Int? = 0
            while let start = cursor, start < end {
                let page = try await client.conversations(in: folder.id, unread: scope.unread, at: start)
                rows += page.items
                cursor = page.next
            }
            hasMore = hasMore || cursor != nil
        }
        rows.sort { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
        return (Array(rows.dropFirst(offset).prefix(50)), hasMore || rows.count > end ? end : nil)
    }
}

extension Array where Element == MailFolder {
    var inboxUnread: Int? {
        var total = 0
        for folder in self where folder.role == .inbox {
            guard let unread = folder.unread, unread >= 0, unread <= Int.max - total else { return nil }
            total += unread
        }
        return total
    }
}

extension InboxItem {
    var isUnread: Bool {
        switch self {
        case .conversation(let row): row.unread > 0
        case .bundle(let bundle): bundle.unread > 0
        }
    }

    var isFlagged: Bool {
        switch self {
        case .conversation(let row): row.flagged
        case .bundle(let bundle): bundle.flagged
        }
    }

    var date: Date {
        switch self {
        case .conversation(let summary): summary.date
        case .bundle(let bundle): bundle.date
        }
    }
}

func isSessionFailure(_ error: Error) -> Bool {
    switch error {
    case MailroomError.sessionChanged, MailroomError.signInRequired, MailroomError.accessNotConfigured: true
    default: false
    }
}
