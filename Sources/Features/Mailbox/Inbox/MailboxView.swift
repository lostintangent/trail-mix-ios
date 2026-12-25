#if os(iOS)
import Mailroom
import SwiftUI

public struct MailboxView: View {
    @State private var mailbox: Mailbox?
    @State private var restoring = true
    @State private var unavailable = false
    @State private var signingOut = false
    @State private var storageError = false

    public init() {}

    public var body: some View {
        Group {
            if restoring {
                ProgressView("Opening Mail…").task { await restore() }
            } else if signingOut {
                ProgressView("Signing Out…")
            } else if unavailable {
                ContentUnavailableView {
                    Label("Couldn’t Open Mail", systemImage: "wifi.exclamationmark")
                } description: {
                    Text("Your sign-in is saved. Check your connection and try again.")
                } actions: {
                    Button("Try Again") { restoring = true }
                    Button("Sign Out", role: .destructive) {
                        do {
                            try MailroomClient.forgetSavedSession()
                            unavailable = false
                        } catch { storageError = true }
                    }
                }
            } else if let mailbox {
                Inbox(mailbox: mailbox) {
                    // Keep the old mailbox alive until the local grant is gone. Never clear a later sign-in.
                    signingOut = true
                    Task {
                        defer { signingOut = false }
                        do {
                            try await mailbox.client.signOut()
                            self.mailbox = nil
                        } catch { storageError = true }
                    }
                }
                .id(mailbox.client.cache)
            } else {
                ConnectMailbox { mailbox = Mailbox(client: $0) }
            }
        }
        .alert("Couldn’t Sign Out", isPresented: $storageError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Unlock your iPhone and try again.")
        }
    }

    private func restore() async {
        do {
            let client = try await MailroomClient.restore()
            try Task.checkCancellation()
            mailbox = client.map(Mailbox.init)
            unavailable = false
        } catch {
            guard !Task.isCancelled else { return }
            switch error {
            case MailroomError.signInRequired, MailroomError.sessionChanged:
                unavailable = false
            default:
                unavailable = true
            }
        }
        restoring = false
    }
}
#endif
