import Foundation

enum RejectedClient: String, Error, Decodable {
    case invalid = "invalid_client"
    case unauthorized = "unauthorized_client"
}

struct OAuthService: Sendable {
    var origin: URL { transport.origin }
    let endpoints: Endpoints
    let clientID: String
    let transport: Transport

    struct Endpoints: Codable, Sendable {
        let issuer: URL
        let authorizationEndpoint: URL
        let registrationEndpoint: URL?
        let tokenEndpoint: URL
        let revocationEndpoint: URL?

        func validate(issuer expected: URL) throws {
            guard try SignIn.deployment(issuer.absoluteString) == expected else { throw MailroomError.invalidResponse }
            for endpoint in [authorizationEndpoint, registrationEndpoint, tokenEndpoint, revocationEndpoint].compactMap({ $0 }) {
                guard Self.sameServer(endpoint, expected) else { throw MailroomError.invalidResponse }
            }
        }

        static func sameServer(_ url: URL, _ origin: URL) -> Bool {
            url.scheme == "https" && url.host() == origin.host() && (url.port ?? 443) == 443
                && url.user() == nil && url.password() == nil && url.fragment() == nil
        }
    }

    private struct Resource: Decodable {
        let resource: URL
        let authorizationServers: [URL]
    }

    struct Tokens: Decodable, Sendable {
        let tokenType: String
        let resource: URL
        let expiresIn: Int
        let accessToken: String
        let refreshToken: String?
    }

    static func discover(through transport: Transport) async throws -> Self {
        let origin = transport.origin
        var probe = URLRequest(url: origin)
        probe.setValue("application/json", forHTTPHeaderField: "Accept")
        let (_, response) = try await transport.session.data(for: probe)
        guard let http = response as? HTTPURLResponse, http.statusCode == 401,
              let challenge = http.value(forHTTPHeaderField: "WWW-Authenticate") else {
            throw MailroomError.accessNotConfigured
        }
        let metadata = try metadataURL(challenge: challenge, origin: origin)
        let resource: Resource = try await transport.oauth(URLRequest(url: metadata))
        guard Endpoints.sameServer(resource.resource, origin),
              let server = resource.authorizationServers.first,
              let issuer = try? SignIn.deployment(server.absoluteString),
              issuer.host()?.hasSuffix(".cloudflareaccess.com") == true
        else { throw MailroomError.invalidResponse }
        let discovery = issuer.appending(path: ".well-known/oauth-authorization-server")
        let endpoints: Endpoints = try await transport.oauth(URLRequest(url: discovery))
        try endpoints.validate(issuer: issuer)
        guard let registration = endpoints.registrationEndpoint else { throw MailroomError.accessNotConfigured }

        let key = registrationKey(origin: origin, issuer: issuer)
        let clientID: String
        if let existing = UserDefaults.standard.string(forKey: key), !existing.isEmpty {
            clientID = existing
        } else {
            struct Registered: Decodable { let clientId: String }
            var request = URLRequest(url: registration)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: [
                "client_name": "Trail Mix",
                "client_uri": "https://github.com/lostintangent/trail-mix",
                "logo_uri": "https://raw.githubusercontent.com/lostintangent/trail-mix/main/public/icons/icon-192.png",
                "redirect_uris": [SignIn.callback], "token_endpoint_auth_method": "none"
            ])
            let registered: Registered = try await transport.oauth(request)
            guard !registered.clientId.isEmpty else { throw MailroomError.invalidResponse }
            clientID = registered.clientId
            UserDefaults.standard.set(clientID, forKey: key)
        }
        return Self(endpoints: endpoints, clientID: clientID, transport: transport)
    }

    // Bump this version when the registration metadata changes. Only a public ID goes in preferences.
    private static func registrationKey(origin: URL, issuer: URL) -> String {
        "OAuth.client.v2.\(origin.absoluteString).\(issuer.absoluteString)"
    }

    func forgetRegistration() throws {
        let issuer = try SignIn.deployment(endpoints.issuer.absoluteString)
        let key = Self.registrationKey(origin: origin, issuer: issuer)
        // A late rejection must not remove a newer registration for the same deployment.
        if UserDefaults.standard.string(forKey: key) == clientID {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    static func metadataURL(challenge: String, origin: URL) throws -> URL {
        guard challenge.lowercased().hasPrefix("bearer "),
              let match = challenge.firstMatch(of: /(?i)\bresource_metadata\s*=\s*"([^"]+)"/),
              let url = URL(string: String(match.1)),
              Endpoints.sameServer(url, origin),
              url.path().hasPrefix("/.well-known/cloudflare-access-protected-resource")
        else { throw MailroomError.accessNotConfigured }
        return url
    }

    func exchange(_ form: [String: String]) async throws -> Tokens {
        var fields = form
        fields["resource"] = origin.absoluteString
        let response: Tokens = try await transport.oauth(request(to: endpoints.tokenEndpoint, fields: fields),
                                                         codeExchange: form["grant_type"] == "authorization_code")
        guard response.tokenType.lowercased() == "bearer", response.expiresIn > 0, !response.accessToken.isEmpty,
              try SignIn.deployment(response.resource.absoluteString) == origin
        else { throw MailroomError.invalidResponse }
        return response
    }

    func request(to url: URL, fields: [String: String]) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        let pairs = fields.merging(["client_id": clientID]) { _, id in id }.map { name, value in
            name + "=" + (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        }
        request.httpBody = Data(pairs.joined(separator: "&").utf8)
        return request
    }
}

extension Transport {
    private struct Rejection: Decodable { let error: RejectedClient }

    func oauth<Value: Decodable>(_ original: URLRequest, codeExchange: Bool = false) async throws -> Value {
        var request = original
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw MailroomError.invalidResponse }
        switch http.statusCode {
        case 200, 201:
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            guard let result = try? decoder.decode(Value.self, from: data) else { throw MailroomError.invalidResponse }
            return result
        case 400, 401, 403:
            if codeExchange, let rejection = try? JSONDecoder().decode(Rejection.self, from: data) {
                throw rejection.error
            }
            throw MailroomError.signInRequired
        default: throw MailroomError.unavailable(retryAfter: nil)
        }
    }
}
