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
    let forward: (Message, MessageBody) -> Void
    let resume: (Draft) -> Void
    let close: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var width
    @State private var messages: [Message] = []
    @State private var bodies: [MessageRef: MessageBody] = [:]
    @State private var expanded: Set<MessageRef> = []
    @State private var loading = true
    @State private var failed = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if let newest = messages.first {
                    Text(newest.subject.isEmpty ? "(No Subject)" : newest.subject)
                        .font(.headline).accessibilityAddTraits(.isHeader)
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
                            if let offer = bodies[message.id]?.unsubscribe, URL(string: offer)?.scheme == "https" {
                                UnsubscribeButton(mailbox: mailbox, message: message.id, offer: offer)
                            }
                            MessageContent(
                                client: client, message: message,
                                account: mailbox.accounts.first { $0.id == message.account },
                                expired: mailbox.expire, loaded: { bodies[message.id] = $0 })
                            if message.id != messages.first?.id {
                                HStack(spacing: 24) { responses(to: message) }
                                    .labelStyle(.iconOnly).controlSize(.large)
                                    .disabled(bodies[message.id] == nil)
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
        .toolbar {
            if let newest = messages.first {
                ToolbarItemGroup(placement: .bottomBar) {
                    responses(to: newest).disabled(bodies[newest.id] == nil)
                }
            }
            if let row = mailbox.items.first(where: { $0.id == id }), case .conversation(let summary) = row {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button(summary.flagged ? "Unflag" : "Flag", systemImage: summary.flagged ? "flag.fill" : "flag") {
                        mailbox.perform(.flagged(!summary.flagged), on: [row])
                    }
                    .tint(summary.flagged ? .yellow : .primary)
                    let folder = mailbox.scope.search.isEmpty ? mailbox.scope.folder : .inbox
                    Button(folder == .trash ? "Restore" : folder == .archive ? "Inbox" : "Archive",
                           systemImage: folder == .trash ? "arrow.uturn.backward" : folder == .archive ? "tray" : "archivebox") {
                        let action: MailAction = folder == .trash ? .restore : folder == .archive ? .inbox : .archive
                        move(row, with: action)
                    }
                    if folder != .trash {
                        Button("Trash", systemImage: "trash", role: .destructive) {
                            move(row, with: .trash)
                        }
                    }
                }
            }
        }
        .task(id: revision) { await load() }
        .refreshable { await load() }
    }

    private func move(_ row: InboxItem, with action: MailAction) {
        guard mailbox.perform(action, on: [row]) else { return }
        if width == .compact { dismiss() }
        close()
    }

    @ViewBuilder
    private func responses(to message: Message) -> some View {
        Button("Reply", systemImage: "arrowshape.turn.up.left") {
            compose(message, false, bodies[message.id]?.replyAddresses ?? [])
        }
        if message.to.count > 1 || !message.cc.isEmpty {
            Button("Reply All", systemImage: "arrowshape.turn.up.left.2") {
                compose(message, true, bodies[message.id]?.replyAddresses ?? [])
            }
        }
        Button("Forward", systemImage: "arrowshape.turn.up.right") {
            if let body = bodies[message.id] { forward(message, body) }
        }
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

private struct UnsubscribeButton: View {
    let mailbox: Mailbox
    let message: MessageRef
    let offer: String
    @State private var refusal: String?

    var body: some View {
        Group {
            if mailbox.unsubscribed.contains(offer) {
                Label("Unsubscribed", systemImage: "checkmark").foregroundStyle(.secondary)
            } else if mailbox.unsubscribing.contains(offer) {
                ProgressView("Unsubscribing…")
            } else {
                Button("Unsubscribe", systemImage: "envelope.badge.minus") {
                    guard mailbox.unsubscribing.insert(offer).inserted else { return }
                    Task {
                        defer { mailbox.unsubscribing.remove(offer) }
                        do {
                            try await mailbox.client.unsubscribe(message)
                            mailbox.unsubscribed.insert(offer)
                        } catch MailroomError.refused(let reason) {
                            refusal = reason
                        } catch {
                            if isSessionFailure(error) { mailbox.expire() }
                            else { refusal = "Check your connection and try again." }
                        }
                    }
                }
            }
        }
        .font(.subheadline.weight(.medium))
        .alert("Couldn’t Unsubscribe", isPresented: Binding(
            get: { refusal != nil }, set: { if !$0 { refusal = nil } }
        )) { Button("OK") {} } message: { Text(refusal ?? "") }
    }
}

private struct MessageContent: View {
    let client: MailroomClient
    let message: Message
    let account: Account?
    let expired: () -> Void
    let loaded: (MessageBody) -> Void
    @State private var content: MessageBody?
    @State private var failed = false

    var body: some View {
        Group {
            if let content {
                if let html = content.html, !html.isEmpty {
                    HTMLMessage(client: client, message: message, content: content, html: html,
                                allowed: account?.allowImagesFrom?.contains {
                                    $0.caseInsensitiveCompare(message.from.email) == .orderedSame
                                } == true, lightPaper: account?.lightPaperFrom?.contains {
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
            loaded(body)
        } catch {
            if isSessionFailure(error) { expired() }
            if !Task.isCancelled { failed = true }
        }
    }
}
#endif
