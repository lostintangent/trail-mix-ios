import Foundation

public enum MailroomError: Error, Equatable, Sendable {
    case authorizationDenied, secureStorage
    case invalidCall, invalidOrigin, invalidResponse
    case signInRequired, accessNotConfigured, sessionChanged
    #if DEBUG
    case notDemo
    #endif
    case refused(String)
    case unavailable(retryAfter: Int?)

    /// The owner of the operation keeps its identifier and decides when to stop.
    public func retryDelay(afterFailures count: Int) -> Duration? {
        guard case .unavailable(let minimum) = self else { return nil }
        let seconds = min(30, 1 << min(5, max(0, count - 1)))
        return .seconds(max(minimum ?? 0, seconds))
    }
}

/// No call, including a search, puts its arguments in the URL.
final class Transport: Sendable {
    let origin: URL
    let session: URLSession

    init(origin: URL, configuration: URLSessionConfiguration = .ephemeral, visitor: Bool = false) {
        self.origin = origin
        if !visitor {
            configuration.httpCookieStorage = nil
            configuration.httpShouldSetCookies = false
        }
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }

    deinit {
        session.invalidateAndCancel()
    }

    #if DEBUG
    var hasVisitorCookie: Bool {
        let cookies = session.configuration.httpCookieStorage?.cookies(for: origin) ?? []
        return cookies.contains { $0.name == "__Host-visitor" && $0.isSecure && !$0.value.isEmpty }
    }
    #endif

    func request<each Value: Encodable>(_ name: String, _ values: repeat each Value) throws -> URLRequest {
        var request = URLRequest(url: origin.appending(path: "api").appending(path: name))
        request.httpMethod = "POST"
        request.setValue(origin.absoluteString, forHTTPHeaderField: "Origin")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(Arguments(values: (repeat each values)))
        return request
    }

    func answer<Result: Decodable>(_ request: URLRequest, access: AccessGrant? = nil) async throws -> Result {
        let (data, http) = try await response(for: request, access: access)
        return try Self.decode(data, from: http)
    }

    func bytes(at url: URL, access: AccessGrant?) async throws -> Data {
        let (data, http) = try await response(for: URLRequest(url: url), access: access)
        guard http.statusCode == 200 else { throw Self.failure(http) }
        return data
    }

    func image(at url: URL, access: AccessGrant?) async throws -> MailImage {
        let (data, http) = try await response(for: URLRequest(url: url), access: access)
        guard http.statusCode == 200 else { throw Self.failure(http) }
        return try MailImage(data: data, type: http.mimeType ?? "")
    }

    private func response(for request: URLRequest, access: AccessGrant?) async throws -> (Data, HTTPURLResponse) {
        guard let access else { return try await perform(request) }
        var authorized = request
        let token = try await access.token()
        authorized.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        let result = try await perform(authorized)
        guard result.1.statusCode == 401, Self.failure(result.1) == .signInRequired else { return result }
        let renewed = try await access.token(rejected: token)
        authorized.setValue("Bearer " + renewed, forHTTPHeaderField: "Authorization")
        return try await perform(authorized)
    }

    private func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try Task.checkCancellation()
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch URLError.cancelled {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            throw MailroomError.unavailable(retryAfter: nil)
        }
        guard let http = response as? HTTPURLResponse else { throw MailroomError.invalidResponse }
        return (data, http)
    }

    static func decode<Result: Decodable>(_ data: Data, from response: HTTPURLResponse) throws -> Result {
        switch response.statusCode {
        case 200:
            do { return try JSONDecoder.mailroom().decode(Result.self, from: data) }
            catch { throw MailroomError.invalidResponse }
        case 409:
            throw MailroomError.refused(String(decoding: data, as: UTF8.self))
        default:
            throw failure(response)
        }
    }

    private static func failure(_ response: HTTPURLResponse) -> MailroomError {
        switch response.statusCode {
        case 400: return .invalidCall
        case 401:
            let challenge = response.value(forHTTPHeaderField: "WWW-Authenticate") ?? ""
            return challenge.split(separator: " ").first?.lowercased() == "bearer" ? .signInRequired : .accessNotConfigured
        case 403: return .invalidOrigin
        case 429, 500...599:
            return .unavailable(retryAfter: response.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init))
        default: return .invalidResponse
        }
    }
}

/// A missing positional argument is null. Synthesized Encodable omits absent object fields.
private struct Arguments<each Value: Encodable>: Encodable {
    let values: (repeat each Value)

    func encode(to encoder: Encoder) throws {
        var arguments = encoder.unkeyedContainer()
        repeat try arguments.encode(each values)
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
