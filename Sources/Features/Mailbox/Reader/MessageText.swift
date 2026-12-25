#if os(iOS)
import SwiftUI

struct MessageText: View {
    let text: String
    @State private var quoted = false

    var body: some View {
        if let marker = text.firstMatch(of: /\n\nOn [^\n]+ wrote:\n>/) {
            Text(String(text[..<marker.range.lowerBound])).textSelection(.enabled)
            DisclosureGroup("Quoted Message", isExpanded: $quoted) {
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
