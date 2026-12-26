import Foundation
@testable import Mailroom
import Testing
@testable import Mailbox

private extension Person {
    init(_ address: Address) {
        self.init(name: address.name, email: address.email, avatar: nil)
    }
}

@Test func completingOnlyTheAddressAtTheCaretKeepsTheOthersInOrder() throws {
    let text = #""Fox, Rowan" <rowan@example.org>, al; lee@example.org"#
    let request = try #require(RecipientCompletion(text, replacing: text.replacingOccurrences(of: "al;", with: "a;")))
    #expect(request.query == "al")
    let person = Address(name: "Park, Alex", email: "alex@example.org")
    let other = Address(name: "Alana", email: "alana@example.org")
    let server = [Address(email: "ROWAN@example.org"), person, Address(email: "lee@example.org"), other]
    #expect(request.suggestions(from: server.map(Person.init)).map(\.address) == [person, other])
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
    #expect(request.suggestions(from: [Address(email: "one@example.org,two@example.org"), person].map(Person.init)).map(\.address) == [person])
    let choice = request.picking(person)
    #expect(try Address.list(choice).map(\.email) == ["a@example.com", "zoe@example.org"])
    #expect(RecipientCompletion(choice) == nil)
}

@Test func completionAndSendAgreeOnQuotedNamesAndInvalidRecipients() throws {
    let text = #""Lane, Kim" <kim@example.org>, bad, zo"#
    let request = try #require(RecipientCompletion(text))
    let zoe = Address(name: "Zoë", email: "zoe@example.org")
    #expect(request.suggestions(from: [Address(email: "kim@example.org"), zoe].map(Person.init)).map(\.address) == [zoe])
    let result = request.picking(zoe)
    #expect(result == #""Lane, Kim" <kim@example.org>, bad, Zoë <zoe@example.org>, "#)
    #expect(throws: MailroomError.invalidCall) { try Address.list(result) }
    #expect(throws: MailroomError.invalidCall) { try Address.list("a@example.org,,z@example.org") }
    #expect(throws: MailroomError.invalidCall) { try Address.list("a@example.org\nz@example.org") }
    #expect(try Address.list(" ").isEmpty)
}

@Test func suggestionsKeepMailroomPicturesAndOrderButSendingOnlyUsesAddresses() throws {
    let key = String(repeating: "a", count: 64)
    let people = try JSONDecoder().decode([Person].self, from: Data(#"""
    [{"email":"z@example.org"},{"name":"Ada Park","email":"ada@example.org","avatar":"\#(key)"}]
    """#.utf8))
    let completion = try #require(RecipientCompletion("example"))
    let matches = completion.suggestions(from: people)
    #expect(matches.map(\.email) == ["z@example.org", "ada@example.org"])
    #expect(matches.map(\.avatar) == [nil, key])
    let ada = try #require(matches.last)
    let recipients = try Address.list(completion.picking(ada.address))
    #expect(recipients == [Address(name: "Ada Park", email: "ada@example.org")])
    let encoded = try JSONEncoder().encode(recipients)
    #expect(try JSONSerialization.jsonObject(with: encoded) as? [[String: String]] ==
        [["name": "Ada Park", "email": "ada@example.org"]])
}

@Test func recipientPillsPreserveDraftTextAndDeleteOnlyTheirOwnAddress() throws {
    let text = #""Lane, Kim" <kim@example.org>; zoe@example.org, unfinished"#
    let line = RecipientLine(text)
    #expect(line.pills.map(\.address.email) == ["kim@example.org", "zoe@example.org"])
    #expect(line.prefix + line.entry == text)
    #expect(line.entry == "unfinished")
    var edited = text
    edited.removeSubrange(try #require(line.pills.first).range)
    #expect(edited == "zoe@example.org, unfinished")
    let remaining = RecipientLine(edited)
    edited.removeSubrange(try #require(remaining.pills.last).range)
    #expect(edited == "unfinished")
    #expect(RecipientLine("incomplete, more").pills.isEmpty)
    for partial in ["\"Lane, K", "Zoë <zo"] {
        let value = "ada@example.org, " + partial
        let line = RecipientLine(value)
        #expect(line.pills.map(\.address.email) == ["ada@example.org"])
        #expect(line.entry == partial)
        #expect(throws: MailroomError.invalidCall) { try Address.list(value) }
    }
}
