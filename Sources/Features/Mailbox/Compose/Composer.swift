#if os(iOS)
import Mailroom
import SwiftData
import SwiftUI

private struct RecipientPills: View {
    let title: String
    let recipients: [RecipientLine.Pill]
    @Binding var text: String

    var body: some View {
        let pills = HStack(spacing: 4) {
            ForEach(recipients, id: \.range.lowerBound) { pill in
                Button {
                    text.removeSubrange(pill.range)
                } label: {
                    HStack(spacing: 5) {
                        Text(pill.address.displayName)
                            .lineLimit(1)
                            .minimumScaleFactor(0.9)
                            .truncationMode(.middle)
                        Image(systemName: "xmark").font(.caption2.bold())
                    }
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .foregroundStyle(Color.primary)
                    .background(Color(.tertiarySystemFill), in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .accessibilityLabel("Remove \(pill.address.displayName)")
                .accessibilityValue(pill.address.email)
                .accessibilityIdentifier("recipientPill." + title)
            }
        }
        if recipients.count <= 2 {
            pills
        } else {
            ScrollView(.horizontal) { pills }
                .scrollIndicators(.hidden)
                .defaultScrollAnchor(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct Composer: View {
    let draft: Draft
    let mailbox: Mailbox
    private var accounts: [Account] { mailbox.accounts }
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus: Field?
    @State private var completion: RecipientCompletion?
    @State private var showsCopies = false
    @State private var failed = false
    @State private var connecting = false
    @State private var issue: String?
    @State private var confirmBlankSubject = false

    private enum Field { case to, cc, subject, message }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                if let account = accounts.first(where: { $0.id == draft.account }) {
                    HStack {
                        Text("From").foregroundStyle(.secondary)
                        if draft.parent == nil && draft.forward == nil && draft.reference == nil {
                            Menu {
                                Picker("From", selection: binding(\.account)) {
                                    ForEach(accounts) { account in Text(account.address).tag(account.id) }
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Text(account.address).lineLimit(1).truncationMode(.middle)
                                    Image(systemName: "chevron.down").font(.caption)
                                }
                                .foregroundStyle(Color.primary)
                            }
                        } else {
                            Text(account.address).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer(minLength: 0)
                        Circle().fill(account.color).frame(width: 10, height: 10)
                    }
                    .frame(minHeight: 46)
                    Divider()
                }
                HStack {
                    recipients("To", in: .to, text: binding(\.to))
                    if !showsCopies && draft.cc.isEmpty {
                        Button {
                            showsCopies = true
                            focus = .cc
                        } label: {
                            Text("Cc").foregroundStyle(Color.primary).frame(minWidth: 24)
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                        .fixedSize()
                        .accessibilityLabel("Add Cc")
                    }
                }
                Divider()
                VStack(spacing: 0) {
                    if showsCopies || !draft.cc.isEmpty {
                        recipients("Cc", in: .cc, text: binding(\.cc))
                        Divider()
                    }
                    editor.overlay(alignment: .topLeading) { suggestions(for: .cc, text: binding(\.cc)) }
                }
                .overlay(alignment: .topLeading) { suggestions(for: .to, text: binding(\.to)) }
            }
            .onChange(of: focus) { completion = nil }
            .padding(.horizontal, 20)
            .navigationTitle(draft.forward != nil ? "Forward" : draft.parent == nil ? "New Message" : "Reply")
            .navigationSubtitle(failed ? "Not Saved" : connecting ? "Connecting…" : "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if draft.hasBody {
                        Menu("Close", systemImage: "xmark") {
                            Button("Save Draft", systemImage: "doc") { submit(sending: false) }
                                .accessibilityIdentifier("saveDraft")
                            Button("Delete Draft", systemImage: "trash", role: .destructive, action: discard)
                        }
                        .menuIndicator(.hidden)
                    } else {
                        Button("Close", systemImage: "xmark", action: discard)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send", systemImage: "arrow.up") {
                        if draft.subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            confirmBlankSubject = true
                        } else {
                            submit(sending: true)
                        }
                    }
                    .buttonStyle(.glassProminent)
                    .accessibilityIdentifier("sendMessage")
                    .disabled(draft.to.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .confirmationDialog("Send without a subject?", isPresented: $confirmBlankSubject, titleVisibility: .visible) {
                        Button("Send Anyway") { submit(sending: true) }
                    }
                }
            }
            .disabled(connecting)
            .interactiveDismissDisabled(failed || connecting)
            .onAppear {
                if !draft.cc.isEmpty { showsCopies = true }
                focus = draft.to.isEmpty ? .to : .message
            }
        }
    }

    private func recipients(_ title: String, in field: Field, text: Binding<String>) -> some View {
        let line = RecipientLine(text.wrappedValue)
        return HStack(spacing: 6) {
            Text(title).foregroundStyle(.secondary).fixedSize()
            if !line.pills.isEmpty {
                RecipientPills(title: title, recipients: line.pills, text: text)
                    .layoutPriority(1)
            }
            ComposeField(title: title, text: text, deleteRecipient: {
                if let last = RecipientLine(text.wrappedValue).pills.last {
                    text.wrappedValue.removeSubrange(last.range)
                }
            }) {
                if let completion, let first = completion.people.first, !mailbox.expired {
                    pick(first.address, from: completion, in: text)
                } else {
                    focus = field == .to && showsCopies ? .cc : .subject
                }
            }
            .frame(minWidth: 48, maxWidth: .infinity)
            .focused($focus, equals: field)
            .accessibilityIdentifier("recipient." + title)
            .onChange(of: text.wrappedValue) { previous, text in
                if focus == field { completion = RecipientCompletion(text, replacing: previous) }
            }
        }
        .frame(minHeight: 46)
    }

    private func pick(_ person: Address, from completion: RecipientCompletion, in text: Binding<String>) {
        guard completion === self.completion else { return }
        self.completion = nil
        text.wrappedValue = completion.picking(person)
    }

    @ViewBuilder
    private func suggestions(for field: Field, text: Binding<String>) -> some View {
        if focus == field, let completion, !mailbox.expired {
            RecipientList(mailbox: mailbox, completion: completion) { person in
                pick(person, from: completion, in: text)
            }
            .id(completion.id)
            .padding(.vertical, 6)
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 0) {
            ComposeField(title: "Subject", text: binding(\.subject)) { focus = .message }
                .focused($focus, equals: .subject)
                .accessibilityIdentifier("subjectField")
                .padding(.vertical, 13)
            Divider()
            if let issue = issue ?? draft.problem {
                Text(issue).font(.callout).foregroundStyle(.red).padding(.top)
            }
            if failed {
                Label("Couldn’t save this draft. Keep it open and try again.", systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.red).padding(.top)
            }
            TextEditor(text: binding(\.markdown))
                .accessibilityLabel("Message")
                .accessibilityIdentifier("messageBody")
                .focused($focus, equals: .message)
                .padding(.horizontal, -5)
                .padding(.top, 5)
            if let original = draft.forward {
                forwardedMessage(original)
            }
        }
    }

    private func forwardedMessage(_ original: Forward) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            HStack {
                Label(original.from, systemImage: "arrowshape.turn.up.right")
                    .fontWeight(.medium)
                Spacer()
                MailDate(date: original.date)
            }
            Text(original.subject).foregroundStyle(.secondary)
            if !original.files.isEmpty {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(original.files) { file in
                            Button {
                                draft.forward?.files.removeAll { $0.id == file.id }
                                save()
                            } label: {
                                Label(file.name, systemImage: "xmark.circle.fill")
                                    .foregroundStyle(Color.primary)
                            }
                            .accessibilityLabel("Remove \(file.name)")
                            .buttonStyle(.bordered)
                        }
                    }
                }
            }
        }
        .lineLimit(1)
        .font(.subheadline)
        .padding(.bottom, 8)
    }

    private func binding(_ key: ReferenceWritableKeyPath<Draft, String>) -> Binding<String> {
        Binding {
            draft[keyPath: key]
        } set: { value in
            guard draft[keyPath: key] != value else { return }
            issue = nil
            draft.problem = nil
            draft[keyPath: key] = value
            save()
        }
    }

    private func save() {
        do {
            try draft.save(in: context)
            failed = false
        } catch {
            failed = true
        }
    }

    private func discard() {
        do {
            try draft.discard()
            dismiss()
        } catch {
            issue = "Couldn’t delete the draft. Try again."
        }
    }

    private func submit(sending: Bool) {
        guard !connecting, draft.handoff == nil else { return }
        let pressedAt = Date.now
        let input: DraftInput
        do {
            input = try draft.input(forSending: sending)
        } catch Draft.Problem.recipient {
            focus = .to
            issue = "Check the To addresses. Separate recipients with commas."
            return
        } catch Draft.Problem.copies {
            focus = .cc
            issue = "Check the Cc addresses. Separate recipients with commas."
            return
        } catch {
            issue = "Check the sending account."
            return
        }
        save()
        guard !failed else { return }
        guard draft.belongs(to: mailbox.client), !mailbox.expired,
              accounts.contains(where: { $0.id == draft.account }) else {
            issue = "Sign in to the original mailbox to continue. Your draft is saved on this iPhone."
            return
        }
        if !sending {
            do {
                mailbox.newSaves.insert(try draft.beginSave(input))
                dismiss()
            } catch { failed = true }
            return
        }
        connecting = true
        focus = nil
        issue = nil
        let background = BackgroundTime()
        Task {
            defer {
                background.end()
                connecting = false
            }
            // No offline queue. Confirm the live Mailroom before recording the request.
            do {
                try await mailbox.client.verifyIdentity()
                guard !mailbox.expired else { throw MailroomError.sessionChanged }
            } catch {
                if isSessionFailure(error) {
                    mailbox.expire()
                    issue = "Sign in again to send. Your draft is saved on this iPhone."
                } else {
                    issue = "Couldn’t connect. Your draft is saved. Tap Send again when you’re online."
                }
                return
            }
            guard Date.now.timeIntervalSince(pressedAt) < 10 else {
                issue = "Connecting took too long. The message wasn’t sent. Tap Send to try again."
                return
            }
            do {
                try draft.beginSend(input, pressedAt: pressedAt)
                dismiss()
            } catch { failed = true }
        }
    }
}

struct DraftList: View {
    let drafts: [Draft]
    let open: (Draft) -> Void
    let discard: (Draft) -> Void

    var body: some View {
        List(drafts) { draft in
            Button { open(draft) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(draft.to.isEmpty ? "No Recipient" : draft.to).font(.headline).lineLimit(1)
                        Spacer()
                        MailDate(date: draft.modifiedAt)
                    }
                    Text(draft.subject.isEmpty ? "(No Subject)" : draft.subject).lineLimit(1)
                    Text(draft.markdown).foregroundStyle(.secondary).lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .swipeActions { deleteButton(draft).labelStyle(.iconOnly) }
            .contextMenu { deleteButton(draft) }
        }
        .listStyle(.plain)
        .navigationTitle("Drafts")
        .overlay {
            if drafts.isEmpty { ContentUnavailableView("No Drafts", systemImage: "doc") }
        }
    }

    private func deleteButton(_ draft: Draft) -> some View {
        Button("Delete Draft", systemImage: "trash", role: .destructive) { discard(draft) }
    }
}
#endif
