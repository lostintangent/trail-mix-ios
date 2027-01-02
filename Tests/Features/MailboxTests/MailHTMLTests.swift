#if os(macOS)
import Mailroom
import Testing
import WebKit
@testable import Mailbox

private func message(_ html: String, width: Int = 322, dark: Bool = false, lightPaper: Bool = false,
                     allowed: Bool = false, image: @escaping (String) async throws -> MailImage? = { _ in nil })
    async throws -> (view: WKWebView, blocked: Bool) {
    let reader = MailHTML(image: image)
    let view = WKWebView(frame: CGRect(x: 0, y: 0, width: width, height: 640), configuration: reader.configuration())
    view.loadHTMLString(MailHTML.page, baseURL: nil)
    for _ in 0..<200 where view.isLoading { try await Task.sleep(for: .milliseconds(20)) }
    let blocked = try await reader.display(html, in: view, dark: dark, lightPaper: lightPaper, canLoadRemote: allowed)
    return (view, blocked)
}

private func inspect(_ view: WKWebView, _ probe: String) async throws -> Any? {
    try await view.callAsyncJavaScript("""
        const frame = document.querySelector('iframe');
        const doc = frame.contentDocument;
        const rect = selector => doc.querySelector(selector).getBoundingClientRect();
        \(probe)
        """, arguments: [:], in: nil, contentWorld: .defaultClient)
}

@Test func digestKeepsRoomForTextAlongsideIconsAndThumbnails() async throws {
    let url = try #require(Bundle.module.url(forResource: "Digest", withExtension: "html"))
    let html = try String(contentsOf: url, encoding: .utf8)
    for width in [322, 280, 390, 600] {
        let (view, blocked) = try await message(html, width: width)
        #expect(blocked)
        let result = try await inspect(view, """
            return {natural: doc.documentElement.scrollWidth, name: rect('strong').height,
                    title: rect('h3').width, heading: rect('h2').width, height: rect('h2').height,
                    photo: doc.images[2].getBoundingClientRect().width,
                    gap: doc.images[2].getBoundingClientRect().left - rect('h3').right};
            """)
        let sizes = try #require(result as? [String: Double])
        #expect(try #require(sizes["natural"]) <= Double(width) + 1)
        #expect(try #require(sizes["name"]) < 44)
        #expect(try #require(sizes["title"]) > Double(width) * 0.55)
        #expect(try #require(sizes["heading"]) >= Double(width) * 0.8)
        #expect(try #require(sizes["height"]) < 48)
        #expect(try #require(sizes["photo"]) == 84)
        #expect(try #require(sizes["gap"]) >= 0)
    }
}

@Test(arguments: [280, 322, 366, 390, 600, 768])
func aLongHeadlineWrapsWithoutShrinkingTheDigest(width: Int) async throws {
    let headline = String(repeating: "HA", count: 73)
    let html = """
        <table width="600" cellpadding="0" cellspacing="0"><tr><td style="font:16px/21px Arial,sans-serif">
          <table width="100%" cellpadding="0" cellspacing="0"><tr>
            <td>This week in networking</td>
            <td width="84"><img width="84" height="52" src="https://example.org/photo.svg"></td>
          </tr></table>
          <table width="100%" cellpadding="0" cellspacing="0"><tr><td>
            <a href="https://example.org/story" style="font-weight:bold">\(headline)</a>
            <p>More from this issue</p>
          </td></tr></table>
        </td></tr></table>
        """
    for allowed in [false, true] {
        let (view, blocked) = try await message(html, width: width, allowed: allowed) { _ in
            try MailImage(data: Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="168" height="104"/>"#.utf8),
                          type: "image/svg+xml")
        }
        #expect(blocked == !allowed)
        let result = try await inspect(view, """
            await doc.images[0].decode();
            return {width: doc.documentElement.scrollWidth, scale: frame.getBoundingClientRect().width / frame.offsetWidth,
                    lines: doc.querySelector('a').getClientRects().length,
                    photo: rect('img').width, right: rect('img').right,
                    overflow: rect('p').bottom - frame.clientHeight};
            """)
        let sizes = try #require(result as? [String: Double])
        #expect(sizes["scale"] == 1)
        #expect(try #require(sizes["width"]) <= Double(width) + 1)
        #expect(try #require(sizes["lines"]) > 1)
        #expect(try #require(sizes["photo"]) == 84)
        #expect(try #require(sizes["right"]) <= Double(width) + 1)
        #expect(try #require(sizes["overflow"]) <= 1)
    }
}

