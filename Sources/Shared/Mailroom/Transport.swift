import Foundation

public enum MailroomError: Error, Equatable, Sendable {
    case authorizationDenied, readOnly
    case invalidCall, invalidOrigin, invalidResponse
    case signInRequired, accessNotConfigured, sessionChanged, notDemo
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

    init(origin: URL, configuration: URLSessionConfiguration = .ephemeral) {
        self.origin = origin
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }

    deinit {
        session.invalidateAndCancel()
    }

    var hasVisitorCookie: Bool {
        let cookies = session.configuration.httpCookieStorage?.cookies(for: origin) ?? []
        return cookies.contains { $0.name == "__Host-visitor" && $0.isSecure && !$0.value.isEmpty }
    }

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
        guard let access else { return try await perform(request) }
        var authorized = request
        let token = try await access.token()
        authorized.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        do {
            return try await perform(authorized)
        } catch MailroomError.signInRequired {
            let renewed = try await access.token(rejected: token)
            authorized.setValue("Bearer " + renewed, forHTTPHeaderField: "Authorization")
            return try await perform(authorized)
        }
    }

    private func perform<Result: Decodable>(_ request: URLRequest) async throws -> Result {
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
        return try Self.decode(data, from: http)
    }

    static func decode<Result: Decodable>(_ data: Data, from response: HTTPURLResponse) throws -> Result {
        switch response.statusCode {
        case 200:
            do { return try JSONDecoder.mailroom().decode(Result.self, from: data) }
            catch { throw MailroomError.invalidResponse }
        case 400:
            throw MailroomError.invalidCall
        case 401:
            let challenge = response.value(forHTTPHeaderField: "WWW-Authenticate") ?? ""
            let scheme = challenge.split(separator: " ").first?.lowercased()
            throw scheme == "bearer" ? MailroomError.signInRequired : .accessNotConfigured
        case 403:
            throw MailroomError.invalidOrigin
        case 409:
            throw MailroomError.refused(String(decoding: data, as: UTF8.self))
        case 429, 500...599:
            let seconds = response.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init)
            throw MailroomError.unavailable(retryAfter: seconds)
        default:
            throw MailroomError.invalidResponse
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
