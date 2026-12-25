#if os(iOS)
import Mailroom
import QuickLook
import SwiftUI

struct Reader: View {
    let mailbox: Mailbox
    let thread: SampleConversation
    let reply: Draft?
    let compose: (Message, Bool) -> Void
    let resume: (Draft) -> Void
    let close: () -> Void
    @State private var expanded: Set<MessageRef> = []
    @State private var attachment: URL?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                Text(thread.summary.title)
                    .font(.system(.largeTitle, design: .serif, weight: .bold))
                    .padding(.horizontal, 8)
                    .padding(.bottom, 4)
                    .textSelection(.enabled)
                if let reply {
                    Button("Continue Reply", systemImage: "pencil") { resume(reply) }
                        .padding(.horizontal, 8)
                }
                ForEach(Array(thread.messages.enumerated()), id: \.element.id) { index, message in
                    let open = index == 0 || expanded.contains(message.id)
                    VStack(alignment: .leading, spacing: 18) {
                        if index == 0 {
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
                            if let text = thread.bodies[index].text {
                                MessageText(text: text)
                            }
                            ForEach(thread.bodies[index].attachments) { file in
                                if let url = Bundle.module.url(forResource: file.name, withExtension: nil) {
                                    Button {
                                        attachment = url
                                    } label: {
                                        Label(file.name, systemImage: file.type.hasPrefix("image/") ? "photo" : "doc")
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                            HStack {
                                Button("Reply", systemImage: "arrowshape.turn.up.left") { compose(message, false) }
                                Spacer()
                                if message.to.count > 1 || !message.cc.isEmpty {
                                    Button("Reply All", systemImage: "arrowshape.turn.up.left.2") { compose(message, true) }
                                }
                            }
                            .font(.subheadline.weight(.medium))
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
        .toolbar {
            ToolbarItem(placement: .principal) {
                if let account = mailbox.account(for: thread.summary.account) {
                    Label {
                        Text(account.name).font(.subheadline.weight(.medium))
                    } icon: {
                        Image(systemName: "circle.fill").font(.caption2).foregroundStyle(account.color)
                    }
                    .labelStyle(.titleAndIcon)
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                FlagButton(mailbox: mailbox, id: thread.id)
                    .tint(mailbox.flagged.contains(thread.id) ? .yellow : .primary)
                if mailbox.trashed.contains(thread.id) {
                    Button("Restore", systemImage: "arrow.uturn.backward") {
                        mailbox.restore([thread.id])
                        close()
                    }
                } else {
                    let archived = mailbox.archived.contains(thread.id)
                    Button(archived ? "Inbox" : "Archive", systemImage: archived ? "tray" : "archivebox") {
                        mailbox.archived.toggle(thread.id)
                        close()
                    }
                }
            }
        }
        .onAppear { mailbox.unread.remove(thread.id) }
        .quickLookPreview($attachment)
    }

    private func header(_ message: Message, open: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Correspondent(address: message.from)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(message.from.displayName).font(.headline)
                    Spacer()
                    MailDate(date: message.date.addingTimeInterval(mailbox.dateOffset))
                }
                if open {
                    Text("To: \(message.to.map(\.displayName).joined(separator: ", "))")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Text(message.preview).lineLimit(1).font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .contentShape(.rect)
    }
}

private struct MessageText: View {
    let text: String
    @State private var quoted = false

    var body: some View {
        if let marker = text.firstMatch(of: /\n\nOn [^\n]+ wrote:\n>/) {
            Text(String(text[..<marker.range.lowerBound])).textSelection(.enabled)
            DisclosureGroup("Quoted Message", isExpanded: $quoted) {
                Text(String(text[marker.range.lowerBound...]).trimmingCharacters(in: .whitespacesAndNewlines))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            .font(.subheadline)
        } else {
            Text(text).textSelection(.enabled)
        }
    }
}
#endif
