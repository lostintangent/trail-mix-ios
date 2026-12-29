#if os(iOS)
import Mailroom
import SwiftUI

struct ConversationReader: View {
    let mailbox: Mailbox
    private var client: MailroomClient { mailbox.client }
    let id: String
    let reply: Draft?
    let compose: (Message, Bool, [Address]) -> Void
    let forward: (Message, MessageBody) -> Void
    let resume: (Draft) -> Void
    let close: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var width
    @State private var messages: [Message] = []
    @State private var replyPreview: ReplyPreview?
    @State private var bodies: [MessageRef: MessageBody] = [:]
    @State private var expanded: Set<MessageRef> = []
    @State private var loadState = MailLoad.loading

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if let newest = messages.first {
                    Text(newest.subject.isEmpty ? "(No Subject)" : newest.subject)
                        .font(.headline).accessibilityAddTraits(.isHeader)
                        .padding(.horizontal, 8).textSelection(.enabled)
                }
                if let reply {
                    Button("Continue Reply", systemImage: "pencil") {
                        reply.replyPreview = replyPreview
                        resume(reply)
                    }
                    .padding(.horizontal, 8)
                }
                ForEach(messages) { message in
                    let newest = message.id == messages.first?.id
                    let open = newest || expanded.contains(message.id)
                    VStack(alignment: .leading, spacing: 16) {
                        if newest {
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
                            MessageContent(mailbox: mailbox, message: message, content: $bodies[message.id])
                            if !newest {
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
                if loadState == .loading { ProgressView() }
                else if loadState == .failed {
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
            if let row = mailbox.store.readerItem, row.id == id, case .conversation(let summary) = row {
                ToolbarItemGroup(placement: .primaryAction) {
                    let flag = MailAction.mark(.flagged(!summary.flagged))
                    Button(flag.label.title, systemImage: summary.flagged ? "flag.fill" : "flag") {
                        mailbox.perform(flag, on: [row])
                    }
                    .tint(summary.flagged ? .yellow : .primary)
                    let folder = mailbox.scope.actionFolder
                    let moveAction = folder.moveAction
                    Button(moveAction.label.title, systemImage: moveAction.label.symbol) { move(row, with: moveAction) }
                    if folder != .trash {
                        Button("Trash", systemImage: "trash", role: .destructive) {
                            move(row, with: .trash)
                        }
                    }
                }
            }
        }
        .task(id: mailbox.revision) { await load() }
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
            let result = try await mailbox.conversation(id)
            try Task.checkCancellation()
            // Saving a reply adds a copy to the conversation. It belongs in the composer.
            messages = result.reversed().filter { !$0.flags.draft }
            if let last = result.last, last.flags.draft, let previous = messages.first {
                replyPreview = ReplyPreview(draft: last, previous: previous, count: result.count)
            } else {
                replyPreview = nil
            }
            loadState = .ready
        } catch {
            if Task.isCancelled { return }
            if isSessionFailure(error) { mailbox.expire() }
            loadState = .failed
        }
    }

    private func header(_ message: Message, open: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Correspondent(address: message.from, client: client, avatar: message.avatar)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(message.from.displayName).font(.headline).foregroundStyle(Color.primary)
                    Spacer(minLength: 2)
                    if message.hasAttachments { AttachmentIndicator() }
                    MailDate(date: message.date)
                        .fixedSize()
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
            switch mailbox.unsubscribe[offer] {
            case .done: Label("Unsubscribed", systemImage: "checkmark").foregroundStyle(.secondary)
            case .pending: ProgressView("Unsubscribing…")
            case nil:
                Button {
                    guard mailbox.unsubscribe[offer] == nil else { return }
                    mailbox.unsubscribe[offer] = .pending
                    Task {
                        do {
                            try await mailbox.client.unsubscribe(message)
                            mailbox.unsubscribe[offer] = .done
                        } catch {
                            mailbox.unsubscribe[offer] = nil
                            if isSessionFailure(error) { mailbox.expire() }
                            else if case MailroomError.refused(let reason) = error { refusal = reason }
                            else { refusal = "Check your connection and try again." }
                        }
                    }
                } label: {
                    Label("Unsubscribe", systemImage: "envelope.badge.minus").foregroundStyle(Color.primary)
                }
                .buttonStyle(.bordered)
            }
        }
        .alert("Couldn’t Unsubscribe", isPresented: Binding(
            get: { refusal != nil }, set: { if !$0 { refusal = nil } }
        )) { Button("OK") {} } message: { Text(refusal ?? "") }
    }
}

private struct MessageContent: View {
    let mailbox: Mailbox
    let message: Message
    @Binding var content: MessageBody?
    @State private var failed = false

    var body: some View {
        Group {
            if let content {
                if let offer = content.unsubscribe, URL(string: offer)?.scheme == "https" {
                    UnsubscribeButton(mailbox: mailbox, message: message.id, offer: offer)
                }
                if let html = content.html, !html.isEmpty {
                    let account = mailbox.accounts.first { $0.id == message.account }
                    HTMLMessage(mailbox: mailbox, message: message, content: content, html: html,
                                allowed: listed(in: account?.allowImagesFrom),
                                lightPaper: listed(in: account?.lightPaperFrom))
                } else if let text = content.text, !text.isEmpty {
                    MessageText(text: text)
                } else {
                    Text(message.preview).textSelection(.enabled)
                    Text("Only a preview is available for this message.").foregroundStyle(.secondary).font(.footnote)
                }
                ForEach(content.files) { file in
                    AttachmentButton(client: mailbox.client, message: message.id, file: file, expired: mailbox.expire)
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

    private func listed(in senders: [String]?) -> Bool {
        senders?.contains { $0.caseInsensitiveCompare(message.from.email) == .orderedSame } == true
    }

    private func load() async {
        guard content == nil else { return }
        failed = false
        do {
            let body = try await mailbox.client.body(message.id)
            try Task.checkCancellation()
            content = body
        } catch {
            if isSessionFailure(error) { mailbox.expire() }
            if !Task.isCancelled { failed = true }
        }
    }
}
#endif
