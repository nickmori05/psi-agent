import SwiftUI
import PsiCore

struct BotPopoverView: View {
    @Bindable var store: AppStore
    let bot: Bot

    @State private var name: String
    @State private var tagline: String
    @State private var systemPrompt: String
    @State private var modelOverride: String

    init(store: AppStore, bot: Bot) {
        self.store = store
        self.bot = bot
        self._name = State(initialValue: bot.name)
        self._tagline = State(initialValue: bot.tagline)
        self._systemPrompt = State(initialValue: bot.systemPrompt)
        self._modelOverride = State(initialValue: bot.modelOverride ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                BotAvatarView(bot: bot, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(bot.name)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(PsiTheme.textPrimary)
                    Text(bot.tagline)
                        .font(.system(size: 12))
                        .foregroundStyle(PsiTheme.textMuted)
                }
                Spacer()
            }

            Divider().overlay(PsiTheme.pillBorder)

            VStack(alignment: .leading, spacing: 6) {
                Text("Name")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(PsiTheme.textSecondary)
                TextField("Bot name", text: $name)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 8).fill(PsiTheme.composerFill))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(PsiTheme.pillBorder, lineWidth: 1))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Chat Prompt")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(PsiTheme.textSecondary)
                Text("Instructions this bot follows in this thread.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(PsiTheme.textMuted)
                TextEditor(text: $systemPrompt)
                    .font(.system(size: 12.5))
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .frame(height: 82)
                    .background(RoundedRectangle(cornerRadius: 8).fill(PsiTheme.composerFill))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(PsiTheme.pillBorder, lineWidth: 1))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Model Override (optional)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(PsiTheme.textSecondary)
                TextField("Uses default (\(store.settings.defaultModel))", text: $modelOverride)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 8).fill(PsiTheme.composerFill))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(PsiTheme.pillBorder, lineWidth: 1))
            }

            HStack(spacing: 8) {
                Button {
                    store.clearCurrentConversation()
                    store.showBotPopover = false
                } label: {
                    Text("Clear Chat")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(PsiTheme.textSecondary)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(Capsule().fill(PsiTheme.pillFill))
                        .overlay(Capsule().stroke(PsiTheme.pillBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)

                if !bot.isDefault && store.bots.count > 1 {
                    Button {
                        store.deleteBot(bot)
                    } label: {
                        Text("Delete")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color(hex: 0xEF4444))
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                            .background(Capsule().fill(PsiTheme.pillFill))
                            .overlay(Capsule().stroke(Color(hex: 0x3D1F1F), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                Button {
                    var updated = bot
                    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmedName.isEmpty { updated.name = trimmedName }
                    updated.tagline = tagline.trimmingCharacters(in: .whitespacesAndNewlines)
                    updated.systemPrompt = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                    let trimmedModel = modelOverride.trimmingCharacters(in: .whitespacesAndNewlines)
                    updated.modelOverride = trimmedModel.isEmpty ? nil : trimmedModel
                    store.updateBot(updated)
                    store.showBotPopover = false
                } label: {
                    Text("Save")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color(hex: 0x111111))
                        .padding(.horizontal, 14)
                        .frame(height: 28)
                        .background(Capsule().fill(Color.white))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .frame(width: 310)
        .background(PsiTheme.surfaceElevated)
        .preferredColorScheme(.dark)
    }
}
