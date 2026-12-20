import SwiftUI
import PsiCore

struct SidebarRailView: View {
    @Bindable var store: AppStore
    @State private var hoveredBotID: UUID?
    @State private var hoveredAdd = false
    @State private var hoveredGrid = false
    @State private var hoveredProfile = false

    var body: some View {
        VStack(spacing: 0) {
            // Clearance for native macOS traffic light window controls
            Color.clear
                .frame(height: 44)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 14) {
                    ForEach(store.bots) { bot in
                        botRailItem(for: bot)
                    }

                    // Bare '+' button directly below the bot(s)
                    Button {
                        store.showNewBotSheet = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 17, weight: .regular))
                            .foregroundStyle(hoveredAdd ? PsiTheme.textPrimary : PsiTheme.textSecondary)
                            .scaleEffect(hoveredAdd ? 1.12 : 1.0)
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                            .animation(.spring(response: 0.22, dampingFraction: 0.78), value: hoveredAdd)
                    }
                    .buttonStyle(.plain)
                    .onHover { hoveredAdd = $0 }
                    .help("New bot (⌘N)")
                }
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity)
            }

            Spacer(minLength: 12)

            // Bottom utility stack: 2x2 grid + classic basic NM profile picture
            VStack(spacing: 12) {
                Button {
                    store.showDirectorySheet = true
                } label: {
                    Image(systemName: "square.grid.2x2")
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(hoveredGrid ? PsiTheme.textPrimary : PsiTheme.textSecondary)
                        .frame(width: 34, height: 34)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(hoveredGrid ? PsiTheme.railHoverFill : Color.clear)
                        )
                        .animation(.easeOut(duration: 0.14), value: hoveredGrid)
                }
                .buttonStyle(.plain)
                .onHover { hoveredGrid = $0 }
                .help("All bots (⌘K)")

                Button {
                    store.showSettingsSheet = true
                } label: {
                    ZStack {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color(hex: 0x9BA1AC),
                                        Color(hex: 0x6D7480)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                        Text(userInitials)
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .tracking(-0.2)
                            .foregroundStyle(Color.white)
                    }
                    .frame(width: 32, height: 32)
                    .overlay(
                        Circle()
                            .stroke(
                                hoveredProfile ? Color.white.opacity(0.45) : Color.clear,
                                lineWidth: 1.5
                            )
                    )
                    .scaleEffect(hoveredProfile ? 1.05 : 1.0)
                    .animation(.spring(response: 0.22, dampingFraction: 0.8), value: hoveredProfile)
                }
                .buttonStyle(.plain)
                .onHover { hoveredProfile = $0 }
                .help("Settings & API Connection (⌘,)")
            }
            .padding(.bottom, 16)
        }
        .frame(width: PsiTheme.railWidth)
        .background(PsiTheme.railBackground)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(PsiTheme.hairline)
                .frame(width: 1)
        }
    }

    private var userInitials: String {
        let cleaned = store.settings.userInitials.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty { return "NM" }
        return String(cleaned.prefix(2)).uppercased()
    }

    @ViewBuilder
    private func botRailItem(for bot: Bot) -> some View {
        let isHovered = hoveredBotID == bot.id

        Button {
            withAnimation(.snappy(duration: 0.22)) {
                store.selectBot(bot)
            }
        } label: {
            BotAvatarView(bot: bot, size: 30)
                .scaleEffect(isHovered ? 1.10 : 1.0)
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
                .animation(.spring(response: 0.22, dampingFraction: 0.78), value: isHovered)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredBotID = hovering ? bot.id : (hoveredBotID == bot.id ? nil : hoveredBotID)
        }
        .help(bot.name)
    }
}
