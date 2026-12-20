import SwiftUI
import PsiCore

private func psiTimeLabel(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.timeStyle = .short
    formatter.dateStyle = .none
    return formatter.string(from: date)
}

/// A single chat turn in the shared Psi Code visual language.
public struct PsiMessageRow: View {
    let message: ChatMessage
    let bot: Bot?
    let showAvatar: Bool
    let showTimestamp: Bool
    let assistantBubbleColor: Color?
    let userBubbleColor: Color
    let userTextColor: Color
    let assistantTextColor: Color
    let avatarAtBottom: Bool
    let bubbleCornerRadius: CGFloat
    let bubbleTail: Bool
    let textSelectable: Bool

    public init(
        message: ChatMessage,
        bot: Bot? = nil,
        showAvatar: Bool = false,
        showTimestamp: Bool = true,
        assistantBubbleColor: Color? = nil,
        userBubbleColor: Color = PsiTheme.userBubble,
        userTextColor: Color = PsiTheme.userBubbleText,
        assistantTextColor: Color = PsiTheme.text,
        avatarAtBottom: Bool = false,
        bubbleCornerRadius: CGFloat = 10,
        bubbleTail: Bool = false,
        textSelectable: Bool = true
    ) {
        self.message = message
        self.bot = bot
        self.showAvatar = showAvatar
        self.showTimestamp = showTimestamp
        self.assistantBubbleColor = assistantBubbleColor
        self.userBubbleColor = userBubbleColor
        self.userTextColor = userTextColor
        self.assistantTextColor = assistantTextColor
        self.avatarAtBottom = avatarAtBottom
        self.bubbleCornerRadius = bubbleCornerRadius
        self.bubbleTail = bubbleTail
        self.textSelectable = textSelectable
    }

    public var body: some View {
        Group {
            if message.role == .user {
                userRow
            } else {
                assistantRow
            }
        }
        .transition(.asymmetric(
            insertion: .move(edge: .bottom).combined(with: .opacity),
            removal: .opacity
        ))
    }

    private var userRow: some View {
        HStack {
            Spacer(minLength: 42)
            VStack(alignment: .trailing, spacing: 5) {
                if let preview = message.replyPreview, let replyRole = message.replyRole {
                    replyPreview(preview, role: replyRole)
                }

                if !message.attachments.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(message.attachments) { attachment in
                                PsiAttachmentThumbnail(attachment: attachment)
                            }
                        }
                    }
                    .frame(maxWidth: 310, alignment: .trailing)
                }

                if !message.content.isEmpty {
                    PsiMarkdown(
                        message.content,
                        textColor: userTextColor,
                        size: 15,
                        selectable: textSelectable
                    )
                        .padding(.horizontal, 13)
                        .padding(.vertical, 9)
                        .background {
                            PsiBubbleBackground(
                                color: userBubbleColor,
                                cornerRadius: bubbleCornerRadius,
                                isSent: true,
                                hasTail: bubbleTail
                            )
                        }
                        .overlay {
                            if !bubbleTail {
                                RoundedRectangle(cornerRadius: bubbleCornerRadius, style: .continuous)
                                    .stroke(Color.white.opacity(0.04), lineWidth: 0.5)
                            }
                        }
                        .frame(maxWidth: 310, alignment: .trailing)
                }

                if let reaction = message.reaction, !reaction.isEmpty {
                    Text(reaction)
                        .font(.system(size: 12))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(PsiTheme.panel2, in: Capsule())
                        .overlay(Capsule().stroke(PsiTheme.border, lineWidth: 0.5))
                }

                if showTimestamp {
                    Text(psiTimeLabel(message.timestamp))
                        .font(.system(size: 10))
                        .foregroundStyle(PsiTheme.userTime)
                        .padding(.trailing, 2)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func replyPreview(_ preview: String, role: MessageRole) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(role == .user ? "You" : (bot?.name ?? "Bot"))
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(PsiTheme.muted)
            Text(preview)
                .font(.system(size: 12))
                .foregroundStyle(PsiTheme.text.opacity(0.82))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .overlay(alignment: .leading) {
            Capsule()
                .fill(userBubbleColor)
                .frame(width: 2)
                .padding(.vertical, 6)
        }
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .frame(maxWidth: 270, alignment: .leading)
    }