@Test func lightMailAdaptsToDarkPaperWhileStrongColorsAndSenderOverridesSurvive() async throws {
    let html = """
    <table bgcolor="ffffff"><tr><td style="color:black">Hello</td></tr></table>
    <div style="background-color:#f2f6ff" class="tint">Tint</div>
    <p style="background-color:#123456;color:#ffffff">Button</p>
    <img src="cid:logo" alt="Logo">
    """
    func colors(dark: Bool, light: Bool = false) async throws -> [String] {
        let (view, _) = try await message(html, dark: dark, lightPaper: light)
        let result = try await inspect(view, """
            const style = tag => doc.defaultView.getComputedStyle(doc.querySelector(tag));
            return [style('table').backgroundColor, style('td').color, style('.tint').backgroundColor,
                    style('p').backgroundColor, style('p').color, style('img').filter];
            """)
        let values = try #require(result as? [String])
        try #require(values.count == 6)
        return values
    }
    let normal = try await colors(dark: false)
    let dark = try await colors(dark: true)
    #expect(normal[0] == "rgb(255, 255, 255)")
    #expect(normal[1] == "rgb(0, 0, 0)")
    #expect(dark[0] == "rgb(28, 28, 30)")
    #expect(dark[1] == "rgb(242, 242, 247)")
    #expect(dark[2] != normal[2])
    #expect(dark[3] == "rgb(18, 52, 86)")
    #expect(dark[4] == "rgb(255, 255, 255)")
    #expect(dark[5] == "none")
    #expect(try await colors(dark: true, light: true) == normal)
}

@Test func wideMailScalesOnlyWhenItCannotReflow() async throws {
    for (width, scale) in [(240, 0.5), (420, 0.7), (720, 1.0)] {
        let (view, _) = try await message("<div style='width:600px'>Fixed layout</div>", width: width)
        let result = try await inspect(view, """
            const section = frame.parentElement;
            return [frame.getBoundingClientRect().width / frame.offsetWidth,
                    section.offsetWidth, section.parentElement.clientWidth, document.documentElement.scrollWidth];
            """)
        let sizes = try #require(result as? [Double])
        try #require(sizes.count == 4)
        #expect(abs(sizes[0] - scale) < 0.01)
        #expect(sizes[1] == Double(max(300, width)))
        #expect(sizes[2] == Double(width))
        #expect(sizes[3] == Double(width))
    }
}

@Test(arguments: [322, 390, 768])
func receiptWrapsBeforeScaling(width: Int) async throws {
    let html = """
        <table width="600" style="width:600px;min-width:600px;font:16px Arial" cellspacing="0" cellpadding="8">
          <tr><td colspan="3" align="center">North Bay Park</td></tr>
          <tr><td width="38%">Thanks for booking with us!</td>
              <td width="26%">Alex Rivera</td><td width="36%">$28.00<br>Paid in full</td></tr>
        </table>
        """
    let (view, _) = try await message(html, width: width)
    let result = try await inspect(view, """
        const table = doc.querySelector('table');
        const payment = table.rows[1].cells[2];
        return {frame: frame.clientWidth, table: table.offsetWidth, right: payment.getBoundingClientRect().right,
                clipped: payment.scrollWidth - payment.clientWidth, content: doc.documentElement.scrollWidth,
                sheet: document.querySelector('main').scrollWidth};
        """)
    let sizes = try #require(result as? [String: Double])
    #expect(sizes["frame"] == Double(width))
    #expect(sizes["table"] == Double(min(width, 600)))
    let right = try #require(sizes["right"])
    #expect(right.rounded() <= Double(width))
    #expect(sizes["clipped"] == 0)
    #expect(sizes["content"] == Double(width))
    #expect(sizes["sheet"] == Double(width))
}

