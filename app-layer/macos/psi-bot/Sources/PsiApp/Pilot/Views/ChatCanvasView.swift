import AppKit
import SwiftUI
import PsiCore

struct ChatCanvasView: View {
    @Bindable var store: AppStore

    var body: some View {
        ZStack {
            PsiTheme.canvasBackground

            if store.currentMessages.isEmpty && !store.isCurrentBotTyping {
                emptyStateView
            } else {
                messageScrollView
            }
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 14) {
            if let errorMessage = store.activeErrorMessage {
                errorRetryRow(message: errorMessage)
            } else {
                BotAvatarView(
                    bot: store.selectedBot,
                    size: 48
                )
                .padding(.bottom, 2)

                Text(store.selectedBot.name)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(PsiTheme.textPrimary)

                Text(store.selectedBot.tagline)
                    .font(.system(size: 13))
                    .foregroundStyle(PsiTheme.textMuted)

                if store.settings.mode == .preview {
                    Button {
                        store.showSettingsSheet = true
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(Color(hex: 0x22C55E))
                                .frame(width: 6, height: 6)
                            Text("Local preview · Connect API")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(PsiTheme.textSecondary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(PsiTheme.pillFill))
                        .overlay(Capsule().stroke(PsiTheme.pillBorder, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 6)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, 60)
    }

    private var messageScrollView: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(spacing: 22) {
                    ForEach(Array(store.currentMessages.enumerated()), id: \.element.id) { index, message in
                        if Self.shouldShowTimestamp(index: index, messages: store.currentMessages) {
                            TimestampDivider(date: message.timestamp)
                        }
                        MessageRowView(
                            message: message,
                            bot: store.selectedBot,
                            onCopy: { store.copyText(message.content) },
                            onRegenerate: { store.regenerateMessage(message) }
                        )
                        .id(message.id)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }

                    if store.isCurrentBotTyping {
                        TypingIndicatorRowView(bot: store.selectedBot)
                            .id("typing-indicator")
                            .transition(
                                .scale(scale: 0.9, anchor: .bottomLeading)
                                    .combined(with: .opacity)
                            )
                    }

                    if let errorMessage = store.activeErrorMessage {
                        errorRetryRow(message: errorMessage)
                            .padding(.top, 6)
                    }

                    Color.clear
                        .frame(height: 160)
                        .id("bottom-anchor")
                }
                .animation(.spring(response: 0.3, dampingFraction: 0.85), value: store.currentMessages.count)
                .animation(.spring(response: 0.28, dampingFraction: 0.85), value: store.isCurrentBotTyping)
                .frame(maxWidth: PsiTheme.contentMaxWidth)
                .padding(.horizontal, 24)
                .padding(.top, 86)
                .padding(.bottom, 0)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: store.currentMessages.count) { _, _ in
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(40))
                    withAnimation(.easeOut(duration: 0.22)) {
                        proxy.scrollTo("bottom-anchor", anchor: .bottom)
                    }
                }
            }
            .onChange(of: store.currentMessages.last?.reaction) { _, _ in
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(40))
                    withAnimation(.easeOut(duration: 0.22)) {
                        proxy.scrollTo("bottom-anchor", anchor: .bottom)
                    }
                }
            }
            .onAppear {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(80))
                    proxy.scrollTo("bottom-anchor", anchor: .bottom)
                }
            }
            .onChange(of: store.selectedBotID) { _, _ in
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(80))
                    proxy.scrollTo("bottom-anchor", anchor: .bottom)
                }
            }
            .onChange(of: store.isCurrentBotTyping) { _, isTyping in
                if isTyping {
                    withAnimation(.easeOut(duration: 0.22)) {
                        proxy.scrollTo("bottom-anchor", anchor: .bottom)
                    }
                }
            }
        }
    }

    private static func shouldShowTimestamp(index: Int, messages: [ChatMessage]) -> Bool {
        guard index > 0 else { return true }
        let gap = messages[index].timestamp.timeIntervalSince(messages[index - 1].timestamp)
        return gap > 300
    }

    // Styled directly after the screenshot's minimalist center error row + "Try again" pill
    private func errorRetryRow(message: String) -> some View {
        HStack(spacing: 12) {
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(PsiTheme.textSecondary)
                .lineLimit(2)

            Button {
                store.retryLastMessage()
            } label: {
                Text("Try again")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(PsiTheme.textPrimary)
                    .padding(.horizontal, 14)
                    .frame(height: 30)
                    .background(Capsule().fill(PsiTheme.pillFill))
                    .overlay(Capsule().stroke(PsiTheme.pillBorder, lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
    }
}

// MARK: - iMessage / Grok-Bot Typing Indicator Bubble

private struct TypingIndicatorRowView: View {
    let bot: Bot

    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            BotAvatarView(bot: bot, size: 24)
                .padding(.bottom, 2)

            ZStack(alignment: .bottomLeading) {
                // Signature iMessage trailing tail dots tucked at bottom-left of bubble
                Circle()
                    .fill(PsiTheme.userBubbleFill)
                    .overlay(Circle().stroke(PsiTheme.userBubbleBorder, lineWidth: 0.8))
                    .frame(width: 9, height: 9)
                    .offset(x: -1, y: 1)

                Circle()
                    .fill(PsiTheme.userBubbleFill)
                    .overlay(Circle().stroke(PsiTheme.userBubbleBorder, lineWidth: 0.8))
                    .frame(width: 5, height: 5)
                    .offset(x: -5, y: 5)

                // Main rounded dark bubble with 3 smoothly pulsing dots
                TimelineView(.animation) { timeline in
                    let t = timeline.date.timeIntervalSinceReferenceDate
                    HStack(spacing: 5) {
                        ForEach(0..<3, id: \.self) { idx in
                            let wave = sin(t * 5.2 - Double(idx) * 0.85)
                            let normalized = (wave + 1.0) * 0.5 // 0...1
                            Circle()
                                .fill(Color(hex: 0xD8D8D8))
                                .frame(width: 6.5, height: 6.5)
                                .opacity(0.35 + normalized * 0.65)
                                .offset(y: -normalized * 3.0 + 1.2)
                        }
                    }
                    .padding(.horizontal, 15)
                    .frame(height: 36)
                    .background(
                        Capsule()
                            .fill(PsiTheme.userBubbleFill)
                    )
                    .overlay(
                        Capsule()
                            .stroke(PsiTheme.userBubbleBorder, lineWidth: 1)
                    )
                }
            }
            .padding(.bottom, 4)

            Spacer()
        }
    }
}

// MARK: - Message Row

private struct MessageRowView: View {
    let message: ChatMessage
    let bot: Bot
    let onCopy: () -> Void
    let onRegenerate: () -> Void

    @State private var isHovered = false
    @State private var justCopied = false

    var body: some View {
        if message.role == .user {
            userBubble
        } else {
            assistantRow
        }
    }

    private var accentColor: Color {
        Color(rgb: bot.color)
    }

    private var accentTextColor: Color {
        Color.white
    }

    private var userBubble: some View {
        HStack {
            Spacer(minLength: 90)
            VStack(alignment: .trailing, spacing: 5) {
                if !message.attachments.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(message.attachments) { attachment in
                            HStack(spacing: 5) {
                                Image(systemName: "doc.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(PsiTheme.textSecondary)
                                Text(attachment.filename)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(PsiTheme.textPrimary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(PsiTheme.pillFill))
                            .overlay(Capsule().stroke(PsiTheme.pillBorder, lineWidth: 1))
                        }
                    }
                }

                if !message.content.isEmpty {
                    Text(message.content)
                        .font(.system(size: 14.5))
                        .foregroundStyle(accentTextColor)
                        .textSelection(.enabled)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 9)
                        .background(
                            MessageBubbleBackground(color: accentColor, isSent: true)
                        )
                        .frame(maxWidth: 540, alignment: .trailing)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if let reaction = message.reaction {
                    ReactionBadge(emoji: reaction)
                        .offset(x: -8, y: 7)
                }
            }
        }
    }

    private var assistantRow: some View {
        VStack(alignment: .leading, spacing: 5) {
            MarkdownContentView(text: message.content)
                .equatable()
                .padding(.horizontal, 13)
                .padding(.vertical, 9)
                .background(
                    MessageBubbleBackground(color: Color(hex: 0x2C2C2E), isSent: false)
                )
                .frame(maxWidth: 560, alignment: .leading)

            if !message.content.isEmpty {
                HStack(spacing: 10) {
                    Button {
                        onCopy()
                        justCopied = true
                        Task {
                            try? await Task.sleep(nanoseconds: 1_400_000_000)
                            justCopied = false
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: justCopied ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 11))
                            Text(justCopied ? "Copied" : "Copy")
                                .font(.system(size: 11.5))
                        }
                        .foregroundStyle(PsiTheme.textMuted)
                    }
                    .buttonStyle(.plain)

                    Button {
                        onRegenerate()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11))
                            Text("Retry")
                                .font(.system(size: 11.5))
                        }
                        .foregroundStyle(PsiTheme.textMuted)
                    }
                    .buttonStyle(.plain)
                }
                .opacity(isHovered ? 1 : 0)
                .animation(.easeOut(duration: 0.14), value: isHovered)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onHover { isHovered = $0 }
    }
}

