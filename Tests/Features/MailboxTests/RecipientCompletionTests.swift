import Foundation
import Mailroom
import Testing
@testable import Mailbox

@Test func completingOnlyTheAddressAtTheCaretKeepsTheOthersInOrder() throws {
    let text = #""Fox, Rowan" <rowan@example.org>, al; lee@example.org"#
    let request = try #require(RecipientCompletion(text, replacing: text.replacingOccurrences(of: "al;", with: "a;")))
    #expect(request.query == "al")
    let person = Address(name: "Park, Alex", email: "alex@example.org")
    let other = Address(name: "Alana", email: "alana@example.org")
    let server = [Address(email: "ROWAN@example.org"), person, Address(email: "lee@example.org"), other]
    #expect(request.suggestions(from: server) == [person, other])
    let answer = request.picking(person)
    #expect(try Address.list(answer).map(\.email) == ["rowan@example.org", "alex@example.org", "lee@example.org"])
    #expect(answer.hasSuffix("; lee@example.org"))
}

@Test func completingSkipsEmptyQueriesAndCannotInsertAnExtraRecipient() throws {
    #expect(RecipientCompletion("@.") == nil)
    #expect(RecipientCompletion("Test <a@example.com>") == nil)
    #expect(RecipientCompletion("a@example.com, ") == nil)
    let request = try #require(RecipientCompletion("a@example.com, zoë"))
    let person = Address(name: "Jo\" <other@example.com>, \"Zoë", email: "zoe@example.org")
    #expect(request.suggestions(from: [Address(email: "one@example.org,two@example.org"), person]) == [person])
    let choice = request.picking(person)
    #expect(try Address.list(choice).map(\.email) == ["a@example.com", "zoe@example.org"])
    #expect(RecipientCompletion(choice) == nil)
}

@Test func completionAndSendAgreeOnQuotedNamesAndInvalidRecipients() throws {
    let text = #""Lane, Kim" <kim@example.org>, bad, zo"#
    let request = try #require(RecipientCompletion(text))
    let zoe = Address(name: "Zoë", email: "zoe@example.org")
    #expect(request.suggestions(from: [Address(email: "kim@example.org"), zoe]) == [zoe])
    let result = request.picking(zoe)
    #expect(result == #""Lane, Kim" <kim@example.org>, bad, Zoë <zoe@example.org>, "#)
    #expect(throws: MailroomError.invalidCall) { try Address.list(result) }
    #expect(throws: MailroomError.invalidCall) { try Address.list("a@example.org,,z@example.org") }
    #expect(throws: MailroomError.invalidCall) { try Address.list("a@example.org\nz@example.org") }
    #expect(try Address.list(" ").isEmpty)
}
