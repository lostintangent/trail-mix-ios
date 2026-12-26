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
    @State private var portrait: UIImage?
    @ScaledMetric var diameter: CGFloat = 44

    var body: some View {
        Group {
            if let portrait {
                Image(uiImage: portrait)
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
            portrait = nil
            guard let avatar, let client else { return }
            let picture = await store.picture(for: avatar, client: client)
            if !Task.isCancelled { portrait = picture }
        }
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
