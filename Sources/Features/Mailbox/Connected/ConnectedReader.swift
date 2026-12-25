#if os(iOS)
import Mailroom
import SwiftUI

struct ConnectedReader: View {
    let client: MailroomClient
    let id: String
    let revision: Int
    let expired: () -> Void
    @State private var messages: [Message] = []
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
                            ConnectedBody(client: client, message: message, expired: expired)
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
        .task(id: revision) { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        do {
            let result = try await client.conversation(id)
            try Task.checkCancellation()
            messages = result.sorted { $0.date > $1.date }
            failed = false
        } catch {
            if Task.isCancelled { return }
            if isSessionFailure(error) { expired() }
            failed = true
        }
        loading = false
    }

    private func header(_ message: Message, open: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Correspondent(address: message.from, samplePictures: !client.isPersonal)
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

private struct ConnectedBody: View {
    let client: MailroomClient
    let message: Message
    let expired: () -> Void
    @State private var content: MessageBody?
    @State private var failed = false

    var body: some View {
        Group {
            if let content {
                if let text = content.text, !text.isEmpty {
                    MessageText(text: text)
                } else {
                    Text(message.preview).textSelection(.enabled)
                    Text("Only a preview is available for this message.").foregroundStyle(.secondary).font(.footnote)
                }
                ForEach(content.attachments) { file in
                    Label(file.name, systemImage: "paperclip").foregroundStyle(.secondary)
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
            content = try await client.body(message.id)
        } catch {
            if isSessionFailure(error) { expired() }
            if !Task.isCancelled { failed = true }
        }
    }
}
#endif
