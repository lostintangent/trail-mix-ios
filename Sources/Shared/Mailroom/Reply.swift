import Foundation

extension Message {
    public var replySubject: String {
        if subject.starts(with: /^\s*(?i:re)\s*(?:\[\d+\])?\s*:/) { return subject }
        return subject.isEmpty ? "Re:" : "Re: \(subject)"
    }

    /// Reply-To is supplied by the reader after it resolves the original headers.
    public func recipients(own: [String], replyTo: [Address] = [], all: Bool = false) -> (to: [Address], cc: [Address]) {
        var used = Set(own.map { $0.lowercased() })
        let fromMe = used.contains(from.email.lowercased())
        let preferred = replyTo.filter { !used.contains($0.email.lowercased()) }
        var primary = fromMe ? to : (preferred.isEmpty ? [from] : preferred)
        if all && !fromMe { primary += to }
        let direct = primary.filter { used.insert($0.email.lowercased()).inserted }
        let copies = all ? cc.filter { used.insert($0.email.lowercased()).inserted } : []
        return (direct, copies)
    }
}

extension Address {
    /// Completion and submission must agree on which commas belong to a display name.
    package static func fields(in text: String, allowingUnfinishedLast: Bool = false) throws -> [Substring] {
        var quoted = false
        var escaped = false
        var angled = false
        let fields = text.split(omittingEmptySubsequences: false) { c in
            if escaped { escaped = false }
            else if quoted && c == "\\" { escaped = true }
            else if !angled && c == "\"" { quoted.toggle() }
            else if !quoted && c == "<" { angled = true }
            else if !quoted && c == ">" { angled = false }
            else if !quoted && !angled { return c == "," || c == ";" || c.isNewline }
            return false
        }
        guard allowingUnfinishedLast || (!quoted && !angled) else { throw MailroomError.invalidCall }
        return fields
    }

    /// Allow a trailing separator. Never silently drop a malformed recipient.
    public static func list(_ text: String) throws -> [Address] {
        guard !text.contains(where: \.isNewline) else { throw MailroomError.invalidCall }
        var parts = try fields(in: text)
        if parts.last?.allSatisfy(\.isWhitespace) == true { parts.removeLast() }
        return try parts.map(Address.init(parsing:))
    }

    package init(parsing part: Substring) throws {
        let value = part.trimmingCharacters(in: .whitespaces)
        var email = value
        var name: String?
        if let opening = value.firstIndex(of: "<"), value.last == ">" {
            let prefix = String(value[..<opening]).trimmingCharacters(in: .whitespaces)
            guard !prefix.contains(where: { "<>@".contains($0) || $0.isNewline }) else {
                throw MailroomError.invalidCall
            }
            name = prefix.isEmpty ? nil : prefix.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            email = String(value[value.index(after: opening)...].dropLast())
        }
        guard email.utf8.count <= 320, email.wholeMatch(of: /^[^\s@<>,;"]+@[^\s@<>,;"]+$/) != nil,
              email.rangeOfCharacter(from: .controlCharacters) == nil else { throw MailroomError.invalidCall }
        self.init(name: name, email: email)
    }
}
