import AuthenticationServices
import Foundation
import Synchronization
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
    return OAuthService(endpoints: endpoints, clientID: "example", transport: Transport(origin: origin))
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
    #expect(query["redirect_uri"] == "https://app.trl.mx/oauth/callback")
    #expect(query["code_challenge_method"] == "S256")
    #expect(query["code_challenge"]?.count == 43)
    #expect(query["code_verifier"] == nil)
    let state = try #require(query["state"])
    let callback = SignIn.callback + "?state=" + state
    let valid = try #require(URL(string: callback + "&code=example"))
    let browser = ASWebAuthenticationSession.Callback.https(host: SignIn.callbackHost, path: SignIn.callbackPath)
    #expect(browser.matchesURL(valid))
    #expect(try request.authorizationCode(from: valid) == "example")
    for address in ["mx.trl.trailmix:/oauth/callback", "https://mail.example.com/oauth/callback",
                    "https://app.trl.mx/oauth/other"] {
        let url = try #require(URL(string: "\(address)?state=\(state)&code=one"))
        #expect(!browser.matchesURL(url))
        #expect(throws: MailroomError.invalidResponse) { try request.authorizationCode(from: url) }
    }
    let second = try SignIn(service: service)
    #expect(throws: MailroomError.invalidResponse) { try second.authorizationCode(from: valid) }
    let denied = try #require(URL(string: callback + "&error=access_denied"))
    #expect(throws: MailroomError.authorizationDenied) { try request.authorizationCode(from: denied) }
    // The system matcher can accept URL variants. The exchange requires the exact registered URI.
    for malformed in ["http://app.trl.mx/oauth/callback?state=\(state)&code=one",
                      "https://app.trl.mx/oauth/callback/?state=\(state)&code=one",
                      SignIn.callback + "?state=unrelated&error=invalid_client",
                      callback + "&error=invalid_client&code=one", callback + "&error=invalid_client&error=access_denied",
                      callback + "&code=one&code=two", callback + "&state=b&code=b",
                      callback + "&code=one#fragment", "https://app.trl.mx:443/oauth/callback?state=\(state)&code=one"] {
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
            let fields: [String: Any]?
            if let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                fields = try? JSONSerialization.jsonObject(with: stream) as? [String: Any]
            } else {
                fields = try? JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
            }
            #expect(fields?["client_name"] as? String == "Trail Mix")
            #expect(fields?["client_uri"] as? String == "https://github.com/lostintangent/trail-mix")
            #expect(fields?["logo_uri"] as? String == "https://raw.githubusercontent.com/lostintangent/trail-mix/main/public/icons/icon-192.png")
            #expect(fields?["redirect_uris"] as? [String] == [SignIn.callback])
            #expect(fields?["token_endpoint_auth_method"] as? String == "none")
            status = 201
            body = #"{"client_id":"example"}"#
        case ("example.cloudflareaccess.com", "/token"):
            let stream = request.httpBodyStream ?? InputStream(data: request.httpBody ?? Data())
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            let count = stream.read(&buffer, maxLength: buffer.count)
            let fields = String(decoding: buffer.prefix(max(count, 0)), as: UTF8.self).split(separator: "&")
            let redirects = fields.filter { $0.hasPrefix("redirect_uri=") }.map {
                String($0.dropFirst("redirect_uri=".count)).removingPercentEncoding
            }
            if fields.contains("grant_type=authorization_code") {
                #expect(redirects == [SignIn.callback])
            } else {
                #expect(fields.contains("grant_type=refresh_token"))
                #expect(redirects.isEmpty)
            }
            if fields.contains("client_id=forgotten") {
                status = 401
                body = #"{"error":"unauthorized_client"}"#
                break
            }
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
        case ("mail.example", "/api/move"), ("mail.example", "/api/setFlags"):
            #expect(authorization == "Bearer test-access")
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "Origin") == origin)
            body = "[]"
        case ("mail.example", "/api/send"), ("mail.example", "/api/saveDraft"), ("mail.example", "/api/cancelSend"):
            #expect(authorization == "Bearer test-access")
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "Origin") == origin)
            status = 409
            body = "Test refusal"
        case ("mail.example", "/api/accounts"):
            body = "[]"
        default:
            Issue.record("Unexpected request during the sign-in test.")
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

