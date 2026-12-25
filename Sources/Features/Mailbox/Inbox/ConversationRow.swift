#if os(iOS)
import Mailroom
import SwiftUI

struct ConversationRow: View {
    let row: ConversationSummary
    let account: Account
    let unread: Bool
    let flagged: Bool
    let showStamp: Bool
    var dateOffset: TimeInterval = 0
    var hasDraft = false
    var samplePictures = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let contact = row.correspondent(for: account)
        HStack(alignment: .top, spacing: 12) {
            if let contact, !typeSize.isAccessibilitySize {
                Correspondent(address: contact, stamp: showStamp ? account : nil, samplePictures: samplePictures)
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
                    if flagged {
                        Image(systemName: "flag.fill").foregroundStyle(.yellow).font(.caption)
                    }
                    if row.hasAttachments {
                        Image(systemName: "paperclip").foregroundStyle(.secondary).font(.caption)
                    }
                    MailDate(date: row.date.addingTimeInterval(dateOffset))
                }
                HStack(spacing: 5) {
                    if hasDraft {
                        Text("Draft").foregroundStyle(.red)
                    }
                    Text(row.title)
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
                Text(row.preview)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
        }
        .padding(.leading, typeSize.isAccessibilitySize ? 0 : 9)
        .padding(.vertical, 1)
        .accessibilityElement(children: .combine)
        .accessibilityValue([unread ? "Unread" : nil, flagged ? "Flagged" : nil, account.name].compactMap { $0 }.joined(separator: ", "))
    }
}
#endif
