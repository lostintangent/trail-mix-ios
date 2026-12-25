import Foundation

/// Keep the grant in memory for the first read-only connection. Refreshes share a single exchange.
actor AccessGrant {
    nonisolated let service: OAuthService
    private var accessToken: String?
    private var refreshToken: String?
    private var expires: Date
    private var renewing: Task<OAuthService.Tokens, Error>?

    init(service: OAuthService, tokens: OAuthService.Tokens) {
        self.service = service
        accessToken = tokens.accessToken
        refreshToken = tokens.refreshToken
        expires = .now.addingTimeInterval(Double(tokens.expiresIn))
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
        return result.accessToken
    }

    func signOut() async {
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
