import SwiftUI
import PsiCore

struct TopBarView: View {
    @Bindable var store: AppStore
    @State private var hoveringPill = false

    var body: some View {
        ZStack {
            // Subtle top fade so scrolling messages melt cleanly behind the floating pill
            LinearGradient(
                colors: [
                    PsiTheme.canvasBackground,
                    PsiTheme.canvasBackground.opacity(0.85),
                    PsiTheme.canvasBackground.opacity(0.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 78)
            .allowsHitTesting(false)

            HStack {
                Spacer()

                // Centered enlarged active bot capsule pill
                Button {
                    store.showBotPopover.toggle()
                } label: {
                    HStack(spacing: 10) {
                        BotAvatarView(
                            bot: store.selectedBot,
                            size: 28
                        )
                        Text(store.selectedBot.name)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(PsiTheme.textPrimary)
                    }
                    .padding(.leading, 10)
                    .padding(.trailing, 18)
                    .frame(height: 44)
                    .background(
                        Capsule()
                            .fill(hoveringPill ? PsiTheme.pillHoverFill : PsiTheme.pillFill)
                    )
                    .overlay(
                        Capsule()
                            .stroke(PsiTheme.pillBorder, lineWidth: 1)
                    )
                    .animation(.easeOut(duration: 0.15), value: hoveringPill)
                    .animation(.snappy(duration: 0.22), value: store.selectedBotID)
                }
                .buttonStyle(.plain)
                .onHover { hoveringPill = $0 }
                .popover(isPresented: $store.showBotPopover, arrowEdge: .bottom) {
                    BotPopoverView(store: store, bot: store.selectedBot)
                }

                Spacer()
            }
        }
        .padding(.top, 14)
    }
}
