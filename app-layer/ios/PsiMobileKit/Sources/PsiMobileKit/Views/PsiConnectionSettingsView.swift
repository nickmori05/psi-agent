import SwiftUI
import PsiCore

/// Keychain-backed connection sheet shared by both iOS apps.
public struct PsiConnectionSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var pilot: PilotConfig
    @State private var cloud: PsiCodeCloudConfig
    @State private var errorMessage: String?
    let includeCodeCloud: Bool
    let onSaved: () -> Void

    public init(includeCodeCloud: Bool, onSaved: @escaping () -> Void) {
        self.includeCodeCloud = includeCodeCloud
        self.onSaved = onSaved
        self._pilot = State(initialValue: PilotConfig.load() ?? PilotConfig(
            baseURL: "https://psi.example.com",
            controlURL: "",
            accessClientID: "",
            accessClientSecret: "",
            controlToken: ""
        ))
        self._cloud = State(initialValue: PsiCodeCloudConfig.load() ?? PsiCodeCloudConfig())
    }

    public var body: some View {
        ZStack {
            PsiBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Connections")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(PsiTheme.text)
                            Text("Secrets stay in the iOS Keychain.")
                                .font(.system(size: 12))
                                .foregroundStyle(PsiTheme.muted2)
                        }
                        Spacer()
                        Button("Cancel") { dismiss() }
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(PsiTheme.muted)
                            .buttonStyle(.plain)
                    }

                    section(
                        title: "Agent",
                        subtitle: "The personal agent running on your box. The app reaches it through Cloudflare Access and never holds a model key."
                    ) {
                        field("Base URL", text: $pilot.baseURL)
                        field("Control URL", text: $pilot.controlURL)
                        secureField("CF Access Client ID", text: $pilot.accessClientID)
                        secureField("CF Access Client Secret", text: $pilot.accessClientSecret)
                        secureField("Control Token", text: $pilot.controlToken)
                        Button {
                            importPilotFromClipboard()
                        } label: {
                            Label("Paste pilot.json", systemImage: "doc.on.clipboard")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(PsiTheme.muted)
                        }
                        .buttonStyle(.plain)
                    }

                    if includeCodeCloud {
                        section(
                            title: "Code history",
                            subtitle: "Read-only chat history and live running sessions from the Mac. Live presence comes from the desktop mirror."
                        ) {
                            field("Cloud URL", text: $cloud.baseURL)
                            secureField("CF Access Client ID", text: $cloud.accessClientID)
                            secureField("CF Access Client Secret", text: $cloud.accessClientSecret)
                            Button {
                                importCloudFromClipboard()
                            } label: {
                                Label("Paste code-cloud config", systemImage: "doc.on.clipboard")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(PsiTheme.muted)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if let errorMessage {
                        PsiErrorBanner(message: errorMessage)
                    }

                    Button {
                        save()
                    } label: {
                        Text("Save connections")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(PsiTheme.sendBlue, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 2)
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 32)
            }
        }
        .preferredColorScheme(.dark)
    }

    private func section<Content: View>(title: String, subtitle: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            PsiSectionLabel(title)
            Text(subtitle)
                .font(.system(size: 12))
                .foregroundStyle(PsiTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 10, content: content)
                .padding(14)
                .background(PsiTheme.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(PsiTheme.border, lineWidth: 1))
        }
    }

    private func field(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(PsiTheme.muted2)
            TextField("", text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .foregroundStyle(PsiTheme.text)
                .tint(PsiTheme.accent)
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .background(PsiTheme.panel2, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(PsiTheme.border, lineWidth: 1))
        }
    }

    private func secureField(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(PsiTheme.muted2)
            SecureField("", text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .foregroundStyle(PsiTheme.text)
                .tint(PsiTheme.accent)
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .background(PsiTheme.panel2, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(PsiTheme.border, lineWidth: 1))
        }
    }

    private func importPilotFromClipboard() {
        guard let text = PsiClipboard.readString(),
              let data = text.data(using: .utf8),
              let imported = try? JSONDecoder().decode(PilotConfig.self, from: data) else {
            errorMessage = "The clipboard does not contain a valid pilot.json."
            return
        }
        pilot = imported
        errorMessage = nil
    }

    private func importCloudFromClipboard() {
        guard let text = PsiClipboard.readString(),
              let data = text.data(using: .utf8),
              let imported = try? JSONDecoder().decode(PsiCodeCloudConfig.self, from: data) else {
            errorMessage = "The clipboard does not contain a valid code history config."
            return
        }
        cloud = imported
        errorMessage = nil
    }

    private func save() {
        do {
            try pilot.save()
            if includeCodeCloud {
                try cloud.save()
            }
            onSaved()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
