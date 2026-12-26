import Foundation
import Mailroom
import Observation

/// The unfinished address at the caret. Other addresses, including invalid ones, stay editable.
@Observable
final class RecipientCompletion: Identifiable {
    let query: String
    var people: [Person] = []
    private let before: String
    private let after: String
    private let existing: Set<String>

    /// Locate the edit without writing a selection back into the field during fast typing.
    convenience init?(_ text: String, replacing previous: String) {
        let unchanged = zip(text.reversed(), previous.reversed()).prefix { $0 == $1 }.count
        self.init(text, at: text.index(text.endIndex, offsetBy: -unchanged))
    }

    init?(_ text: String, at caret: String.Index? = nil) {
        let caret = caret ?? text.endIndex
        guard let fields = try? Address.fields(in: text),
              let part = fields.first(where: { $0.startIndex <= caret && caret <= $0.endIndex }) else { return nil }
        query = part.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.contains(where: { $0.isLetter || $0.isNumber }),
              !query.contains("<"), !query.contains(">") else { return nil }
        before = String(text[..<part.startIndex]) + part.prefix(while: \.isWhitespace)
        after = String(text[part.endIndex...])
        existing = Set(fields.compactMap { field in
            guard field.startIndex != part.startIndex else { return nil }
            return try? Address(parsing: field).email.lowercased()
        })
    }

    /// Mailroom matches and ranks people. Only the composer knows what's already in this field.
    func suggestions(from people: [Person]) -> [Person] {
        people.filter { person in
            let email = person.email
            return email.caseInsensitiveCompare(query) != .orderedSame &&
                !existing.contains(email.lowercased()) &&
                (try? Address.list(email)) == [Address(email: email)]
        }
    }

    func picking(_ person: Address) -> String {
        var address = person.email
        if let name = person.name, !name.isEmpty {
            let display = name.contains(where: { ",;".contains($0) }) ? "\"\(name)\"" : name
            let formatted = "\(display) <\(person.email)>"
            if (try? Address.list(formatted)) == [person] { address = formatted }
        }
        return before + address + (after.isEmpty ? ", " : after)
    }
}

/// A view of the draft string. Keep unfinished or malformed addresses editable.
struct RecipientLine {
    struct Pill {
        let address: Address
        let range: Range<String.Index>
    }

    private(set) var pills: [Pill] = []
    let prefix: Substring
    let entry: Substring

    init(_ text: String) {
        let fields = (try? Address.fields(in: text, allowingUnfinishedLast: true)) ?? []
        var start = text.startIndex
        for (part, next) in zip(fields, fields.dropFirst()) {
            guard let address = try? Address(parsing: part) else { break }
            let end = next.drop(while: \.isWhitespace).startIndex
            pills.append(Pill(address: address, range: start..<end))
            start = end
        }
        prefix = text[..<start]
        entry = text[start...]
    }
}
