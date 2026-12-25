#if os(iOS)
import Mailroom
import SwiftData
import SwiftUI

public struct MailboxView: View {
    @State private var mailbox: Mailbox?
    @State private var failed = false
    @State private var connecting = false
    @State private var connection: MailroomClient?

    public init() {}

    public var body: some View {
        Group {
            if let connection {
                ConnectedInbox(client: connection) {
                    self.connection = nil
                    Task { await connection.signOut() }
                }
                .id(connection.cache)
            } else if let mailbox {
                Inbox(mailbox: mailbox) { connecting = true }
            } else if failed {
                ContentUnavailableView("Couldn’t Open Sample Mail", systemImage: "tray")
            } else {
                ProgressView()
                    .task {
                        do { mailbox = Mailbox(sample: try .load()) }
                        catch { failed = true }
                    }
            }
        }
        .sheet(isPresented: $connecting) {
            ConnectMailbox { client in
                connecting = false
                connection = client
            }
        }
    }
}

private struct Inbox: View {
    @Bindable var mailbox: Mailbox
    let connect: () -> Void
    @Query(Draft.matching(origin: "sample", cache: "demo")) private var drafts: [Draft]
    @State private var composer: Draft?
    @State private var selection: Destination?
    @State private var editMode = EditMode.inactive
    @State private var checked: Set<String> = []
    @State private var confirmingTrash = false
    @State private var compactColumn: NavigationSplitViewColumn = .sidebar
    @Environment(\.horizontalSizeClass) private var width

    private enum Destination: Hashable {
        case drafts
        case conversation(String)
    }

    // Opening a conversation and checking it for a bulk move are independent, even on Duo.
    private var selectedRows: Binding<Set<Destination>> {
        Binding {
            if editMode.isEditing { return Set(checked.map(Destination.conversation)) }
            if width == .regular, let selection { return [selection] }
            return []
        } set: { rows in
            if editMode.isEditing {
                checked = Set(rows.compactMap { row in
                    if case .conversation(let id) = row { return id }
                    return nil
                })
            } else if let row = rows.first(where: { $0 != selection }) ?? rows.first {
                open(row)
            }
        }
    }

    private var showsDrafts: Bool {
        mailbox.folder == .inbox && !editMode.isEditing && !drafts.isEmpty && mailbox.search.isEmpty
    }

