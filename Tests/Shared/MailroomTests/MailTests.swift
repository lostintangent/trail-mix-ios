import Foundation
import Testing
@testable import Mailroom

@Test func folderIdentityIncludesTheUIDValidity() throws {
    func reference(_ path: String, _ validity: Int) throws -> MessageRef {
        let json = #"{"account":"a","path":"\#(path)","uidValidity":\#(validity),"uid":4294967295}"#
        return try JSONDecoder().decode(MessageRef.self, from: Data(json.utf8))
    }
    let message = try reference("Projects/Toy Box", 1)
    #expect(try message != reference("INBOX", 1))
    #expect(try message != reference("Projects/Toy Box", 2))
    #expect(try JSONDecoder().decode(MessageRef.self, from: JSONEncoder().encode(message)) == message)
}

@Test func replyExcludesOurAccountsAndDeduplicatesAcrossFields() throws {
    let json = #"""
    {"account":"a","path":"INBOX","uidValidity":1,"uid":17,"conversation":"c","date":"2026-10-02T01:01:01Z",
    "from":{"email":"ada@example.org"},"to":[{"email":"Sam@example.org"},{"email":"lee@example.org"}],
    "cc":[{"email":"LEE@example.org"},{"email":"ira@example.org"}],"subject":"re[2]: Trip","preview":"","hasAttachments":false,"flags":{"draft":false}}
    """#
    let message = try JSONDecoder.mailroom().decode(Message.self, from: Data(json.utf8))
    let addresses = ["sam@example.org", "other@example.org"]
    let reply = message.recipients(own: addresses, replyTo: [Address(name: nil, email: "other@example.org")], all: true)
    #expect(reply.to.map(\.email) == ["ada@example.org", "lee@example.org"])
    #expect(reply.cc.map(\.email) == ["ira@example.org"])
    #expect(message.replySubject == "re[2]: Trip")
    #expect(message.recipients(own: addresses).to == [message.from])
}
