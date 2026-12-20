import SwiftUI
import PsiCore

struct BotMessageActionOverlay: View {
    let message: ChatMessage
    let botName: String
    let onReaction: (String) -> Void
    let onReply: () -> Void
    let onCopy: () -> Void
    let onDismiss: () -> Void

    private let reactions = ["❤️", "👍", "👎", "😂", "‼️", "❓"]

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.42)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: onDismiss)

            VStack(spacing: 10) {
                HStack(spacing: 2) {
                    ForEach(reactions, id: \.self) { emoji in
                        Button {
                            onReaction(emoji)
                        } label: {
                            Text(emoji)
                                .font(.system(size: 26))
                                .frame(width: 38, height: 42)
                                .background(
                                    message.reaction == emoji ? Color.white.opacity(0.14) : Color.clear,
                                    in: Circle()
                                )
                        }
                        .buttonStyle(BotBubbleButtonStyle())
                        .accessibilityLabel("React \(emoji)")
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.13), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.35), radius: 16, y: 8)

                VStack(spacing: 0) {
                    actionRow(icon: "arrowshape.turn.up.left", title: "Reply", action: onReply)
                    Rectangle()
                        .fill(Color.white.opacity(0.10))
                        .frame(height: 0.5)
                    actionRow(icon: "doc.on.doc", title: "Copy", action: onCopy)
                }
                .frame(width: 224)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.white.opacity(0.13), lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 96)
        }
        .preferredColorScheme(.dark)
    }

    private func actionRow(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 20)
                Text(title)
                    .font(.system(size: 15, weight: .medium))
                Spacer()
            }
            .foregroundStyle(BotTheme.textPrimary)
            .padding(.horizontal, 14)
            .frame(height: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(BotBubbleButtonStyle())
    }
}
