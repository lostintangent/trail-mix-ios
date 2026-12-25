#if os(iOS)
import Mailroom
import SwiftData
import SwiftUI

struct Inbox: View {
    @Bindable var mailbox: Mailbox
    let connected: Bool
    let disconnect: () -> Void
    @Query private var records: [Draft]
    private var drafts: [Draft] { records.filter { $0.handoff == nil } }
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.scenePhase) private var scene
    @State private var avatars = AvatarStore()
    @State private var selected: String?
    @State private var column: NavigationSplitViewColumn = .sidebar
    @State private var originalScope: MailScope?
    @State private var editMode = EditMode.inactive
    @State private var checked: Set<String> = []
    @State private var pendingTrash: [InboxItem] = []
    @State private var composer: Draft?
    @State private var showingDrafts = false

    init(mailbox: Mailbox, connected: Bool, disconnect: @escaping () -> Void) {
        self.mailbox = mailbox
        self.connected = connected
        self.disconnect = disconnect
        _records = Query(Draft.matching(origin: mailbox.client.origin.absoluteString, cache: mailbox.client.cache))
    }

    private var selection: Binding<Set<String>> {
        Binding {
            if editMode.isEditing { return checked }
            if width == .regular, let selected { return [selected] }
            return []
        } set: { values in
            if editMode.isEditing {
                checked = values
            } else if let id = values.first(where: { $0 != selected }) ?? values.first {
                selected = id
                column = .detail
            }
        }
    }

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $column) {
            // List can select even a plain text row in a split view. The saved page is read-only.
            List(selection: connected ? selection : nil) {
                ForEach(mailbox.items) { row in
                    item(row).listRowInsets(.vertical, 9)
                }
                if mailbox.failed {
                    Button("Try Again", systemImage: "arrow.clockwise") { Task { await mailbox.refresh() } }
                } else if let next = mailbox.next {
                    ProgressView().frame(maxWidth: .infinity)
                        .task(id: next) { await mailbox.fetchMore(at: next) }
                }
            }
            .listStyle(.plain)
            .scrollBounceBehavior(.always, axes: .vertical)
            .overlay { if mailbox.items.isEmpty { emptyState.allowsHitTesting(false) } }
            .accessibilityIdentifier("conversationList")
            .searchable(text: connected ? $mailbox.scope.search : .constant(""), placement: .toolbar, prompt: "Search All Mail")
            .searchToolbarBehavior(width == .regular ? .automatic : .minimize)
            .navigationTitle(mailbox.scope.title)
            .navigationSubtitle(mailbox.subtitle)
            .toolbarTitleDisplayMode(.inline)
            .navigationSplitViewColumnWidth(min: 280, ideal: 330, max: 400)
            .refreshable { if connected { await mailbox.refresh() } }
            .toolbar { listToolbar }
            .scrollEdgeEffectStyle(.soft, for: .all)
            .environment(\.editMode, $editMode)
            .onChange(of: editMode) { checked.removeAll() }
            .onChange(of: mailbox.items.map(\.id)) { checked.formIntersection(mailbox.items.map(\.id)) }
            .navigationDestination(isPresented: $showingDrafts) {
                DraftList(drafts: drafts) { composer = $0 }
            }
        } detail: {
            if connected, let selected, !mailbox.expired {
                ConversationReader(
                    mailbox: mailbox, id: selected, revision: mailbox.revision,
                    reply: existingReply(selected), compose: compose, forward: forward, resume: { composer = $0 },
                    close: closeReader
                )
                .id(selected)
            } else {
                ContentUnavailableView("Select a Conversation", systemImage: "envelope.open")
            }
        }
        .navigationSplitViewStyle(.balanced)
        .environment(avatars)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if connected && !mailbox.expired {
                VStack(spacing: 8) {
                    ForEach(records.filter { $0.handoff != nil }) { draft in
                        DeliveryBar(draft: draft, mailbox: mailbox) { restored in
                            if composer == nil { composer = restored }
                        }
                    }
                }
            }
        }
        .onChange(of: column) {
            if width == .compact && column == .sidebar { selected = nil }
        }
        .task(id: connected ? mailbox.scope : nil) {
            guard connected else { return }
            closeReader()
            editMode = .inactive
            await mailbox.changeScope()
        }
        .task(id: connected ? scene : nil) {
            if connected && scene == .active { await mailbox.watch() }
        }
        .sheet(item: $composer) { draft in
            Composer(draft: draft, mailbox: mailbox)
        }
        .alert("Sign In Again", isPresented: .constant(mailbox.expired && composer == nil)) {
            Button("Close Mailbox", action: disconnect)
        } message: {
            Text("Your session has ended. Your drafts are still on this iPhone.")
        }
        .alert("Couldn’t Update Mail", isPresented: Binding(
            get: { mailbox.failure != nil }, set: { if !$0 { mailbox.failure = nil } }
        )) { Button("OK") { mailbox.failure = nil } } message: { Text(mailbox.failure ?? "") }
    }

    private func closeReader() {
        selected = nil
        column = .sidebar
    }

    private func existingReply(_ id: String) -> Draft? {
        drafts.first { $0.conversation == id }
    }

    private func compose(_ message: Message?, all: Bool, replyTo: [Address] = []) {
        guard let account = message?.account ?? mailbox.scope.account ?? mailbox.accounts.first?.id else { return }
        composer = Draft(origin: mailbox.client.origin.absoluteString, cache: mailbox.client.cache,
                         account: account, reply: message, own: mailbox.accounts.map(\.address), all: all, replyTo: replyTo)
    }

    private func forward(_ message: Message, body: MessageBody) {
        let draft = Draft(origin: mailbox.client.origin.absoluteString, cache: mailbox.client.cache,
                          account: message.account)
        let original = Forward(message, body: body)
        draft.forward = original
        draft.subject = original.title
        composer = draft
    }

    @ViewBuilder
    private func item(_ row: InboxItem) -> some View {
        switch row {
        case .conversation(let summary):
            if let account = mailbox.accounts.first(where: { $0.id == summary.account }) {
                let label = ConversationRow(row: summary, account: account, unread: summary.unread > 0,
                    flagged: summary.flagged, showStamp: mailbox.scope.showsAccountStamps(accountCount: mailbox.accounts.count),
                    client: connected ? mailbox.client : nil,
                    hasDraft: existingReply(summary.id) != nil)
                Group {
                    if !connected {
                        label
                    } else if editMode.isEditing {
                        label.tag(row.id)
                    } else {
                        NavigationLink(value: summary.id) { label.contentShape(.rect) }
                            .navigationLinkIndicatorVisibility(.hidden)
                            .modifier(Swipes(row: row, unread: summary.unread > 0, flagged: summary.flagged,
                                             folder: mailbox.scope.search.isEmpty ? mailbox.scope.folder : .inbox, apply: act))
                    }
                }
                #if DEBUG
                .accessibilityIdentifier("conversation.\(summary.title)")
                #endif
            }
        case .bundle(let bundle):
            Group {
                if !connected {
                    BundleRow(bundle: bundle)
                } else if editMode.isEditing {
                    BundleRow(bundle: bundle).tag(row.id)
                } else {
                    Button {
                        originalScope = mailbox.scope
                        mailbox.scope = MailScope(account: bundle.account, bundle: bundle.id, repository: bundle.repository)
                    } label: { BundleRow(bundle: bundle) }
                    .tint(.primary)
                    .modifier(Swipes(row: row, unread: bundle.unread > 0, flagged: bundle.flagged,
                                     folder: mailbox.scope.search.isEmpty ? mailbox.scope.folder : .inbox, apply: act))
                }
            }
            .accessibilityIdentifier("bundle")
        }
    }

    private func act(_ action: MailAction, on rows: [InboxItem]) {
        Task {
            if await mailbox.perform(action, on: rows) {
                if action.role != nil, rows.contains(where: { $0.id == selected }) { closeReader() }
                editMode = .inactive
            }
        }
    }

    private var selectAll: some View {
        let all = Set(mailbox.items.map(\.id))
        let allChecked = !all.isEmpty && checked == all
        return Button(allChecked ? "Deselect All" : "Select All") {
            checked = allChecked ? [] : all
        }
        .disabled(all.isEmpty || mailbox.moving)
    }

    @ViewBuilder
    private var listControls: some View {
        if let originalScope, mailbox.scope.bundle != nil {
            Button("Back", systemImage: "chevron.backward") {
                mailbox.scope = originalScope
                self.originalScope = nil
            }.accessibilityIdentifier("leaveBundle")
        } else {
            mailboxMenu
            if mailbox.scope.folder != .flagged && mailbox.scope.search.isEmpty {
                Button("Filter Unread", systemImage: mailbox.scope.unread ?
                       "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle") {
                    mailbox.scope.unread.toggle()
                }
                .accessibilityValue(mailbox.scope.unread ? "On" : "Off")
            }
        }
    }

    @ToolbarContentBuilder
    private var listToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            EditButton().disabled(!connected || mailbox.moving || (!editMode.isEditing && mailbox.items.isEmpty))
        }
        .axisBehavior(.horizontalOnly)
        if editMode.isEditing {
            ToolbarItem(placement: .topBarTrailing) { selectAll }
                .axisBehavior(.horizontalOnly)
        } else {
            ToolbarItemGroup(placement: .primaryAction) { listControls.disabled(!connected) }
                .axisBehavior(.verticalPreferred)
        }
        if editMode.isEditing {
            ToolbarItem(placement: .bottomBar) {
                if mailbox.moving {
                    ProgressView("Updating Mail…")
                } else if mailbox.scope.folder == .trash && mailbox.scope.search.isEmpty {
                    Button("Restore") { act(.restore, on: mailbox.items.filter { checked.contains($0.id) }) }
                        .disabled(checked.isEmpty)
                } else {
                    Button("Trash", role: .destructive) {
                        pendingTrash = mailbox.items.filter { checked.contains($0.id) }
                    }
                    .tint(.red).disabled(checked.isEmpty)
                    .confirmationDialog("Move to Trash?", isPresented: Binding(
                        get: { !pendingTrash.isEmpty }, set: { if !$0 { pendingTrash = [] } }
                    ), presenting: pendingTrash) { rows in
                        let count = rows.reduce(0) { total, row in
                            if case .bundle(let bundle) = row { return total + bundle.threads }
                            return total + 1
                        }
                        Button(count == 1 ? "Trash 1 Conversation" : "Trash \(count) Conversations",
                               role: .destructive) { act(.trash, on: rows) }
                    }
                }
            }
        } else {
            DefaultToolbarItem(kind: .search, placement: .bottomBar)
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) {
                Button("Compose", systemImage: "square.and.pencil") { compose(nil, all: false) }
                    .disabled(!connected || mailbox.accounts.isEmpty)
            }
        }
    }

    private var mailboxMenu: some View {
        let count = drafts.count
        return Menu("Mailboxes", systemImage: "tray.2") {
            Picker("Mailbox", selection: Binding(get: { mailbox.scope.folder }, set: { folder in
                mailbox.scope = MailScope(account: folder == .flagged ? nil : mailbox.scope.account, folder: folder)
            })) {
                ForEach(Folder.allCases) { folder in Label(folder.rawValue, systemImage: folder.symbol).tag(folder) }
            }
            if mailbox.accounts.count > 1 {
                Picker("Account", selection: Binding(get: { mailbox.scope.account }, set: { id in
                    mailbox.scope = MailScope(account: id, folder: mailbox.scope.folder == .flagged ? .inbox : mailbox.scope.folder)
                })) {
                    Text("All Accounts").tag(String?.none)
                    ForEach(mailbox.accounts) { account in
                        Label(account.name, systemImage: "circle.fill").tint(account.color).tag(Optional(account.id))
                    }
                }
            }
            Button(count == 0 ? "Drafts" : "Drafts (\(count))", systemImage: "doc") { showingDrafts = true }
                .accessibilityIdentifier("Drafts")
            Divider()
            Button("Sign Out",
                   systemImage: "rectangle.portrait.and.arrow.right", action: disconnect)
        }
        .badge(count)
    }

    @ViewBuilder
    private var emptyState: some View {
        if mailbox.loading {
            ProgressView("Loading Mail…")
        } else if mailbox.failed {
            ContentUnavailableView("Couldn’t Load Mail", systemImage: "wifi.exclamationmark")
        } else if !mailbox.scope.search.isEmpty {
            ContentUnavailableView.search(text: mailbox.scope.search)
        } else if mailbox.scope.unread {
            CaughtUp()
        } else {
            ContentUnavailableView("No Messages", systemImage: mailbox.scope.folder.symbol)
        }
    }
}

