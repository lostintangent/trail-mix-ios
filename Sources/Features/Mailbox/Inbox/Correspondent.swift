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
    var samplePictures = true
    @ScaledMetric private var diameter = 44

    private var portrait: String? {
        switch address.email {
        case "ada@example.com": "Ada"
        case "sofia@example.com": "Sofia"
        case "billing@fieldnote.example.com": "Fieldnote"
        case let email where email.hasSuffix("@kernelweekly.example.com"): "Kernel"
        default: nil
        }
    }

    private var initials: String {
        let names = address.displayName.split(separator: " ")
        return [names.first, names.count > 1 ? names.last : nil]
            .compactMap { $0?.prefix(1) }.joined().uppercased()
    }

    var body: some View {
        Group {
            if samplePictures, let portrait {
                Image(portrait, bundle: .module)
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