@Test(arguments: ["", "min-width:600px;"])
func fixedColumnsScaleWithoutClippingBalances(minimum: String) async throws {
    let html = """
        <table width="100%" cellspacing="0" cellpadding="0"><tr><td style="padding:0 32px">
          <table width="600" style="width:600px;\(minimum)table-layout:fixed;font:14px Arial" cellspacing="0" cellpadding="8">
            <tr><th>Date</th><th>Description</th><th>Debit</th><th>Credit</th><th>Balance</th></tr>
            <tr><td>Dec 15</td><td>Opening balance</td><td></td><td></td><td style="white-space:nowrap">$1,200.00</td></tr>
          </table>
        </td></tr></table>
        """
    for width in [280, 322, 390, 768] {
        let (view, _) = try await message(html, width: width)
        let result = try await inspect(view, """
            const table = doc.querySelector('table table');
            return {table: table.offsetWidth, scale: frame.getBoundingClientRect().width / frame.offsetWidth,
                    inset: parseFloat(doc.defaultView.getComputedStyle(table.parentElement).paddingLeft),
                    sheet: document.querySelector('main').scrollWidth,
                    overflow: doc.documentElement.scrollWidth - frame.clientWidth,
                    clipped: [...table.querySelectorAll('th,td')].filter(cell => cell.scrollWidth > cell.clientWidth).length};
            """)
        let sizes = try #require(result as? [String: Double])
        #expect(sizes["table"] == 600)
        #expect(sizes["inset"] == (width < 600 ? 12 : 32))
        // A phone keeps both 12px insets even when the frame widens past 600px to measure the table.
        let scale = max(0.5, min(1, Double(width) / 624))
        #expect(abs(try #require(sizes["scale"]) - scale) < 0.001)
        #expect(sizes["sheet"] == Double(max(width, 312)))
        #expect(sizes["overflow"] == 0)
        #expect(sizes["clipped"] == 0)
    }
}

@Test func frameAllowsOnlyImageHandlesNamedForThisMessage() async throws {
    var requested: [String] = []
    let (view, _) = try await message(#"<img src="cid:logo"><img src="https://example.org/held.png">"#) { source in
        requested.append(source)
        return try MailImage(data: Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="20" height="20"/>"#.utf8),
                             type: "image/svg+xml")
    }
    let result = try await inspect(view, """
        await Promise.allSettled(Array.from(doc.images, img => img.decode()));
        const policy = doc.querySelector('meta[http-equiv="Content-Security-Policy"]').content;
        const denied = ['cid://mail/1', 'cid://mail/0/more', 'cid://other/0', 'cid:logo@example.com'];
        const results = await Promise.allSettled(denied.map(src => {
            const img = doc.createElement('img');
            img.src = src;
            doc.body.append(img);
            return img.decode();
        }));
        return policy.includes('; img-src data: cid://mail/0;') && doc.images[0].naturalWidth === 20 &&
            results.every(item => item.status === 'rejected');
        """)
    #expect(result as? Bool == true)
    #expect(requested == ["cid:logo"])
}

