#if os(iOS)
import CoreTransferable
import Mailroom
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct AttachmentPicker: View {
    let draft: Draft
    @Binding var loading: Bool
    let prepare: () -> Void
    let receive: (Result<[MailUpload], Error>) -> Void
    @State private var choosingFiles = false
    @State private var choosingPhotos = false
    @State private var photos: [PhotosPickerItem] = []

    var body: some View {
        Menu("Attach", systemImage: "paperclip") {
            Button("Photo Library", systemImage: "photo.on.rectangle") {
                prepare()
                choosingPhotos = true
            }
            Button("Attach Files", systemImage: "folder") {
                prepare()
                choosingFiles = true
            }
        }
        .menuIndicator(.hidden)
        .accessibilityIdentifier("attach")
        .fileImporter(isPresented: $choosingFiles, allowedContentTypes: [.data],
                      allowsMultipleSelection: true) { result in
            let remaining = draft.remainingBytes
            let count = MailUpload.countLimit - draft.attachmentCount
            load { try await Self.read(result.get(), byteLimit: remaining, countLimit: count) }
        }
        .photosPicker(isPresented: $choosingPhotos, selection: $photos,
                      maxSelectionCount: max(1, MailUpload.countLimit - draft.attachmentCount),
                      selectionBehavior: .ordered, matching: .any(of: [.images, .videos]),
                      preferredItemEncoding: .current)
        .onChange(of: photos) {
            guard !photos.isEmpty else { return }
            let picked = photos
            photos = []
            let remaining = draft.remainingBytes
            load {
                var files: [MailUpload] = []
                var available = remaining
                for item in picked {
                    guard let photo = try await item.loadTransferable(type: PickedMedia.self) else {
                        throw CocoaError(.fileReadUnknown)
                    }
                    guard photo.upload.data.count <= available else { throw Self.tooLarge }
                    available -= photo.upload.data.count
                    files.append(photo.upload)
                }
                return files
            }
        }
    }

    private func load(_ read: @escaping @MainActor () async throws -> [MailUpload]) {
        loading = true
        Task {
            defer { loading = false }
            do { receive(.success(try await read())) }
            catch CocoaError.userCancelled, is CancellationError { return }
            catch { receive(.failure(error)) }
        }
    }

    private nonisolated static let tooLarge = MailroomError.refused("Choose up to 25 MB of new files at a time.")

    @concurrent
    private static func read(_ urls: [URL], byteLimit: Int, countLimit: Int) async throws -> [MailUpload] {
        guard urls.count <= countLimit else {
            throw MailroomError.refused("A message can have up to 100 attachments.")
        }
        var available = byteLimit
        return try urls.map { url in
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            var error: NSError?
            var result: Result<MailUpload, Error>?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { local in
                result = Result { try copy(local, limit: available) }
            }
            if let error { throw error }
            guard let result else { throw CocoaError(.fileReadUnknown) }
            let file = try result.get()
            available -= file.data.count
            return file
        }
    }

    /// Read the provider's temporary file while permission is valid. Never persist a picker URL.
    private nonisolated static func copy(_ url: URL, limit: Int) throws -> MailUpload {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentTypeKey, .isRegularFileKey])
        guard values.isRegularFile == true else { throw CocoaError(.fileReadUnsupportedScheme) }
        guard (values.fileSize ?? 0) <= limit else { throw tooLarge }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        while let chunk = try handle.read(upToCount: min(256 * 1024, limit - data.count + 1)), !chunk.isEmpty {
            guard chunk.count <= limit - data.count else { throw tooLarge }
            data.append(chunk)
        }
        let type = values.contentType ?? UTType(filenameExtension: url.pathExtension)
        return MailUpload(name: url.lastPathComponent, type: type?.preferredMIMEType ?? "application/octet-stream", data: data)
    }

    private nonisolated struct PickedMedia: Transferable {
        let upload: MailUpload
        static var transferRepresentation: some TransferRepresentation {
            FileRepresentation(importedContentType: .image) { file in
                Self(upload: try copy(file.file, limit: MailUpload.byteLimit))
            }
            FileRepresentation(importedContentType: .movie) { file in
                Self(upload: try copy(file.file, limit: MailUpload.byteLimit))
            }
        }
    }
}
#endif
