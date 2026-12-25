import Foundation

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

        // A dynamic public client ID is reusable. No credential goes in preferences.
        let key = "OAuth.client.v2.\(origin.absoluteString).\(issuer.absoluteString)"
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
        let response: Tokens = try await transport.oauth(request(to: endpoints.tokenEndpoint, fields: fields))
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
    func oauth<Value: Decodable>(_ original: URLRequest) async throws -> Value {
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
        case 400, 401, 403: throw MailroomError.signInRequired
        default: throw MailroomError.unavailable(retryAfter: nil)
        }
    }
}
