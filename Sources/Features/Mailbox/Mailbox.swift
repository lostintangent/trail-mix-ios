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

enum MailLoad { case loading, ready, failed, unsupportedSearchScope }

enum SearchArea { case mailbox, allMail }

struct MailScope: Equatable {
    var account: String?
    var folder = Folder.inbox
    var unread = false
    var search = "" {
        didSet { if search.isEmpty { areaOverride = nil } }
    }
    private(set) var areaOverride: SearchArea?
    var bundle: String?
    var repository: String?

    var isInbox: Bool { folder == .inbox && search.isEmpty && bundle == nil }

    private var defaultSearchArea: SearchArea {
        folder == .inbox && (account == nil || bundle != nil) ? .allMail : .mailbox
    }

    var searchArea: SearchArea {
        get { areaOverride ?? defaultSearchArea }
        set { areaOverride = newValue == defaultSearchArea ? nil : newValue }
    }

    var searchesAllMail: Bool { !search.isEmpty && searchArea == .allMail }
    var actionFolder: Folder { searchesAllMail ? .inbox : folder }
    var filtersUnread: Bool { unread && search.isEmpty }

    var title: String {
        if !search.isEmpty { return "Search" }
        return repository ?? folder.rawValue
    }

    func showsAccountStamps(accountCount: Int) -> Bool {
        accountCount > 1 && (account == nil || searchesAllMail)
    }

    var includingRead: Self {
        var copy = self
        copy.unread = false
        return copy
    }

    func includes(_ folder: MailFolder) -> Bool {
        if searchesAllMail { return folder.role != .sent && folder.role != .drafts }
        return folder.role == self.folder.role && (account == nil || folder.account == account)
    }
}

