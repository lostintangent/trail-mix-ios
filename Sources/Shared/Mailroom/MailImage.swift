import Foundation

/// Validated image bytes for the non-networked message reader.
public struct MailImage: Sendable {
    public let data: Data
    public let type: String

    public init(data: Data, type: String) throws {
        let supported = ["image/jpeg", "image/png", "image/apng", "image/gif", "image/webp",
                         "image/avif", "image/bmp", "image/heic", "image/svg+xml"]
        let mime = type.lowercased()
        guard supported.contains(mime), !data.isEmpty, data.count <= 10 * 1024 * 1024
        else { throw MailroomError.invalidResponse }
        self.data = data
        self.type = mime
    }
}
