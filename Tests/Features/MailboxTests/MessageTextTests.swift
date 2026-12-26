import Foundation
import Testing
@testable import Mailbox

@Test func webAddressesInPlainMailKeepTheirLiteralTextAndExcludePunctuation() {
    let text = """
    Zoë 🏔️ **Trip** (https://trails.example.org/park/map?a=1&b=2#north).
    > See <HTTP://example.org/foo>, then https://example.org/café!
    """
    let mail = AttributedString(mailText: text)
    #expect(String(mail.characters) == text)
    let links = mail.runs.filter { $0.link != nil }
    #expect(links.map { String(mail[$0.range].characters) } == [
        "https://trails.example.org/park/map?a=1&b=2#north", "HTTP://example.org/foo", "https://example.org/café"
    ])
    #expect(links.first?.link?.absoluteString == "https://trails.example.org/park/map?a=1&b=2#north")
}

@Test func plainMailDoesNotCreateImplicitOrLocalLinks() {
    let text = "example.org, a@example.org, file:///etc, javascript:alert(1), trailmix:/open, https:///missing"
    let mail = AttributedString(mailText: text)
    #expect(mail.runs.allSatisfy { $0.link == nil })
}