    private func open(_ row: Destination?) {
        selection = row
        compactColumn = row == nil ? .sidebar : .detail
    }

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $compactColumn) {
            List(selection: selectedRows) {
                if showsDrafts {
                    NavigationLink(value: Destination.drafts) {
                        Label("Drafts", systemImage: "doc")
                    }
                    .badge(drafts.count)
                    .accessibilityIdentifier("localDrafts")
                }
                ForEach(mailbox.visible) { thread in
                    if let account = mailbox.account(for: thread.summary.account) {
                        conversation(thread, account: account)
                            .listRowInsets(.vertical, 9)
                            .accessibilityIdentifier("conversation.\(thread.summary.title)")
                    }
                }
            }
            .listStyle(.plain)
            // Selection and swipe backgrounds should stop at the Duo cover’s side rail.
            .mask { Rectangle().ignoresSafeArea(edges: width == .compact ? .vertical : .all) }
            .navigationSplitViewColumnWidth(min: 280, ideal: 330, max: 400)
            .onChange(of: mailbox.folder) { open(nil) }
            .onChange(of: mailbox.accountID) { open(nil) }
            .overlay {
                if mailbox.visible.isEmpty {
                    if !mailbox.search.isEmpty {
                        ContentUnavailableView.search(text: mailbox.search)
                    } else if !showsDrafts {
                        ContentUnavailableView(mailbox.onlyUnread ? "No Unread Mail" : "No Messages", systemImage: mailbox.folder.symbol)
                    }
                }
            }
            .navigationTitle(mailbox.folder.rawValue)
            .accessibilityIdentifier("conversationList")
            .navigationSubtitle(subtitle)
            .toolbarTitleDisplayMode(.inline)
            .searchable(text: $mailbox.search, placement: .toolbar, prompt: "Search Mail")
            .toolbar { listToolbar }
            .environment(\.editMode, $editMode)
            .onChange(of: editMode) { checked.removeAll() }
            .onChange(of: mailbox.visible.map(\.id)) {
                checked.formIntersection(mailbox.visible.map(\.id))
            }
        } detail: {
            switch selection {
            case .conversation(let id):
                if let thread = mailbox.threads.first(where: { $0.id == id }) {
                    Reader(mailbox: mailbox, thread: thread, reply: existingReply(in: thread)) { message, all in
                        composer = Draft(
                            origin: "sample", cache: "demo", account: message.account, reply: message,
                            own: mailbox.accounts.map(\.address), all: all)
                    } resume: { composer = $0 } close: { open(nil) }
                    .id(id)
                }
            case .drafts:
                DraftList(drafts: drafts) { composer = $0 }
            case nil:
                ContentUnavailableView("Select a Conversation", systemImage: "envelope.open")
            }
        }
        .navigationSplitViewStyle(.balanced)
        .onChange(of: compactColumn) {
            if width == .compact && compactColumn == .sidebar { selection = nil }
        }
        .sheet(item: $composer) { draft in
            Composer(draft: draft, accounts: mailbox.accounts)
        }
    }

    @ViewBuilder
    private func conversation(_ thread: SampleConversation, account: Account) -> some View {
        let row = ConversationRow(
            row: thread.summary, account: account,
            unread: mailbox.unread.contains(thread.id), flagged: mailbox.flagged.contains(thread.id),
            showStamp: mailbox.accountID == nil, dateOffset: mailbox.dateOffset,
            hasDraft: existingReply(in: thread) != nil, samplePictures: true)
        Group {
            if editMode.isEditing {
                row.tag(Destination.conversation(thread.id))
            } else {
                NavigationLink(value: Destination.conversation(thread.id)) { row }
                    .navigationLinkIndicatorVisibility(.hidden)
                    .swipeActions(edge: .leading) {
                        let unread = mailbox.unread.contains(thread.id)
                        Button(unread ? "Read" : "Unread", systemImage: unread ? "envelope.open" : "envelope") {
                            mailbox.unread.toggle(thread.id)
                        }
                        .tint(.blue)
                    }
                    .swipeActions {
                        if mailbox.folder == .trash {
                            Button("Restore", systemImage: "arrow.uturn.backward") {
                                mailbox.restore([thread.id])
                                closeIfSelected([thread.id])
                            }
                            .tint(.indigo)
                        } else {
                            let archived = mailbox.archived.contains(thread.id)
                            Button(archived ? "Inbox" : "Archive", systemImage: archived ? "tray" : "archivebox") {
                                mailbox.archived.toggle(thread.id)
                            }
                            .tint(.indigo)
                        }
                        FlagButton(mailbox: mailbox, id: thread.id).tint(.orange)
                    }
            }
        }
    }

    @ToolbarContentBuilder
    private var listToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            EditButton().disabled(!editMode.isEditing && mailbox.visible.isEmpty)
        }
        if editMode.isEditing {
            ToolbarItem(placement: .topBarTrailing) {
                let all = Set(mailbox.visible.map(\.id))
                Button(checked == all ? "Deselect All" : "Select All") {
                    checked = checked == all ? [] : all
                }
                .disabled(all.isEmpty)
            }
            ToolbarItem(placement: .bottomBar) {
                if mailbox.folder == .trash {
                    Button("Restore", action: moveChecked)
                        .disabled(checked.isEmpty)
                } else {
                    Button("Trash", role: .destructive) {
                        confirmingTrash = true
                    }
                    .tint(.red)
                    .disabled(checked.isEmpty)
                    .confirmationDialog("Move to Trash?", isPresented: $confirmingTrash) {
                        Button(checked.count == 1 ? "Trash 1 Conversation" : "Trash \(checked.count) Conversations",
                               role: .destructive, action: moveChecked)
                    }
                }
            }
        } else {
            ToolbarItemGroup(placement: .topBarTrailing) {
                mailboxMenu
                Button("Filter Unread", systemImage: mailbox.onlyUnread ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease") {
                    mailbox.onlyUnread.toggle()
                }
                .accessibilityValue(mailbox.onlyUnread ? "On" : "Off")
            }
            DefaultToolbarItem(kind: .search, placement: .bottomBar)
            ToolbarSpacer(.fixed, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) {
                Button("Compose", systemImage: "square.and.pencil") {
                    if let account = mailbox.accountID ?? mailbox.accounts.first?.id {
                        composer = Draft(origin: "sample", cache: "demo", account: account)
                    }
                }
            }
        }
    }

    private func closeIfSelected(_ ids: Set<String>) {
        if case .conversation(let id) = selection, ids.contains(id) { open(nil) }
    }

    private func moveChecked() {
        withAnimation {
            closeIfSelected(checked)
            if mailbox.folder == .trash {
                mailbox.restore(checked)
            } else {
                mailbox.moveToTrash(checked)
            }
            editMode = .inactive
        }
    }

    private var subtitle: String {
        if editMode.isEditing { return checked.isEmpty ? "Select Conversations" : "\(checked.count) Selected" }
        let name = mailbox.accountID.flatMap { mailbox.account(for: $0)?.name } ?? "All Accounts"
        return mailbox.onlyUnread ? "Unread · \(name) · Sample" : "\(name) · Sample"
    }

    private var mailboxMenu: some View {
        Menu("Mailboxes", systemImage: "tray.2") {
            Button("Connect to Trail Mix", systemImage: "person.crop.circle.badge.plus", action: connect)
            Divider()
            Picker("Mailbox", selection: $mailbox.folder) {
                ForEach(Mailbox.Folder.allCases) { folder in
                    Label(folder.rawValue, systemImage: folder.symbol).tag(folder)
                }
            }
            Picker("Account", selection: $mailbox.accountID) {
                Text("All Accounts").tag(String?.none)
                ForEach(mailbox.accounts) { account in
                    Label(account.name, systemImage: "circle.fill")
                        .tint(account.color).tag(Optional(account.id))
                }
            }
            Button("Drafts", systemImage: "doc") { open(.drafts) }
        }
    }

    private func existingReply(in thread: SampleConversation) -> Draft? {
        drafts.first { draft in thread.messages.contains { $0.id == draft.parent } }
    }
}

extension Set where Element == String {
    mutating func toggle(_ id: String) {
        if !insert(id).inserted { remove(id) }
    }
}

struct FlagButton: View {
    let mailbox: Mailbox
    let id: String

    var body: some View {
        let flagged = mailbox.flagged.contains(id)
        Button(flagged ? "Unflag" : "Flag", systemImage: flagged ? "flag.fill" : "flag") {
            mailbox.flagged.toggle(id)
        }
    }
}
#endif
