import Foundation

/// Opening the socket invalidates all visible snapshots, including on the first connection.
public enum MailroomUpdate: Equatable, Sendable {
    case opened
    case accounts
    case folders(account: String)
    case conversations(folder: FolderRef)
    case outbox
    case avatars
    case everything

    init?(message: Data) {
        struct Hint: Decodable {
            let changed: String
            let account: String?
            let folder: FolderRef?
        }
        guard let hint = try? JSONDecoder().decode(Hint.self, from: message) else { return nil }
        switch hint.changed {
        case "accounts": self = .accounts
        case "folders":
            guard let account = hint.account else { return nil }
            self = .folders(account: account)
        case "conversations":
            guard let folder = hint.folder else { return nil }
            self = .conversations(folder: folder)
        case "outbox": self = .outbox
        case "avatars": self = .avatars
        case "everything": self = .everything
        default: return nil
        }
    }
}

extension Transport {
    func updates(access: AccessGrant?) async throws -> AsyncThrowingStream<MailroomUpdate, Error> {
        var parts = URLComponents(url: origin, resolvingAgainstBaseURL: false)
        parts?.scheme = origin.scheme == "https" ? "wss" : "ws"
        parts?.path = "/updates"
        guard let url = parts?.url else { throw MailroomError.invalidOrigin }
        var request = URLRequest(url: url)
        request.setValue(origin.absoluteString, forHTTPHeaderField: "Origin")
        if let access {
            let token = try await access.token()
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        }
        let socket = session.webSocketTask(with: request)
        socket.maximumMessageSize = 65_536
        return AsyncThrowingStream { stream in
            let listener = Task {
                socket.resume()
                defer { socket.cancel(with: .goingAway, reason: nil) }
                do {
                    // A pong confirms the upgrade before the first refetch.
                    try await withCheckedThrowingContinuation { (ready: CheckedContinuation<Void, Error>) in
                        socket.sendPing { error in
                            if let error { ready.resume(throwing: error) }
                            else { ready.resume() }
                        }
                    }
                    stream.yield(.opened)
                    while !Task.isCancelled {
                        let data: Data
                        switch try await socket.receive() {
                        case .string(let message): data = Data(message.utf8)
                        case .data(let message): data = message
                        @unknown default: continue
                        }
                        if let update = MailroomUpdate(message: data) {
                            stream.yield(update)
                            if update == .everything { break }
                        }
                    }
                    stream.finish()
                } catch {
                    stream.finish(throwing: MailroomError.unavailable(retryAfter: nil))
                }
            }
            stream.onTermination = { _ in
                listener.cancel()
                socket.cancel(with: .goingAway, reason: nil)
            }
        }
    }
}