// These tests exercise the same deployment's cached registration.
@Suite(.serialized)
struct AccessRegistration {
    private let key = "OAuth.client.v3.https://mail.example.https://example.cloudflareaccess.com"

    private func connection() throws -> Transport {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AccessStub.self]
        return Transport(origin: try SignIn.deployment("mail.example"), configuration: configuration)
    }

    @Test func httpsSignInRegistersOnceWithoutReusingTheSchemeClient() async throws {
        let defaults = UserDefaults.standard
        let previous = "OAuth.client.v2.https://mail.example.https://example.cloudflareaccess.com"
        defaults.set("scheme-only", forKey: previous)
        defaults.removeObject(forKey: key)
        defer {
            defaults.removeObject(forKey: previous)
            defaults.removeObject(forKey: key)
        }

        let service = try await OAuthService.discover(through: connection())
        #expect(service.clientID == "example")
        #expect(defaults.string(forKey: key) == service.clientID)
        #expect(defaults.string(forKey: previous) == "scheme-only")
        defaults.set("cached", forKey: key)
        let next = try await OAuthService.discover(through: connection())
        #expect(next.clientID == "cached")

        // A grant saved before the upgrade still refreshes with the client that obtained it.
        let store = try storedGrant(clientID: "scheme-only")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AccessStub.self]
        let restored = try await MailroomClient.restore(from: store, configuration: configuration)
        #expect(restored != nil)
        #expect(try store.read()?.clientID == "scheme-only")
        #expect(defaults.string(forKey: key) == "cached")
    }

    @Test(arguments: ["error=invalid_client", "error=unauthorized_client", "code=first"])
    @MainActor func forgottenClientGetsOneFreshAuthorization(first: String) async throws {
        let defaults = UserDefaults.standard
        let other = "OAuth.client.v3.https://other.example.https://example.cloudflareaccess.com"
        defaults.set("other", forKey: other)
        defaults.set("forgotten", forKey: key)
        defer {
            defaults.removeObject(forKey: key)
            defaults.removeObject(forKey: other)
        }
        var requests: [[String: String]] = []
        let grant = try await SignIn.authorize(through: connection()) { url in
            let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
            let fields = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
            requests.append(fields)
            let state = try #require(fields["state"])
            let reply = requests.count == 1 ? first : "code=second"
            return try #require(URL(string: "\(SignIn.callback)?state=\(state)&\(reply)"))
        }
        try #require(requests.count == 2)
        #expect(requests.map { $0["client_id"] } == ["forgotten", "example"])
        #expect(requests[0]["state"] != requests[1]["state"])
        #expect(requests[0]["code_challenge"] != requests[1]["code_challenge"])
        #expect(grant.service.clientID == "example")
        #expect(defaults.string(forKey: key) == "example")
        #expect(defaults.string(forKey: other) == "other")
    }

    @Test @MainActor func denialAndRepeatedRejectionNeverLoop() async throws {
        let defaults = UserDefaults.standard
        defer { defaults.removeObject(forKey: key) }
        for denied in [true, false] {
            defaults.set("forgotten", forKey: key)
            var attempts = 0
            do {
                _ = try await SignIn.authorize(through: connection()) { url in
                    attempts += 1
                    let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
                    let state = try #require(items?.first { $0.name == "state" }?.value)
                    let error = denied ? "access_denied" : "invalid_client"
                    return try #require(URL(string: "\(SignIn.callback)?state=\(state)&error=\(error)"))
                }
                Issue.record("Access refused authorization")
            } catch let error as MailroomError {
                #expect(error == (denied ? .authorizationDenied : .signInRequired))
            }
            #expect(attempts == (denied ? 1 : 2))
            #expect(defaults.string(forKey: key) == (denied ? "forgotten" : nil))
        }
    }

    @Test func backgroundRefreshDoesNotRegisterOrRemoveAnotherClient() async throws {
        let defaults = UserDefaults.standard
        defaults.set("forgotten", forKey: key)
        defer { defaults.removeObject(forKey: key) }
        let service = try await OAuthService.discover(through: connection())
        let tokens = OAuthService.Tokens(tokenType: "bearer", resource: service.origin, expiresIn: 0,
                                         accessToken: "expired", refreshToken: "test-refresh")
        let grant = AccessGrant(service: service, tokens: tokens)
        await #expect(throws: MailroomError.signInRequired) { try await grant.token() }
        #expect(defaults.string(forKey: key) == "forgotten")
        defaults.set("replacement", forKey: key)
        try service.forgetRegistration()
        #expect(defaults.string(forKey: key) == "replacement")
    }

    @Test func personalConnectionRefreshesOnceAndAuthenticatesWrites() async throws {
        let transport = try connection()
        let origin = transport.origin
        UserDefaults.standard.removeObject(forKey: key)
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let service = try await OAuthService.discover(through: transport)
        let old = OAuthService.Tokens(
            tokenType: "bearer", resource: origin, expiresIn: 900, accessToken: "stale", refreshToken: "test-refresh")
        let client = try await MailroomClient(personal: AccessGrant(service: service, tokens: old))
        #expect(transport.session.configuration.httpCookieStorage == nil)
        try await client.verifyIdentity()
        #expect(try await client.accounts().isEmpty)
        let ref = MessageRef(account: "a", path: "example", uidValidity: 2, uid: 1)
        let press = SendPress(draft: ref, pressedAt: .now)
        let save = DraftSave(input: DraftInput(account: "a", to: [], subject: "", markdown: ""))
        await #expect(throws: MailroomError.refused("Test refusal")) { try await client.cancelSend(press.id) }
        await #expect(throws: MailroomError.refused("Test refusal")) { try await client.send(press) }
        await #expect(throws: MailroomError.refused("Test refusal")) { try await client.saveDraft(save, isAgain: false) }
        #expect(try await client.move([ref], to: .trash).isEmpty)
        #expect(try await client.setFlags([ref], .seen(true)).isEmpty)
        try await client.signOut()
        await #expect(throws: MailroomError.signInRequired) { try await client.accounts() }
    }
}

