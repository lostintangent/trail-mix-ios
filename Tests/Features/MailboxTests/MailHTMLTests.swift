#if os(macOS)
import Testing
import WebKit
@testable import Mailbox

@Test func lightMailAdaptsToDarkPaperWhileStrongColorsAndSenderOverridesSurvive() async throws {
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    configuration.defaultWebpagePreferences.allowsContentJavaScript = false
    let view = WKWebView(frame: .zero, configuration: configuration)
    view.loadHTMLString(MailHTML.page, baseURL: nil)
    for _ in 0..<200 where view.isLoading { try await Task.sleep(for: .milliseconds(20)) }
    let html = """
    <table bgcolor="ffffff"><tr><td style="color:black">Hello</td></tr></table>
    <div style="background-color:#f2f6ff">Tint</div>
    <p style="background-color:#123456;color:#ffffff">Button</p>
    <img src="cid:logo" alt="Logo">
    """
    let run = """
    const mailRoot = document.getElementById('mail');
    mailRoot.replaceChildren();
    document.documentElement.style.colorScheme = scheme;
    await (async () => {
    \(try MailHTML.script())
    })();
    const style = tag => getComputedStyle(mailRoot.querySelector(tag));
    return [style('table').backgroundColor, style('td').color, style('div').backgroundColor,
            style('p').backgroundColor, style('p').color, style('img').filter];
    """
    func colors(_ scheme: String, light: Bool = false) async throws -> [String] {
        let result = try await view.callAsyncJavaScript(run, arguments: [
            "scheme": scheme, "html": html, "lightPaper": light
        ], in: nil, contentWorld: .defaultClient)
        let values = try #require(result as? [String])
        try #require(values.count == 6)
        return values
    }
    let normal = try await colors("light")
    let dark = try await colors("dark")
    #expect(normal[0] == "rgb(255, 255, 255)")
    #expect(normal[1] == "rgb(0, 0, 0)")
    #expect(dark[0] == "rgb(28, 28, 30)")
    #expect(dark[1] == "rgb(242, 242, 247)")
    #expect(dark[2] != normal[2])
    #expect(dark[3] == "rgb(18, 52, 86)")
    #expect(dark[4] == "rgb(255, 255, 255)")
    #expect(dark[5] == "none")
    #expect(try await colors("dark", light: true) == normal)
}
#endif