private struct ReactionBadge: View {
    let emoji: String

    var body: some View {
        Text(emoji)
            .font(.system(size: 12))
            .padding(.horizontal, 5)
            .padding(.vertical, 3)
            .background(
                Capsule()
                    .fill(Color(hex: 0x2C2C2E))
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
            )
            .overlay(
                Capsule().stroke(Color.white.opacity(0.08), lineWidth: 0.8)
            )
    }
}

private struct TimestampDivider: View {
    let date: Date

    var body: some View {
        Text(Self.formatter.string(from: date))
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(PsiTheme.textMuted)
            .frame(maxWidth: .infinity, alignment: .center)
    }

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "h:mm a"
        return f
    }()
}

private struct MessageBubbleBackground: View {
    let color: Color
    let isSent: Bool

    var body: some View {
        ZStack(alignment: isSent ? .bottomTrailing : .bottomLeading) {
            BubbleTail(isSent: isSent)
                .fill(color)
                .frame(width: 9, height: 8)
                .offset(x: isSent ? 5 : -5, y: 2)
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(color)
        }
    }
}

private struct BubbleTail: Shape {
    let isSent: Bool

    func path(in rect: CGRect) -> Path {
        var p = Path()
        if isSent {
            p.move(to: CGPoint(x: 0, y: 0))
            p.addLine(to: CGPoint(x: rect.width, y: 0))
            p.addQuadCurve(to: CGPoint(x: rect.width, y: rect.height), control: CGPoint(x: rect.width, y: rect.height * 0.7))
        } else {
            p.move(to: CGPoint(x: 0, y: 0))
            p.addLine(to: CGPoint(x: rect.width, y: 0))
            p.addQuadCurve(to: CGPoint(x: 0, y: rect.height), control: CGPoint(x: 0, y: rect.height * 0.7))
        }
        p.closeSubpath()
        return p
    }
}

