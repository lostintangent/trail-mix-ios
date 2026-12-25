#if os(iOS)
import Mailroom
import SwiftUI

struct ConversationReader: View {
    let mailbox: Mailbox
    private var client: MailroomClient { mailbox.client }
    let id: String
    let revision: Int
    let reply: Draft?
    let compose: (Message, Bool, [Address]) -> Void
    let resume: (Draft) -> Void
    let close: () -> Void
    @State private var messages: [Message] = []
    @State private var replies: [MessageRef: [Address]] = [:]
    @State private var expanded: Set<MessageRef> = []
    @State private var loading = true
    @State private var failed = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if let newest = messages.first {
                    Text(newest.subject.isEmpty ? "(No Subject)" : newest.subject)
                        .font(.system(.largeTitle, design: .serif, weight: .bold))
                        .padding(.horizontal, 8).textSelection(.enabled)
                }
                if let reply {
                    Button("Continue Reply", systemImage: "pencil") { resume(reply) }
                        .padding(.horizontal, 8)
                }
                ForEach(messages) { message in
                    let open = message.id == messages.first?.id || expanded.contains(message.id)
                    VStack(alignment: .leading, spacing: 16) {
                        if message.id == messages.first?.id {
                            header(message, open: true)
                        } else {
                            Button {
                                withAnimation {
                                    if !expanded.insert(message.id).inserted { expanded.remove(message.id) }
                                }
                            } label: {
                                header(message, open: open)
                            }
                            .buttonStyle(.plain)
                        }
                        if open {
                            MessageContent(
                                client: client, message: message,
                                account: mailbox.accounts.first { $0.id == message.account },
                                expired: mailbox.expire, loaded: { replies[message.id] = $0 })
                            if message.id != messages.first?.id {
                                replyButtons(for: message)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
                    .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 22))
                }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
            .padding(.bottom)
        }
        .background(Color(.systemGroupedBackground))
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if messages.isEmpty {
                if loading { ProgressView() }
                else if failed {
                    ContentUnavailableView {
                        Label("Couldn’t Open Conversation", systemImage: "envelope")
                    } actions: {
                        Button("Try Again") { Task { await load() } }
                    }
                } else {
                    ContentUnavailableView("Conversation Unavailable", systemImage: "tray")
                }
            }
        }
        .safeAreaBar(edge: .bottom) {
            if let newest = messages.first {
                replyButtons(for: newest)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background {
                        let paper = Color(.systemGroupedBackground)
                        LinearGradient(colors: [paper.opacity(0), paper.opacity(0.94), paper],
                                       startPoint: .top, endPoint: .center)
                            .ignoresSafeArea(edges: .bottom)
                    }
            }
        }
        .toolbar {
            if let row = mailbox.items.first(where: { $0.id == id }), case .conversation(let summary) = row {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button(summary.flagged ? "Unflag" : "Flag", systemImage: summary.flagged ? "flag.fill" : "flag") {
                        Task { _ = await mailbox.perform(.flagged(!summary.flagged), on: [row]) }
                    }
                    .tint(summary.flagged ? .yellow : .primary)
                    let folder = mailbox.scope.search.isEmpty ? mailbox.scope.folder : .inbox
                    Button(folder == .trash ? "Restore" : folder == .archive ? "Inbox" : "Archive",
                           systemImage: folder == .trash ? "arrow.uturn.backward" : folder == .archive ? "tray" : "archivebox") {
                        let action: MailAction = folder == .trash ? .restore : folder == .archive ? .inbox : .archive
                        Task { if await mailbox.perform(action, on: [row]) { close() } }
                    }
                }
            }
        }
        .task(id: revision) { await load() }
        .refreshable { await load() }
    }

    private func replyButtons(for message: Message) -> some View {
        HStack(spacing: 12) {
            Button("Reply", systemImage: "arrowshape.turn.up.left.fill") { compose(message, false, replies[message.id] ?? []) }
                .buttonStyle(.glassProminent)
            if message.to.count > 1 || !message.cc.isEmpty {
                Button("Reply All", systemImage: "arrowshape.turn.up.left.2") { compose(message, true, replies[message.id] ?? []) }
                    .buttonStyle(.glass)
            }
        }
        .font(.headline)
        .controlSize(.large)
        .padding(.horizontal, 8)
        .disabled(replies[message.id] == nil)
    }

    private func load() async {
        do {
            let result = try await client.conversation(id)
            try Task.checkCancellation()
            // Saving a reply adds a copy to the conversation. It belongs in the composer.
            let drafts = Set(mailbox.folders.filter { $0.role == .drafts }.map(\.id))
            messages = result.filter { !drafts.contains(FolderRef(account: $0.account, path: $0.path)) }
                .sorted { $0.date > $1.date }
            failed = false
        } catch {
            if Task.isCancelled { return }
            if isSessionFailure(error) { mailbox.expire() }
            failed = true
        }
        loading = false
    }

    private func header(_ message: Message, open: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Correspondent(address: message.from, client: client, avatar: message.avatar)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(message.from.displayName).font(.headline).foregroundStyle(Color.primary)
                    Spacer()
                    MailDate(date: message.date)
                }
                if open {
                    Text(message.from.email)
                    if !message.to.isEmpty {
                        Text("To: \(message.to.map(\.displayName).joined(separator: ", "))")
                    }
                } else {
                    Text(message.preview).lineLimit(1)
                }
            }
            .font(.subheadline).foregroundStyle(.secondary)
        }
        .contentShape(.rect)
    }
}

private struct MessageContent: View {
    let client: MailroomClient
    let message: Message
    let account: Account?
    let expired: () -> Void
    let loaded: ([Address]) -> Void
    @State private var content: MessageBody?
    @State private var failed = false

    var body: some View {
        Group {
            if let content {
                if let html = content.html, !html.isEmpty {
                    HTMLMessage(client: client, message: message, content: content, html: html,
                                allowed: account?.allowImagesFrom?.contains {
                                    $0.caseInsensitiveCompare(message.from.email) == .orderedSame
                                } == true, expired: expired)
                } else if let text = content.text, !text.isEmpty {
                    MessageText(text: text)
                } else {
                    Text(message.preview).textSelection(.enabled)
                    Text("Only a preview is available for this message.").foregroundStyle(.secondary).font(.footnote)
                }
                ForEach(content.attachments) { file in
                    AttachmentButton(client: client, message: message.id, file: file, expired: expired)
                }
            } else if failed {
                Button("Reload Message", systemImage: "arrow.clockwise") { Task { await load() } }
            } else {
                ProgressView()
            }
        }
        .accessibilityIdentifier("connectedBody")
        .task(id: message.id) { await load() }
    }

    private func load() async {
        guard content == nil else { return }
        failed = false
        do {
            let body = try await client.body(message.id)
            try Task.checkCancellation()
            content = body
            loaded(body.replyAddresses)
        } catch {
            if isSessionFailure(error) { expired() }
            if !Task.isCancelled { failed = true }
        }
    }
}
#endif
