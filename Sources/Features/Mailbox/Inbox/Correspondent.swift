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

struct Correspondent: View {
    let address: Address
    var stamp: Account?
    let client: MailroomClient?
    let avatar: String?
    @Environment(AvatarStore.self) private var store
    @State private var portrait: UIImage?
    @ScaledMetric private var diameter = 44

    private var initials: String {
        let names = address.displayName.split(separator: " ")
        return [names.first, names.count > 1 ? names.last : nil]
            .compactMap { $0?.prefix(1) }.joined().uppercased()
    }

    var body: some View {
        Group {
            if let portrait {
                Image(uiImage: portrait)
                    .resizable()
                    .scaledToFill()
                    .background(.quaternary)
            } else {
                Circle()
                    .fill(Color.gray.gradient)
                    .overlay {
                        Text(initials)
                            .font(.body.weight(.medium))
                            .foregroundStyle(.white)
                    }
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
