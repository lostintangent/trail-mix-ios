#if os(iOS)
import Mailroom
import QuickLook
import SwiftUI

struct AttachmentButton: View {
    let client: MailroomClient
    let message: MessageRef
    let file: MessageBody.Attachment
    let expired: () -> Void
    @State private var preview: URL?
    @State private var fetching = false
    @State private var failed = false

    // Give Quick Look only supported local files. Never use a sender's filename as a path.
    private var suffix: String? {
        switch file.type.lowercased() {
        case "image/png": "png"
        case "image/jpeg": "jpg"
        case "image/gif": "gif"
        case "image/heic": "heic"
        case "application/pdf": "pdf"
        default: nil
        }
    }

    var body: some View {
        let label = Label(file.name, systemImage: file.type.hasPrefix("image/") ? "photo" : "doc")
        if let suffix {
            Button { fetching = true } label: {
                if fetching { ProgressView() } else { label.foregroundStyle(Color.primary) }
            }
            .buttonStyle(.bordered)
            .disabled(fetching)
            .task(id: fetching) {
                guard fetching else { return }
                defer { fetching = false }
                do {
                    let data = try await client.attachment(file, in: message)
                    try Task.checkCancellation()
                    let url = FileManager.default.temporaryDirectory
                        .appending(path: UUID().uuidString).appendingPathExtension(suffix)
                    try data.write(to: url, options: [.atomic, .completeFileProtection])
                    preview = url
                } catch {
                    if isSessionFailure(error) { expired() }
                    else if !Task.isCancelled { failed = true }
                }
            }
            .quickLookPreview($preview)
            .onChange(of: preview) { old, _ in
                if let old { try? FileManager.default.removeItem(at: old) }
            }
            .onDisappear {
                if let preview { try? FileManager.default.removeItem(at: preview) }
            }
            .alert("Couldn’t Open Attachment", isPresented: $failed) {
                Button("Try Again") { fetching = true }
                Button("Cancel", role: .cancel) {}
            }
        } else {
            label.foregroundStyle(.secondary)
        }
    }
}
#endif
