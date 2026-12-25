import CryptoKit
import Foundation

/// The cleartext of one authenticated notice. A tap can name a conversation, never an external URL.
public struct PushNotice: Sendable {
    public let title: String
    public let body: String
    public let tag: String
    public let conversation: String?
    public let message: MessageRef?

    public init(payload: Data, key: P256.KeyAgreement.PrivateKey, auth: Data) throws {
        let data = try Self.plaintext(payload: payload, key: key, auth: auth)
        try self.init(plaintext: data)
    }

    init(plaintext: Data) throws {
        struct Envelope: Decodable {
            let web_push: Int
            let notification: Notice
        }
        struct Notice: Decodable {
            let title: String
            let body: String?
            let tag: String?
            let navigate: String
            let data: Extra?
        }
        struct Extra: Decodable { let message: MessageRef? }
        let envelope = try JSONDecoder().decode(Envelope.self, from: plaintext)
        guard envelope.web_push == 8030 else { throw MailroomError.invalidResponse }
        let notice = envelope.notification
        title = notice.title
        body = notice.body ?? ""
        tag = notice.tag ?? ""
        conversation = Self.destination(notice.navigate)
        if let ref = notice.data?.message, ref.uid > 0, ref.uidValidity > 0,
           !ref.account.isEmpty, !ref.path.isEmpty,
           let conversation, conversation.split(separator: ":").first?.removingPercentEncoding == ref.account {
            message = ref
        } else {
            message = nil
        }
    }

    /// Only the Mailroom's addressOf({ open }) shape. Invalid or summary taps go to Inbox.
    static func destination(_ path: String) -> String? {
        let prefix = "/?open="
        guard path.hasPrefix(prefix), !path.contains("&"), !path.contains("#"),
              let value = path.dropFirst(prefix.count).removingPercentEncoding else { return nil }
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ !$0.isEmpty && $0.removingPercentEncoding != nil })
        else { return nil }
        return value
    }

    /// RFC 8291's one-record format, using the same fixed size as Trail Mix's relay.
    static func plaintext(payload: Data, key: P256.KeyAgreement.PrivateKey, auth: Data) throws -> Data {
        let bytes = Data(payload)
        let paddedSize = 2_560
        let headerSize = 21 + 65
        let tagSize = 16
        guard auth.count == 16, bytes.count == headerSize + paddedSize + tagSize,
              bytes[16...20].elementsEqual([0, 0, 16, 0, 65]) else { throw MailroomError.invalidResponse }
        let salt = bytes.prefix(16)
        let sender = try P256.KeyAgreement.PublicKey(x963Representation: bytes[21..<headerSize])
        let shared = try key.sharedSecretFromKeyAgreement(with: sender)
        let context = Data("WebPush: info\0".utf8) + key.publicKey.x963Representation + sender.x963Representation
        let material = shared.hkdfDerivedSymmetricKey(
            using: SHA256.self, salt: auth, sharedInfo: context, outputByteCount: 32)
        let contentKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: material, salt: salt, info: Data("Content-Encoding: aes128gcm\0".utf8), outputByteCount: 16)
        let iv = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: material, salt: salt, info: Data("Content-Encoding: nonce\0".utf8), outputByteCount: 12)
        let nonce = try iv.withUnsafeBytes { try AES.GCM.Nonce(data: $0) }
        let sealed = try AES.GCM.SealedBox(
            nonce: nonce, ciphertext: bytes.dropFirst(headerSize).dropLast(tagSize), tag: bytes.suffix(tagSize))
        let record = try AES.GCM.open(sealed, using: contentKey)
        guard let end = record.lastIndex(where: { $0 != 0 }), record[end] == 2 else {
            throw MailroomError.invalidResponse
        }
        return record.prefix(upTo: end)
    }
}
