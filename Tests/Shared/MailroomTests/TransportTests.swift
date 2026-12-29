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

@Test func mailroomRequestsUseNeitherCookiesNorSharedStorage() {
    let configuration = Transport(origin: origin).session.configuration
    #expect(configuration.httpCookieStorage == nil)
    #expect(!configuration.httpShouldSetCookies)
    #expect(configuration.urlCache == nil)
    #expect(configuration.urlCredentialStorage == nil)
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
    let hint = #"{"changed":"conversations","folder":{"account":"a","path":"Projects/Inbox"}}"#
    #expect(MailroomUpdate(message: Data(hint.utf8)) == .mail)
    #expect(MailroomUpdate(message: Data(#"{"changed":"avatars"}"#.utf8)) == .mail)
    #expect(MailroomUpdate(message: Data(#"{"changed":"everything"}"#.utf8)) == .everything)
    #expect(MailroomUpdate(message: Data(#"{"changed":"conversations"}"#.utf8)) == nil)
    #expect(MailroomUpdate(message: Data(#"{"changed":"opened"}"#.utf8)) == nil)
}

@Test func messagePartsPreserveFolderBoundariesAndRejectDotSegments() throws {
    let ref = MessageRef(account: "personal", path: "Projects/Toy Box", uidValidity: 2, uid: 7)
    let url = try ref.partURL(origin: origin, id: "1.2")
    #expect(url.absoluteString == "https://mail.example/messages/personal/Projects%2FToy%20Box/2/7/1.2")
    for part in ["", ".", ".."] {
        #expect(throws: MailroomError.invalidCall) { try ref.partURL(origin: origin, id: part) }
    }
}

