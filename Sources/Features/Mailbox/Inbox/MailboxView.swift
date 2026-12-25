#if os(iOS)
import Mailroom
import SwiftUI

public struct MailboxView: View {
    private let cache: InboxCache?
    @State private var mailbox: Mailbox?
    @State private var restoring = true
    @State private var unavailable = false
    @State private var signingOut = false
    @State private var storageError = false

    public init(cache: InboxCache? = nil) { self.cache = cache }

    public var body: some View {
        Group {
            if signingOut {
                ProgressView("Signing Out…")
            } else if let mailbox {
                Inbox(mailbox: mailbox, connected: !restoring && !unavailable, disconnect: signOut)
                    .id(mailbox.client.cache)
                    .safeAreaInset(edge: .bottom) {
                        if unavailable && !restoring {
                            HStack {
                                Label("Saved Inbox", systemImage: "wifi.exclamationmark")
                                Spacer()
                                recovery
                            }
                            .font(.subheadline)
                            .padding()
                            .background(.regularMaterial)
                        }
                    }
            } else if restoring {
                ProgressView("Opening Mail…")
            } else if unavailable {
                ContentUnavailableView {
                    Label("Couldn’t Open Mail", systemImage: "wifi.exclamationmark")
                } description: {
                    Text("Your sign-in is saved. Check your connection and try again.")
                } actions: { recovery }
            } else {
                ConnectMailbox { mailbox = Mailbox(client: $0, cache: cache) }
            }
        }
        .task(id: restoring) {
            if restoring { await restore() }
        }
        .alert("Couldn’t Sign Out", isPresented: $storageError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Unlock your iPhone and try again.")
        }
    }

    @ViewBuilder
    private var recovery: some View {
        Button("Try Again") { restoring = true }
        Button("Sign Out", role: .destructive, action: signOut)
    }

    private func signOut() {
        signingOut = true
        Task {
            defer { signingOut = false }
            do {
                if let mailbox {
                    try await mailbox.client.signOut()
                    mailbox.expire()
                } else {
                    try MailroomClient.forgetSavedSession()
                    cache?.clear()
                }
                self.mailbox = nil
                unavailable = false
            } catch { storageError = true }
        }
    }

    private func restore() async {
        do {
            let client = try await MailroomClient.restore { saved in
                guard let page = cache?.page(origin: saved.origin, member: saved.cache), !page.rows.isEmpty else { return }
                mailbox = Mailbox(client: saved, cache: cache, page: page)
            }
            try Task.checkCancellation()
            if let client {
                if mailbox == nil { mailbox = Mailbox(client: client, cache: cache) }
            } else {
                mailbox = nil
                cache?.clear()
            }
            unavailable = false
        } catch {
            guard !Task.isCancelled else { return }
            if isSessionFailure(error) {
                cache?.clear()
                mailbox = nil
                unavailable = false
            } else {
                unavailable = true
            }
        }
        restoring = false
    }
}
#endif
