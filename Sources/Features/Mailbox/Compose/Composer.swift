#if os(iOS)
import Mailroom
import SwiftData
import SwiftUI

struct Composer: View {
    let draft: Draft
    let accounts: [Account]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus: Field?
    @State private var showsCopies = false
    @State private var failed = false
    @State private var confirming = false

    private enum Field { case to, cc, message }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                if let account = accounts.first(where: { $0.id == draft.account }) {
                    HStack {
                        Text("From").foregroundStyle(.secondary)
                        if draft.parent == nil {
                            Menu {
                                Picker("From", selection: binding(\.account)) {
                                    ForEach(accounts) { account in Text(account.address).tag(account.id) }
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Text(account.address).lineLimit(1).truncationMode(.middle)
                                    Image(systemName: "chevron.down").font(.caption)
                                }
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
                    recipients("To", value: binding(\.to)).focused($focus, equals: .to)
                    if !showsCopies && draft.cc.isEmpty {
                        Button("Cc") {
                            showsCopies = true
                            focus = .cc
                        }
                        .accessibilityLabel("Add Cc")
                    }
                }
                Divider()
                if showsCopies || !draft.cc.isEmpty {
                    recipients("Cc", value: binding(\.cc)).focused($focus, equals: .cc)
                    Divider()
                }
                TextField("Subject", text: binding(\.subject), axis: .vertical)
                    .font(.headline)
                    .lineLimit(1...2)
                    .padding(.vertical, 13)
                Divider()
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
            }
            .padding(.horizontal, 20)
            .navigationTitle(draft.parent == nil ? "New Message" : "Reply")
            .navigationSubtitle(failed ? "Not Saved" : "Sample · On My iPhone")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") {
                        if draft.modelContext == nil { dismiss() } else { confirming = true }
                    }
                    .confirmationDialog("Keep this draft?", isPresented: $confirming) {
                        Button("Save Draft") { finish() }
                        Button("Delete Draft", role: .destructive) {
                            context.delete(draft)
                            do {
                                try context.save()
                                dismiss()
                            } catch {
                                context.rollback()
                                failed = true
                            }
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save Draft", systemImage: "checkmark") { finish() }
                        .accessibilityIdentifier("saveDraft")
                }
            }
            .interactiveDismissDisabled(failed)
            .onAppear {
                if !draft.cc.isEmpty { showsCopies = true }
                focus = draft.to.isEmpty ? .to : .message
            }
        }
    }

    private func recipients(_ title: String, value: Binding<String>) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            TextField(title, text: value, prompt: Text(""), axis: .vertical)
                .textContentType(.emailAddress)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .lineLimit(1...3)
        }
        .frame(minHeight: 46)

    }

    private func binding(_ key: ReferenceWritableKeyPath<Draft, String>) -> Binding<String> {
        Binding {
            draft[keyPath: key]
        } set: { value in
            guard draft[keyPath: key] != value else { return }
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

    private func finish() {
        if failed { save() }
        if !failed { dismiss() }
    }
}

struct DraftList: View {
    let drafts: [Draft]
    let open: (Draft) -> Void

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
        }
        .listStyle(.plain)
        .navigationTitle("Drafts")
        .overlay {
            if drafts.isEmpty { ContentUnavailableView("No Drafts", systemImage: "doc") }
        }
    }
}
#endif
