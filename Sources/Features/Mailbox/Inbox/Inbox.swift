#if os(iOS)
import Mailroom
import SwiftData
import SwiftUI

struct Inbox: View {
    @Bindable var mailbox: Mailbox
    @Binding var mailLink: MailLink?
    private var connected: Bool { mailbox.connection == .ready }
    private var offline: Bool { mailbox.connection == .offline }
    let disconnect: () -> Void
    @Query private var records: [Draft]
    private var drafts: [Draft] { records.filter { $0.editable && mailbox.checkingSend[$0.id] == nil } }
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.scenePhase) private var scene
    private var selected: String? { mailbox.store.selected?.id }
    @State private var column: NavigationSplitViewColumn = .sidebar
    @State private var originalScope: MailScope?
    @State private var editMode = EditMode.inactive
    @State private var checked: Set<String> = []
    @State private var pendingTrash: [InboxItem] = []
    @State private var composer: Draft?
    @State private var showingDrafts = false
    @State private var searchPresented = false
    @State private var pendingArea: SearchArea?

    init(mailbox: Mailbox, mailLink: Binding<MailLink?>, disconnect: @escaping () -> Void) {
        self.mailbox = mailbox
        _mailLink = mailLink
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
                mailbox.openConversation(id)
                column = .detail
            }
        }
    }

    // Choosing where to search before typing must leave the current list in place.
    private var searchArea: Binding<SearchArea> {
        Binding {
            pendingArea ?? mailbox.scope.searchArea
        } set: { area in
            pendingArea = area
            if !mailbox.scope.search.isEmpty { mailbox.scope.searchArea = area }
        }
    }

    private var searchText: Binding<String> {
        Binding {
            mailbox.scope.search
        } set: { text in
            var scope = mailbox.scope
            scope.search = text
            if !text.isEmpty, let pendingArea { scope.searchArea = pendingArea }
            mailbox.scope = scope
        }
    }

    var body: some View {
        let marks = SearchMarks(mailbox.scope.search)
        NavigationSplitView(preferredCompactColumn: $column) {
            List(selection: offline ? nil : selection) {
                ForEach(mailbox.items) { row in
                    item(row, marks: marks).listRowInsets(.vertical, 9)
                }
                if mailbox.loadState == .failed {
                    Button("Try Again", systemImage: "arrow.clockwise") { Task { await mailbox.refresh() } }
                } else if let next = mailbox.next {
                    ProgressView().frame(maxWidth: .infinity)
                        .task(id: next) { await mailbox.fetchMore(at: next) }
                }
            }
            .listStyle(.plain)
            .accessibilityIdentifier("conversationList")
            .overlay(alignment: .bottom) {
                VStack(spacing: 0) {
                    if let change = mailbox.undoableTrash {
                        UndoButton("Undo Delete") {
                            withAnimation(.snappy) { mailbox.undoTrash(change) }
                        }
                        .accessibilityHint("Move the deleted mail back to its original folder")
                        .accessibilityIdentifier("undoTrash")
                    }
                    if !showingDrafts && (width == .regular || selected == nil) { undoSend }
                }
            }
            .animation(.snappy, value: mailbox.undoableTrash?.id)
            .scrollBounceBehavior(.always, axes: .vertical)
            .overlay { if mailbox.items.isEmpty { emptyState.allowsHitTesting(false) } }
            .searchable(
                text: offline ? .constant("") : searchText,
                isPresented: $searchPresented,
                placement: .toolbar,
                prompt: searchArea.wrappedValue == .allMail ? "Search All Mail" : "Search \(mailbox.scope.folder.rawValue)"
            )
            .onChange(of: searchPresented) {
                if searchPresented { editMode = .inactive }
                else { pendingArea = nil }
            }
            .searchPresentationToolbarBehavior(.avoidHidingContent)
            .searchToolbarBehavior(width == .regular ? .automatic : .minimize)
            .navigationTitle(mailbox.scope.title)
            .navigationSubtitle(searchPresented ? "" : mailbox.subtitle)
            .toolbarTitleDisplayMode(.inline)
            .toolbarTitleAlignment(searchPresented ? .center : .automatic)
            .navigationSplitViewColumnWidth(min: 280, ideal: 330, max: 400)
            .refreshable { if connected { await mailbox.refresh() } }
            .toolbar { listToolbar }
            .scrollEdgeEffectStyle(.soft, for: .all)
            .environment(\.editMode, $editMode)
            .onChange(of: editMode) { checked.removeAll() }
            .onChange(of: mailbox.items.map(\.id)) { _, ids in checked.formIntersection(ids) }
            .navigationDestination(isPresented: $showingDrafts) {
                if connected {
                    DraftList(drafts: drafts, open: { composer = $0 }) { draft in
                        do { try draft.discard() }
                        catch { mailbox.failure = "Couldn’t delete the draft. Try again." }
                    }
                    .overlay(alignment: .bottom) { undoSend }
                } else { ProgressView() }
            }
        } detail: {
            if connected, let selected, !mailbox.expired {
                ConversationReader(
                    mailbox: mailbox, id: selected,
                    reply: existingReply(selected), compose: compose, forward: forward, resume: { composer = $0 },
                    close: closeReader
                )
                .id(selected)
                .overlay(alignment: .bottom) { if width != .regular { undoSend } }
            } else if selected != nil && !offline {
                ProgressView()
            } else {
                ContentUnavailableView("Select a Conversation", systemImage: "envelope.open")
            }
        }
        .navigationSplitViewStyle(.balanced)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if connected && !mailbox.expired {
                VStack(spacing: 8) {
                    ForEach(records.filter { $0.handoff != nil || mailbox.checkingSend[$0.id] != nil }) { draft in
                        DeliveryBar(draft: draft, mailbox: mailbox) { restored in
                            if composer == nil { composer = restored }
                        }
                    }
                }
            }
        }
        .onChange(of: column) {
            if width == .compact && column == .sidebar { mailbox.store.selected = nil }
        }
        .onChange(of: mailbox.scope) {
            closeReader()
            editMode = .inactive
        }
        .onChange(of: offline) {
            guard offline else { return }
            closeReader()
            editMode = .inactive
            pendingTrash = []
            searchPresented = false
            showingDrafts = false
            composer = nil
        }
        .task(id: connected ? mailbox.scope : nil) {
            if connected { await mailbox.changeScope() }
        }
        .task(id: connected ? scene : nil) {
            if connected && scene == .active { await mailbox.watch() }
        }
        .onChange(of: readyLink?.id, initial: true) {
            if composer == nil { openLink() }
        }
        .sheet(item: $composer) { draft in
            if connected { Composer(draft: draft, mailbox: mailbox, mailLink: $mailLink, openLink: openLink) }
            else { ProgressView() }
        }
        .environment(mailbox.avatars)
        .alert("Sign In Again", isPresented: .constant(mailbox.expired && composer == nil)) {
            Button("Close Mailbox", action: disconnect)
        } message: {
            Text("Your session has ended. Your drafts are still on this iPhone.")
        }
        .alert("Couldn’t Update Mail", isPresented: Binding(
            get: { mailbox.failure != nil }, set: { if !$0 { mailbox.failure = nil } }
        )) { Button("OK") { mailbox.failure = nil } } message: { Text(mailbox.failure ?? "") }
    }

    @ViewBuilder
    private var undoSend: some View {
        if connected && !mailbox.expired {
            VStack(spacing: 0) {
                ForEach(records) { draft in
                    if let press = mailbox.checkingSend[draft.id] ?? draft.undoablePress {
                        UndoSendButton(draft: draft, press: press, mailbox: mailbox) { composer = draft }
                    }
                }
            }
        }
    }

    private func closeReader() {
        mailbox.store.selected = nil
        column = .sidebar
    }

    private func existingReply(_ id: String) -> Draft? {
        drafts.first { $0.conversation == id }
    }

    private func displayed(_ row: ConversationSummary) -> ConversationSummary {
        guard let draft = records.first(where: { $0.conversation == row.id && $0.replyPreview != nil }),
              case .discard = try? draft.operation(), let preview = draft.replyPreview else { return row }
        return preview.removing(draft.reference, from: row)
    }

    // A cold launch can receive the URL before the saved Mailroom has verified its identity.
    private var readyLink: MailLink? {
        connected && !mailbox.expired && !mailbox.accounts.isEmpty ? mailLink : nil
    }

    private func openLink() {
        guard let link = readyLink else { return }
        mailLink = nil
        guard let account = mailbox.accounts.first(where: { $0.id == mailbox.scope.account }) ?? mailbox.accounts.first else { return }
        let draft = Draft(origin: mailbox.client.origin.absoluteString, cache: mailbox.client.cache, account: account.id)
        draft.to = link.to
        draft.cc = link.cc
        draft.subject = link.subject
        draft.markdown = link.body
        composer = draft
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
    private func item(_ row: InboxItem, marks: SearchMarks) -> some View {
        switch row {
        case .conversation(let summary):
            if let account = mailbox.accounts.first(where: { $0.id == summary.account }) {
                let label = ConversationRow(row: displayed(summary), account: account, marks: marks,
                    showStamp: mailbox.scope.showsAccountStamps(accountCount: mailbox.accounts.count),
                    client: connected ? mailbox.client : nil,
                    hasDraft: existingReply(summary.id) != nil)
                Group {
                    if offline {
                        label
                    } else if editMode.isEditing {
                        label.tag(row.id)
                    } else {
                        NavigationLink(value: summary.id) { label.contentShape(.rect) }
                            .navigationLinkIndicatorVisibility(.hidden)
                            .modifier(RowActions(row: row, folder: mailbox.scope.actionFolder, apply: act))
                    }
                }
                #if DEBUG
                .accessibilityIdentifier("conversation.\(summary.title)")
                #endif
            }
        case .bundle(let bundle):
            let label = BundleRow(bundle: bundle)
            Group {
                if offline {
                    label
                } else if editMode.isEditing {
                    label.tag(row.id)
                } else {
                    Button {
                        originalScope = mailbox.scope
                        mailbox.scope = MailScope(account: bundle.account, bundle: bundle.id, repository: bundle.repository)
                    } label: { label }
                    .tint(.primary)
                    .modifier(RowActions(row: row, folder: mailbox.scope.actionFolder, apply: act))
                }
            }
            .accessibilityIdentifier("bundle")
        }
    }

    private func act(_ action: MailAction, on rows: [InboxItem]) {
        withAnimation(.snappy) {
            guard mailbox.perform(action, on: rows) else { return }
            if action.role != nil, rows.contains(where: { $0.id == selected }) { closeReader() }
            editMode = .inactive
        }
    }

    private var selectAll: some View {
        let all = Set(mailbox.items.map(\.id))
        let allChecked = !all.isEmpty && checked == all
        return Button(allChecked ? "Deselect All" : "Select All") {
            checked = allChecked ? [] : all
        }
        .disabled(all.isEmpty)
    }

    @ViewBuilder
    private var listControls: some View {
        if let originalScope, mailbox.scope.bundle != nil {
            Button("Back", systemImage: "chevron.backward") {
                mailbox.scope = originalScope
                self.originalScope = nil
            }.accessibilityIdentifier("leaveBundle")
        } else {
            MailboxMenu(mailbox: mailbox, count: drafts.count, showingDrafts: $showingDrafts, disconnect: disconnect)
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
        if searchPresented {
            ToolbarItem(placement: .principal) {
                Picker("Search in", selection: searchArea) {
                    Text(mailbox.scope.folder.rawValue).tag(SearchArea.mailbox)
                    Text("All Mail").tag(SearchArea.allMail)
                }
                .pickerStyle(.segmented)
                .fixedSize()
            }
            .sharedBackgroundVisibility(.hidden)
            .axisBehavior(.horizontalOnly)
        } else {
            ToolbarItem(placement: .topBarLeading) {
                EditButton().disabled(offline || (!editMode.isEditing && mailbox.items.isEmpty))
            }
            .axisBehavior(.horizontalOnly)
            if editMode.isEditing {
                ToolbarItem(placement: .topBarTrailing) { selectAll }
                    .axisBehavior(.horizontalOnly)
            } else {
                ToolbarItemGroup(placement: .primaryAction) { listControls.disabled(offline) }
                    .axisBehavior(.verticalPreferred)
            }
        }
        if editMode.isEditing {
            ToolbarItem(placement: .bottomBar) {
                if mailbox.scope.actionFolder == .trash {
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
            if !searchPresented {
                ToolbarSpacer(.flexible, placement: .bottomBar)
                ToolbarItem(placement: .bottomBar) {
                    Button("Compose", systemImage: "square.and.pencil") { compose(nil, all: false) }
                        .disabled(offline || mailbox.accounts.isEmpty)
                }
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if mailbox.loadState == .loading {
            ProgressView("Loading Mail…")
        } else if mailbox.loadState == .unsupportedSearchScope {
            ContentUnavailableView("Mailbox Search Unavailable", systemImage: "magnifyingglass",
                                   description: Text("This server only supports All Mail. Choose All Mail to search everywhere."))
        } else if mailbox.loadState == .failed {
            ContentUnavailableView("Couldn’t Load Mail", systemImage: "wifi.exclamationmark")
        } else if !mailbox.scope.search.isEmpty {
            ContentUnavailableView.search(text: mailbox.scope.search)
        } else if mailbox.scope.unread {
            CaughtUp(kind: .unread)
        } else if mailbox.scope.bundle == nil, mailbox.scope.folder == .junk {
            CaughtUp(kind: .junk)
        } else if mailbox.scope.bundle == nil, mailbox.scope.folder == .flagged {
            CaughtUp(kind: .flagged)
        } else {
            ContentUnavailableView("No Messages", systemImage: mailbox.scope.folder.symbol)
        }
    }
}

// Keep an open menu independent of changes to the list and its Undo controls.
private struct MailboxMenu: View {
    let mailbox: Mailbox
    let count: Int
    @Binding var showingDrafts: Bool
    let disconnect: () -> Void

    var body: some View {
        Menu("Mailboxes", systemImage: "tray.2") {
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
}

extension MailAction {
    var label: (title: String, symbol: String) {
        switch self {
        case .mark(.seen(let read)): read ? ("Mark as Read", "envelope.open") : ("Mark as Unread", "envelope")
        case .mark(.flagged(let on)): on ? ("Flag", "flag") : ("Unflag", "flag.slash")
        case .trash: ("Trash", "trash")
        case .restore: ("Restore", "arrow.uturn.backward")
        case .archive: ("Archive", "archivebox")
        case .inbox: ("Move to Inbox", "tray")
        }
    }
}

private struct RowActions: ViewModifier {
    let row: InboxItem
    let folder: Folder
    let apply: (MailAction, [InboxItem]) -> Void

    func body(content: Content) -> some View {
        let read = MailAction.mark(.seen(row.isUnread))
        let flag = MailAction.mark(.flagged(!row.isFlagged))
        content
            .contextMenu {
                button(read)
                button(flag)
                Divider()
                button(folder.moveAction)
                if folder != .trash { button(.trash, role: .destructive) }
            }
            .swipeActions(edge: .leading) {
                swipe(read).tint(.blue)
                swipe(flag).tint(.orange)
            }
            .swipeActions(edge: .trailing) {
                if folder != .trash { swipe(.trash).tint(.red) }
                swipe(folder.moveAction).tint(.indigo)
            }
    }

    private func button(_ action: MailAction, role: ButtonRole? = nil) -> some View {
        Button(action.label.title, systemImage: action.label.symbol, role: role) { apply(action, [row]) }
    }

    private func swipe(_ action: MailAction) -> some View {
        Button { apply(action, [row]) } label: {
            Image(systemName: action.label.symbol).symbolVariant(.fill).accessibilityLabel(action.label.title)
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