private final class MemoryStore: SessionStore, Sendable {
    private let value = Synchronization.Mutex<Data?>(nil)

    func read() throws -> SavedSession? {
        try value.withLock { data in
            try data.map { try JSONDecoder().decode(SavedSession.self, from: $0) }
        }
    }

    func write(_ session: SavedSession) throws {
        let encoded = try JSONEncoder().encode(session)
        value.withLock { $0 = encoded }
    }

    func clear() { value.withLock { $0 = nil } }
}

private func storedGrant(cache: String = "example", origin: String = "mail.example",
                         clientID: String = "example") throws -> MemoryStore {
    let issuer = try SignIn.deployment("example.cloudflareaccess.com")
    let endpoints = OAuthService.Endpoints(issuer: issuer, authorizationEndpoint: issuer.appending(path: "authorize"),
        registrationEndpoint: issuer.appending(path: "register"), tokenEndpoint: issuer.appending(path: "token"),
        revocationEndpoint: issuer.appending(path: "revoke"))
    let record = SavedSession(origin: try SignIn.deployment(origin), cache: cache, endpoints: endpoints,
                              clientID: clientID, accessToken: "expired", refreshToken: "test-refresh",
                              expires: .distantPast)
    let store = MemoryStore()
    try store.write(record)
    return store
}

@Test func relaunchRenewsAnExpiredGrantAndSignOutClearsIt() async throws {
    let store = try storedGrant()
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [AccessStub.self]
    let restored = try await MailroomClient.restore(from: store, configuration: configuration)
    let client = try #require(restored)
    #expect(client.cache == "example")
    let expiry = try #require(store.read()?.expires)
    #expect(expiry > Date.now)
    try await client.signOut()
    #expect(try store.read() == nil)
    #expect(try await MailroomClient.restore(from: store, configuration: configuration) == nil)
}

@Test func aDifferentMailroomNeverResumesEarlierWork() async throws {
    let store = try storedGrant(cache: "previous")
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [AccessStub.self]
    await #expect(throws: MailroomError.sessionChanged) {
        try await MailroomClient.restore(from: store, configuration: configuration)
    }
    #expect(try store.read() == nil)
}

private final class Offline: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
    override func stopLoading() {}
}

@Test func transientNetworkFailureKeepsTheSavedGrant() async throws {
    let store = try storedGrant()
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [Offline.self]
    await #expect(throws: (any Error).self) {
        try await MailroomClient.restore(from: store, configuration: configuration)
    }
    #expect(try store.read()?.cache == "example")
}
