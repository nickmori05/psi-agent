import AuthenticationServices
import SwiftUI
import UIKit
import PsiCore

private enum SettingsSheet: String, Identifiable {
    case connection
    var id: String { rawValue }
}

struct PhoneSettingsView: View {
    @ObservedObject var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    @State private var activeSheet: SettingsSheet?
    @State private var oauthSession: ASWebAuthenticationSession?
    @State private var oauthContext: OAuthPresentationContext?
    @State private var connectingGmail = false
    @State private var oauthError: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    creditCard
                    gmailCard
                    connectionCard
                    aboutCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 30)
            }
            .background(PhoneBackground())
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .sheet(item: $activeSheet) { sheet in
                Group {
                    switch sheet {
                    case .connection:
                        ConnectionEditorSheet(store: store)
                    }
                }
                .presentationDetents([.large])
            }
            .task {
                await store.refreshBalance()
                await store.refreshAccounts()
            }
        }
        .preferredColorScheme(.dark)
    }

    private var creditCard: some View {
        SettingsCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(LinearGradient(colors: [Color(red: 0.13, green: 0.40, blue: 1.0), Color(red: 0.42, green: 0.24, blue: 0.95)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        Text("D")
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                    }
                    .frame(width: 42, height: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("DeepSeek")
                            .font(.system(size: 16, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                        Text("API credits")
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    Spacer()
                    Button { Task { await store.refreshBalance() } } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.75))
                            .frame(width: 34, height: 34)
                            .background(.white.opacity(0.07), in: Circle())
                            .rotationEffect(.degrees(store.loadingBalance ? 360 : 0))
                            .animation(.linear(duration: 0.8).repeatForever(autoreverses: false), value: store.loadingBalance)
                    }
                    .buttonStyle(.plain)
                    .disabled(store.loadingBalance)
                }

                if store.loadingBalance {
                    HStack(spacing: 10) {
                        ProgressView().tint(.white.opacity(0.8))
                        Text("Reading your balance…")
                            .font(.system(size: 14))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
                } else if let primary = store.balance?.primary {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(symbol(for: primary.currency))
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.6))
                        Text(primary.totalBalance)
                            .font(.system(size: 34, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .contentTransition(.numericText())
                        Text(primary.currency.uppercased())
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white.opacity(0.4))
                    }
                    .animation(.spring(response: 0.4, dampingFraction: 0.85), value: primary.totalBalance)

                    HStack(spacing: 14) {
                        if let granted = primary.grantedBalance, !granted.isEmpty {
                            Text("Granted \(granted)")
                        }
                        if let topped = primary.toppedUpBalance, !topped.isEmpty {
                            Text("Topped up \(topped)")
                        }
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.40))
                } else {
                    Text(store.hasConfig ? "Balance unavailable" : "Connect Psi to read your DeepSeek balance")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white.opacity(0.45))
                }

                Text("Fetched through your Psi box. Your DeepSeek API key never touches this phone.")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.30))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: store.loadingBalance)
    }

    private var gmailCard: some View {
        SettingsCard {
            VStack(alignment: .leading, spacing: 13) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(LinearGradient(colors: [Color(red: 0.96, green: 0.28, blue: 0.25), Color(red: 0.70, green: 0.10, blue: 0.12)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        Image(systemName: "envelope.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .frame(width: 42, height: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Email connectors")
                            .font(.system(size: 16, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                        Text("Gmail · Google OAuth")
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    Spacer()
                    Text("\(store.accounts.count)")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.7))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(.white.opacity(0.08), in: Capsule())
                }

                if store.accounts.isEmpty {
                    Text(store.hasConfig ? "No inboxes connected yet." : "Connect Psi first.")
                        .font(.system(size: 14))
                        .foregroundStyle(.white.opacity(0.45))
                } else {
                    VStack(spacing: 8) {
                        ForEach(store.accounts) { account in
                            HStack(spacing: 10) {
                                Image(systemName: "checkmark.seal.fill")
                                    .font(.system(size: 14))
                                    .foregroundStyle(Color(red: 0.22, green: 0.78, blue: 0.48))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(account.email)
                                        .font(.system(size: 14, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.88))
                                        .lineLimit(1)
                                    if account.needsReconnect == true {
                                        Text("Needs reconnect")
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(.orange)
                                    }
                                }
                                Spacer()
                                Button { Task { await store.disconnectGmail(account) } } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(.white.opacity(0.45))
                                        .frame(width: 28, height: 28)
                                        .background(.white.opacity(0.06), in: Circle())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 9)
                            .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            .transition(.move(edge: .top).combined(with: .opacity))
                        }
                    }
                    .animation(.snappy(duration: 0.35), value: store.accounts)
                }

                Button { connectGmail() } label: {
                    HStack(spacing: 8) {
                        if connectingGmail {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: "plus")
                                .font(.system(size: 12, weight: .bold))
                        }
                        Text(connectingGmail ? "Waiting for Google…" : (store.accounts.isEmpty ? "Connect Gmail" : "Add another Gmail"))
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(
                        LinearGradient(colors: [Color(red: 0.11, green: 0.52, blue: 0.95), Color(red: 0.42, green: 0.28, blue: 0.95)], startPoint: .leading, endPoint: .trailing),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .disabled(connectingGmail)
                if let oauthError {
                    Text(oauthError)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color(red: 1.0, green: 0.45, blue: 0.45))
                        .transition(.opacity)
                }

                Text("Official Google sign-in. Adds each account with its own token; no app passwords.")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.30))
            }
        }
    }

    private var connectionCard: some View {
        SettingsCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(.white.opacity(0.09))
                        Image(systemName: "cloud.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    .frame(width: 42, height: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Psi Cloud")
                            .font(.system(size: 16, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                        Text(store.hasConfig ? "Connected" : "Not configured")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(store.hasConfig ? Color(red: 0.22, green: 0.78, blue: 0.48) : .white.opacity(0.45))
                    }
                    Spacer()
                    Circle()
                        .fill(store.hasConfig ? Color(red: 0.22, green: 0.78, blue: 0.48) : .white.opacity(0.25))
                        .frame(width: 8, height: 8)
                }
                if let base = PilotConfig.load()?.baseURL {
                    Text(base)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.35))
                        .lineLimit(1)
                }
                Button { activeSheet = .connection } label: {
                    Text("Edit connection")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.white.opacity(0.07), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var aboutCard: some View {
        HStack(spacing: 12) {
            PulseOrb(size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text("Psi")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                Text("Your operator, in your pocket.")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.38))
            }
            Spacer()
            Text("1.0")
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(.white.opacity(0.3))
        }
        .padding(.horizontal, 4)
        .padding(.top, 4)
    }

    private func connectGmail() {
        guard !connectingGmail else { return }
        connectingGmail = true
        oauthError = nil
        Task { @MainActor in
            do {
                let url = try await store.gmailOAuthURL()
                let session = ASWebAuthenticationSession(url: url, callbackURLScheme: "psi") { callbackURL, error in
                    Task { @MainActor in
                        self.connectingGmail = false
                        if let error {
                            if (error as NSError).code != ASWebAuthenticationSessionError.canceledLogin.rawValue {
                                self.oauthError = error.localizedDescription
                            }
                            return
                        }
                        guard let callbackURL,
                              let components = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false),
                              let status = components.queryItems?.first(where: { $0.name == "status" })?.value else {
                            self.oauthError = "Google did not return a result."
                            return
                        }
                        if status == "success" {
                            self.oauthError = nil
                            await store.refreshAccounts()
                        } else {
                            let reason = components.queryItems?.first(where: { $0.name == "reason" })?.value ?? "unknown"
                            self.oauthError = "Google connection failed: \(reason)"
                        }
                    }
                }
                let context = OAuthPresentationContext()
                self.oauthContext = context
                session.presentationContextProvider = context
                session.prefersEphemeralWebBrowserSession = false
                self.oauthSession = session
                if !session.start() {
                    self.connectingGmail = false
                    self.oauthError = "Could not start Google sign-in."
                }
            } catch {
                self.connectingGmail = false
                self.oauthError = error.localizedDescription
            }
        }
    }

    private func symbol(for currency: String) -> String {
        switch currency.uppercased() {
        case "USD": "$"
        case "CNY": "¥"
        case "EUR": "€"
        case "GBP": "£"
        default: "\(currency.uppercased()) "
        }
    }
}

