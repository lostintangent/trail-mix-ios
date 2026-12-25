import Foundation

/// Only an image element in a non-networked document may receive this data URL.
public struct MailImage: Sendable {
    public let source: String

    public init(data: Data, type: String) throws {
        let supported = ["image/jpeg", "image/png", "image/apng", "image/gif", "image/webp",
                         "image/avif", "image/bmp", "image/heic", "image/svg+xml"]
        let mime = type.lowercased()
        guard supported.contains(mime), !data.isEmpty, data.count <= 10 * 1024 * 1024
        else { throw MailroomError.invalidResponse }
        source = "data:\(mime);base64,\(data.base64EncodedString())"
    }
}
