#if os(iOS)
import AuthenticationServices
import Mailroom
import SwiftUI

struct ConnectMailbox: View {
    let connected: (MailroomClient) -> Void
    @State private var address = "trl.mx"
    @State private var errorMessage: String?
    @State private var connecting = false
    @Environment(\.webAuthenticationSession) private var browser
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Server", text: $address, prompt: Text("mail.example.com"))
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textContentType(.URL)
                        .accessibilityLabel("Server")
                    Button("Sign In", systemImage: "person.crop.circle") {
                        Task { await connect(demo: false) }
                    }
                    .disabled(address.isEmpty)
                } header: {
                    Text("Trail Mix server")
                } footer: {
                    Text("Sign in with Cloudflare Access to read your existing mail. This build won’t mark messages as read or send mail. Sign in again after closing the app.")
                }
                if connecting {
                    ProgressView("Connecting…")
                } else if let errorMessage {
                    Text(errorMessage).foregroundStyle(.red).accessibilityLabel(errorMessage)
                }
                Section {
                    Button("Try the Demo", systemImage: "tray.full") {
                        Task { await connect(demo: true) }
                    }
                } footer: {
                    Text("Explore a temporary mailbox with sample messages on Trail Mix’s demo server.")
                }
            }
            .disabled(connecting)
            .navigationTitle("Connect to Trail Mix")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { dismiss() } }
            }
        }
        .interactiveDismissDisabled(connecting)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func connect(demo: Bool) async {
        guard !connecting else { return }
        connecting = true
        defer { connecting = false }
        errorMessage = nil
        do {
            if demo {
                #if DEBUG
                if let value = UserDefaults.standard.string(forKey: "TestDemoPort"), let port = UInt16(value) {
                    connected(try await .localDemo(port: port))
                    return
                }
                #endif
                connected(try await .demo())
            } else {
                let request = try await SignIn.start(at: address)
                let response = try await browser.authenticate(
                    using: request.url, callback: .customScheme(SignIn.scheme),
                    preferredBrowserSession: .ephemeral, additionalHeaderFields: [:])
                connected(try await request.finish(response))
            }
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            return
        } catch MailroomError.invalidOrigin {
            errorMessage = "Enter the HTTPS address of your Trail Mix server without a path."
        } catch MailroomError.accessNotConfigured {
            errorMessage = "This server hasn’t enabled Managed OAuth for Trail Mix yet."
        } catch MailroomError.authorizationDenied {
            errorMessage = "Access wasn’t granted. You can sign in again when you’re ready."
        } catch MailroomError.unavailable(let delay) where delay != nil {
            errorMessage = "The server is busy. Try again in \(delay ?? 60) seconds."
        } catch {
            errorMessage = "Couldn’t connect. Check the server address and your connection, then try again."
        }
    }
}
#endif
