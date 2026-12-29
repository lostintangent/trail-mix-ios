import Foundation

package func attachmentName(_ name: String) -> String {
    let unsafe = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "\"/\\:"))
    let cleaned = name.components(separatedBy: unsafe).joined(separator: "_").trimmingCharacters(in: .whitespaces)
    return cleaned.isEmpty || cleaned == "." || cleaned == ".." ? "Attachment" : String(cleaned.prefix(255))
}

/// One new part of a draft. A saved part travels by its message and part ID instead.
public struct MailUpload: Identifiable, Sendable {
    public static let byteLimit = 25 * 1_024 * 1_024
    public static let countLimit = 100

    public let id: UUID
    public let name: String
    public let type: String
    public let data: Data

    public init(id: UUID = UUID(), name: String, type: String, data: Data) {
        self.id = id
        self.name = attachmentName(name)
        self.type = type.wholeMatch(of: /^[A-Za-z0-9.+_-]+\/[A-Za-z0-9.+_-]+$/) == nil
            ? "application/octet-stream" : type.lowercased()
        self.data = data
    }
}

extension CodingUserInfoKey {
    static let uploadOrder = CodingUserInfoKey(rawValue: "Mailroom.uploadOrder")!
}

extension URLRequest {
    /// Match the Mailroom's FormData contract. Only the JSON arguments contain file indexes.
    mutating func attach(_ files: [MailUpload], to arguments: Data) throws {
        guard files.count <= MailUpload.countLimit,
              files.reduce(0, { $0 + $1.data.count }) <= MailUpload.byteLimit else {
            throw MailroomError.refused("Choose up to 100 attachments and 25 MB of new files.")
        }
        let boundary = UUID().uuidString
        var body = Data()
        body.append(contentsOf: "--\(boundary)\r\nContent-Disposition: form-data; name=\"args\"\r\n\r\n".utf8)
        body.append(arguments)
        for (index, file) in files.enumerated() {
            body.append(contentsOf: "\r\n--\(boundary)\r\n".utf8)
            body.append(contentsOf: "Content-Disposition: form-data; name=\"file\(index)\"; filename=\"\(file.name)\"\r\n".utf8)
            body.append(contentsOf: "Content-Type: \(file.type)\r\n\r\n".utf8)
            body.append(file.data)
        }
        body.append(contentsOf: "\r\n--\(boundary)--\r\n".utf8)
        setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        httpBody = body
    }
}
