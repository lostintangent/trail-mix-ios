import Foundation

extension AttributedString {
    /// The web reader's ADDRESS rule in PlainText.tsx. Keep the message literal, including Markdown.
    init(mailText text: String) {
        self.init(text)
        let address = #/(?i)\bhttps?://[^\s<>"]+[^\s<>".,;:!?)\]'}]/#
        for match in text.matches(of: address) {
            guard let url = URL(string: String(match.output)), url.host()?.isEmpty == false,
                  let range = Range(match.range, in: self) else { continue }
            self[range].link = url
        }
    }
}

#if os(iOS)
import SwiftUI

struct MessageText: View {
    let text: String

    var body: some View {
        if let marker = text.firstMatch(of: /\n\nOn [^\n]+ wrote:\n>/) {
            paragraph(String(text[..<marker.range.lowerBound]))
            DisclosureGroup("Quoted Message") {
                paragraph(text[marker.range.lowerBound...].trimmingCharacters(in: .whitespacesAndNewlines))
                    .foregroundStyle(.secondary)
            }
            .font(.subheadline)
        } else {
            paragraph(text)
        }
    }

    private func paragraph(_ text: String) -> some View {
        Text(AttributedString(mailText: text)).textSelection(.enabled)
    }
}
#endif
