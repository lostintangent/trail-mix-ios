#if os(iOS)
import Mailroom
import SwiftUI

struct ConversationRow: View {
    let row: ConversationSummary
    let account: Account
    let marks: SearchMarks
    let showStamp: Bool
    let client: MailroomClient?
    var hasDraft = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private func line(_ text: String, preview: Bool = false) -> Text {
        if marks.isEmpty { return Text(text) }
        return Text(marks.marked(text, preview: preview)).accessibilityLabel(Text(text))
    }

    var body: some View {
        let contact = row.correspondent(for: account)
        let unread = row.unread > 0
        HStack(alignment: .top, spacing: 12) {
            if let contact, !typeSize.isAccessibilitySize {
                Correspondent(address: contact, stamp: showStamp ? account : nil, client: client, avatar: row.avatar)
                    .padding(.top, 2)
                    .overlay(alignment: .leading) {
                        if unread {
                            Circle().fill(.tint).frame(width: 9).offset(x: -15)
                        }
                    }
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    if unread && typeSize.isAccessibilitySize {
                        Image(systemName: "circle.fill").font(.caption2).foregroundStyle(.tint)
                    }
                    Text(contact?.displayName ?? account.name)
                        .font(.headline)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    Spacer(minLength: 2)
                    if row.flagged {
                        Image(systemName: "flag.fill").foregroundStyle(.yellow).font(.caption)
                    }
                    if row.hasAttachments {
                        Image(systemName: "paperclip").foregroundStyle(.secondary).font(.caption)
                    }
                    MailDate(date: row.date)
                }
                HStack(spacing: 5) {
                    if hasDraft {
                        Text("Draft").foregroundStyle(.red)
                    }
                    line(row.title)
                        .fontWeight(unread ? .medium : .regular)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    if row.count > 1 {
                        Text(row.count, format: .number)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                .font(.subheadline)
                line(row.preview, preview: true)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
        }
        .padding(.leading, typeSize.isAccessibilitySize ? 0 : 9)
        .padding(.vertical, 1)
        .accessibilityElement(children: .combine)
        .accessibilityValue([unread ? "Unread" : nil, row.flagged ? "Flagged" : nil, account.name].compactMap { $0 }.joined(separator: ", "))
    }
}
#endif
