#if os(iOS)
import Mailroom
import SwiftUI
import WebKit

struct HTMLMessage: View {
    let client: MailroomClient
    let message: Message
    let content: MessageBody
    let html: String
    let allowed: Bool
    let expired: () -> Void
    @State private var showOnce = false
    @State private var blocked = false
    @State private var trackers = 0
    @State private var failed = false
    @State private var height: CGFloat = 1

    var body: some View {
        if failed {
            MessageText(text: content.text ?? message.preview)
        } else {
            if trackers > 0 {
                Label(trackers == 1 ? "1 tracker blocked" : "\(trackers) trackers blocked", systemImage: "shield.lefthalf.filled")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if blocked && !allowed && !showOnce {
                Button("Load Remote Images", systemImage: "photo") { showOnce = true }
                    .buttonStyle(.bordered)
            }
            MailDocument(message: self, canLoadRemote: allowed || showOnce, height: $height,
                         blocked: $blocked, trackers: $trackers, failed: $failed)
                .id(allowed || showOnce)
                .frame(height: height)
                .clipShape(.rect(cornerRadius: 12))
        }
    }

    func image(_ source: String, canLoadRemote: Bool) async throws -> MailImage? {
        if source.lowercased().hasPrefix("cid:") {
            guard let cid = source.dropFirst(4).removingPercentEncoding,
                  let file = content.attachments.first(where: { $0.contentId == cid }),
                  file.type.lowercased().hasPrefix("image/"), file.size <= 10 * 1024 * 1024
            else { return nil }
            let data = try await client.attachment(file, in: message.id)
            return try MailImage(data: data, type: file.type)
        }
        guard canLoadRemote, let url = URL(string: source) else { return nil }
        return try await client.image(url)
    }
}

private struct MailDocument: UIViewRepresentable {
    let message: HTMLMessage
    let canLoadRemote: Bool
    @Binding var height: CGFloat
    @Binding var blocked: Bool
    @Binding var trackers: Int
    @Binding var failed: Bool
    @Environment(\.openURL) var openURL

    // The only document WebKit navigates to. No sender markup is interpolated here.
    private static let page = """
        <!doctype html><html><head>
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <style>
        body{margin:0;background:white;color:#202124;font:-apple-system-body;overflow-wrap:anywhere}
        #mail{display:flow-root;padding:12px} *{box-sizing:border-box;max-width:100%!important}
        img{height:auto!important}table{border-spacing:0}td,th{min-width:0}pre{white-space:pre-wrap}
        blockquote{margin-inline:8px;padding-left:12px;border-left:2px solid #bbb}
        a{color:#165bc2}p:first-child{margin-top:0}p:last-child{margin-bottom:0}
        @media(max-width:580px){
          td:has(>img:only-child):has(+td),td:has(>img:only-child)+td{display:block;width:100%!important;padding-inline:0!important}
          td:has(>img:only-child):has(+td){padding-bottom:12px!important}
        }
        </style></head><body><div id="mail"></div></body></html>
        """

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.userContentController.add(context.coordinator, contentWorld: .defaultClient, name: "layout")
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.scrollView.isScrollEnabled = false
        view.allowsLinkPreview = false
        view.navigationDelegate = context.coordinator
        view.loadHTMLString(Self.page, baseURL: nil)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.render?.cancel()
        view.configuration.userContentController.removeScriptMessageHandler(forName: "layout", contentWorld: .defaultClient)
        view.stopLoading()
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        let document: MailDocument
        var render: Task<Void, Never>?

        init(_ document: MailDocument) { self.document = document }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let height = message.body as? Double, height.isFinite, height > 0 else { return }
            document.height = min(height, 200_000)
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            if action.request.url?.absoluteString == "about:blank", action.navigationType == .other { return .allow }
            if action.navigationType == .linkActivated, let url = action.request.url,
               let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) {
                document.openURL(url)
            }
            return .cancel
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            render = Task {
                do {
                    let script = try ["Trackers", "MailDocument"].map { name in
                        guard let file = Bundle.module.url(forResource: name, withExtension: "js")
                        else { throw MailroomError.invalidResponse }
                        return try String(contentsOf: file, encoding: .utf8)
                    }.joined(separator: "\n")
                    let result = try await webView.callAsyncJavaScript(
                        script, arguments: ["html": document.message.html], in: nil, contentWorld: .defaultClient)
                    guard let response = result as? [String: Any], let sources = response["sources"] as? [String],
                          let count = response["trackers"] as? Int else { throw MailroomError.invalidResponse }
                    try Task.checkCancellation()
                    document.trackers = count
                    document.blocked = sources.contains { !$0.lowercased().hasPrefix("cid:") }
                    for (index, source) in sources.enumerated() {
                        try Task.checkCancellation()
                        do {
                            guard let image = try await document.message.image(source, canLoadRemote: document.canLoadRemote)
                            else { continue }
                            try Task.checkCancellation()
                            _ = try await webView.callAsyncJavaScript("""
                                for (const image of document.querySelectorAll('img[data-image="' + index + '"]')) {
                                    image.src = source;
                                }
                                """, arguments: ["index": index, "source": image.source], in: nil, contentWorld: .defaultClient)
                        } catch {
                            if isSessionFailure(error) { document.message.expired(); return }
                        }
                    }
                } catch {
                    if !Task.isCancelled { document.failed = true }
                }
            }
        }
    }
}
#endif
