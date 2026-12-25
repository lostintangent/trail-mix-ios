#if os(iOS)
import Mailroom
import SwiftUI

struct ConnectedInbox: View {
    let client: MailroomClient
    let disconnect: () -> Void
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.scenePhase) private var scene
    @State private var accounts: [Account] = []
    @State private var folders: [MailFolder] = []
    @State private var items: [InboxItem] = []
    @State private var selected: String?
    @State private var column: NavigationSplitViewColumn = .sidebar
    @State private var scope = Scope()
    @State private var originalScope: Scope?
    @State private var next: Int?
    @State private var loading = true
    @State private var failed = false
    @State private var expired = false
    @State private var generation = 0
    @State private var readerRevision = 0

    private struct Scope: Equatable {
        var account: String?
        var bundle: String?
        var repository: String?
        var search = ""
    }

    private var selection: Binding<String?> {
        Binding {
            width == .regular ? selected : nil
        } set: { value in
            guard let value else { return }
            selected = value
            column = .detail
        }
    }

    private var title: String {
        if !scope.search.isEmpty { return "Search" }
        return scope.repository ?? "Inbox"
    }

    private var subtitle: String {
        let name = accounts.first { $0.id == scope.account }?.name ?? "All Accounts"
        return client.isPersonal ? "\(name) · Read Only" : "\(name) · Demo"
    }

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $column) {
            List(selection: selection) {
                ForEach(items) { row in
                    switch row {
                    case .conversation(let summary):
                        if let account = accounts.first(where: { $0.id == summary.account }) {
                            NavigationLink(value: summary.id) {
                                ConversationRow(
                                    row: summary, account: account, unread: summary.unread > 0,
                                    flagged: summary.flagged, showStamp: scope.account == nil,
                                    samplePictures: !client.isPersonal)
                            }
                            .navigationLinkIndicatorVisibility(.hidden)
                            .listRowInsets(.vertical, 9)
                            .accessibilityIdentifier("connectedConversation")
                        }
                    case .bundle(let bundle):
                        Button {
                            originalScope = scope
                            scope = Scope(account: bundle.account, bundle: bundle.id, repository: bundle.repository)
                        } label: {
                            BundleRow(bundle: bundle)
                        }
                        .tint(.primary)
                        .listRowInsets(.vertical, 9)
                        .accessibilityIdentifier("bundle")
                    }
                }
                if !items.isEmpty {
                    if failed {
                        Button("Retry") { Task { await refresh() } }
                    } else if let next {
                        ProgressView().frame(maxWidth: .infinity)
                            .task(id: next) { await fetchMore(at: next) }
                    }
                }
            }
            .listStyle(.plain)
            .overlay { if items.isEmpty { emptyState } }
            .navigationTitle(title)
            .navigationSubtitle(subtitle)
            .toolbarTitleDisplayMode(.inline)
            .navigationSplitViewColumnWidth(min: 280, ideal: 330, max: 400)
            .searchable(text: $scope.search, placement: .toolbar, prompt: "Search All Mail")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if let originalScope, scope.bundle != nil {
                        Button("Back", systemImage: "chevron.backward") {
                            scope = originalScope
                            self.originalScope = nil
                        }
                        .accessibilityIdentifier("leaveBundle")
                    } else {
                        mailboxMenu
                    }
                }
                DefaultToolbarItem(kind: .search, placement: .bottomBar)
            }
            .refreshable { await refresh() }
        } detail: {
            if let selected, !expired {
                ConnectedReader(client: client, id: selected, revision: readerRevision) { expire() }
                    .id(selected)
            } else {
                ContentUnavailableView("Select a Conversation", systemImage: "envelope.open")
            }
        }
        .navigationSplitViewStyle(.balanced)
        .onChange(of: column) {
            if width == .compact && column == .sidebar { selected = nil }
        }
        .task(id: scope) {
            column = .sidebar
            selected = nil
            items = []
            next = nil
            failed = false
            loading = true
            if !scope.search.isEmpty {
                do { try await Task.sleep(for: .milliseconds(280)) } catch { return }
            }
            await refresh()
        }
        .task(id: scene) {
            guard scene == .active else { return }
            await watch()
        }
        .alert("Sign In Again", isPresented: $expired) {
            Button("Close Mailbox", action: disconnect)
        } message: {
            Text("Your session has ended. Connect again from the Mailboxes menu.")
        }
    }

    private var mailboxMenu: some View {
        Menu("Mailboxes", systemImage: "tray.2") {
            Button("All Accounts", systemImage: "tray.full") { scope = Scope() }
            ForEach(accounts) { account in
                Button { scope = Scope(account: account.id) } label: {
                    Label(account.name, systemImage: "circle.fill").tint(account.color)
                }
            }
            Divider()
            Button(client.isPersonal ? "Sign Out" : "Close Demo", systemImage: "rectangle.portrait.and.arrow.right",
                   action: disconnect)
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if loading {
            ProgressView("Loading Mail…")
        } else if failed {
            ContentUnavailableView {
                Label("Couldn’t Load Mail", systemImage: "wifi.exclamationmark")
            } actions: {
                Button("Try Again") { Task { await refresh() } }
            }
        } else if !scope.search.isEmpty {
            ContentUnavailableView.search(text: scope.search)
        } else {
            ContentUnavailableView("No Messages", systemImage: "tray")
        }
    }

    private func page(for scope: Scope, folders: [MailFolder], at offset: Int) async throws -> ([InboxItem], Int?) {
        if !scope.search.isEmpty {
            let page = try await client.search(scope.search, at: offset)
            return (page.items, page.next)
        }
        if let id = scope.bundle {
            let page = try await client.bundle(id, at: offset)
            return (page.items.map(InboxItem.conversation), page.next)
        }
        if let account = scope.account {
            guard let inbox = folders.first(where: { $0.account == account && $0.role == .inbox })
            else { throw MailroomError.invalidResponse }
            let page = try await client.conversations(in: inbox.id, at: offset)
            return (page.items, page.next)
        }
        let page = try await client.inbox(at: offset)
        return (page.items, page.next)
    }

    private func refresh() async {
        generation += 1
        let request = generation
        let current = scope
        let limit = items.count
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
            var seen: Set<String> = []
            items = rows.filter { seen.insert($0.id).inserted }
            next = cursor
            readerRevision += 1
            failed = false
        } catch {
            guard request == generation, !Task.isCancelled else { return }
            handle(error)
        }
        loading = false
    }

    private func fetchMore(at offset: Int) async {
        let request = generation
        let current = scope
        do {
            let (more, cursor) = try await page(for: current, folders: folders, at: offset)
            guard generation == request, scope == current, !Task.isCancelled else { return }
            var seen = Set(items.map(\.id))
            items += more.filter { seen.insert($0.id).inserted }
            next = cursor
        } catch {
            if request == generation && !Task.isCancelled { handle(error) }
        }
    }

    private func watch() async {
        var failures = 0
        while !Task.isCancelled && !expired {
            do {
                for try await update in try await client.updates() {
                    try Task.checkCancellation()
                    if update == .everything { expire(); return }
                    failures = 0
                    if update == .avatars || update == .outbox { continue }
                    await refresh()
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
        else { failed = true }
    }

    private func expire() {
        generation += 1
        selected = nil
        items = []
        accounts = []
        folders = []
        expired = true
    }
}

func isSessionFailure(_ error: Error) -> Bool {
    switch error {
    case MailroomError.sessionChanged, MailroomError.signInRequired, MailroomError.accessNotConfigured: true
    default: false
    }
}

private struct BundleRow: View {
    let bundle: BundleSummary
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "tray.2.fill")
                .font(.title2).foregroundStyle(.indigo)
                .frame(width: 44, height: 44).background(.indigo.opacity(0.1), in: .circle)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(bundle.repository).font(.headline).lineLimit(1)
                    Spacer()
                    MailDate(date: bundle.date)
                }
                Text(bundle.newest.title).lineLimit(2)
                Text("\(bundle.threads) threads · \(bundle.unread) unread").foregroundStyle(.secondary)
            }
            .font(.subheadline)
        }
        .padding(.leading, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
    }
}
#endif