private struct Swipes: ViewModifier {
    let row: InboxItem
    let unread: Bool
    let flagged: Bool
    let folder: Folder
    let apply: (MailAction, [InboxItem]) -> Void

    func body(content: Content) -> some View {
        content.swipeActions(edge: .leading) {
            Button { apply(.seen(unread), [row]) } label: {
                Image(systemName: unread ? "envelope.open.fill" : "envelope.fill")
                    .accessibilityLabel(unread ? "Read" : "Unread")
            }.tint(.blue)
            Button { apply(.flagged(!flagged), [row]) } label: {
                Image(systemName: flagged ? "flag.slash.fill" : "flag.fill")
                    .accessibilityLabel(flagged ? "Unflag" : "Flag")
            }.tint(.orange)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if folder == .trash {
                Button { apply(.restore, [row]) } label: {
                    Image(systemName: "arrow.uturn.backward").accessibilityLabel("Restore")
                }.tint(.indigo)
            } else {
                Button { apply(.trash, [row]) } label: {
                    Image(systemName: "trash.fill").accessibilityLabel("Trash")
                }.tint(.red)
                let archived = folder == .archive
                Button { apply(archived ? .inbox : .archive, [row]) } label: {
                    Image(systemName: archived ? "tray.fill" : "archivebox.fill")
                        .accessibilityLabel(archived ? "Inbox" : "Archive")
                }.tint(.indigo)
            }
        }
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
