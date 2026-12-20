import SwiftUI
import PsiCore

struct BotFeedView: View {
    @ObservedObject var store: BotStore
    let onSelect: (Bot) -> Void
    let onAdd: () -> Void
    let onBack: () -> Void
    @State private var renameBotID: UUID?
    @State private var renameText = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                BotBubbleIconButton(systemName: "chevron.left", label: "Back to chat") {
                    onBack()
                }

                Text("Bots")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(BotTheme.textMuted)

                Spacer()

                BotBubbleIconButton(systemName: "square.and.pencil", label: "New Bot") {
                    onAdd()
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 6)
            .padding(.bottom, 8)

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(orderedBots.enumerated()), id: \.element.id) { index, bot in
                        botRow(bot)
                        if index < orderedBots.count - 1 {
                            Rectangle()
                                .fill(BotTheme.hairline)
                                .frame(height: 1)
                                .padding(.leading, 66)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 26)
            }
            .scrollIndicators(.hidden)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(BotTheme.canvasBackground)
        .alert("Rename Bot", isPresented: renamePresented) {
            TextField("Bot name", text: $renameText)
            Button("Save") {
                if let id = renameBotID {
                    store.renameBot(id: id, name: renameText)
                    PsiHaptics.success()
                }
                renameBotID = nil
            }
            .disabled(renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) {
                renameBotID = nil
            }
        } message: {
            Text("This changes the bot's name in your feed and chat header.")
        }
    }

    private var orderedBots: [Bot] {
        store.bots.sorted { lhs, rhs in
            let leftDate = store.conversations[lhs.id]?.last?.timestamp ?? .distantPast
            let rightDate = store.conversations[rhs.id]?.last?.timestamp ?? .distantPast
            if leftDate != rightDate { return leftDate > rightDate }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    private var renamePresented: Binding<Bool> {
        Binding(
            get: { renameBotID != nil },
            set: { if !$0 { renameBotID = nil } }
        )
    }

    private func botRow(_ bot: Bot) -> some View {
        let working = store.isGenerating && store.typingBotID == bot.id
        return HStack(spacing: 11) {
            PsiBotAvatar(bot: bot, size: 44)

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(bot.name)
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(BotTheme.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    if let time = lastTimeText(for: bot) {
                        Text(time)
                            .font(.system(size: 10.5))
                            .foregroundStyle(BotTheme.textMuted)
                    }
                }
                Text(previewText(for: bot, working: working))
                    .font(.system(size: 12.5))
                    .foregroundStyle(working ? BotTheme.working : BotTheme.textSecondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 10)
        .psiChatRowActions(
            onTap: { onSelect(bot) },
            onLongPress: {
                renameBotID = bot.id
                renameText = bot.name
                PsiHaptics.impact()
            }
        )
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "Rename") {
            renameBotID = bot.id
            renameText = bot.name
        }
    }

    private func previewText(for bot: Bot, working: Bool) -> String {
        if working { return "Working…" }
        guard let last = store.conversations[bot.id]?.last else { return "No messages yet" }
        let text = last.content
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            return last.attachments.isEmpty ? "…" : "Attachment"
        }
        return last.role == .user ? "You: \(text)" : text
    }

    private func lastTimeText(for bot: Bot) -> String? {
        guard let date = store.conversations[bot.id]?.last?.timestamp else { return nil }
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            let formatter = DateFormatter()
            formatter.timeStyle = .short
            formatter.dateStyle = .none
            return formatter.string(from: date)
        }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }
}
