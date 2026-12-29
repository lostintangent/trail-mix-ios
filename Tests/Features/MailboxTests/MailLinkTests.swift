import Foundation
import Testing
@testable import Mailbox
@testable import Mailroom

@Test func emailLinksUseVisibleRecipientPillsAndDecodeOnce() throws {
    let url = try #require(URL(string: "MAILTO:one+tag@example.org,two%40example.org?To=three@example.org&cc=c%40example.org&Subject=Caf%C3%A9%20%26%20C++&body=A%0D%0AB%3F%20%2520&from=other@example.org&attach=file.txt"))
    let link = try MailLink(url)
    let line = RecipientLine(link.to)
    #expect(line.pills.map(\.address.email) == ["one+tag@example.org", "two@example.org", "three@example.org"])
    #expect(line.entry.isEmpty)
    #expect(try Address.list(link.cc) == [Address(email: "c@example.org")])
    #expect(link.subject == "Café & C++")
    #expect(link.body == "A\nB? %20")
    let blank = try MailLink(#require(URL(string: "mailto:?subject=Hello")))
    #expect(blank.to.isEmpty && blank.cc.isEmpty && blank.subject == "Hello" && blank.body.isEmpty)
}

@Test func emailLinksRejectHiddenRecipientsAndInvalidHeaders() throws {
    for raw in ["https://app.trl.mx/oauth/callback", "mailto://example.org", "mailto:not-an-address",
                "mailto:a@example.org?to=invalid", "mailto:a@example.org?BCC=invisible@example.org",
                "mailto:a@example.org?cc=b@example.org%0D%0ATo%3Aother@example.org",
                "mailto:a@example.org?subject=One%0ABcc%3Aother@example.org",
                "mailto:a@example.org?subject=One&subject=Two", "mailto:?body=%00"] {
        let url = try #require(URL(string: raw))
        #expect(throws: (any Error).self) { try MailLink(url) }
    }
}