@Test func trackerAddressesNeverReachTheImageLoaderEvenWhenRepeated() async throws {
    let html = """
        <style>
        @media(max-width:400px) { .name { font-size:21px } }
        .name { background-image:url(https://example.org/bg.png) }
        .pixel { background-image:url(https://example.org/repeat.gif) }
        </style>
        <p class="name">A mobile heading</p>
        <p class="pixel">Visible</p>
        <img src="https://example.org/repeat.gif" width="100" height="100">
        <img src="https://example.org/repeat.gif" width="1" height="1">
        <img src="https://u1.ct.sendgrid.net/wf/open?upn=receipt">
        <div hidden><img src="https://example.org/hidden"></div>
        <img src="cid:my%20logo">
        <img srcset="https://example.org/photo.png 1x">
        """
    for allowed in [false, true] {
        var requested: Set<String> = []
        let (view, blocked) = try await message(html, allowed: allowed) { source in
            requested.insert(source)
            return try MailImage(data: Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="20" height="20"/>"#.utf8),
                                 type: "image/svg+xml")
        }
        let result = try await inspect(view, """
            await Promise.allSettled(Array.from(doc.images, img => img.decode()));
            return doc.defaultView.getComputedStyle(doc.querySelector('.name')).fontSize;
            """)
        #expect(result as? String == "21px")
        #expect(blocked == !allowed)
        var expected: Set<String> = ["cid:my%20logo"]
        if allowed { expected.formUnion(["https://example.org/bg.png", "https://example.org/photo.png"]) }
        #expect(requested == expected)
    }
}

@Test func trackerInPictureIsBlockedAndRepeatedSpacerKeepsItsSize() async throws {
    let html = """
        <picture><source srcset="https://example.org/pixel.png"><img width="1" height="1"></picture>
        <img src="https://example.org/spacer.gif" width="1" height="1">
        <img class="spacer" src="https://example.org/spacer.gif" width="20" height="1">
        """
    for allowed in [false, true] {
        var requests = 0
        let (view, blocked) = try await message(html, allowed: allowed) { _ in
            requests += 1
            return nil
        }
        let result = try await inspect(view, """
            await Promise.allSettled(Array.from(doc.images, img => img.decode()));
            const spacer = doc.querySelector('.spacer')?.getBoundingClientRect();
            return spacer?.width === 20 && spacer?.height === 1;
            """)
        #expect(requests == 0)
        #expect(!blocked)
        #expect(result as? Bool == true)
    }
}

/// Run against the matching web checkout when refreshing the bundled reader.
@Test(.enabled(if: ProcessInfo.processInfo.environment["TRAIL_MIX_READER"] != nil))
func webReaderCorpus() async throws {
    let root = try #require(ProcessInfo.processInfo.environment["TRAIL_MIX_READER"])
    let corpus = URL(filePath: root).appending(path: "tests/reader/corpus")
    for kind in ["hostile", "trackers", "real"] {
        let files = try FileManager.default.contentsOfDirectory(at: corpus.appending(path: kind),
                                                                includingPropertiesForKeys: nil)
        let cases = files.filter { $0.pathExtension == "html" }
        try #require(!cases.isEmpty)
        for file in cases {
            let html = try String(contentsOf: file, encoding: .utf8)
                .replacingOccurrences(of: "{{canary}}", with: "https://example.org")
            for allowed in [false, true] {
                var remote: [String] = []
                let (view, _) = try await message(html, allowed: allowed) { source in
                    if !source.hasPrefix("cid:") { remote.append(source) }
                    return nil
                }
                let safe = try await inspect(view, #"""
                    await Promise.allSettled(Array.from(doc.images, img => img.decode()));
                    const policy = doc.querySelector('meta[http-equiv="Content-Security-Policy"]').content;
                    const images = policy.split('; ').find(rule => rule.startsWith('img-src '));
                    return policy.startsWith("default-src 'none'; ") &&
                        /^img-src data:( cid:\/\/mail\/[0-9]+)*$/.test(images) &&
                        !doc.querySelector('script, form, iframe, object, embed, [onload], [onerror]') &&
                        Array.from(doc.images).every(el => !el.src || el.src.startsWith('data:') ||
                            images.split(' ').includes(el.src));
                    """#)
                #expect(safe as? Bool == true, "\(file.lastPathComponent)")
                if !allowed { #expect(remote.isEmpty, "\(file.lastPathComponent)") }
                if kind == "trackers" {
                    #expect(remote.allSatisfy { $0.contains("keep") }, "\(file.lastPathComponent)")
                }
            }
        }
    }
}
#endif