struct SettingsCard<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(.white.opacity(0.055))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(.white.opacity(0.075), lineWidth: 1)
            )
    }
}

final class OAuthPresentationContext: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first(where: \.isKeyWindow) ?? ASPresentationAnchor()
    }
}

struct ConnectionEditorSheet: View {
    @ObservedObject var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    @State private var config: PilotConfig
    @State private var error: String?
    @State private var importing = false

    init(store: PhoneStore) {
        self.store = store
        _config = State(initialValue: PilotConfig.load() ?? PilotConfig(
            baseURL: "https://psi.example.com",
            controlURL: "",
            accessClientID: "",
            accessClientSecret: "",
            controlToken: ""
        ))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Connection")
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text("The app talks only to your Psi box, through its Cloudflare Access service token. Stored in the iOS Keychain.")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.45))
                        .fixedSize(horizontal: false, vertical: true)

                    field("Base URL", text: $config.baseURL)
                    field("Control URL", text: $config.controlURL)
                    field("CF Access Client ID", text: $config.accessClientID, secure: true)
                    field("CF Access Client Secret", text: $config.accessClientSecret, secure: true)
                    field("Control Token", text: $config.controlToken, secure: true)

                    Button {
                        if let text = UIPasteboard.general.string,
                           let data = text.data(using: .utf8),
                           let imported = try? JSONDecoder().decode(PilotConfig.self, from: data) {
                            config = imported
                            error = nil
                        } else {
                            error = "Clipboard does not contain a valid pilot.json."
                        }
                    } label: {
                        Label("Paste pilot.json from clipboard", systemImage: "doc.on.clipboard")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.8))
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)

                    if let error {
                        Text(error)
                            .font(.system(size: 13))
                            .foregroundStyle(Color(red: 1.0, green: 0.45, blue: 0.45))
                    }

                    Button {
                        do {
                            try config.save()
                            store.reloadFromSettings()
                            dismiss()
                        } catch {
                            self.error = error.localizedDescription
                        }
                    } label: {
                        Text("Save Connection")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(
                                LinearGradient(colors: [Color(red: 0.11, green: 0.52, blue: 0.95), Color(red: 0.42, green: 0.28, blue: 0.95)], startPoint: .leading, endPoint: .trailing),
                                in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                }
                .padding(20)
            }
            .background(PhoneBackground())
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func field(_ title: String, text: Binding<String>, secure: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.55))
            if secure {
                SecureField("", text: text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(12)
                    .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .foregroundStyle(.white)
            } else {
                TextField("", text: text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(12)
                    .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .foregroundStyle(.white)
            }
        }
    }
}
