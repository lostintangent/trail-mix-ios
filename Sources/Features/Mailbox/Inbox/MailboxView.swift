#if os(iOS)
import Mailroom
import SwiftData
import SwiftUI

public struct MailboxView: View {
    @State private var mailbox: Mailbox?
    @State private var failed = false

    public init() {}

    public var body: some View {
        Group {
            if let mailbox {
                Inbox(mailbox: mailbox)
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
    }
}

private struct Inbox: View {
    @Bindable var mailbox: Mailbox
    @Query(Draft.matching(origin: "sample", cache: "demo")) private var drafts: [Draft]
    @State private var composer: Draft?
    @State private var selection: Destination?
    @State private var compactColumn: NavigationSplitViewColumn = .sidebar
    @Environment(\.horizontalSizeClass) private var width

    private enum Destination: Hashable {
        case drafts
        case conversation(String)
    }

    private var selectedRow: Binding<Destination?> {
        Binding {
            width == .regular ? selection : nil
        } set: { row in
            if let row { open(row) }
        }
    }

    private func open(_ row: Destination?) {
        selection = row
        compactColumn = row == nil ? .sidebar : .detail
    }

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $compactColumn) {
            List(selection: selectedRow) {
                if !drafts.isEmpty && mailbox.search.isEmpty {
                    NavigationLink(value: Destination.drafts) {
                        Label("Drafts", systemImage: "doc")
                    }
                    .badge(drafts.count)
                    .accessibilityIdentifier("localDrafts")
                }
                ForEach(mailbox.visible) { thread in
                    if let account = mailbox.account(for: thread.summary.account) {
                        NavigationLink(value: Destination.conversation(thread.id)) {
                            ConversationRow(
                                row: thread.summary, account: account, mailbox: mailbox,
                                hasDraft: existingReply(in: thread) != nil)
                        }
                        .navigationLinkIndicatorVisibility(.hidden)
                        .listRowInsets(.vertical, 9)
                        .accessibilityIdentifier("conversation.\(thread.summary.title)")
                        .swipeActions(edge: .leading) {
                            let unread = mailbox.unread.contains(thread.id)
                            Button(unread ? "Read" : "Unread", systemImage: unread ? "envelope.open" : "envelope") {
                                mailbox.unread.toggle(thread.id)
                            }
                            .tint(.blue)
                        }
                        .swipeActions {
                            let archived = mailbox.archived.contains(thread.id)
                            Button(archived ? "Inbox" : "Archive", systemImage: archived ? "tray" : "archivebox") {
                                mailbox.archived.toggle(thread.id)
                            }
                            .tint(.indigo)
                            FlagButton(mailbox: mailbox, id: thread.id).tint(.orange)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .navigationSplitViewColumnWidth(min: 280, ideal: 330, max: 400)
            .onChange(of: mailbox.folder) { open(nil) }
            .onChange(of: mailbox.accountID) { open(nil) }
            .overlay {
                if mailbox.visible.isEmpty {
                    if !mailbox.search.isEmpty {
                        ContentUnavailableView.search(text: mailbox.search)
                    } else if drafts.isEmpty {
                        ContentUnavailableView(mailbox.onlyUnread ? "No Unread Mail" : "No Messages", systemImage: mailbox.folder.symbol)
                    }
                }
            }
            .navigationTitle(mailbox.folder.rawValue)
            .accessibilityIdentifier("conversationList")
            .navigationSubtitle(subtitle)
            .searchable(text: $mailbox.search, placement: .toolbar, prompt: "Search Mail")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { mailboxMenu }
                ToolbarItem(placement: .topBarTrailing) {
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

    private var subtitle: String {
        let name = mailbox.accountID.flatMap { mailbox.account(for: $0)?.name } ?? "All Accounts"
        return mailbox.onlyUnread ? "Unread · \(name) · Sample" : "\(name) · Sample"
    }

    private var mailboxMenu: some View {
        Menu("Mailboxes", systemImage: "tray.2") {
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
