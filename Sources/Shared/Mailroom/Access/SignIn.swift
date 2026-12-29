import CryptoKit
import Foundation

/// A single, browser-bound authorization request. Only the browser ever sees the one-time PIN.
public struct SignIn: Sendable {
    package static let callbackHost = "app.trl.mx"
    package static let callbackPath = "/oauth/callback"
    static let callback = "https://\(callbackHost)\(callbackPath)"
    let url: URL
    private let state: String
    private let verifier: String
    private let service: OAuthService

    @MainActor
    public static func connect(at address: String, authenticate: (URL) async throws -> URL) async throws -> MailroomClient {
        let origin = try deployment(address)
        let access = try await authorize(through: Transport(origin: origin), authenticate: authenticate)
        do {
            let client = try await MailroomClient(personal: access)
            try await access.remember(cache: client.cache, in: SessionKeychain())
            return client
        } catch {
            try? await access.signOut()
            throw error
        }
    }

    @MainActor
    static func authorize(through transport: Transport, authenticate: (URL) async throws -> URL) async throws -> AccessGrant {
        var retried = false
        while true {
            try Task.checkCancellation()
            let service = try await OAuthService.discover(through: transport)
            let request = try Self(service: service)
            let response = try await authenticate(request.url)
            do {
                return try await request.finish(response)
            } catch is RejectedClient {
                // Access can forget a public client. Reopen the browser with fresh state and PKCE once.
                try service.forgetRegistration()
                guard !retried else { throw MailroomError.signInRequired }
                retried = true
            }
        }
    }

    static func deployment(_ address: String) throws -> URL {
        let value = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let absolute = value.contains("://") ? value : "https://" + value
        guard var parts = URLComponents(string: absolute),
              parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.fragment == nil, parts.query == nil,
              ["", "/"].contains(parts.path), parts.port == nil || parts.port == 443
        else { throw MailroomError.invalidOrigin }
        parts.scheme = "https"
        parts.host = host.lowercased()
        parts.port = nil
        parts.path = ""
        guard let origin = parts.url else { throw MailroomError.invalidOrigin }
        return origin
    }

    init(service: OAuthService) throws {
        self.service = service
        state = Self.nonce()
        verifier = Self.nonce()
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        var components = URLComponents(url: service.endpoints.authorizationEndpoint, resolvingAgainstBaseURL: false)
        components?.queryItems = [
            .init(name: "client_id", value: service.clientID),
            .init(name: "response_type", value: "code"),
            .init(name: "redirect_uri", value: Self.callback),
            .init(name: "resource", value: service.origin.absoluteString),
            .init(name: "state", value: state),
            .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256")
        ]
        guard let url = components?.url else { throw MailroomError.invalidResponse }
        self.url = url
    }

    private func finish(_ response: URL) async throws -> AccessGrant {
        let code = try authorizationCode(from: response)
        let tokens = try await service.exchange([
            "grant_type": "authorization_code", "code": code,
            "redirect_uri": Self.callback, "code_verifier": verifier
        ])
        return AccessGrant(service: service, tokens: tokens)
    }

    func authorizationCode(from callback: URL) throws -> String {
        guard var parts = URLComponents(url: callback, resolvingAgainstBaseURL: false),
              let items = parts.queryItems else { throw MailroomError.invalidResponse }
        parts.query = nil
        guard parts.string == Self.callback, items.filter({ $0.name == "state" }).map(\.value) == [state]
        else { throw MailroomError.invalidResponse }
        let codes = items.filter { $0.name == "code" }
        let errors = items.filter { $0.name == "error" }
        if let error = errors.first {
            guard codes.isEmpty, errors.count == 1, let reason = error.value else { throw MailroomError.invalidResponse }
            if let rejection = RejectedClient(rawValue: reason) { throw rejection }
            throw MailroomError.authorizationDenied
        }
        guard codes.count == 1, let code = codes.first?.value, !code.isEmpty else { throw MailroomError.invalidResponse }
        return code
    }

    private static func nonce() -> String {
        SymmetricKey(size: .bits256).withUnsafeBytes { base64URL(Data($0)) }
    }

    private static func base64URL(_ bytes: Data) -> String {
        bytes.base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
    }
}
