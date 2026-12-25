#if os(iOS)
import Mailroom
import SwiftUI

struct RecipientList: View {
    let mailbox: Mailbox
    let completion: RecipientCompletion
    let pick: (Address) -> Void
    @State private var people: [Address] = []
    @State private var listHeight: CGFloat = 264

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        ScrollView {
            VStack(spacing: 0) {
                ForEach(people, id: \.email) { person in
                    Button { pick(person) } label: {
                        HStack(spacing: 10) {
                            person.initials.font(.caption2).frame(width: 24, height: 24)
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
                        if person != people.last { Divider().padding(.leading, 46) }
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
        .task {
            do {
                try await Task.sleep(for: .milliseconds(120))
                let matches = try await mailbox.client.people(completion.query)
                try Task.checkCancellation()
                people = completion.suggestions(from: matches)
            } catch {
                if !Task.isCancelled && isSessionFailure(error) { mailbox.expire() }
            }
        }
    }
}
#endif
