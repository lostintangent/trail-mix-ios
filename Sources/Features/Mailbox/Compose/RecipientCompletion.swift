import Foundation
import Mailroom

/// The unfinished address at the caret. Other addresses, including invalid ones, stay editable.
struct RecipientCompletion: Equatable {
    let query: String
    private let before: String
    private let after: String
    private let existing: Set<String>

    /// Locate the edit without writing a selection back into the field during fast typing.
    init?(_ text: String, replacing previous: String) {
        let unchanged = zip(text.reversed(), previous.reversed()).prefix { $0 == $1 }.count
        self.init(text, at: text.index(text.endIndex, offsetBy: -unchanged))
    }

    init?(_ text: String, at caret: String.Index? = nil) {
        let caret = caret ?? text.endIndex
        var start = text.startIndex
        var end = text.endIndex
        var quoted = false
        var angled = false
        var escaped = false
        for index in text.indices {
            let c = text[index]
            if escaped { escaped = false }
            else if quoted && c == "\\" { escaped = true }
            else if c == "\"" && !angled { quoted.toggle() }
            else if !quoted && c == "<" { angled = true }
            else if !quoted && c == ">" { angled = false }
            else if !quoted && !angled && (c == "," || c == ";" || c.isNewline) {
                if index >= caret { end = index; break }
                start = text.index(after: index)
            }
        }
        let part = text[start..<end]
        query = part.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.contains(where: { $0.isLetter || $0.isNumber }),
              !query.contains("<"), !query.contains(">") else { return nil }
        before = String(text[..<start]) + part.prefix(while: \.isWhitespace)
        after = String(text[end...])
        let previous = (try? Address.list(String(text[..<start]))) ?? []
        let following = (try? Address.list(String(after.dropFirst()))) ?? []
        existing = Set((previous + following).map { $0.email.lowercased() })
    }

    /// Keep Mailroom order. A completion must insert exactly the one address the person picked.
    func suggestions(from people: [Address]) -> [Address] {
        var used = existing
        return people.filter { person in
            let email = person.email
            return email.caseInsensitiveCompare(query) != .orderedSame &&
                (try? Address.list(email)) == [Address(email: email)] &&
                used.insert(email.lowercased()).inserted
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