    private var assistantRow: some View {
        HStack(alignment: avatarAtBottom ? .bottom : .top, spacing: 8) {
            if showAvatar, let bot {
                PsiBotAvatar(bot: bot, size: 24)
                    .padding(avatarAtBottom ? .bottom : .top, 1)
            }

            VStack(alignment: .leading, spacing: 7) {
                if !message.content.isEmpty {
                    assistantContent
                }
                if message.isStreaming && message.content.isEmpty {
                    PsiWorkingRow()
                }
                if let reaction = message.reaction, !reaction.isEmpty {
                    Text(reaction)
                        .font(.system(size: 12))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(PsiTheme.panel2, in: Capsule())
                        .overlay(Capsule().stroke(PsiTheme.border, lineWidth: 0.5))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var assistantContent: some View {
        if let assistantBubbleColor {
            PsiMarkdown(
                message.content,
                textColor: assistantTextColor,
                size: 15,
                selectable: textSelectable
            )
                .padding(.horizontal, 13)
                .padding(.vertical, 9)
                .background {
                    PsiBubbleBackground(
                        color: assistantBubbleColor,
                        cornerRadius: bubbleCornerRadius,
                        isSent: false,
                        hasTail: bubbleTail
                    )
                }
                .overlay {
                    if !bubbleTail {
                        RoundedRectangle(cornerRadius: bubbleCornerRadius, style: .continuous)
                            .stroke(Color.white.opacity(0.04), lineWidth: 0.5)
                    }
                }
                .frame(maxWidth: 310, alignment: .leading)
        } else {
            PsiMarkdown(
                message.content,
                textColor: assistantTextColor,
                size: 15,
                selectable: textSelectable
            )
        }
    }
}

/// The bottom composer shared by both apps. The send button becomes the Psi Code stop button while working.
public struct PsiComposerBar: View {
    @Binding var text: String
    let placeholder: String
    let isBusy: Bool
    let canSend: Bool
    let onSend: () -> Void
    let onStop: () -> Void

    public init(
        text: Binding<String>,
        placeholder: String,
        isBusy: Bool,
        canSend: Bool,
        onSend: @escaping () -> Void,
        onStop: @escaping () -> Void
    ) {
        self._text = text
        self.placeholder = placeholder
        self.isBusy = isBusy
        self.canSend = canSend
        self.onSend = onSend
        self.onStop = onStop
    }

    public var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(placeholder, text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...5)
                .font(.system(size: 16))
                .foregroundStyle(PsiTheme.text)
                .tint(PsiTheme.accent)
                .padding(.vertical, 9)
                .padding(.horizontal, 12)
                .background(PsiTheme.panel2, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(PsiTheme.border, lineWidth: 1)
                )
                .onSubmit(onSend)

            Button {
                if isBusy { onStop() } else { onSend() }
            } label: {
                ZStack {
                    Circle()
                        .fill(isBusy || canSend ? PsiTheme.sendBlue : PsiTheme.panel3)
                    if isBusy {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(PsiTheme.text)
                            .frame(width: 9, height: 9)
                    } else {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(isBusy || canSend ? Color.white : PsiTheme.muted2)
                    }
                }
                .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
            .disabled(!isBusy && !canSend)
            .accessibilityLabel(isBusy ? "Stop" : "Send")
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 7)
    }
}

public struct PsiConnectBanner: View {
    let title: String
    let actionTitle: String
    let action: () -> Void

    public init(title: String, actionTitle: String = "Connect", action: @escaping () -> Void) {
        self.title = title
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                PsiCubeMark(size: 16, color: PsiTheme.accent)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(PsiTheme.text)
                Spacer(minLength: 8)
                Text(actionTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(PsiTheme.accent)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(PsiTheme.muted2)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 10)
            .background(PsiTheme.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(PsiTheme.border, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

public struct PsiErrorBanner: View {
    let message: String
    let retryTitle: String?
    let retry: (() -> Void)?

    public init(message: String, retryTitle: String? = nil, retry: (() -> Void)? = nil) {
        self.message = message
        self.retryTitle = retryTitle
        self.retry = retry
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(PsiTheme.danger)
            Text(message)
                .font(.system(size: 12.5))
                .foregroundStyle(PsiTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            if let retryTitle, let retry {
                Button(retryTitle, action: retry)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(PsiTheme.text)
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(PsiTheme.panel, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(PsiTheme.danger.opacity(0.25), lineWidth: 1)
        )
    }
}


/// Rounded iMessage-style bubble with an optional bottom tail.
private struct PsiBubbleBackground: View {
    let color: Color
    let cornerRadius: CGFloat
    let isSent: Bool
    let hasTail: Bool

    var body: some View {
        ZStack(alignment: isSent ? .bottomTrailing : .bottomLeading) {
            if hasTail {
                PsiBubbleTail(isSent: isSent)
                    .fill(color)
                    .frame(width: 9, height: 8)
                    .offset(x: isSent ? 5 : -5, y: 2)
            }
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(color)
        }
    }
}

private struct PsiBubbleTail: Shape {
    let isSent: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        if isSent {
            path.move(to: CGPoint(x: 0, y: 0))
            path.addLine(to: CGPoint(x: rect.width, y: 0))
            path.addQuadCurve(
                to: CGPoint(x: rect.width, y: rect.height),
                control: CGPoint(x: rect.width, y: rect.height * 0.7)
            )
        } else {
            path.move(to: CGPoint(x: 0, y: 0))
            path.addLine(to: CGPoint(x: rect.width, y: 0))
            path.addQuadCurve(
                to: CGPoint(x: 0, y: rect.height),
                control: CGPoint(x: 0, y: rect.height * 0.7)
            )
        }
        path.closeSubpath()
        return path
    }
}
