#if os(iOS)
import Mailroom
import SwiftUI
import UserNotifications

public struct MailboxView: View {
    private let cache: InboxCache?
    @State private var mailbox: Mailbox?
    // A saved page can be visible during either opening or recovery.
    private enum Phase { case opening, ready, offline, signingOut }
    @State private var phase = Phase.opening
    @State private var storageError = false
    @State private var mailLink: MailLink?
    @State private var linkError: String?
    @Environment(\.scenePhase) private var scene

    public init(cache: InboxCache? = nil) { self.cache = cache }

    public var body: some View {
        Group {
            if phase == .signingOut {
                ProgressView("Signing Out…")
            } else if let mailbox {
                Inbox(mailbox: mailbox, mailLink: $mailLink, disconnect: signOut)
                    .id(ObjectIdentifier(mailbox))
                    .safeAreaInset(edge: .bottom) {
                        if phase == .offline {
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
            } else if phase == .opening {
                ProgressView("Opening Mail…")
            } else if phase == .offline {
                ContentUnavailableView {
                    Label("Couldn’t Open Mail", systemImage: "wifi.exclamationmark")
                } description: {
                    Text("Your sign-in is saved. Check your connection and try again.")
                } actions: { recovery }
            } else {
                ConnectMailbox { mailbox = Mailbox(client: $0, cache: cache) }
            }
        }
        .task(id: phase) {
            if phase == .opening { await restore() }
        }
        .onOpenURL { url in
            guard url.scheme?.lowercased() == "mailto", phase != .signingOut else { return }
            do {
                mailLink = try MailLink(url)
            } catch MailLink.Problem.blindCopies {
                linkError = "This link includes Bcc recipients. Trail Mix can only open links with To and Cc recipients."
            } catch {
                linkError = "Check the addresses and fields in the email link."
            }
        }
        .alert("Couldn’t Open Email Link", isPresented: Binding(
            get: { linkError != nil }, set: { if !$0 { linkError = nil } }
        )) { Button("OK") { linkError = nil } } message: { Text(linkError ?? "") }
        .task(id: badgeCount) {
            guard let count = badgeCount else { return }
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            guard !Task.isCancelled else { return }
            if settings.authorizationStatus == .notDetermined {
                guard count > 0, (try? await center.requestAuthorization(options: .badge)) == true else { return }
            } else if settings.badgeSetting != .enabled {
                return
            }
            guard !Task.isCancelled else { return }
            try? await center.setBadgeCount(count)
        }
        .alert("Couldn’t Sign Out", isPresented: $storageError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Unlock your iPhone and try again.")
        }
    }

    private var badgeCount: Int? {
        guard phase == .ready, scene == .active else { return nil }
        guard let mailbox else { return 0 }
        return mailbox.inboxUnread
    }

    @ViewBuilder
    private var recovery: some View {
        Button("Try Again") { phase = .opening }
        Button("Sign Out", role: .destructive, action: signOut)
    }

    private func signOut() {
        mailLink = nil
        let previous = phase
        phase = .signingOut
        Task {
            do {
                if let mailbox {
                    try await mailbox.client.signOut()
                    mailbox.expire()
                } else {
                    try MailroomClient.forgetSavedSession()
                    cache?.clear()
                }
                self.mailbox = nil
                phase = .ready
            } catch {
                phase = previous
                storageError = true
            }
        }
    }

    private func restore() async {
        do {
            let client = try await MailroomClient.restore { saved in
                guard !Task.isCancelled, let page = cache?.page(origin: saved.origin, member: saved.cache),
                      !page.rows.isEmpty else { return }
                mailbox = Mailbox(client: saved, cache: cache, page: page)
            }
            try Task.checkCancellation()
            if let client {
                if let mailbox { mailbox.finishOpening(online: true) }
                else { mailbox = Mailbox(client: client, cache: cache) }
            } else {
                cache?.clear()
                mailbox = nil
            }
        } catch {
            guard !Task.isCancelled else { return }
            guard isSessionFailure(error) else {
                mailbox?.finishOpening(online: false)
                phase = .offline
                return
            }
            cache?.clear()
            mailbox = nil
        }
        phase = .ready
    }
}
#endif