@Observable
final class Mailbox {
    enum Connection { case checking, ready, offline }
    private(set) var connection: Connection
    let client: MailroomClient
    private let cache: InboxCache?
    #if os(iOS)
    let avatars: AvatarStore
    #endif
    var scope: MailScope {
        get { store.scope }
        set {
            guard store.scope != newValue else { return }
            generation += 1
            loadState = store.switchView(to: newValue)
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
    var store = MailStore()
    var recentTrash: [MailChange] = []
    var items: [InboxItem] { store.visible }

    func settle(_ change: MailChange) {
        generation += 1
        store.accept(change)
        saveInbox()
    }

    private func saveInbox() {
        guard let rows = store.inbox else { return }
        let page = InboxPage(accounts: accounts, folders: folders, rows: rows)
        cache?.save(page, origin: client.origin, member: client.cache)
    }

    private(set) var next: Int?
    private(set) var loadState = MailLoad.loading
    private(set) var expired = false
    private(set) var revision = 0
    private(set) var outboxRevision = 0
    @ObservationIgnored var newSaves: Set<UUID> = []
    var checkingSend: [UUID: SendPress] = [:]
    private var generation = 0
    enum Unsubscribe { case pending, done }
    var unsubscribe: [String: Unsubscribe] = [:]
    var failure: String?
    var originals: [MessageRef: FolderRef] = [:]

    init(client: MailroomClient, cache: InboxCache? = nil, page: InboxPage? = nil) {
        self.client = client
        self.cache = cache
        connection = page == nil ? .ready : .checking
        #if os(iOS)
        avatars = AvatarStore(inbox: cache, client: client)
        #endif
        if let page {
            accounts = page.accounts
            folders = page.folders
            store = MailStore(inbox: page.rows)
            loadState = .ready
        }
    }

    // Launch uses the same list and pending gestures as a refresh. Only the requests wait.
    func finishOpening(online: Bool) {
        guard connection == .checking, !expired else { return }
        if online {
            connection = .ready
            for change in store.pending { start(change) }
        } else {
            connection = .offline
            if store.pending.contains(where: { !$0.undoRequested }) {
                failure = "Your changes weren’t sent. Reconnect and try again."
            }
            store = MailStore(inbox: store.inbox)
            recentTrash.removeAll()
            loadState = .ready
        }
    }

    var subtitle: String {
        if accounts.count == 1, let account = accounts.first { return account.name }
        guard !scope.searchesAllMail, let id = scope.account else { return "All Accounts" }
        return accounts.first { $0.id == id }?.name ?? "All Accounts"
    }

    func changeScope() async {
        if !scope.search.isEmpty {
            do { try await Task.sleep(for: .milliseconds(280)) } catch { return }
        }
        await refresh()
    }

    func allowImages(from message: Message) async {
        guard !expired, accounts.contains(where: { $0.id == message.account }) else { return }
        do {
            try await client.allowImages(from: message.from.email, in: message.account)
            await refresh()
        } catch {
            if isSessionFailure(error) { expire() }
            else { failure = "Couldn’t save the image preference for this sender. Try again the next time you open the message." }
        }
    }

    func refresh() async {
        guard !expired else { return }
        generation += 1
        let request = generation
        let current = scope
        let limit = store.snapshot.count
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
            store.receive(rows, in: current, next: cursor)
            next = cursor
            if current == MailScope() { saveInbox() }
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
            store.receive(more, in: current, next: cursor, appending: true)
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
        else if case MailroomError.unsupportedSearchScope = error { loadState = .unsupportedSearchScope }
        else { loadState = .failed }
    }

    func expire() {
        generation += 1
        store = MailStore()
        recentTrash.removeAll()
        originals.removeAll()
        next = nil
        cache?.clear()
        accounts = []
        folders = []
        expired = true
    }

    private func page(for scope: MailScope, folders: [MailFolder], at offset: Int) async throws -> ([InboxItem], Int?) {
        if scope.searchesAllMail {
            let page = try await client.search(scope.search, at: offset)
            return (page.items, page.next)
        }
        if let id = scope.bundle, scope.search.isEmpty {
            let page = try await client.bundle(id, at: offset)
            return (page.items.map(InboxItem.conversation), page.next)
        }
        if scope.folder == .flagged {
            let page = try await scope.search.isEmpty
                ? client.flagged(at: offset)
                : client.search(scope.search, within: .flagged, at: offset)
            return (page.items, page.next)
        }
        if scope.folder == .inbox && scope.account == nil {
            let page = try await scope.search.isEmpty
                ? client.conversations(unread: scope.unread, at: offset)
                : client.search(scope.search, within: .inbox, at: offset)
            return (page.items, page.next)
        }
        func folderPage(_ folder: MailFolder, at offset: Int) async throws -> Page<InboxItem> {
            if scope.search.isEmpty {
                return try await client.conversations(in: folder.id, unread: scope.unread, at: offset)
            }
            return try await client.search(scope.search, within: .folder(folder.id), at: offset)
        }
        let matching = folders.filter(scope.includes)
        if let only = matching.first, matching.count == 1 {
            let page = try await folderPage(only, at: offset)
            return (page.items, page.next)
        }
        // Role folders are per account. Merge their newest prefixes before slicing a unified page.
        let end = offset + 50
        var rows: [InboxItem] = []
        var hasMore = false
        for folder in matching {
            var cursor: Int? = 0
            while let start = cursor, start < end {
                let page = try await folderPage(folder, at: start)
                rows += page.items
                cursor = page.next
            }
            hasMore = hasMore || cursor != nil
        }
        return scope.mergedPage(rows, at: offset, hasMore: hasMore)
    }
}

extension MailScope {
    /// Each source is already scoped and ordered. Take the newest 1,000 across
    /// the whole search, using the Mailroom's descending ID order for ties.
    func mergedPage(_ rows: [InboxItem], at offset: Int, hasMore: Bool) -> ([InboxItem], Int?) {
        let limit = search.isEmpty ? Int.max : 1_000
        guard offset < limit else { return ([], nil) }
        let end = min(offset + 50, limit)
        let ordered = rows.sorted(by: InboxItem.newestFirst)
        let more = end < limit && (hasMore || ordered.count > end)
        return (Array(ordered.dropFirst(offset).prefix(end - offset)), more ? end : nil)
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
    static func newestFirst(_ lhs: Self, _ rhs: Self) -> Bool {
        lhs.date == rhs.date ? lhs.id > rhs.id : lhs.date > rhs.date
    }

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
