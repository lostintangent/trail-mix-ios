import Foundation

public enum FlagChange: Encodable, Sendable {
    case seen(Bool)
    case flagged(Bool)

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .seen(let value): try container.encode(["seen": value])
        case .flagged(let value): try container.encode(["flagged": value])
        }
    }
}

/// An action on a repository row must never include mail that arrived after that row was shown.
struct BundleScope: Encodable {
    let bundle: String
    let through: String

    init(_ row: BundleSummary) {
        bundle = row.id
        through = row.date.ISO8601Format(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }
}

extension MessageRef {
    /// Each path segment is independent, even when an IMAP folder contains slashes.
    func partURL(origin: URL, id: String) throws -> URL {
        let fields = [account, path, String(uidValidity), String(uid), id]
        var url = origin.appending(path: "messages")
        for field in fields {
            guard !field.isEmpty, field != ".", field != ".." else { throw MailroomError.invalidCall }
            url.append(component: field)
        }
        return url
    }
}
