#if os(iOS)
import Mailroom
import SwiftUI

struct RecipientList: View {
    let mailbox: Mailbox
    let completion: RecipientCompletion
    let pick: (Address) -> Void
    private var people: [Person] { completion.people }
    @State private var listHeight: CGFloat = 264

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        ScrollView {
            VStack(spacing: 0) {
                ForEach(people, id: \.email) { person in
                    Button { pick(person.address) } label: {
                        HStack(spacing: 10) {
                            Correspondent(address: person.address, client: mailbox.client, avatar: person.avatar, diameter: 24)
                                .font(.caption2)
                            VStack(alignment: .leading, spacing: 4) {
                                if let name = person.name, !name.isEmpty { Text(name).font(.headline) }
                                Text(person.email).font(.caption).foregroundStyle(.secondary)
                            }
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(minHeight: 44)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 12)
                        .contentShape(.rect)
                    }
                    .accessibilityIdentifier("recipientSuggestion")
                    .overlay(alignment: .bottom) {
                        if person.email != people.last?.email { Divider().padding(.leading, 46) }
                    }
                }
            }
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { listHeight = $0 }
        }
        .accessibilityIdentifier("recipientSuggestions")
        .buttonStyle(.plain)
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.never)
        .frame(maxWidth: 320, maxHeight: min(listHeight, 264))
        .clipShape(shape)
        .glassEffect(.regular, in: shape)
        .opacity(people.isEmpty ? 0 : 1)
        .allowsHitTesting(!people.isEmpty)
        // The Mailroom can finish finding a picture while the list is open.
        .task(id: mailbox.revision) {
            do {
                try await Task.sleep(for: .milliseconds(120))
                let matches = try await mailbox.client.people(completion.query)
                try Task.checkCancellation()
                completion.people = completion.suggestions(from: matches)
            } catch {
                if !Task.isCancelled && isSessionFailure(error) { mailbox.expire() }
            }
        }
    }
}
#endif
