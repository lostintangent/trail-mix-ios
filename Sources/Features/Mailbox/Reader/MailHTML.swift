import Mailroom
import WebKit

/// A single non-networked document. Sender HTML is only passed to the isolated reader script.
final class MailHTML: NSObject, WKURLSchemeHandler {
    static let page = """
        <!doctype html><html><head>
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data: cid:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <style>
        body{margin:0;overflow:hidden}main{overflow-x:auto}section{overflow:hidden}
        iframe{display:block;transform-origin:0 0;border:0}
        </style></head><body><main><section>
        <iframe sandbox="allow-same-origin allow-popups allow-popups-to-escape-sandbox" referrerpolicy="no-referrer"></iframe>
        </section></main></body></html>
        """

    private static let script = try? ["WebReader", "MailDocument"].map { name in
        guard let file = Bundle.module.url(forResource: name, withExtension: "js")
        else { throw MailroomError.invalidResponse }
        return try String(contentsOf: file, encoding: .utf8)
    }.joined(separator: "\n")

    private let image: (String) async throws -> MailImage?
    private var sources: [String] = []
    private var requests: [ObjectIdentifier: Task<Void, Never>] = [:]

    init(image: @escaping (String) async throws -> MailImage?) {
        self.image = image
    }

    func configuration() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.setURLSchemeHandler(self, forURLScheme: "cid")
        return configuration
    }

    /// Returns whether any remote images are waiting for permission.
    func display(_ html: String, in view: WKWebView, dark: Bool, lightPaper: Bool, canLoadRemote: Bool) async throws -> Bool {
        guard let script = Self.script else { throw MailroomError.invalidResponse }
        let result = try await view.callAsyncJavaScript(script, arguments: [
            "html": html, "darkMode": dark, "lightPaper": lightPaper, "canLoadRemote": canLoadRemote
        ], in: nil, contentWorld: .defaultClient)
        guard let output = result as? [String: Any], let handles = output["sources"] as? [String],
              let blocked = output["blocked"] as? Bool else { throw MailroomError.invalidResponse }
        try Task.checkCancellation()
        sources = handles
        _ = try await view.callAsyncJavaScript("window.showMail(); delete window.showMail", arguments: [:],
                                               in: nil, contentWorld: .defaultClient)
        return blocked
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url, let index = Int(url.lastPathComponent),
              sources.indices.contains(index), url.absoluteString == "cid://mail/\(index)" else {
            task.didFailWithError(URLError(.unsupportedURL))
            return
        }
        let key = ObjectIdentifier(task)
        let source = sources[index]
        requests[key] = Task {
            defer { requests[key] = nil }
            do {
                guard let result = try await image(source) else { throw URLError(.resourceUnavailable) }
                try Task.checkCancellation()
                task.didReceive(URLResponse(url: url, mimeType: result.type, expectedContentLength: result.data.count,
                                            textEncodingName: nil))
                task.didReceive(result.data)
                task.didFinish()
            } catch {
                if !Task.isCancelled { task.didFailWithError(URLError(.resourceUnavailable)) }
            }
        }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
        requests.removeValue(forKey: ObjectIdentifier(task))?.cancel()
    }
}
