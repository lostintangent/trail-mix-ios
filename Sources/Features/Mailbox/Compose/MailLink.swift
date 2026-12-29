import Foundation
import Mailroom

/// A mailto link can prefill visible fields. It never chooses an account or submits a message.
struct MailLink: Identifiable {
    let id = UUID()
    let to: String
    let cc: String
    let subject: String
    let body: String

    enum Problem: Error { case invalid, blindCopies }

    init(_ url: URL) throws {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "mailto", parts.host == nil, parts.fragment == nil,
              let path = parts.percentEncodedPath.removingPercentEncoding else { throw Problem.invalid }

        var recipients = try Address.list(path)
        var copies: [Address] = []
        var subject: String?
        var body: String?
        for item in parts.percentEncodedQueryItems ?? [] {
            guard let name = item.name.removingPercentEncoding?.lowercased(),
                  let value = (item.value ?? "").removingPercentEncoding else { throw Problem.invalid }
            switch name {
            case "to": recipients += try Address.list(value)
            case "cc": copies += try Address.list(value)
            case "bcc":
                // Never expose a blind copy as a visible recipient or add a hidden destination.
                if !value.isEmpty { throw Problem.blindCopies }
            case "subject":
                guard subject == nil, value.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
                else { throw Problem.invalid }
                subject = value
            case "body":
                guard body == nil, !value.contains("\0") else { throw Problem.invalid }
                body = value.replacing("\r\n", with: "\n").replacing("\r", with: "\n")
            default: continue
            }
        }

        func completed(_ addresses: [Address]) -> String {
            // Show addresses, even if a link supplied a different display name.
            addresses.isEmpty ? "" : addresses.map(\.email).joined(separator: ", ") + ", "
        }
        to = completed(recipients)
        cc = completed(copies)
        self.subject = subject ?? ""
        self.body = body ?? ""
    }
}