@Test func bundleMovesStopAtTheVisibleDateAndFlagChangesLeaveOtherFlagsOut() throws {
    let json = #"""
    {"id":"b","account":"a","repository":"test/project","date":"2026-12-10T09:12:43.123Z",
     "newest":{"title":"Test change","kind":"issue"},"threads":2,"count":5,"unread":1,"flagged":false}
    """#
    let bundle = try JSONDecoder.mailroom().decode(BundleSummary.self, from: Data(json.utf8))
    #expect(BundleScope(bundle).through == "2026-12-10T09:12:43.123Z")
    let flags = try JSONDecoder().decode([String: Bool].self, from: JSONEncoder().encode(FlagChange.seen(false)))
    #expect(flags == ["seen": false])
}

@Test func imageRequestsStayAtTheMailroomAndKeepTheOriginalQuery() throws {
    let address = "https://photos.example.org/a+b.png?width=200&name=A+B%20C"
    let remote = try #require(URL(string: address))
    let url = try MailroomClient.imageURL(for: remote, origin: origin)
    #expect(url.host() == origin.host())
    #expect(url.path() == "/images")
    #expect(!url.absoluteString.contains("+"))
    let parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
    #expect(parts.queryItems == [URLQueryItem(name: "url", value: address)])
    for invalid in ["file:///private/test", "data:text/html,bad", "https://x:y@example.org/"] {
        let url = try #require(URL(string: invalid))
        #expect(throws: MailroomError.invalidCall) { try MailroomClient.imageURL(for: url, origin: origin) }
    }
    #expect(throws: MailroomError.invalidResponse) { try MailImage(data: Data([0]), type: "text/html") }
    #expect(throws: MailroomError.invalidResponse) { try MailImage(data: Data([0]), type: "image/png;malformed") }
}

@Test func onlyTheMailroomClassifiesInlineParts() throws {
    let data = Data(#"""
    {"html":"<img src=\"cid:photo\">",
     "attachments":[
        {"id":"1","contentId":"logo","type":"image/png","name":"Signature","size":412,"inline":true},
        {"id":"2","contentId":"photo","type":"image/png","name":"Photo","size":412,"inline":false},
        {"id":"3","type":"application/pdf","name":"Invoice","size":981,"inline":false}
     ]}
    """#.utf8)
    let body = try JSONDecoder.mailroom().decode(MessageBody.self, from: data)
    #expect(body.attachments.first?.contentId == "logo")
    #expect(body.files.map(\.id) == ["2", "3"])
}

@Test func filesFromOlderMailroomsStayAccessible() throws {
    let data = Data(#"""
    {"attachments":[{"id":"1","contentId":"photo","type":"image/png","name":"Photo","size":412}]}
    """#.utf8)
    let body = try JSONDecoder.mailroom().decode(MessageBody.self, from: data)
    #expect(body.files.map(\.id) == ["1"])
}

@Test func oneRequestIncludesTheLastSaveAndKeepsItsPressThroughARetry() throws {
    let transport = Transport(origin: origin)
    let date = Date(timeIntervalSince1970: 1_800_000_000)
    let input = DraftInput(account: "a", to: [.init(email: "recipient@example.com")], subject: "Plans", markdown: "Hello")
    let draft = MessageRef(account: "a", path: "Saved", uidValidity: 8, uid: 35)
    let press = SendPress(input: input, replaces: draft, pressedAt: date)
    let recovered = try JSONDecoder().decode(SendPress.self, from: JSONEncoder().encode(press))
    for (operation, delay) in [(press, 0), (recovered, 5)] {
        let call = try transport.sendRequest(operation, now: date.addingTimeInterval(Double(delay)))
        let body = try #require(call.httpBody)
        let args = try #require(JSONSerialization.jsonObject(with: body) as? [Any])
        #expect(call.url?.path() == "/api/send")
        #expect(args.count == 4)
        let last = try #require(args[0] as? [String: Any])
        #expect((last["save"] as? [String: Any])?["markdown"] as? String == "Hello")
        #expect((last["replaces"] as? [String: Any])?["uid"] as? Int == 35)
        #expect(args[1] is NSNull)
        #expect(args[2] as? Int == delay * 1000)
        #expect(args[3] as? String == press.id.uuidString)
    }
}

@Test func searchesRequireTheExactScopeEchoOnEveryPage() throws {
    let folder = FolderRef(account: "work", path: "Sent Items")
    let search = MailroomClient.Search(text: "Café", within: .folder(folder))
    let transport = Transport(origin: origin)
    let request = try transport.request("conversations", search, 50)
    let data = try #require(request.httpBody)
    let args = try #require(JSONSerialization.jsonObject(with: data) as? [Any])
    let view = try #require(args[0] as? [String: Any])
    #expect(view["in"] as? String == "search")
    #expect(view["text"] as? String == "Café")
    #expect(args[1] as? Int == 50)
    let within = try #require(view["within"] as? [String: Any])
    #expect(within["in"] as? String == "folder")
    #expect(within["folder"] as? [String: String] == ["account": "work", "path": "Sent Items"])
    let decoder = JSONDecoder.mailroom()
    func page(_ scope: SearchScope?) throws -> Page<InboxItem> {
        struct Answer: Encodable {
            let within: SearchScope?
            let at = 50, total = 50
            let items: [InboxItem] = []
        }
        return try decoder.decode(Page<InboxItem>.self, from: JSONEncoder().encode(Answer(within: scope)))
    }
    #expect(try search.checked(page(.folder(folder))).at == 50)
    for wrong: SearchScope? in [nil, .inbox, .flagged, .folder(.init(account: "home", path: folder.path))] {
        #expect(throws: MailroomError.unsupportedSearchScope) { try search.checked(page(wrong)) }
    }
    let all = MailroomClient.Search(text: "Café", within: nil)
    #expect(try all.checked(page(nil)).within == nil)
    let fields = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(all)) as? [String: String])
    #expect(fields == ["in": "search", "text": "Café"])
}

@Test func filenamesStayWithinOnePathComponent() {
    #expect(attachmentName("Menu options.csv") == "Menu options.csv")
    #expect(attachmentName("Résumé.pdf") == "Résumé.pdf")
    #expect(attachmentName("../a\\b:notes.txt") == ".._a_b_notes.txt")
    #expect(attachmentName("..") == "Attachment")
    #expect(attachmentName(" . ") == "Attachment")
}

@Test func newAttachmentsTravelByIndexAndMissingFilesNeverSend() throws {
    let file = MailUpload(name: "a\"\r\nb.pdf", type: "text/plain\r\nOther: yes", data: Data([0, 255, 13, 10]))
    #expect(file.name == "a___b.pdf")
    #expect(file.type == "application/octet-stream")
    let input = DraftInput(account: "a", to: [], subject: "", markdown: "", attachments: [.local(file.id)])
    let press = SendPress(input: input, replaces: nil, pressedAt: .now)
    let transport = Transport(origin: origin)
    #expect(throws: MailroomError.invalidCall) { try transport.sendRequest(press) }
    let removed = MailUpload(name: "removed.txt", type: "text/plain", data: Data([1]))
    #expect(throws: MailroomError.invalidCall) { try transport.sendRequest(press, files: [file, removed]) }
    #expect(throws: MailroomError.invalidCall) { try transport.sendRequest(press, files: [removed]) }
    let request = try transport.sendRequest(press, files: [file])
    #expect(request.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data; boundary=") == true)
    let body = try #require(request.httpBody)
    let text = String(decoding: body, as: UTF8.self)
    #expect(text.contains(#"name="args""#))
    #expect(text.contains(#"{"file":{"$file":0}}"#))
    #expect(text.contains(#"name="file0"; filename="a___b.pdf""#))
    #expect(!text.contains(file.id.uuidString))
    #expect(body.range(of: file.data) != nil)
}
