import SwiftUI
import PsiCore

struct ComposerBarView: View {
    @Bindable var store: AppStore
    @FocusState private var isInputFocused: Bool
    @State private var hoveringAttach = false
    @State private var hoveringPrimary = false

    var body: some View {
        VStack(spacing: 8) {
            if !store.pendingAttachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(store.pendingAttachments) { attachment in
                            HStack(spacing: 6) {
                                Image(systemName: "doc.text.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(PsiTheme.textSecondary)
                                Text(attachment.filename)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(PsiTheme.textPrimary)
                                    .lineLimit(1)
                                Text(attachment.formattedSize)
                                    .font(.system(size: 11))
                                    .foregroundStyle(PsiTheme.textMuted)
                                Button {
                                    store.removeAttachment(attachment)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(PsiTheme.textSecondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(PsiTheme.pillFill))
                            .overlay(Capsule().stroke(PsiTheme.pillBorder, lineWidth: 1))
                        }
                    }
                    .padding(.horizontal, 4)
                }
                .frame(maxWidth: PsiTheme.composerMaxWidth)
            }

            // Floating capsule composer matching Grok Bot aesthetic (text-only)
            HStack(alignment: .bottom, spacing: 10) {
                // Left '+' attachment button
                Button {
                    store.presentAttachmentPicker()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(PsiTheme.textSecondary)
                        .frame(width: 30, height: 30)
                        .background(
                            Circle()
                                .fill(hoveringAttach ? PsiTheme.composerSecondaryBtnHover : PsiTheme.composerSecondaryBtn)
                        )
                }
                .buttonStyle(.plain)
                .onHover { hoveringAttach = $0 }
                .help("Attach files")

                // Expanding message text input with exact muted placeholder
                ZStack(alignment: .leading) {
                    if store.draftText.isEmpty {
                        Text("Message \(store.selectedBot.name)")
                            .font(.system(size: 14))
                            .foregroundStyle(PsiTheme.textMuted)
                            .allowsHitTesting(false)
                    }

                    TextField("", text: $store.draftText, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .foregroundStyle(PsiTheme.textPrimary)
                        .lineLimit(1...6)
                        .focused($isInputFocused)
                        .onKeyPress(.return, phases: .down) { press in
                            if press.modifiers.contains(.shift) {
                                return .ignored
                            }
                            if store.canSendCurrentDraft && !store.isGenerating {
                                store.sendCurrentMessage()
                            }
                            return .handled
                        }
                }
                .padding(.vertical, 6)

                // Right circular Send / Stop button
                let isEnabled = store.isGenerating || store.canSendCurrentDraft
                Button {
                    if store.isGenerating {
                        store.stopGenerating()
                    } else if store.canSendCurrentDraft {
                        store.sendCurrentMessage()
                    }
                } label: {
                    ZStack {
                        Circle()
                            .fill(
                                isEnabled
                                    ? Color.white.opacity(hoveringPrimary ? 0.88 : 1.0)
                                    : PsiTheme.composerSecondaryBtn
                            )

                        Image(systemName: store.isGenerating ? "stop.fill" : "arrow.up")
                            .font(.system(size: store.isGenerating ? 11 : 13, weight: .bold))
                            .foregroundStyle(isEnabled ? Color(hex: 0x111111) : Color(hex: 0x666666))
                    }
                    .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                .disabled(!isEnabled)
                .onHover { hoveringPrimary = $0 }
                .help(store.isGenerating ? "Stop generating" : "Send message")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: PsiTheme.composerMaxWidth)
            .background(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(PsiTheme.composerFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(
                        isInputFocused ? PsiTheme.composerFocusBorder : PsiTheme.composerBorder,
                        lineWidth: 1
                    )
            )
            .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 18)
        .onAppear {
            isInputFocused = true
        }
        .onChange(of: store.selectedBotID) { _, _ in
            isInputFocused = true
        }
    }
}
