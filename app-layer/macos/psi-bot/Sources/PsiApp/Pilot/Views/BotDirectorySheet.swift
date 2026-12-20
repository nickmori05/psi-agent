import SwiftUI
import PsiCore

struct BotDirectorySheet: View {
    @Bindable var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""

    private var filteredBots: [Bot] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return store.bots }
        return store.bots.filter {
            $0.name.lowercased().contains(query) || $0.tagline.lowercased().contains(query)
        }
    }

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Text("Your AI Bots")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(PsiTheme.textPrimary)

                Spacer()

                Button {
                    dismiss()
                    store.showNewBotSheet = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .bold))
                        Text("New Bot")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(Color(hex: 0x111111))
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background(Capsule().fill(Color.white))
                }
                .buttonStyle(.plain)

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

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(PsiTheme.textMuted)
                TextField("Filter bots…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(PsiTheme.textPrimary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10).fill(PsiTheme.composerFill))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(PsiTheme.pillBorder, lineWidth: 1))

            ScrollView {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(filteredBots) { bot in
                        let isSelected = store.selectedBotID == bot.id
                        let count = store.conversations[bot.id]?.count ?? 0

                        Button {
                            store.selectBot(bot)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                BotAvatarView(bot: bot, size: 34)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(bot.name)
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(PsiTheme.textPrimary)
                                    Text(bot.tagline)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(PsiTheme.textMuted)
                                        .lineLimit(1)
                                    Text(count == 0 ? "No messages" : "\(count) messages")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(PsiTheme.textSecondary)
                                }
                                Spacer()
                            }
                            .padding(12)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(isSelected ? PsiTheme.railSelectedFill : PsiTheme.composerFill)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(isSelected ? Color(hex: 0x454545) : PsiTheme.pillBorder, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 520, height: 420)
        .background(PsiTheme.canvasBackground)
        .preferredColorScheme(.dark)
    }
}
