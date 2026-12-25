import Foundation

/// One refresh is shared by concurrent queries, attachments and the live socket.
actor AccessGrant {
    nonisolated let service: OAuthService
    private var accessToken: String?
    private var refreshToken: String?
    private var expires: Date
    private var persistence: (cache: String, store: any SessionStore)?
    private var renewing: Task<OAuthService.Tokens, Error>?

    init(service: OAuthService, tokens: OAuthService.Tokens) {
        self.service = service
        accessToken = tokens.accessToken
        refreshToken = tokens.refreshToken
        expires = .now.addingTimeInterval(Double(tokens.expiresIn))
    }

    init(service: OAuthService, session: SavedSession, store: any SessionStore) {
        self.service = service
        accessToken = session.accessToken
        refreshToken = session.refreshToken
        expires = session.expires
        persistence = (session.cache, store)
    }

    func remember(cache: String, in store: any SessionStore) throws {
        guard let accessToken, let refreshToken else { throw MailroomError.signInRequired }
        try store.write(SavedSession(origin: service.origin, cache: cache, endpoints: service.endpoints,
                                     clientID: service.clientID, accessToken: accessToken,
                                     refreshToken: refreshToken, expires: expires))
        persistence = (cache, store)
    }

    func token(rejected: String? = nil) async throws -> String {
        guard let current = accessToken else { throw MailroomError.signInRequired }
        if rejected != current, expires.timeIntervalSinceNow > 30 { return current }
        guard let refreshToken else { throw MailroomError.signInRequired }
        if let renewing {
            let renewed = try await renewing.value
            guard accessToken != nil else { throw MailroomError.signInRequired }
            return renewed.accessToken
        }
        let request = Task {
            try await service.exchange(["grant_type": "refresh_token", "refresh_token": refreshToken])
        }
        renewing = request
        defer { renewing = nil }
        let result = try await request.value
        guard accessToken != nil else { throw MailroomError.signInRequired }
        accessToken = result.accessToken
        self.refreshToken = result.refreshToken ?? refreshToken
        expires = .now.addingTimeInterval(Double(result.expiresIn))
        if let persistence { try remember(cache: persistence.cache, in: persistence.store) }
        return result.accessToken
    }

    func signOut() async throws {
        try persistence?.store.clear()
        persistence = nil
        let refresh = refreshToken
        renewing?.cancel()
        accessToken = nil
        refreshToken = nil
        guard let refresh, let endpoint = service.endpoints.revocationEndpoint else { return }
        var request = service.request(to: endpoint, fields: ["token": refresh, "token_type_hint": "refresh_token"])
        request.timeoutInterval = 5
        _ = try? await service.transport.session.data(for: request)
    }
}
