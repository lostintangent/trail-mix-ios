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

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    VStack(spacing: 12) {
                        Image("Fox", bundle: .module)
                            .resizable()
                            .frame(width: 96, height: 96)
                            .accessibilityHidden(true)
                        Text("Trail Mix")
                            .font(.largeTitle.bold())
                            .accessibilityAddTraits(.isHeader)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Trail Mix server").font(.subheadline.weight(.medium))
                        TextField("Server", text: $address, prompt: Text("mail.example.com"))
                            .accessibilityLabel("Server")
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .textContentType(.URL)
                            .submitLabel(.go)
                            .onSubmit { if !address.isEmpty { Task { await connect() } } }
                            .padding()
                            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
                        Text("Use the address where you read Trail Mix on the web.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Button { Task { await connect() } } label: {
                        Text("Sign In").fontWeight(.semibold).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(address.isEmpty)
                    .controlSize(.large)
                    if connecting {
                        ProgressView("Connecting…")
                    } else if let errorMessage {
                        Text(errorMessage).foregroundStyle(.red).font(.callout)
                    }
                }
                .disabled(connecting)
                .frame(maxWidth: 370)
                .padding(.horizontal, 28)
                .padding(.vertical, 40)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .defaultScrollAnchor(.center, for: .alignment)
            .background(Color(.systemGroupedBackground))
        }
    }

    private func connect() async {
        guard !connecting else { return }
        connecting = true
        defer { connecting = false }
        errorMessage = nil
        do {
            #if DEBUG && targetEnvironment(simulator)
            if let test = try await MailroomClient.connectTestServer() {
                connected(test)
                return
            }
            #endif
            let client = try await SignIn.connect(at: address) { url in
                try await browser.authenticate(
                    using: url, callback: .https(host: SignIn.callbackHost, path: SignIn.callbackPath),
                    preferredBrowserSession: .ephemeral, additionalHeaderFields: [:])
            }
            connected(client)
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            return
        } catch MailroomError.secureStorage {
            errorMessage = "Couldn’t save your sign-in. Unlock your iPhone and try again."
        } catch MailroomError.invalidOrigin {
            errorMessage = "Enter the HTTPS address of your Trail Mix server without a path."
        } catch MailroomError.accessNotConfigured {
            errorMessage = "This server hasn’t enabled Managed OAuth for Trail Mix yet."
        } catch MailroomError.authorizationDenied {
            errorMessage = "Access wasn’t granted. You can sign in again when you’re ready."
        } catch MailroomError.unavailable(let delay?) {
            errorMessage = "The server is busy. Try again in \(delay) seconds."
        } catch {
            errorMessage = "Couldn’t connect. Check the server address and your connection, then try again."
        }
    }
}
#endif
