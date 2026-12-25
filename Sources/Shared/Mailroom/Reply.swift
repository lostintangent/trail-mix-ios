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
    /// Never silently drop a recipient. Accept plain addresses or display names with angle addresses.
    public static func list(_ text: String) throws -> [Address] {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return [] }
        var parts: [String] = []
        var item = ""
        var quoted = false
        for character in text {
            if character == "\"" { quoted.toggle() }
            if !quoted && (character == "," || character == ";") {
                parts.append(item)
                item = ""
            } else {
                item.append(character)
            }
        }
        guard !quoted else { throw MailroomError.invalidCall }
        if !item.trimmingCharacters(in: .whitespaces).isEmpty { parts.append(item) }
        return try parts.map { part in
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
            return Address(name: name, email: email)
        }
    }
}
