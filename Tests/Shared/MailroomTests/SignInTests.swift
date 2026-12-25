import Foundation
import Testing
@testable import Mailroom

private func exampleService() throws -> OAuthService {
    let origin = try SignIn.deployment("mail.example.com")
    let issuer = try SignIn.deployment("example.cloudflareaccess.com")
    let endpoints = OAuthService.Endpoints(
        issuer: issuer, authorizationEndpoint: issuer.appending(path: "authorize"),
        registrationEndpoint: issuer.appending(path: "register"), tokenEndpoint: issuer.appending(path: "token"),
        revocationEndpoint: issuer.appending(path: "revoke"))
    try endpoints.validate(issuer: issuer)
    return OAuthService(origin: origin, endpoints: endpoints, clientID: "example", transport: Transport(origin: origin))
}

@Test func signInStaysOnTheChosenDeploymentAndIssuer() throws {
    let service = try exampleService()
    #expect(try SignIn.deployment("  https://MAIL.example.com/  ") == service.origin)
    for invalid in ["http://mail.example.com", "mail.example.com/api", "user@mail.example.com", "mail.example.com?x=1"] {
        #expect(throws: MailroomError.invalidOrigin) { try SignIn.deployment(invalid) }
    }
    let path = "/.well-known/cloudflare-access-protected-resource/"
    let challenge = #"Bearer realm="OAuth", error="invalid_token", resource_metadata="https://mail.example.com\#(path)""#
    #expect(try OAuthService.metadataURL(challenge: challenge, origin: service.origin).path() == path)
    #expect(throws: MailroomError.accessNotConfigured) {
        try OAuthService.metadataURL(challenge: challenge.replacing("mail.example.com", with: "other.example.com"),
                                     origin: service.origin)
    }
    #expect(throws: MailroomError.invalidResponse) { try service.endpoints.validate(issuer: service.origin) }
}

@Test func callbackMustMatchTheAuthorizationThatOpenedTheSheet() throws {
    let service = try exampleService()
    let request = try SignIn(service: service)
    let components = try #require(URLComponents(url: request.url, resolvingAgainstBaseURL: false))
    let items = try #require(components.queryItems)
    let query = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    #expect(query["resource"] == service.origin.absoluteString)
    #expect(query["redirect_uri"] == "mx.trl.trailmix:/oauth/callback")
    #expect(query["code_challenge_method"] == "S256")
    #expect(query["code_challenge"]?.count == 43)
    #expect(query["code_verifier"] == nil)
    let state = try #require(query["state"])
    let callback = SignIn.callback + "?state=" + state
    let valid = try #require(URL(string: callback + "&code=example"))
    #expect(try request.authorizationCode(from: valid) == "example")
    let second = try SignIn(service: service)
    #expect(throws: MailroomError.invalidResponse) { try second.authorizationCode(from: valid) }
    let denied = try #require(URL(string: callback + "&error=access_denied"))
    #expect(throws: MailroomError.authorizationDenied) { try request.authorizationCode(from: denied) }
    for malformed in [callback + "&code=one&code=two", callback + "&state=b&code=b",
                      callback + "&code=one#fragment", "mx.trl.trailmix://oauth/callback?state=\(state)&code=one"] {
        let url = try #require(URL(string: malformed))
        #expect(throws: MailroomError.invalidResponse) { try request.authorizationCode(from: url) }
    }
}

/// The entire exchange uses reserved example names. No request leaves this URL session.
private final class AccessStub: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        let issuer = "https://example.cloudflareaccess.com"
        let origin = "https://mail.example"
        let challenge = #"Bearer realm="OAuth", resource_metadata="\#(origin)/.well-known/cloudflare-access-protected-resource/""#
        let authorization = request.value(forHTTPHeaderField: "Authorization")
        var status = 200
        let body: String
        switch (url.host(), url.path()) {
        case ("mail.example", ""), ("mail.example", "/"):
            status = 401
            body = "{}"
        case ("mail.example", "/.well-known/cloudflare-access-protected-resource/"):
            body = #"{"resource":"\#(origin)","authorization_servers":["\#(issuer)"]}"#
        case ("example.cloudflareaccess.com", "/.well-known/oauth-authorization-server"):
            body = #"""
            {"issuer":"\#(issuer)","authorization_endpoint":"\#(issuer)/authorize",
             "registration_endpoint":"\#(issuer)/register","token_endpoint":"\#(issuer)/token",
             "revocation_endpoint":"\#(issuer)/revoke"}
            """#
        case ("example.cloudflareaccess.com", "/register"):
            status = 201
            body = #"{"client_id":"example"}"#
        case ("example.cloudflareaccess.com", "/token"):
            body = #"""
            {"token_type":"bearer","expires_in":900,"scope":"","resource":"https://mail.example/",
             "access_token":"test-access","refresh_token":"test-refresh"}
            """#
        case ("example.cloudflareaccess.com", "/revoke"):
            body = ""
        case ("mail.example", "/api/thisDevice"):
            if authorization != "Bearer test-access" {
                status = 401
                body = "{}"
            } else {
                body = #"{"cache":"example","notified":false}"#
            }
        case ("mail.example", "/api/accounts"):
            body = "[]"
        default:
            Issue.record("An unexpected request escaped the read-only client.")
            status = 403
            body = ""
        }
        guard let response = HTTPURLResponse(
            url: url, statusCode: status, httpVersion: nil,
            headerFields: status == 401 ? ["WWW-Authenticate": challenge] : [:])
        else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Test func personalConnectionRefreshesOnceAndRejectsEveryWriteLocally() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [AccessStub.self]
    let origin = try SignIn.deployment("mail.example")
    let transport = Transport(origin: origin, configuration: configuration)
    let key = "OAuth.client.https://mail.example.https://example.cloudflareaccess.com"
    defer { UserDefaults.standard.removeObject(forKey: key) }
    let service = try await OAuthService.discover(through: transport)
    let old = OAuthService.Tokens(
        tokenType: "bearer", resource: origin, expiresIn: 900, accessToken: "stale", refreshToken: "test-refresh")
    let client = try await MailroomClient(personal: AccessGrant(service: service, tokens: old))
    #expect(client.isPersonal)
    try await client.verifyIdentity()
    #expect(try await client.accounts().isEmpty)
    let ref = MessageRef(account: "a", path: "example", uidValidity: 2, uid: 1)
    let press = SendPress(draft: ref, pressedAt: .now)
    let save = DraftSave(input: DraftInput(account: "a", to: [], subject: "", markdown: ""))
    await #expect(throws: MailroomError.readOnly) { try await client.cancelSend(press.id) }
    await #expect(throws: MailroomError.readOnly) { try await client.send(press) }
    await #expect(throws: MailroomError.readOnly) { try await client.saveDraft(save, isAgain: false) }
    await #expect(throws: MailroomError.readOnly) { try await client.move([ref], to: .trash) }
    await client.signOut()
    await #expect(throws: MailroomError.signInRequired) { try await client.accounts() }
}
