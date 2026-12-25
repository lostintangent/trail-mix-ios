import CryptoKit
import Foundation
import Testing
@testable import Mailroom

/// The server publishes these keys for this single fixture. They aren't included in the app.
private struct PushFixture: Decodable {
    struct Device: Decodable {
        let privateKey: String
        let p256dh: String
        let auth: String
    }

    struct Expected: Decodable {
        let title: String
        let body: String
        let tag: String
        let message: MessageRef
    }

    struct Payload: Decodable { let p: Data }
    let device: Device
    let body: Data
    let plaintext: String
    let shows: Expected
    let apns: Payload
}

private func base64URL(_ text: String) throws -> Data {
    var value = text.replacing("-", with: "+").replacing("_", with: "/")
    while !value.count.isMultiple(of: 4) { value += "=" }
    return try #require(Data(base64Encoded: value))
}

@Test func cryptoKitOpensTheMailroomsPaddedPush() throws {
    let file = try #require(Bundle.module.url(forResource: "push-interop", withExtension: "json"))
    let fixture = try JSONDecoder().decode(PushFixture.self, from: Data(contentsOf: file))
    let key = try P256.KeyAgreement.PrivateKey(rawRepresentation: base64URL(fixture.device.privateKey))
    let auth = try base64URL(fixture.device.auth)
    #expect(try key.publicKey.x963Representation == base64URL(fixture.device.p256dh))
    #expect(fixture.apns.p == fixture.body)
    let opened = try PushNotice.plaintext(payload: fixture.apns.p, key: key, auth: auth)
    #expect(opened == Data(fixture.plaintext.utf8))
    let notice = try PushNotice(payload: fixture.apns.p, key: key, auth: auth)
    #expect(notice.title == fixture.shows.title)
    #expect(notice.body == fixture.shows.body)
    #expect(notice.tag == fixture.shows.tag)
    #expect(notice.conversation == fixture.shows.tag)
    #expect(notice.message == fixture.shows.message)
}

@Test func invalidNotificationDestinationsAlwaysOpenInbox() throws {
    for path in ["/", "//other.example", "https://other.example/?open=a:b:c", "/?open=a:b:c#fragment",
                 "/?open=a:b:c&open=x:y:z", "/?open=a:b:%", "/?open=a", "/?open="] {
        #expect(PushNotice.destination(path) == nil)
    }
    let summary = #"{"web_push":8030,"notification":{"title":"New mail","navigate":"/"}}"#
    let notice = try PushNotice(plaintext: Data(summary.utf8))
    #expect(notice.message == nil)
    #expect(notice.conversation == nil)
}
