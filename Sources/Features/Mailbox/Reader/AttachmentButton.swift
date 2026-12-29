#if os(iOS)
import Mailroom
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

struct AttachmentButton: View {
    let client: MailroomClient
    let message: MessageRef
    let file: MessageBody.Attachment
    let expired: () -> Void
    @State private var preview: URL?
    @State private var download: Data?
    @State private var exporting = false
    @State private var fetching = false
    @State private var failed = false

    private var filename: String {
        let name = attachmentName(file.name)
        guard (name as NSString).pathExtension.isEmpty,
              let suffix = UTType(mimeType: file.type)?.preferredFilenameExtension else { return name }
        return name + "." + suffix
    }

    private func open(_ data: Data) throws {
        // Give Quick Look the file's name, but never interpret a sender's filename as a path.
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appending(component: UUID().uuidString, directoryHint: .isDirectory)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { if preview == nil { try? manager.removeItem(at: folder) } }
        let url = folder.appending(component: filename, directoryHint: .notDirectory)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        if QLPreviewController.canPreview(url as NSURL) {
            preview = url
        } else {
            download = data
            exporting = true
        }
    }

    var body: some View {
        let label = Label(file.name, systemImage: file.type.hasPrefix("image/") ? "photo" : "doc")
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
                try open(data)
            } catch {
                if isSessionFailure(error) { expired() }
                else if !Task.isCancelled { failed = true }
            }
        }
        .fileExporter(isPresented: $exporting, item: download, defaultFilename: filename) { result in
            download = nil
            if case .failure = result { failed = true }
        } onCancellation: {
            download = nil
        }
        .quickLookPreview($preview)
        .onChange(of: preview) { old, _ in
            if let old { try? FileManager.default.removeItem(at: old.deletingLastPathComponent()) }
        }
        .onDisappear {
            if let preview { try? FileManager.default.removeItem(at: preview.deletingLastPathComponent()) }
        }
        .alert("Couldn’t Open Attachment", isPresented: $failed) {
            Button("Try Again") { fetching = true }
            Button("Cancel", role: .cancel) {}
        }
    }
}
#endif
