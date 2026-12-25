#if os(iOS)
import SwiftUI

struct MessageText: View {
    let text: String

    var body: some View {
        if let marker = text.firstMatch(of: /\n\nOn [^\n]+ wrote:\n>/) {
            Text(String(text[..<marker.range.lowerBound])).textSelection(.enabled)
            DisclosureGroup("Quoted Message") {
                Text(String(text[marker.range.lowerBound...]).trimmingCharacters(in: .whitespacesAndNewlines))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            .font(.subheadline)
        } else {
            Text(text).textSelection(.enabled)
        }
    }
}
#endif
