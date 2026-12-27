#if os(iOS)
import Mailroom
import SwiftUI
import WebKit

struct HTMLMessage: View {
    let mailbox: Mailbox
    private var client: MailroomClient { mailbox.client }
    let message: Message
    let content: MessageBody
    let html: String
    let allowed: Bool
    let lightPaper: Bool
    @Environment(\.colorScheme) private var colorScheme
    @State private var showOnce = false
    @State private var blocked = false
    @State private var failed = false
    @State private var height: CGFloat = 1

    var body: some View {
        if failed {
            MessageText(text: content.text ?? message.preview)
        } else {
            if blocked && !allowed && !showOnce {
                HStack(spacing: 6) {
                    Button { showOnce = true } label: {
                        Label("Load Images", systemImage: "photo").foregroundStyle(Color.primary)
                    }
                    Menu {
                        Button("Always Load from This Sender", systemImage: "photo.on.rectangle") {
                            showOnce = true
                            Task { await mailbox.allowImages(from: message) }
                        }
                    } label: {
                        Label("Image Options", systemImage: "chevron.down")
                            .labelStyle(.iconOnly)
                            .foregroundStyle(Color.primary)
                    }
                    .menuIndicator(.hidden)
                    .buttonBorderShape(.circle)
                }
                .buttonStyle(.bordered)
            }
            MailDocument(message: self, dark: colorScheme == .dark, canLoadRemote: allowed || showOnce, height: $height,
                         blocked: $blocked, failed: $failed)
                .id([allowed || showOnce, lightPaper, colorScheme == .dark])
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
    let dark: Bool
    let canLoadRemote: Bool
    @Binding var height: CGFloat
    @Binding var blocked: Bool
    @Binding var failed: Bool
    @Environment(\.openURL) var openURL

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = context.coordinator.reader.configuration()
        configuration.userContentController.add(context.coordinator, contentWorld: .defaultClient, name: "layout")
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.isScrollEnabled = false
        view.allowsLinkPreview = false
        view.navigationDelegate = context.coordinator
        view.loadHTMLString(MailHTML.page, baseURL: nil)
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
        let reader: MailHTML
        var render: Task<Void, Never>?

        init(_ document: MailDocument) {
            self.document = document
            reader = MailHTML { source in
                do {
                    return try await document.message.image(source, canLoadRemote: document.canLoadRemote)
                } catch {
                    if !Task.isCancelled, isSessionFailure(error) { document.message.mailbox.expire() }
                    throw error
                }
            }
        }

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
                    let blocked = try await reader.display(document.message.html, in: webView, dark: document.dark,
                                                           lightPaper: document.message.lightPaper, canLoadRemote: document.canLoadRemote)
                    if !Task.isCancelled { document.blocked = blocked }
                } catch {
                    if !Task.isCancelled { document.failed = true }
                }
            }
        }
    }
}
#endif
