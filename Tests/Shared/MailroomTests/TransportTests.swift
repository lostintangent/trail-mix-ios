import Foundation
import Testing
@testable import Mailroom

private let origin = URL(string: "https://mail.example")!

@Test func callsArePrivatePostsAndKeepPositionalNulls() throws {
    let transport = Transport(origin: origin)
    let device = try transport.request("thisDevice")
    #expect(device.httpBody == Data("[]".utf8))
    let search = try transport.request("conversations", ["in": "search", "text": "alice"], 50)
    #expect(search.httpMethod == "POST")
    #expect(search.url?.absoluteString == "https://mail.example/api/conversations")
    #expect(search.value(forHTTPHeaderField: "Origin") == origin.absoluteString)
    #expect(search.value(forHTTPHeaderField: "Accept") == "application/json")
    #expect(search.value(forHTTPHeaderField: "Content-Type") == "application/json")
    let input = DraftInput(account: "a", to: [Address(email: "friend@example.com")], subject: "", markdown: "")
    let save = DraftSave(input: input)
    let request = try transport.request("saveDraft", save.input, save.replaces, save.id.uuidString, true)
    let body = try #require(request.httpBody)
    let args = try #require(JSONSerialization.jsonObject(with: body) as? [Any])
    #expect(args.count == 4)
    let object = try #require(args[0] as? [String: Any])
    #expect(object["inReplyTo"] == nil)
    #expect(args[1] is NSNull)
    #expect(args[2] as? String == save.id.uuidString)
    #expect(args[3] as? Bool == true)
}

@Test func demoSessionsShareNeitherCookiesNorCache() throws {
    let one = Transport(origin: origin)
    let two = Transport(origin: origin)
    #expect(one.session.configuration.urlCache == nil)
    #expect(one.session.configuration.urlCredentialStorage == nil)
    let cookie = try #require(HTTPCookie(properties: [
        .name: "__Host-visitor", .value: "test", .domain: "mail.example", .path: "/", .secure: "TRUE"
    ]))
    one.session.configuration.httpCookieStorage?.setCookie(cookie)
    #expect(one.hasVisitorCookie)
    #expect(!two.hasVisitorCookie)
}

@Test func onlyTransientFailuresGetABackoff() throws {
    func response(_ status: Int, _ headers: [String: String] = [:]) throws -> String? {
        let http = try #require(HTTPURLResponse(url: origin, statusCode: status, httpVersion: nil, headerFields: headers))
        return try Transport.decode(Data((status == 200 ? "null" : "Reason").utf8), from: http)
    }
    #expect(try response(200) == nil)
    #expect(throws: MailroomError.invalidCall) { try response(400) }
    #expect(throws: MailroomError.invalidOrigin) { try response(403) }
    #expect(throws: MailroomError.refused("Reason")) { try response(409) }
    #expect(throws: MailroomError.accessNotConfigured) { try response(401) }
    #expect(throws: MailroomError.signInRequired) {
        try response(401, ["WWW-Authenticate": "Bearer realm=\"OAuth\""])
    }
    #expect(throws: MailroomError.invalidResponse) { try response(302) }
    #expect(throws: MailroomError.unavailable(retryAfter: nil)) { try response(503) }
    #expect(throws: MailroomError.unavailable(retryAfter: 60)) { try response(429, ["Retry-After": "60"]) }
    let unavailable = MailroomError.unavailable(retryAfter: nil)
    #expect((1...7).map { unavailable.retryDelay(afterFailures: $0) } == [1, 2, 4, 8, 16, 30, 30].map { .seconds($0) })
    #expect(MailroomError.unavailable(retryAfter: 60).retryDelay(afterFailures: 3) == .seconds(60))
    #expect(MailroomError.refused("Reason").retryDelay(afterFailures: 1) == nil)
}

@Test func elapsedTimeStartsAtThePressEvenAfterRestoringIt() throws {
    let draft = MessageRef(account: "a", path: "D", uidValidity: 5, uid: 2)
    let press = SendPress(draft: draft, pressedAt: Date(timeIntervalSince1970: 1_800_000_000))
    let restored = try JSONDecoder().decode(SendPress.self, from: JSONEncoder().encode(press))
    #expect(restored.id == press.id)
    #expect(restored.waited(at: press.pressedAt.addingTimeInterval(-4)) == 0)
    #expect(restored.waited(at: press.pressedAt.addingTimeInterval(2.5)) == 2_500)
}

@Test func aHintOnlyNamesWhatToRefetch() {
    let folder = FolderRef(account: "a", path: "Projects/Inbox")
    let hint = #"{"changed":"conversations","folder":{"account":"a","path":"Projects/Inbox"}}"#
    #expect(MailroomUpdate(message: Data(hint.utf8)) == .conversations(folder: folder))
    #expect(MailroomUpdate(message: Data(#"{"changed":"everything"}"#.utf8)) == .everything)
    #expect(MailroomUpdate(message: Data(#"{"changed":"conversations"}"#.utf8)) == nil)
    #expect(MailroomUpdate(message: Data(#"{"changed":"opened"}"#.utf8)) == nil)
}