// MARK: - Markdown Renderer (Prose + Fenced Code Blocks)

private struct MarkdownSegment: Identifiable {
    enum Kind {
        case prose(String)
        case code(language: String, code: String)
    }
    let id = UUID()
    let kind: Kind
}

private struct MarkdownContentView: View, Equatable {
    let text: String

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.text == rhs.text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Self.parseSegments(text)) { segment in
                switch segment.kind {
                case let .prose(proseText):
                    if let attributed = try? AttributedString(
                        markdown: proseText,
                        options: AttributedString.MarkdownParsingOptions(
                            interpretedSyntax: .inlineOnlyPreservingWhitespace
                        )
                    ) {
                        Text(attributed)
                            .font(.system(size: 14))
                            .foregroundStyle(PsiTheme.textPrimary)
                            .lineSpacing(4)
                            .textSelection(.enabled)
                    } else {
                        Text(proseText)
                            .font(.system(size: 14))
                            .foregroundStyle(PsiTheme.textPrimary)
                            .lineSpacing(4)
                            .textSelection(.enabled)
                    }
                case let .code(language, code):
                    CodeBlockCard(language: language, code: code)
                }
            }
        }
    }

    private static func parseSegments(_ input: String) -> [MarkdownSegment] {
        let lines = input.components(separatedBy: "\n")
        var segments: [MarkdownSegment] = []
        var buffer: [String] = []
        var inCode = false
        var codeLang = ""

        for line in lines {
            if line.hasPrefix("```") {
                if inCode {
                    segments.append(
                        MarkdownSegment(kind: .code(language: codeLang, code: buffer.joined(separator: "\n")))
                    )
                    buffer.removeAll()
                    codeLang = ""
                    inCode = false
                } else {
                    if !buffer.isEmpty {
                        let prose = buffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                        if !prose.isEmpty {
                            segments.append(MarkdownSegment(kind: .prose(prose)))
                        }
                        buffer.removeAll()
                    }
                    codeLang = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                    inCode = true
                }
            } else {
                buffer.append(line)
            }
        }

        if !buffer.isEmpty {
            if inCode {
                segments.append(
                    MarkdownSegment(kind: .code(language: codeLang, code: buffer.joined(separator: "\n")))
                )
            } else {
                let prose = buffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if !prose.isEmpty {
                    segments.append(MarkdownSegment(kind: .prose(prose)))
                }
            }
        }

        return segments
    }
}

private struct CodeBlockCard: View {
    let language: String
    let code: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "code" : language)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(PsiTheme.textMuted)
                Spacer()
                Button {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(code, forType: .string)
                    copied = true
                    Task {
                        try? await Task.sleep(nanoseconds: 1_400_000_000)
                        copied = false
                    }
                } label: {
                    Text(copied ? "Copied" : "Copy")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(PsiTheme.textSecondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(hex: 0x1D1D1D))

            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(PsiTheme.textPrimary)
                    .textSelection(.enabled)
                    .padding(12)
            }
        }
        .background(PsiTheme.codeBlockFill)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(PsiTheme.pillBorder, lineWidth: 1)
        )
    }
}
