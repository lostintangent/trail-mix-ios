import Foundation
import Security

/// One device-bound grant. No message data or credentials go into preferences.
struct SavedSession: Codable, Sendable {
    let origin: URL
    let cache: String
    let endpoints: OAuthService.Endpoints
    let clientID: String
    let accessToken: String
    let refreshToken: String
    let expires: Date

    func service(configuration: URLSessionConfiguration) throws -> OAuthService {
        let issuer = try SignIn.deployment(endpoints.issuer.absoluteString)
        guard issuer.host()?.hasSuffix(".cloudflareaccess.com") == true,
              !clientID.isEmpty, !accessToken.isEmpty, !refreshToken.isEmpty, !cache.isEmpty
        else { throw MailroomError.invalidResponse }
        try endpoints.validate(issuer: issuer)
        #if DEBUG && targetEnvironment(simulator)
        let testing = origin == SessionKeychain.testOrigin
        #else
        let testing = false
        #endif
        if !testing {
            guard try SignIn.deployment(origin.absoluteString) == origin else { throw MailroomError.invalidOrigin }
        }
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        return OAuthService(origin: origin, endpoints: endpoints, clientID: clientID,
                            transport: Transport(origin: origin, configuration: configuration))
    }
}

protocol SessionStore: Sendable {
    func read() throws -> SavedSession?
    func write(_ session: SavedSession) throws
    func clear() throws
}

struct SessionKeychain: SessionStore {
    #if DEBUG && targetEnvironment(simulator)
    static var testOrigin: URL? {
        guard let port = UserDefaults.standard.string(forKey: "TestServerPort").flatMap(UInt16.init),
              let name = UserDefaults.standard.string(forKey: "TestDraftStore"), UUID(uuidString: name) != nil
        else { return nil }
        return URL(string: "http://localhost:\(port)")
    }
    #endif

    private var query: [String: Any] {
        var account = "active"
        #if DEBUG && targetEnvironment(simulator)
        if let name = UserDefaults.standard.string(forKey: "TestDraftStore"), UUID(uuidString: name) != nil {
            account = "test." + name
        }
        #endif
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "mx.trl.TrailMix.access",
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false
        ]
    }

    func read() throws -> SavedSession? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw MailroomError.secureStorage }
        return try JSONDecoder().decode(SavedSession.self, from: data)
    }

    func write(_ session: SavedSession) throws {
        let values: [String: Any] = [
            kSecValueData as String: try JSONEncoder().encode(session),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        var status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(values) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw MailroomError.secureStorage }
    }

    func clear() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw MailroomError.secureStorage }
    }
}

extension MailroomClient {
    public static func restore(preview: @MainActor @Sendable (Self) -> Void = { _ in }) async throws -> Self? {
        try await restore(from: SessionKeychain(), configuration: .ephemeral, preview: preview)
    }

    static func restore(from store: any SessionStore, configuration: URLSessionConfiguration,
                        preview: @MainActor @Sendable (Self) -> Void = { _ in }) async throws -> Self? {
        guard let session = try store.read() else { return nil }
        let service = try session.service(configuration: configuration)
        let grant = AccessGrant(service: service, session: session, store: store)
        do {
            let client = Self(resuming: grant, cache: session.cache)
            await preview(client)
            #if DEBUG && targetEnvironment(simulator)
            if client.origin == SessionKeychain.testOrigin && UserDefaults.standard.bool(forKey: "TestOffline") {
                throw URLError(.notConnectedToInternet)
            }
            #endif
            try await client.verifyIdentity()
            return client
        } catch MailroomError.signInRequired {
            try store.clear()
            throw MailroomError.signInRequired
        } catch MailroomError.sessionChanged {
            try store.clear()
            throw MailroomError.sessionChanged
        }
    }

    public static func forgetSavedSession() throws {
        try SessionKeychain().clear()
    }

    #if DEBUG && targetEnvironment(simulator)
    /// UI tests supply a loopback server instead of running the browser authorization sheet.
    public static func connectTestServer() async throws -> Self? {
        guard let origin = SessionKeychain.testOrigin else { return nil }
        let issuer = URL(string: "https://test.cloudflareaccess.com")!
        let endpoints = OAuthService.Endpoints(
            issuer: issuer, authorizationEndpoint: issuer, registrationEndpoint: nil,
            tokenEndpoint: issuer, revocationEndpoint: nil)
        let service = OAuthService(origin: origin, endpoints: endpoints, clientID: "test", transport: Transport(origin: origin))
        let tokens = OAuthService.Tokens(tokenType: "bearer", resource: origin, expiresIn: 86400,
                                         accessToken: "test", refreshToken: "test")
        let grant = AccessGrant(service: service, tokens: tokens)
        let client = try await Self(personal: grant)
        let accounts = try await client.accounts()
        guard !accounts.isEmpty, accounts.allSatisfy({ $0.provider == "demo" }) else { throw MailroomError.notDemo }
        try await grant.remember(cache: client.cache, in: SessionKeychain())
        return client
    }
    #endif
}
