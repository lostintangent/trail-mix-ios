#if os(iOS)
import Mailroom
import SwiftUI

struct RecipientField: View {
    let title: String
    @Binding var text: String
    let mailbox: Mailbox
    let focused: Bool
    @State private var editing: RecipientCompletion?
    @State private var found: [Address] = []
    @State private var answered: RecipientCompletion?
    @ScaledMetric private var rowHeight = 64

    var body: some View {
        let current = focused && !mailbox.expired ? editing : nil
        HStack {
            Text(title).foregroundStyle(.secondary)
            TextField(title, text: $text, prompt: Text(""), axis: .vertical)
                .accessibilityLabel(title)
                .accessibilityIdentifier("recipient." + title)
                .textContentType(.emailAddress)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .lineLimit(1...3)
                .onChange(of: text) { previous, text in
                    editing = RecipientCompletion(text, replacing: previous)
                }
                .onChange(of: focused) { if !focused { editing = nil } }
        }
        .frame(minHeight: 46)
        .overlay(alignment: .bottom) {
            Color.clear.frame(height: 0).overlay(alignment: .top) {
                if let current, current == answered, !found.isEmpty {
                    choices(for: current)
                }
            }
        }
        .task(id: current) {
            guard let current else { answered = nil; found = []; return }
            do {
                try await Task.sleep(for: .milliseconds(120))
                let people = try await mailbox.client.people(current.query)
                try Task.checkCancellation()
                found = current.suggestions(from: people)
                answered = current
            } catch {
                if !Task.isCancelled && isSessionFailure(error) { mailbox.expire() }
            }
        }
    }

    private func choices(for current: RecipientCompletion) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(found, id: \.email) { person in
                    Button {
                        guard current == editing else { return }
                        editing = nil
                        text = current.picking(person)
                    } label: {
                        HStack(spacing: 12) {
                            Correspondent(address: person, client: nil, avatar: nil)
                            VStack(alignment: .leading, spacing: 2) {
                                if let name = person.name, !name.isEmpty {
                                    Text(name).font(.headline)
                                }
                                Text(person.email).font(.subheadline).foregroundStyle(.secondary)
                            }
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: rowHeight)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("recipientSuggestion")
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.never)
        .frame(height: min(220, rowHeight * CGFloat(found.count)))
        .background(.regularMaterial, in: .rect(cornerRadius: 18))
        .clipShape(.rect(cornerRadius: 18))
        .shadow(color: .black.opacity(0.13), radius: 10, y: 4)
    }
}
#endif
