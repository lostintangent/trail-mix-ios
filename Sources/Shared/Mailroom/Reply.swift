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
