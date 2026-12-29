#if os(iOS)
import Mailroom
import SwiftUI

extension Account {
    var color: Color {
        switch stamp {
        case "vermilion": .red
        case "teal": .teal
        case "violet": .purple
        case "amber": .orange
        case "green": .green
        default: .gray
        }
    }
}

extension Address {
    var initials: some View {
        let names = displayName.split(separator: " ")
        let letters = [names.first, names.count > 1 ? names.last : nil]
            .compactMap { $0?.prefix(1) }.joined().uppercased()
        return Circle().fill(Color.gray.gradient)
            .overlay { Text(letters).fontWeight(.medium).foregroundStyle(.white) }
            .accessibilityHidden(true)
    }
}

struct Correspondent: View {
    let address: Address
    var stamp: Account?
    let client: MailroomClient?
    let avatar: String?
    @Environment(AvatarStore.self) private var store
    @State private var portrait: (key: String, image: UIImage)?
    @ScaledMetric var diameter: CGFloat = 44

    private var picture: UIImage? {
        guard let avatar else { return nil }
        if let portrait, portrait.key == avatar { return portrait.image }
        return store.cached(avatar)
    }

    var body: some View {
        Group {
            if let picture {
                Image(uiImage: picture)
                    .resizable()
                    .scaledToFill()
                    // Some site icons draw their mark with transparent space.
                    .background(.white)
            } else {
                address.initials
            }
        }
        .frame(width: diameter, height: diameter)
        .clipShape(.circle)
        .overlay(alignment: .bottomTrailing) {
            if let stamp {
                Circle()
                    .fill(stamp.color)
                    .stroke(.background, lineWidth: 2)
                    .frame(width: diameter * 0.29, height: diameter * 0.29)
            }
        }
        .accessibilityHidden(true)
        .task(id: client == nil ? nil : avatar) {
            guard let avatar, let client, let image = await store.picture(for: avatar, client: client),
                  !Task.isCancelled else { return }
            portrait = (avatar, image)
        }
    }
}

struct AttachmentIndicator: View {
    var body: some View {
        Image(systemName: "paperclip")
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityLabel("Has attachments")
    }
}

struct MailDate: View {
    let date: Date

    var body: some View {
        Group {
            if Calendar.current.isDateInToday(date) {
                Text(date, style: .time)
            } else if Calendar.current.isDateInYesterday(date) {
                Text("Yesterday")
            } else {
                Text(date, format: .dateTime.month(.abbreviated).day())
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}
#endif
