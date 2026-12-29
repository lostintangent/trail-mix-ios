#if os(iOS)
import Mailroom
import SwiftUI
import WebKit

/// A Mailroom key names the same image everywhere. Only pictures on the saved page outlive this store.
@Observable
final class AvatarStore {
    private let cache = NSCache<NSString, UIImage>()
    @ObservationIgnored private var pending: [String: Task<UIImage?, Never>] = [:]

    private let inbox: InboxCache?
    private let origin: URL
    private let member: String

    init(inbox: InboxCache?, client: MailroomClient) {
        self.inbox = inbox
        origin = client.origin
        member = client.cache
        cache.countLimit = 100
    }

    func cached(_ key: String) -> UIImage? {
        if let image = cache.object(forKey: key as NSString) { return image }
        guard let bytes = inbox?.thumbnail(key, origin: origin, member: member),
              let image = UIImage(data: bytes) else { return nil }
        cache.setObject(image, forKey: key as NSString)
        return image
    }

    func picture(for key: String, client: MailroomClient) async -> UIImage? {
        // A picture first seen in another folder may now belong to the saved Inbox.
        if let image = cached(key) {
            save(image, for: key)
            return image
        }
        if let task = pending[key] { return await task.value }
        let task = Task<UIImage?, Never> {
            guard let bytes = try? await client.avatar(key) else { return nil }
            if let image = UIImage(data: bytes) {
                return await image.byPreparingThumbnail(ofSize: CGSize(width: 160, height: 160)) ?? image
            }
            guard bytes.count < 1_048_576, String(decoding: bytes.prefix(1024), as: UTF8.self).contains("<svg")
            else { return nil }
            return try? await Self.rasterize(bytes)
        }
        pending[key] = task
        let image = await task.value
        pending[key] = nil
        if let image {
            cache.setObject(image, forKey: key as NSString)
            save(image, for: key)
        }
        return image
    }

    private func save(_ image: UIImage, for key: String) {
        guard let bitmap = image.cgImage, max(bitmap.width, bitmap.height) <= 160 else { return }
        inbox?.saveThumbnail(image.pngData(), for: key, origin: origin, member: member)
    }

    /// SVGs are images in a network-disabled page, never navigable documents.
    private static func rasterize(_ bytes: Data) async throws -> UIImage? {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 64, height: 64), configuration: configuration)
        let result = try await web.callAsyncJavaScript("""
            const image = new Image();
            image.src = source;
            await image.decode();
            const canvas = document.createElement('canvas');
            canvas.width = canvas.height = 144;
            canvas.getContext('2d').drawImage(image, 0, 0, 144, 144);
            return canvas.toDataURL('image/png').split(',')[1];
            """, arguments: ["source": "data:image/svg+xml;base64," + bytes.base64EncodedString()],
            in: nil, contentWorld: .defaultClient)
        guard let encoded = result as? String, let raster = Data(base64Encoded: encoded) else { return nil }
        return UIImage(data: raster)
    }
}
#endif
