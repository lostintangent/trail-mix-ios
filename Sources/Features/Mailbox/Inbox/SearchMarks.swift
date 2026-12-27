import SwiftUI

/// The Mailroom chooses results. These marks only decorate the text it returned,
/// following mail/core/search.ts, including the spelling of the original message.
struct SearchMarks {
    private let prefixes: [String]

    init(_ query: String) {
        prefixes = query.precomposedStringWithCompatibilityMapping.matches(of: /[\p{L}\p{N}]+/)
            .map { $0.output.map(Self.fold).joined() }
            .sorted { $0.count > $1.count }
    }

    var isEmpty: Bool { prefixes.isEmpty }

    func marked(_ text: String, preview: Bool = false) -> AttributedString {
        var result = AttributedString(text)
        guard !prefixes.isEmpty else { return result }
        var first: String.Index?
        for word in text.matches(of: /[\p{L}\p{N}]+/) {
            let folded = word.output.map(Self.fold)
            let value = folded.joined()
            guard let match = prefixes.first(where: { value.hasPrefix($0) }) else { continue }
            // A ligature can stand for several letters. Keep its original grapheme whole.
            var end = word.range.lowerBound
            var remaining = match.count
            for unit in folded {
                text.formIndex(after: &end)
                remaining -= unit.count
                if remaining <= 0 { break }
            }
            guard let range = Range(word.range.lowerBound..<end, in: result) else { continue }
            if first == nil { first = word.range.lowerBound }
            result[range].backgroundColor = Color(red: 1, green: 0.8, blue: 0.16)
            result[range].foregroundColor = .black
        }
        // Lead with a little context when a two-line preview would hide the match.
        if preview, let first, text[..<first].count > 24 {
            let context = text[..<first].suffix(14)
            let start = context.firstIndex(where: \.isWhitespace).map { text.index(after: $0) } ?? first
            if let index = AttributedString.Index(start, within: result) {
                result = AttributedString("… ") + result[index...]
            }
        }
        return result
    }

    /// unicode61 removes accents on Latin letters with an ASCII base. Other
    /// scripts keep theirs. Compatibility normalization expands fullwidth forms.
    private static func fold(_ character: Character) -> String {
        if character.isASCII { return character.lowercased() }
        let normalized = String(character).precomposedStringWithCompatibilityMapping
        return normalized.unicodeScalars.compactMap { scalar -> String? in
            guard CharacterSet.alphanumerics.contains(scalar) else { return nil }
            switch scalar {
            case "ς": return "σ"
            case "Ǡ", "ǡ": return "ǡ"
            case "Ϳ": return "Ϳ"
            default: break
            }
            let letter = String(scalar)
            if let base = letter.decomposedStringWithCanonicalMapping.unicodeScalars.first,
               base.isASCII, CharacterSet.letters.contains(base) {
                return String(base).lowercased()
            }
            return letter.lowercased()
        }.joined()
    }
}
