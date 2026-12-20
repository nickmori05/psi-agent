import SwiftUI
import PsiCore

struct SettingsSheet: View {
    @Bindable var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var mode: ConnectionMode
    @State private var baseURL: String
    @State private var apiKey: String
    @State private var defaultModel: String
    @State private var userName: String
    @State private var userInitials: String

    init(store: AppStore) {
        self.store = store
        self._mode = State(initialValue: store.settings.mode)
        self._baseURL = State(initialValue: store.settings.baseURL)
        self._apiKey = State(initialValue: store.settings.apiKey)
        self._defaultModel = State(initialValue: store.settings.defaultModel)
        self._userName = State(initialValue: store.settings.userName)
        self._userInitials = State(initialValue: store.settings.userInitials)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("Psi Settings")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(PsiTheme.textPrimary)
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(PsiTheme.textSecondary)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(PsiTheme.pillFill))
                }
                .buttonStyle(.plain)
            }

            // Connection Mode selector
            VStack(alignment: .leading, spacing: 8) {
                Text("Backend Mode")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(PsiTheme.textSecondary)

                HStack(spacing: 8) {
                    ForEach(ConnectionMode.allCases) { option in
                        Button {
                            mode = option
                        } label: {
                            Text(option.displayName)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(mode == option ? Color(hex: 0x111111) : PsiTheme.textSecondary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 32)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(mode == option ? Color.white : PsiTheme.pillFill)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .stroke(mode == option ? Color.clear : PsiTheme.pillBorder, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if mode == .openAICompatible {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Base URL")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(PsiTheme.textSecondary)
                            Spacer()
                            Button("Ollama local") {
                                baseURL = "http://localhost:11434/v1"
                                if defaultModel == "gpt-4o-mini" { defaultModel = "llama3.2" }
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 11))
                            .foregroundStyle(PsiTheme.textMuted)
                        }
                        TextField("https://your-psi-backend.example/v1", text: $baseURL)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 10).fill(PsiTheme.composerFill))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(PsiTheme.pillBorder, lineWidth: 1))
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("API Key (optional for local servers)")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(PsiTheme.textSecondary)
                        SecureField("sk-...", text: $apiKey)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 10).fill(PsiTheme.composerFill))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(PsiTheme.pillBorder, lineWidth: 1))
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Default Model")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(PsiTheme.textSecondary)
                        TextField("gpt-4o-mini", text: $defaultModel)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 10).fill(PsiTheme.composerFill))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(PsiTheme.pillBorder, lineWidth: 1))
                    }
                }
            } else {
                Text("Preview mode streams local simulated responses so you can explore the interface before connecting your personal AI backend.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(PsiTheme.textMuted)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10).fill(PsiTheme.composerFill))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(PsiTheme.pillBorder, lineWidth: 1))
            }

            Divider().overlay(PsiTheme.pillBorder)

            // User profile row
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Display Name")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(PsiTheme.textSecondary)
                    TextField("You", text: $userName)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 10).fill(PsiTheme.composerFill))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(PsiTheme.pillBorder, lineWidth: 1))
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Avatar Initials")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(PsiTheme.textSecondary)
                    TextField("NM", text: $userInitials)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .frame(width: 90)
                        .background(RoundedRectangle(cornerRadius: 10).fill(PsiTheme.composerFill))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(PsiTheme.pillBorder, lineWidth: 1))
                }
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .buttonStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(PsiTheme.textSecondary)
                .padding(.horizontal, 12)

                Button {
                    let updated = AppSettings(
                        mode: mode,
                        baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
                        apiKey: apiKey.trimmingCharacters(in: .whitespacesAndNewlines),
                        defaultModel: defaultModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? "gpt-4o-mini"
                            : defaultModel.trimmingCharacters(in: .whitespacesAndNewlines),
                        userName: userName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? "You"
                            : userName.trimmingCharacters(in: .whitespacesAndNewlines),
                        userInitials: String(userInitials.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2))
                    )
                    store.updateSettings(updated)
                    dismiss()
                } label: {
                    Text("Save")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color(hex: 0x111111))
                        .padding(.horizontal, 18)
                        .frame(height: 32)
                        .background(Capsule().fill(Color.white))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(22)
        .frame(width: 450)
        .background(PsiTheme.canvasBackground)
        .preferredColorScheme(.dark)
    }
}
